#!/usr/bin/env bash
# Runs inside the chroot ($MNT, default /mnt/TestiOS) during image build.
set -euo pipefail

ln -sf /usr/share/zoneinfo/Europe/Moscow /etc/localtime
hwclock --systohc

sed -i 's/^#en_US.UTF-8/en_US.UTF-8/' /etc/locale.gen
locale-gen
echo 'LANG=en_US.UTF-8' > /etc/locale.conf

echo 'testios' > /etc/hostname

# Credentials: root:root, user:user, shipa:1
echo 'root:root' | chpasswd
useradd -m -G wheel -s /bin/bash user
echo 'user:user' | chpasswd
useradd -m -G wheel -s /bin/bash shipa
echo 'shipa:1' | chpasswd

echo '%wheel ALL=(ALL:ALL) ALL' > /etc/sudoers.d/wheel
chmod 440 /etc/sudoers.d/wheel

systemctl enable NetworkManager sshd issue-update.timer

# Install systemd-boot onto the ESP mounted at /boot
bootctl --esp-path=/boot install

# drop the downloaded package cache from the image (~10G of CUDA/ROCm)
pacman -Scc --noconfirm
