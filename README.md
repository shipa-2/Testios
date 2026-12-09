# testios

Full-install Arch Linux x86_64 image (not a one-use live system) with
systemd-boot (bootctl), built in CI.

## Outputs (GitHub Actions artifacts)

- `testios.img` — raw disk image, `dd` it to a USB stick/disk or attach to a VM
- `testios.iso` — same hybrid image under a .iso name
- `testios.qcow2` — QEMU/KVM disk image
- `SHA256SUMS`

## System

- UEFI only, GPT: 512 MiB ESP (systemd-boot) + ext4 root
- Boot entry: `Arch Linux (testios)` (default, no boot-menu delay)
- Packages: base, linux, linux-firmware,
  sudo, openssh, networkmanager, vim
- GPU compute stacks are NOT in the base image (they add ~10 GB and slow
  the build a lot). Install them on a booted system with:
  - `sudo install-gpu nvidia` — nvidia-open + CUDA (T4 → RTX PRO 6000),
    gpu-burn, persistence mode
  - `sudo install-gpu amd` — ROCm HIP/OpenCL SDK + rocminfo/rocm-smi
    (MI100 → Radeon AI PRO R9700), gpu-burn-rocm
  - `sudo install-gpu all` — both
- NetworkManager and sshd enabled
- tty1 autologin starts the kiosk panel with kernel, interface IP, and IPMI/BMC
  information. After 10 seconds of inactivity on the first menu only, it runs
  CPU stress → memtester → SFBench → LSI check → disk check → LAN check → GPU
  burn. Any key cancels that one-shot timer. SFBench upload is skipped during
  autotest so the sequence never waits for input.
- Test tooling + `hwtest` wrapper (`/usr/local/bin/hwtest`):
  - `hwtest bench` — SFBench full CPU benchmark (compute + all precisions);
    starts automatically, asks before uploading, and autofills the nickname
    `TestiOS` when uploading (override with `SFBENCH_NICKNAME`)
  - `hwtest cpu` — stress-ng, all cores
  - `hwtest gpu` — gpu-burn (NVIDIA, built from AUR) + gpu-burn-rocm
    (AMD HIP port, built from AUR) + rocm-smi
  - `hwtest raid` — Broadcom/LSI RAID/HBA analysis with storcli, perccli,
    sas2ircu/sas3ircu, and lsiutil. Built packages in `packages/` are used
    first; anything missing is installed from AUR. Reports include controller
    status, arrays/drives, and BBU/CacheVault checks
  - `hwtest lan` — PCI network controllers, drivers, link state/speed, MAC/IP
  - `hwtest ipmi` — ipmitool FRU/sensors/SEL/chassis
  - `hwtest disk` — smartctl health of all disks + fio quick benchmark
  - `hwtest all` — everything; `DURATION=<sec>` overrides the default 600s
  - also included: nvme-cli, hdparm

### Credentials

| user  | password |
|-------|----------|
| root  | root     |
| user  | user     |
| shipa | 1        |

`user` and `shipa` are in `wheel` (sudo).

## Usage

```sh
# QEMU (UEFI, needs OVMF)
qemu-system-x86_64 -enable-kvm -m 2G -bios /usr/share/ovmf/x64/OVMF.fd \
    -drive file=testios.qcow2,format=qcow2

# or write to a USB stick
sudo dd if=testios.img of=/dev/sdX bs=4M status=progress
```

## Local build

Requires an Arch Linux environment (or privileged `archlinux` container),
run as root:

```sh
pacman -Sy --needed arch-install-scripts gptfdisk dosfstools e2fsprogs qemu-img
./scripts/build-image.sh
```
