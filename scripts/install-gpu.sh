#!/usr/bin/env bash
# Installs GPU compute stacks + gpu-burn on a running testios system.
# Usage: sudo ./install-gpu.sh [nvidia|amd|all]   (default: all)
set -euo pipefail

TARGET="${1:-all}"

if [ "$EUID" -ne 0 ]; then
    echo "run as root" >&2
    exit 1
fi

pacman -Sy --noconfirm --needed base-devel git

install_nvidia() {
    echo "==> Installing NVIDIA stack (nvidia-open + CUDA)"
    pacman -S --noconfirm --needed nvidia-open nvidia-utils cuda
    systemctl enable --now nvidia-persistenced

    echo "==> Building gpu-burn from AUR"
    sudo -u user bash -c \
        'git clone https://aur.archlinux.org/gpu-burn.git /tmp/gpu-burn && cd /tmp/gpu-burn && makepkg -si --noconfirm && rm -rf /tmp/gpu-burn'
}

install_amd() {
    echo "==> Installing AMD ROCm stack"
    pacman -S --noconfirm --needed rocm-hip-sdk rocm-opencl-sdk rocminfo rocm-smi-lib

    echo "==> Building gpu-burn-rocm from AUR (installed as gpu_burn_rocm)"
    sudo -u user bash -c \
        'git clone https://aur.archlinux.org/gpu-burn-rocm.git /tmp/gpu-burn-rocm && cd /tmp/gpu-burn-rocm && makepkg -s --noconfirm'
    mkdir -p /tmp/gbr
    bsdtar -xf /tmp/gpu-burn-rocm/*.pkg.tar.zst -C /tmp/gbr
    install -Dm755 "$(find /tmp/gbr -name 'gpu_burn*' -type f | head -1)" /usr/local/bin/gpu_burn_rocm
    rm -rf /tmp/gbr /tmp/gpu-burn-rocm
}

case "$TARGET" in
    nvidia) install_nvidia ;;
    amd)    install_amd ;;
    all)    install_nvidia; install_amd ;;
    *)      echo "usage: $0 [nvidia|amd|all]" >&2; exit 1 ;;
esac

echo "==> Done. Test with: hwtest gpu"
