#!/usr/bin/env bash
# Builds a full-install Arch Linux disk image (UEFI, systemd-boot).
# Must run as root in an Arch environment with loop device access (e.g. privileged archlinux container).
set -euo pipefail

cd "$(dirname "$0")/.."
mkdir -p out

IMG="out/testios.img"
IMG_SIZE="20G"
LOOP=""
MNT="/mnt/TestiOS"

cleanup() {
    umount -R "$MNT" 2>/dev/null || true
    [ -n "$LOOP" ] && losetup -d "$LOOP" 2>/dev/null || true
    rm -f "$MNT/setup-rootfs.sh"
}
trap cleanup EXIT

modprobe loop 2>/dev/null || true
for i in {0..7}; do
    [ -b "/dev/loop$i" ] || mknod "/dev/loop$i" b 7 "$i"
done

# install build dependencies if missing (Arch host or container)
DEPS=(arch-install-scripts gptfdisk parted dosfstools e2fsprogs qemu-img curl psmisc)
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

mkdir -p "$MNT"
mount "${LOOP}p2" "$MNT"
mkdir -p "$MNT/boot"
mount "${LOOP}p1" "$MNT/boot"

echo "==> Installing base system (pacstrap)"
pacstrap -K "$MNT" \
    base linux linux-firmware \
    stress-ng memtester ipmitool fio smartmontools nvme-cli hdparm dmidecode pciutils \
    sudo openssh networkmanager vim terminus-font expect base-devel git libarchive

if [ ! -f "$MNT/etc/pacman.conf" ]; then
    install -Dm644 /etc/pacman.conf "$MNT/etc/pacman.conf"
fi

# write fstab with explicit UUIDs: genfstab can fall back to the
# builder's /dev/loopXpY paths, which don't exist on real hardware
ROOT_FS_UUID=$(blkid -s UUID -o value "${LOOP}p2")
ESP_FS_UUID=$(blkid -s UUID -o value "${LOOP}p1")
cat > "$MNT/etc/fstab" <<EOF
UUID=$ROOT_FS_UUID /     ext4 rw,relatime 0 1
UUID=$ESP_FS_UUID  /boot vfat rw,relatime,nofail,fmask=0022,dmask=0022,codepage=437,iocharset=ascii,shortname=mixed,utf8,errors=remount-ro 0 2
EOF

install -Dm755 scripts/hwtest "$MNT/usr/local/bin/hwtest"
install -Dm755 scripts/sfbench "$MNT/usr/local/bin/sfbench"
install -Dm755 scripts/testios-panel "$MNT/usr/local/bin/testios-panel"
install -Dm644 scripts/profile.d-testios-panel.sh "$MNT/etc/profile.d/testios-panel.sh"
install -Dm755 scripts/install-gpu.sh "$MNT/usr/local/bin/install-gpu"
install -Dm755 scripts/install-raid.sh "$MNT/usr/local/bin/install-raid"
install -Dm755 scripts/update-issue "$MNT/usr/local/bin/update-issue"
install -Dm644 scripts/systemd/issue-update.service "$MNT/etc/systemd/system/issue-update.service"
install -Dm644 scripts/systemd/issue-update.timer "$MNT/etc/systemd/system/issue-update.timer"
install -Dm644 scripts/systemd/getty-override.conf "$MNT/etc/systemd/system/getty@.service.d/override.conf"
install -Dm644 scripts/systemd/timeout.conf "$MNT/etc/systemd/system.conf.d/timeout.conf"

if compgen -G "packages/*.pkg.tar.zst" >/dev/null; then
    install -d "$MNT/opt/testios-packages"
    install -m644 packages/*.pkg.tar.zst "$MNT/opt/testios-packages/"
fi

echo "==> Installing SFBench beta 0.48"
SFBENCH_SHA256="20085fd1fa3fdff94571135818644863e70b2d651f17dd38d177b9a80c7bb187"
curl --fail --location --retry 3 \
    "https://github.com/serverflow/SFBench/releases/download/beta-0.48/SFBench-beta-0.48-linux-x86_64-v3" \
    --output "$MNT/tmp/cpu_benchmark"
printf '%s  %s\n' "$SFBENCH_SHA256" "$MNT/tmp/cpu_benchmark" | sha256sum --check
install -Dm755 "$MNT/tmp/cpu_benchmark" "$MNT/usr/lib/sfbench/cpu_benchmark"
rm -f "$MNT/tmp/cpu_benchmark"

echo "==> Configuring system"
cp scripts/setup-rootfs.sh "$MNT/setup-rootfs.sh"
chmod +x "$MNT/setup-rootfs.sh"
arch-chroot "$MNT" /setup-rootfs.sh
rm -f "$MNT/setup-rootfs.sh"

echo "==> Writing systemd-boot loader entries"
ROOT_PARTUUID=$(blkid -s PARTUUID -o value "${LOOP}p2")

cat > "$MNT/boot/loader/loader.conf" <<EOF
default arch
timeout 0
console-mode keep
EOF

cat > "$MNT/boot/loader/entries/arch.conf" <<EOF
title Arch Linux (testios)
linux /vmlinuz-linux
initrd /initramfs-linux.img
options root=PARTUUID=${ROOT_PARTUUID} rw video=1920x1080
EOF

sync
echo "==> Trimming and shrinking the root filesystem"
fstrim -v "$MNT" || true
fstrim -v "$MNT/boot" || true
sync

# a process may still hold the mount (chroot leftovers); the fs must be
# REALLY unmounted before e2fsck/resize2fs, so kill holders and retry
for attempt in 1 2 3; do
    umount -R "$MNT" && break
    echo "umount attempt $attempt failed, killing processes on $MNT" >&2
    fuser -km "$MNT" 2>/dev/null || true
    sleep 3
done
if mountpoint -q "$MNT"; then
    echo "ERROR: $MNT is still mounted after retries" >&2
    fuser -vm "$MNT" >&2 || true
    exit 1
fi

e2fsck_rc=0
e2fsck -f -y "${LOOP}p2" || e2fsck_rc=$?
if [ "$e2fsck_rc" -gt 1 ]; then
    echo "ERROR: e2fsck failed with status $e2fsck_rc" >&2
    exit "$e2fsck_rc"
fi
resize2fs -M "${LOOP}p2"

fs_info=$(dumpe2fs -h "${LOOP}p2" 2>/dev/null)
block_count=$(awk '/^Block count:/{print $3}' <<< "$fs_info")
block_size=$(awk '/^Block size:/{print $3}' <<< "$fs_info")
headroom=$((1024 * 1024 * 1024))
root_bytes=$(((block_count * block_size + headroom + block_size - 1) / block_size * block_size))
target_blocks=$((root_bytes / block_size))
resize2fs "${LOOP}p2" "$target_blocks"

part_info=$(sgdisk -i 2 "$LOOP")
part_start=$(awk -F': ' '/First sector/{print $2}' <<< "$part_info" | awk '{print $1}')
part_guid=$(awk -F': ' '/Partition unique GUID/{print $2}' <<< "$part_info" | xargs)
part_end_sector=$((part_start + root_bytes / 512 - 1))
sgdisk -d 2 \
    -n "2:${part_start}:${part_end_sector}" \
    -u "2:${part_guid}" \
    -t 2:8300 \
    -c 2:root \
    "$LOOP"
partprobe "$LOOP"

part_end=$(parted -s "$LOOP" unit B print | awk '$1==2{gsub("B", "", $3); print $3}')
image_bytes=$(((part_end + 1 + 1048575) / 1048576 * 1048576))

losetup -d "$LOOP"
LOOP=""
truncate -s "$image_bytes" "$IMG"
LOOP=$(losetup --show -fP "$IMG")
sgdisk -e "$LOOP"
sync

echo "==> Producing artifacts"
# hardlink, not a copy: same bytes, zero extra disk
ln -f "$IMG" out/testios.iso
qemu-img convert -f raw -O qcow2 "$IMG" out/testios.qcow2

cd out
sha256sum testios.img testios.iso testios.qcow2 > SHA256SUMS
ls -lh
echo "==> Done"
