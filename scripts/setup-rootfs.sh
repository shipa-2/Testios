#!/usr/bin/env bash
# Runs inside the chroot ($MNT, default /mnt/TestiOS) during image build.
set -euo pipefail

ln -sf /usr/share/zoneinfo/Europe/Moscow /etc/localtime
hwclock --systohc

sed -i 's/^#en_US.UTF-8/en_US.UTF-8/' /etc/locale.gen
locale-gen
echo 'LANG=en_US.UTF-8' > /etc/locale.conf

echo 'testios' > /etc/hostname

# big console font (32px Terminus) so the panel is readable on bare metal
echo 'FONT=ter-124n' > /etc/vconsole.conf

# kiosk panel runs hwtest/ipmitool/systemctl without password prompts
echo '%wheel ALL=(ALL:ALL) NOPASSWD: ALL' > /etc/sudoers.d/wheel

# initramfs built in a chroot autodetects the BUILD host's hardware;
# add generic storage drivers so the image boots on qemu/virtio/ide/ahci/nvme
sed -i 's/^MODULES=(.*)/MODULES=(virtio_blk virtio_pci virtio_scsi ata_piix ahci sd_mod nvme)/' /etc/mkinitcpio.conf
mkinitcpio -P

# Credentials: root:root, user:user, shipa:1
echo 'root:root' | chpasswd
useradd -m -G wheel -s /bin/bash user
echo 'user:user' | chpasswd
useradd -m -G wheel -s /bin/bash shipa
echo 'shipa:1' | chpasswd
chmod 440 /etc/sudoers.d/wheel

systemctl enable NetworkManager sshd issue-update.timer

# Install systemd-boot onto the ESP mounted at /boot
bootctl --esp-path=/boot install

# the image ships a fresh /etc/ld.so.cache; a first-boot ldconfig run is
# redundant and has been observed stalling boot with no timeout
systemctl mask ldconfig.service
# pretend the update bookkeeping already happened so ConditionNeedsUpdate
# does not fire on first boot
touch /var/.updated

# Broadcom/LSI RAID and HBA utilities
/usr/local/bin/install-raid

# drop the downloaded package cache from the image (~10G of CUDA/ROCm)
pacman -Scc --noconfirm
