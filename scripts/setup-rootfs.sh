#!/usr/bin/env bash
# Runs inside the chroot (/mnt) during image build.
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

systemctl enable NetworkManager sshd nvidia-persistenced issue-update.timer

# gpu-burn (CUDA) and gpu-burn-rocm (HIP port) are AUR-only:
# build them as the unprivileged user (makepkg refuses root)
su - user -c 'git clone https://aur.archlinux.org/gpu-burn.git ~/gpu-burn && cd ~/gpu-burn && makepkg -si --noconfirm'
rm -rf /home/user/gpu-burn

# gpu-burn-rocm ships the same gpu_burn binary name -> install it
# under a distinct name instead of letting pacman conflict
su - user -c 'git clone https://aur.archlinux.org/gpu-burn-rocm.git ~/gpu-burn-rocm && cd ~/gpu-burn-rocm && makepkg -s --noconfirm'
mkdir -p /tmp/gbr
bsdtar -xf /home/user/gpu-burn-rocm/*.pkg.tar.zst -C /tmp/gbr
install -Dm755 "$(find /tmp/gbr -name 'gpu_burn*' -type f | head -1)" /usr/local/bin/gpu_burn_rocm
rm -rf /tmp/gbr /home/user/gpu-burn-rocm

# Install systemd-boot onto the ESP mounted at /boot
bootctl --esp-path=/boot install

# drop the downloaded package cache from the image (~10G of CUDA/ROCm)
pacman -Scc --noconfirm
