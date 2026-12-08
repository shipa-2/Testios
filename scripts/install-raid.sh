#!/usr/bin/env bash
# Installs Broadcom/LSI RAID and HBA utilities from the AUR.
set -euo pipefail

if [ "$EUID" -ne 0 ]; then
    echo "run as root" >&2
    exit 1
fi

pacman -Sy --noconfirm --needed base-devel git libarchive

install_aur() {
    local pkg="$1"
    rm -rf "/tmp/$pkg"
    sudo -u user git clone "https://aur.archlinux.org/$pkg.git" "/tmp/$pkg"
    if [ "$pkg" = "lsiutil" ]; then
        sed -i 's|https://ftp.icm.edu.pl|http://ftp.icm.edu.pl|' "/tmp/$pkg/PKGBUILD"
    fi
    sudo -u user bash -c "cd '/tmp/$pkg' && makepkg -si --noconfirm"
    rm -rf "/tmp/$pkg"
}

for pkg in storcli perccli lsi-sas2ircu lsiutil; do
    echo "==> Installing $pkg"
    install_aur "$pkg"
done

echo "==> Done. Test with: hwtest raid"
