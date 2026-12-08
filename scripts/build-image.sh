#!/usr/bin/env bash
# Builds a full-install Arch Linux disk image (UEFI, systemd-boot + memtest86+).
# Must run as root in an Arch environment with loop device access (e.g. privileged archlinux container).
set -euo pipefail

cd "$(dirname "$0")/.."
mkdir -p out

IMG="out/testios.img"
IMG_SIZE="20G"
LOOP=""

cleanup() {
    umount -R /mnt 2>/dev/null || true
    [ -n "$LOOP" ] && losetup -d "$LOOP" 2>/dev/null || true
    rm -f /mnt/setup-rootfs.sh
}
trap cleanup EXIT

modprobe loop 2>/dev/null || true

# install build dependencies if missing (Arch host or container)
DEPS=(arch-install-scripts gptfdisk parted dosfstools e2fsprogs qemu-img)
MISSING=()
for pkg in "${DEPS[@]}"; do
    pacman -Q "$pkg" &>/dev/null || MISSING+=("$pkg")
done
if [ "${#MISSING[@]}" -gt 0 ]; then
    echo "==> Installing build dependencies: ${MISSING[*]}"
    pacman -Sy --noconfirm --needed "${MISSING[@]}"
fi

echo "==> Creating ${IMG_SIZE} raw image"
rm -f "$IMG"
truncate -s "$IMG_SIZE" "$IMG"
LOOP=$(losetup --show -fP "$IMG")
echo "    loop device: $LOOP"

echo "==> Partitioning (GPT: 512M ESP + root)"
sgdisk -Z "$LOOP"
sgdisk -n1:0:+512M -t1:EF00 -c1:ESP -n2:0:0 -t2:8300 -c2:root "$LOOP"

# re-attach so the kernel scans the fresh partition table
losetup -d "$LOOP"
LOOP=$(losetup --show -fP "$IMG")
echo "    loop device: $LOOP"

# container /dev is a plain tmpfs: kernel creates the partition devices
# in sysfs but no nodes appear, so create them manually
for part in "${LOOP}p1" "${LOOP}p2"; do
    if [ ! -b "$part" ]; then
        sys="/sys/class/block/$(basename "$part")/dev"
        [ -r "$sys" ] || { echo "ERROR: no sysfs entry for $part"; exit 1; }
        majmin=$(cat "$sys")
        mknod "$part" b "${majmin%:*}" "${majmin#*:}"
    fi
done

echo "==> Formatting"
mkfs.vfat -F32 -n ESP "${LOOP}p1"
mkfs.ext4 -q -L root "${LOOP}p2"

mount "${LOOP}p2" /mnt
mkdir -p /mnt/boot
mount "${LOOP}p1" /mnt/boot

echo "==> Installing base system (pacstrap)"
pacstrap -K /mnt \
    base linux linux-firmware \
    memtest86+ memtest86+-efi \
    nvidia-open nvidia-utils cuda \
    rocm-hip-sdk rocm-opencl-sdk rocminfo rocm-smi-lib \
    stress-ng ipmitool fio smartmontools nvme-cli hdparm \
    base-devel git \
    sudo openssh networkmanager vim

genfstab -U /mnt >> /mnt/etc/fstab

install -Dm755 scripts/hwtest /mnt/usr/local/bin/hwtest
install -Dm755 scripts/update-issue /mnt/usr/local/bin/update-issue
install -Dm644 scripts/systemd/issue-update.service /mnt/etc/systemd/system/issue-update.service
install -Dm644 scripts/systemd/issue-update.timer /mnt/etc/systemd/system/issue-update.timer
install -Dm644 scripts/systemd/getty-override.conf /mnt/etc/systemd/system/getty@.service.d/override.conf

echo "==> Configuring system"
cp scripts/setup-rootfs.sh /mnt/setup-rootfs.sh
chmod +x /mnt/setup-rootfs.sh
arch-chroot /mnt /setup-rootfs.sh
rm -f /mnt/setup-rootfs.sh

echo "==> Writing systemd-boot loader entries"
ROOT_PARTUUID=$(blkid -s PARTUUID -o value "${LOOP}p2")

cat > /mnt/boot/loader/loader.conf <<EOF
default arch
timeout 5
console-mode keep
EOF

cat > /mnt/boot/loader/entries/arch.conf <<EOF
title Arch Linux (testios)
linux /vmlinuz-linux
initrd /initramfs-linux.img
options root=PARTUUID=${ROOT_PARTUUID} rw
EOF

# memtest86+-efi installs the EFI binary to /boot/memtest86+/memtest.efi,
# and /boot is the ESP, so the entry can reference it directly.
cat > /mnt/boot/loader/entries/memtest86+.conf <<EOF
title Memtest86+
efi /memtest86+/memtest.efi
EOF

sync
echo "==> Producing artifacts"
# hardlink, not a copy: same bytes, zero extra disk
ln -f "$IMG" out/testios.iso
qemu-img convert -f raw -O qcow2 "$IMG" out/testios.qcow2

cd out
sha256sum testios.img testios.iso testios.qcow2 > SHA256SUMS
ls -lh
echo "==> Done"
