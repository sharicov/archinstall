# Archinstall

A two-phase, resumable Bash installer for Arch Linux. `archinstall.sh` configures a UEFI/Btrfs system from the official live ISO, and `archpost.sh` performs GPU, desktop, AI, container, snapshot, and AUR setup after the first reboot.

> **Warning:** `archinstall.sh` can permanently erase or resize a disk. Back up your data and review every confirmation before continuing.

## Files

| File | Purpose |
|---|---|
| `archinstall.sh` | Interactive live-ISO installer for the disk layout, base system, packages, services, and options |
| `archpost.sh` | Interactive post-reboot setup that tracks completed steps and can resume where it stopped |
| `README.md` | Usage and configuration documentation |

## Two-phase workflow

1. Boot an Arch Linux live ISO in UEFI mode.
2. Run `archinstall.sh` as `root`.
3. Choose a disk and install mode, system settings, user, packages, services, and options.
4. Reboot into the new system.
5. Log in and run `archpost.sh` as the normal user inside a Hyprland session.
6. Add GPU-specific drivers/backends and optional post-install components through the post-install checklist.

## Phase 1: live-ISO installation

### Requirements

- Official Arch Linux live ISO
- UEFI firmware and `/sys/firmware/efi`
- Network access to `archlinux.org`
- `root` privileges in the live environment
- At least 18 GiB available for the Arch installation, with 16 GiB for the root partition and 1 GiB for EFI plus spare space
- A disk that can be erased or resized, or sufficient existing free GPT space

The installer installs required utilities automatically (`dialog`, `ntfs-3g`, `parted`, and `gptfdisk`) and logs output to `/tmp/archinstall.log`.

### Disk selection modes

The disk menu supports:

- **Use free space:** adds the EFI and Btrfs partitions to the largest free GPT block; existing partitions are left in place.
- **Shrink a partition:** resizes one supported NTFS, ext2/3/4, or Btrfs partition, then uses the contiguous recovered space. The partition table and filesystem are only changed when installation starts.
- **Erase the whole disk:** runs a wipe, clears the partition table, and creates a fresh GPT layout.

For each mode, the installer asks for an Arch root size of at least 16 GiB and adds a 1 GiB EFI partition. The target disk's live-ISO source disk is hidden from the list.

The shrink mode creates `/tmp/partition-table-before.dump` as a partition-table backup. Resizing can still destroy data if interrupted, so a separate verified backup is strongly recommended.

### Filesystem layout

The EFI partition is formatted as FAT32. The Btrfs root partition contains:

| Subvolume | Mount point |
|---|---|
| `@` | `/` |
| `@home` | `/home` |
| `@log` | `/var/log` |
| `@snapshots` | `/.snapshots` |
| `@pkg` | `/var/cache/pacman/pkg` |
| `@docker` | `/var/lib/docker` |
| `@ollama` | `/var/lib/ollama` |
| `@libvirt` | `/var/lib/libvirt` |

Mounted subvolumes use `noatime,compress=zstd:1,space_cache=v2`. The libvirt subvolume has copy-on-write disabled with `chattr +C`.

### Base system

Before optional packages, the installer always pacstraps:

- Linux, firmware, and Btrfs tools
- GRUB, EFI support, `grub-btrfs`, and OS probing support
- NetworkManager, SSH, Vim, Nano, sudo, Git, and base-devel
- NTFS support

It then:

- Creates the host timezone, locale, hostname, and normal wheel user
- Sets the normal user's and optionally the root user's passwords
- Optionally enables the multilib repository
- Updates pacman packages
- Installs GRUB and generates `/boot/grub/grub.cfg`
- Installs yay from the AUR when selected
- Enables selected systemd services
- Temporarily grants passwordless sudo to the normal user only while building AUR packages
- Copies the installation log to `~/archinstall.log`
- Downloads `archpost.sh` into `~/archpost.sh` when `POST_URL` is configured

### Optional package categories

The live installer provides these selectable package categories:

- VM guest: QEMU guest agent
- Graphics and audio: Mesa, 32-bit Mesa, PipeWire, PulseAudio compatibility, JACK compatibility, and WirePlumber
- Desktop and login: Hyprland, Hyprland portal, Fish, Kitty, Firefox, greetd, tuigreet, and optionally Caelestia CLI
- Monitoring: nvtop, btop, glances, ncdu, duf, Mission Center, and lm-sensors
- Gaming: GameMode, Gamescope, MangoHud, GOverlay, Joystick Wake, and umu-launcher
- Files and archives: COSMIC Files, GVFS, SMB/NFS GVFS support, Midnight Commander, unzip, 7-Zip, unrar, and udiskie
- Network filesystems: NFS utilities, CIFS/SMB, smbclient, and SSHFS
- Filesystem tools: Btrfs Assistant, compsize, deduplication, downgrade, XFS/F2FS/exFAT/NTFS/FAT tools, GParted, TestDisk, and ddrescue
- Containers, virtualization, and AI: Docker, Docker Compose, QEMU, libvirt, virt-manager, DNSMasq, OVMF, SWTPM, and Python Playwright

Package, service, and option lists are defined as `name|description|on/off` entries near the top of `archinstall.sh`; most entries default to `on`.

### Base options

- Enable multilib
- Install yay
- Install a removable GRUB EFI entry
- Enable OS Prober
- Mask sleep, suspend, hibernate, and hybrid-sleep targets
- Use Fish as the normal user's login shell
- Write greetd/tuigreet configuration for Hyprland
- Add the normal user to `render`, `video`, `docker`, and `libvirt`
- Configure the Ollama data directory and `render`/`video` access

### Download and run

Download and run the live installer directly:

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/sharicov/archinstall/main/archinstall.sh)
```

A short URL may be used only if it has been created by the maintainer and points to this raw script.

## Phase 2: post-install setup

The phase 2 script must run as the normal user, not `root`, with sudo access, inside a Hyprland session for the Caelestia step.

Download and run it:

```bash
curl -fsSL https://raw.githubusercontent.com/sharicov/archinstall/main/archpost.sh -o ~/archpost.sh
bash ~/archpost.sh
```

The script installs `dialog` and `lua`, requires yay, and maintains completed steps in:

```text
~/.local/state/archpost.done
~/.local/state/archpost.gpu
```

After a successful step, its ID is appended to `archpost.done`. Rerunning the script reloads completed steps as unchecked, allowing failed or skipped steps to be retried. The script reports `OK` or `FAIL` for every selected step.

### Post-install checklist

- **GPU:** detect or manually choose NVIDIA, AMD Radeon, Intel, or automatic GPU setup
- **Services:** enable and start selected services now
- **Ollama GPU access:** configure Ollama users/groups, systemd GPU access, and vendor diagnostics
- **Snapper:** create and configure the Btrfs `root` snapshot configuration
- **Caelestia:** install the CLI and shell, write optional Hyprland Lua configuration, and link Hypr dotfiles
- **Containers:** start Portainer and Open WebUI
- **Ollama:** pull selected models and run a GPU-use check
- **Playwright:** install Firefox support
- **OpenCode:** run the official installer
- **Plugins:** remove the debug package, install shell plugins, and launch the shell/plugin commands

The plugin step is offered only after the Caelestia step has completed in a previous run.

### GPU support

#### AMD Radeon

Installs the selected Radeon packages, including Vulkan, 32-bit Vulkan, `amdgpu_top`, ROCm, and Ollama ROCm support. The GPU step can repair the Ollama/ROCm package mismatch by installing known-compatible package versions from the Arch Linux Archive and adding `ollama` and `ollama-rocm` to `IgnorePkg`.

The post-install Ollama step:

- Adds `ollama` to `render` and `video`
- Adds supplementary `render` and `video` groups to the Ollama systemd service
- Restarts Ollama
- Checks `/dev/kfd` and `/dev/dri`
- Runs `rocminfo` and inspects Ollama discovery logs

#### NVIDIA

For Turing (GTX 16xx / RTX 20xx) or newer cards, it offers `nvidia-open`, NVIDIA utilities, 32-bit utilities, settings, and Ollama CUDA packages. Older cards use legacy 580xx packages and prebuilt Ollama CUDA 12 packages. It writes `nvidia_drm modeset=1 fbdev=1` to `/etc/modprobe.d/nvidia.conf` and instructs the user to reboot before checking NVIDIA use.

#### Intel

It offers Intel Vulkan, 32-bit Vulkan, media, GPU tools, and the Ollama Vulkan backend. It enables `OLLAMA_VULKAN=1` in a systemd drop-in.

GPU detection checks PCI vendor data and prefers a `boot_vga` display adapter. If detection finds nothing, the script asks for manual selection.

### Ollama models

The default model prompt is:

```text
qwen3.8:27b qwen2.5:14b
```

Enter a space-separated list of Ollama tags. The script pulls each model, loads the last model with a short prompt, and displays `ollama ps` so the `PROCESSOR` column can be checked. VRAM-limited or larger models may use a CPU/GPU split.

The Ollama package mismatch workaround is not permanent by default: the script advises removing `ollama ollama-rocm` from `IgnorePkg` after Arch publishes a fixed compatible package set.

### Snapper and Btrfs snapshots

The Snapper step:

- Installs `snapper` and `snap-pac`
- Creates a Snapper `root` configuration if none exists
- Recreates `/.snapshots` from the `@snapshots` subvolume
- Remounts snapshot storage
- Sets permissions to `750`
- Enables `snapper-timeline.timer` and `snapper-cleanup.timer`

The `grub-btrfsd` service is in the selectable post-install service list. The plugin step creates a snapshot named `before caelestia plugins` before changing Caelestia plugin packages.

### Caelestia and Hyprland

The Caelestia step requires `WAYLAND_DISPLAY` to be present. It:

- Installs `caelestia-cli`
- Optionally writes `~/.config/caelestia/hypr-user.lua`, preserving an existing file as a timestamped backup
- Validates the Lua file with `luac`
- Synchronizes the system with `pacman -Syu`
- Runs `caelestia install`
- Replaces `~/.config/hypr` with a symlink to the installed Caelestia dotfiles when needed

The generated Lua configuration is hardware-specific:

- Keyboard layouts: US, Russian phonetic, and Israeli/Hebrew
- Layout switching: Alt+Shift
- 4K monitor: `HDMI-A-1`, `3840x2160@60`, position `0x0`
- Ultrawide monitor: `DP-1`, `2560x1080@75`, position `3840x1080`
- Workspace 1 and 2 monitor/rule settings
- XWayland primary output set to `HDMI-A-1` through `xrandr`
- Middle-click paste enabled
- Resize-on-border enabled

Edit `step_caelestia()` before running if your monitors or layouts differ.

Caelestia may require two runs:

1. Run the script and finish the Caelestia step.
2. Log out and back in so Caelestia starts as the shell.
3. Run the script again; the plugin step is then available.

The plugin step removes `caelestia-shell-debug` if present, installs `caelestia-shell-plugins-git`, disables the shell with `caelestia shell -d`, and kills the shell with `caelestia-shell -k`.

### Containers

The container step starts:

- **Portainer**: `https://localhost:9443`
- **Open WebUI**: `http://localhost:8080`

Containers use restart policies and named Docker volumes where appropriate. Portainer mounts `/var/run/docker.sock`; Open WebUI uses host networking and is configured with `OLLAMA_BASE_URL=http://127.0.0.1:11434`.

The Docker daemon and Docker packages must be present; if Docker is accessible only through sudo, the script uses `sudo docker`.

## Customization

Edit the `EDIT YOUR DEFAULTS HERE` sections near the beginning of both scripts.

### `archinstall.sh`

```bash
POST_URL="https://raw.githubusercontent.com/YOUR_USER/YOUR_REPO/main/archpost.sh"
OLLAMA_PIN="0.40.14-1"
HOST_NAME="archvm"
TZ_NAME="UTC"
LOCALE="en_US.UTF-8"
```

Set `POST_URL` to the raw URL of this repository's `archpost.sh`. For the repository itself, use:

```bash
POST_URL="https://raw.githubusercontent.com/sharicov/archinstall/main/archpost.sh"
```

Package categories, services, and options are declared in `CAT_PKGS`, `SVC_LIST`, and `OPT_LIST`.

### `archpost.sh`

```bash
OLLAMA_PIN="0.40.14-1"
MODELS="qwen3.8:27b qwen2.5:14b"
```

GPU package choices are in `GPU_radeon`, `GPU_nvidia`, `GPU_nvidia_legacy`, and `GPU_intel`. Post-install steps and services are in `STEP_LIST` and `SVC_LIST`. Hardware-specific monitor and workspace settings are in `step_caelestia()`.

## Logs and recovery

- Live-ISO installation: `/tmp/archinstall.log`
- Copy of the live install log: `~/archinstall.log` in the new system
- Completed phase 2 steps: `~/.local/state/archpost.done`
- Selected GPU family: `~/.local/state/archpost.gpu`

Phase 2 failures do not stop later steps; rerun the script and reselect failed work. Ollama, GPU, package, and systemd output should be checked before relying on the affected feature.

## Important notes

- Review the scripts before running them on real or multi-boot hardware.
- UEFI mode is required; BIOS/CSM installations are not supported by this installer.
- Free-space installation requires a GPT disk and a sufficiently large free block.
- Shrink mode only supports NTFS, ext2/3/4, and Btrfs partitions.
- GPU passthrough must be configured in the hypervisor before booting an accelerated virtual machine.
- NVIDIA and Intel support is implemented in the post-install script; the live installer does not install vendor GPU packages by default.
- Package names and AUR behavior can change on rolling-release Arch Linux.
- Keep snapshots and backups separate; snapshots do not replace verified external backups.

## License

No license file is currently included. Add a license before redistributing or claiming modification rights for the project.
