#!/usr/bin/env bash
# Installs Broadcom/LSI RAID and HBA utilities from the AUR.
set -euo pipefail

if [ "$EUID" -ne 0 ]; then
    echo "run as root" >&2
    exit 1
fi

install_aur() {
    local pkg="$1" attempt package_file
    package_file=$(find /opt/testios-packages -maxdepth 1 -name "$pkg-*.pkg.tar.zst" 2>/dev/null | sort -V | tail -n 1 || true)
    if [ -n "$package_file" ]; then
        echo "==> Installing bundled $package_file"
        pacman -U --noconfirm "$package_file"
        return 0
    fi

    for attempt in 1 2 3; do
        rm -rf "/tmp/$pkg"
        if sudo -u user git clone --depth 1 "https://aur.archlinux.org/$pkg.git" "/tmp/$pkg"; then
            if [ "$pkg" = "lsiutil" ]; then
                sed -i 's|https://ftp.icm.edu.pl|http://ftp.icm.edu.pl|' "/tmp/$pkg/PKGBUILD"
            fi
            if sudo -u user bash -c "cd '/tmp/$pkg' && makepkg -si --noconfirm"; then
                rm -rf "/tmp/$pkg"
                return 0
            fi
        fi
        echo "Retrying $pkg (attempt $attempt failed)" >&2
        sleep $((attempt * 5))
    done
    echo "Failed to install $pkg" >&2
    return 1
}

for pkg in storcli lsi-sas2ircu lsiutil; do
    echo "==> Installing $pkg"
    install_aur "$pkg"
done

# perccli sources are on dl.dell.com, which geo-blocks some networks;
# storcli above is the same tool, so treat perccli as best-effort
echo "==> Installing perccli (optional)"
install_aur perccli || echo "WARNING: perccli unavailable, continuing (storcli provides the same functionality)" >&2

echo "==> Done. Test with: hwtest raid"
