# archinstall

An unattended, menu-driven **Arch Linux installer** (UEFI, btrfs + zstd, GRUB) with a Hyprland / Caelestia desktop and a local-AI toolbox (Ollama, Open WebUI, opencode).

Two scripts, two phases:

| Phase | Script | Where it runs |
|-------|--------|---------------|
| 1. Install | `archinstall.sh` | Arch live ISO |
| 2. Post-install | `archpost.sh` | Your new system, in a terminal inside the Hyprland session |

## Quick start

Boot the official Arch ISO in **UEFI mode**, get a network connection, then:

```bash
bash <(curl -sL https://is.gd/sharicov)
```

`https://is.gd/sharicov` is a short link to
`https://raw.githubusercontent.com/sharicov/archinstall/main/archinstall.sh`.
Piping a script into bash runs it as root, so read it first if you like.

You answer a few menus (disk, system, user, packages, services, options), confirm once, and the installation runs by itself. When it finishes the machine reboots (15 s countdown, cancelable).

After the reboot, just log in through the greeter. Phase 2 starts **by itself** in a terminal window:

- **Online:** a 30-second countdown (`Enter` = start now, `c` = cancel), then `archpost.sh` runs unattended.
- **Offline:** a Wi-Fi menu (scan, pick a network, enter the password, hidden networks supported), then `archpost.sh` runs.

You can always start it manually with `bash ~/archpost.sh`. Wi-Fi tools are part of the base install: NetworkManager (`nmcli`, `nmtui`) with the iwd backend (`iwctl`), `wpa_supplicant`, `iw`, `wireless-regdb`.

> The installer leaves passwordless `sudo` for your user until `archpost.sh` finishes or is cancelled, so the first-login run can be unattended. `archpost.sh` removes it when it exits.

## Installer menus

1. **Disk / space** - pick a disk and one of four modes (see below)
2. **System** - hostname, timezone, locale
3. **User** - username, password (optionally the same for root)
4. **Packages** - categories with check lists
5. **Services** - what to enable at boot
6. **Options** - multilib, yay, GRUB flags, and so on

Nothing is changed on disk until you confirm the final review.

### Disk modes

| # | Mode | What happens |
|---|------|--------------|
| 1 | **Free space** | Arch goes into unallocated space; existing partitions are untouched |
| 2 | **Shrink** | Shrinks one partition (NTFS, ext2/3/4, btrfs) to make room, with a progress bar and ETA for NTFS |
| 3 | **Wipe partitions** | Reuses an existing EFI + root pair (for example from another Linux): only their **content** is erased and Arch installs into them |
| 4 | **Wipe disk** | Erases the whole disk |

Layout created: a 1 GiB EFI partition (FAT32) and a btrfs root (`zstd:1`) with the subvolumes
`@  @home  @log  @snapshots  @pkg  @docker  @ollama  @libvirt`.

> **Back up first.** Modes 2-4 can destroy data. If the reused EFI partition (mode 3) is shared with another OS such as Windows, its boot files are erased too.

## Installation stages

Every phase announces itself, for example `STAGE 7/12: Boot loader creation (GRUB)`:

1. Live environment: installer tools, **opencode** download, `archpost.sh` fetch
2. Disk preparation
3. Partitioning
4. Filesystems and btrfs subvolumes
5. Base system installation (pacstrap)
6. System configuration (time, locale, hostname, users, pacman)
7. Boot loader creation (GRUB, os-prober)
8. AUR helper (yay)
9. Packages installation
10. Post-configuration (greetd, groups, Ollama GPU access, shell)
11. Enabling services
12. Finishing (copies `archpost.sh` to your home, cleanup, unmount)

### If something fails

A failed stage opens a menu instead of aborting:

| Key | Action |
|-----|--------|
| `r` | Retry the stage (earlier stages are not repeated) |
| `s` | Shell: fix the problem, type `exit` to come back (`arch-chroot /mnt` to enter the new system) |
| `o` | **opencode** AI help (log in with `/connect`) |
| `k` | Skip the stage |
| `a` | Abort |

opencode ([anomalyco/opencode](https://github.com/anomalyco/opencode)) is downloaded in the first stage, so it is also available on a second console (Alt+F2) at any time. Log: `/tmp/archinstall.log`, copied to `~/archinstall.log` on the new system.

## Default package selection

| Category | Examples |
|----------|----------|
| VM guest | qemu-guest-agent |
| Graphics & audio | mesa (+32-bit), PipeWire (pulse, jack), WirePlumber |
| Desktop & login | Hyprland, portals, fish, kitty, Firefox, greetd + tuigreet, **caelestia-cli** |
| Monitoring | nvtop, btop, glances, ncdu, duf, Mission Center, lm_sensors |
| Gaming | gamemode, gamescope, MangoHud, GOverlay, umu-launcher |
| Files & archives | COSMIC Files, gvfs (NFS/SMB), mc, 7zip, xarchiver, unrar, udiskie |
| Network filesystems | nfs-utils, cifs-utils, smbclient, sshfs |
| Filesystem & disk tools | btrfs-assistant, compsize, duperemove, gparted, testdisk, ddrescue and more |
| Containers, VMs & AI | Docker, QEMU, libvirt, virt-manager, OVMF, swtpm, Playwright |

Every entry can be toggled in the menu; the defaults live at the top of `archinstall.sh`. AUR packages are built unattended through `yay`. GPU drivers are handled in phase 2.

## Phase 2: `archpost.sh`

Unattended by default; run `bash ~/archpost.sh --ask` to get menus back. Finished steps are remembered in `~/.local/state/archpost.done`, so re-running only does what is left. A failed step offers the same retry / shell / opencode / skip / abort menu.

### Two phases: use the system now, the rest installs in the background

`archpost.sh` runs in two phases so the new installation is usable as soon as possible:

| Phase | Steps | Where |
|-------|-------|-------|
| **1: start working** | `gpu` (drivers), `services`, `snapper`, `caelestia`, `plugins`, `keybinds` (shortcut manager), `bluetooth`, `essentials` (Firefox, LibreOffice, NewsFlash, notifications), `tailremote`, `mousepad` | in front of you |
| **2: long downloads and builds** | `tailscale`, `trex`, `signed`, `flightdeck`, `gliff`, `mcconfig`, `hype`, `playwright`, `themes100` (4 GB), `containers`, `ollamapkg` (Ollama + ROCm/CUDA backend), `ollamagpu`, `ollama` (models), `llm`, `opencode` | in the background |

- All questions are asked once, before phase 1; phase 2 never asks. Your decisions are saved to `~/.local/state/archpost/phase2.plan`.
- Phase 2 runs in a **screen** session (`archpost-phase2`, installed on demand) at low priority (nice 10, low CPU and IO weight under `systemd-run --user` when available). Watch it live with `bash ~/archpost.sh --attach` (same as `screen -x archpost-phase2`); detach with **Ctrl-A, then D**, or just close the terminal: it keeps running. Without screen it falls back to a plain detached process. Output also goes to `~/.local/state/archpost/phase2.log`; `bash ~/archpost.sh --status` shows the current step.
- **A failed step in phase 2 waits for you inside that screen window** (retry, shell, opencode, skip, abort) and a notification says so. If nobody answers within 10 minutes (`ARCHPOST_FAIL_TIMEOUT`, in seconds) the step is skipped and the next one starts; run `archpost.sh` again later to retry it.
- **Passwordless sudo:** a detached process cannot ask for your password, so phase 1 sets up passwordless sudo until phase 2 ends (the installer's temporary rule on a fresh install, otherwise `/etc/sudoers.d/99-archpost-phase2`, checked with `visudo`). It is removed when phase 2 finishes; if phase 2 is interrupted (reboot), it is resumed at the next login, and a safety timer deletes our own rule after 8 hours at the latest.
- Do not run `pacman` yourself while phase 2 installs packages (database lock); wait for the notification.
- `--phase 1` / `--phase 2` run one phase, `--no-background` runs phase 2 right after phase 1 in the same terminal (with the retry menu).
- The Tailscale login URL arrives as a notification (critical) and in the log.
- Qt multimedia needs one backend and two packages provide it, so pacman and yay used to ask. The script now decides once: `qt6-multimedia-ffmpeg`, unless gstreamer is already installed. yay is also fed Enter for any other provider question, so nothing waits for input.

### Notifications when the script waits for you

On every phase the script sends a Hyprland notification (`hyprctl notify`, which works before any notification daemon runs, plus `notify-send`) when it waits for you: a dialog or menu (after 15 seconds without an answer), the failure menu, the sudo password, the reboot question, the Tailscale login, and a prompt of `caelestia install` that it cannot answer itself. While you do not answer, it repeats every 3 minutes. Finished phases and failed background steps are announced the same way.

### Logs and the detailed report

Every step writes its full output to its own file, `~/.local/state/archpost/logs/<date>-phase<N>/<step>.log` (the last 24 runs are kept; `~/.local/state/archpost/latest` points to the newest). At the end of each phase, and at the end of the background phase 2 (in its log), you get a **detailed report**: one row per step with result, time, and the number of warning-like and error-like lines, then for every step with problems:

- for a failed step, the last 12 lines of its log,
- up to 6 lines that look like errors and up to 6 that look like warnings (permission denied, not found, failed, timed out, warning, ...).

The report is also saved as `report.txt` in that folder. Show the last ones again any time with `bash ~/archpost.sh --report`. The phase-2 notification tells you when to look.

### Running it on an existing system

The first login after the installer is a fresh system: everything runs unattended. Any other run is treated as an update of an existing system. Nothing is changed before you have seen the state:

1. **Scan (read-only, no sudo).** Every step reports `ok` (already there), `missing`, `partial` (something is off), `outdated` or `CONFLICT`, with the reason. For steps installed from GitHub (`keybinds`, `mcconfig`, `gliff`, `llm`, `hype`, `themes100`) the scan asks GitHub for the newest commit (12 s timeout, skipped when offline) and marks the step `outdated` when it differs from what was installed; an installation from before this check has no recorded revision, so it shows as `outdated` once. `outdated` steps start selected and are updated.
2. **You choose what runs.** A checklist starts with `ok` steps off and the rest on. Selecting an `ok` step updates it (AUR packages are reinstalled, checkouts pulled, models pulled again). Steps whose package you did not choose in the installer start off.
3. **Each conflict gets its own question**, for example:
   - `plugins`: the repo `caelestia-shell` is installed; the plugins build replaces it, or you keep the repo shell.
   - `flightdeck`: another variant (`-bin`, `-git`) is installed; replace it or keep it.
   - `caelestia`: `~/.config/hypr` is your own config; back it up and link Caelestia, or keep yours.
   - `hype`: the checkout has local changes or is not a git clone; move it to a backup and reinstall, or keep it.
   - `gpu`: another vendor's Ollama backend is installed.
   - `mousepad` and `signed`: another app is the current default for text or PDF files. "Keep" still installs the package but leaves the association alone.
   - `hypr-user.lua` already exists: it is kept unless you say replace (replacing drops the lines other steps added).
4. **Steps that cannot work are switched off with a reason** instead of failing: Ollama steps without Ollama, `keybinds` or `plugins` without the Caelestia config.
5. **Services** are only touched when the installer's choices file exists. Without it nothing is enabled on its own: you get a list of installed-but-not-running services with nothing pre-selected.

Everything skipped is listed in the summary as `KEEP` with its reason.

| Flag | Effect |
|------|--------|
| `--attach` | Watch the background phase 2 live (screen); detach with Ctrl-A, then D |
| `--report` | Print the detailed report of the last runs |
| `--existing` / `--fresh` | Force a mode (default: `--firstrun` or the pending marker means fresh) |
| `--yes` | Ask nothing: install what is missing, skip `ok` steps, skip conflicts (except the file associations, which stay as they are) |
| `--update` | Also select the steps that are already `ok` |
| `--ask` | The old menus (fresh mode) |

### How the two scripts share your choices

`archinstall.sh` writes what you selected (packages, services, options) to `~/.local/state/archinstall.choices` in the new home. `archpost.sh` reads it, so nothing is asked twice and nothing is installed that you switched off:

- **Services:** `services` enables and starts exactly the services you chose in the installer, including ones whose package only arrives in phase 2 (ollama). Networking and the login manager are left alone. Without the file (older install) it shows its own service menu.
- **Step defaults:** `caelestia`, `plugins` and `keybinds` are off if you did not choose `caelestia-cli`; `containers` is off without `docker`; `playwright` without `python-playwright`; `mcconfig` without `mc`. Without the file the defaults follow what is installed. Any step can still be switched on in the menu.
- **Packages chosen in only one place:** the installer menus hold what can be installed before the first boot. Everything phase 2 installs (Bluetooth, Mousepad, Signed, Hype, ...) is chosen only in phase 2, as a step.
- **Caelestia plugins:** `caelestia install` brings back the repo `caelestia-shell`, which replaces the plugins build. So `plugins` runs again whenever `caelestia` runs or the plugins build is missing, whatever the done-list says. It checks the end state and sets the dynamic colour scheme (it retries and fails if the scheme is not `dynamic`).
- **Reboot pending:** a step that cannot work before a reboot (Tailscale after a kernel update: no `tun` module for the running kernel) ends as `REBOOT`, not as a failure. Reboot and run `archpost.sh` again: it continues with that step.

| Step | What it does |
|------|--------------|
| `gpu` | Phase 1. Detects NVIDIA / AMD / Intel and installs the graphics drivers (legacy NVIDIA 580xx included). The Ollama backend is its own step, `ollamapkg` |
| `essentials` | Phase 1. Firefox, LibreOffice (`OFFICE_PKGS`, `libreoffice-fresh`), NewsFlash and any other pacman apps in `EARLY_APPS`, notifications; decides the Qt multimedia backend first |
| `tailremote` | Phase 1. `yay -S tailremote`: [TailRemote](https://github.com/LewisOrton/tailremote), a remote desktop built on Tailscale, then `systemctl --user enable --now tailremote-host.service` (needs your Hyprland session; without one the step ends as pending and finishes on the next run). It needs the Tailscale login done by the phase-2 `tailscale` step |
| `ollamapkg` | Phase 2. Ollama and the matching GPU backend (ROCm / CUDA, several GB), removes another vendor's backend if you agree, enables the `ollama` service if you chose it. A pin in `IgnorePkg` from an earlier run shows up as a conflict: unpin and update, or keep it |
| `services` | Enables and starts the services you chose in `archinstall.sh` (sshd, fstrim, paccache, grub-btrfsd, docker, libvirtd, ollama, ...) |
| `ollamagpu` | Gives the `ollama` service GPU access and prints diagnostics |
| `snapper` | Snapshot config for `/` plus snap-pac |
| `caelestia` | `caelestia-cli`, your Hyprland user config, `caelestia install` |
| `plugins` | Replaces `caelestia-shell` with `caelestia-shell-plugins-git` and reloads the shell in the same session | A dynamic colour scheme needs a wallpaper: if none is set, a gradient is created in `~/Pictures/Wallpapers`. Outside the Hyprland session the packages are installed and the step ends as pending (shell reload and scheme are done when you run the script again).
| `keybinds` | Installs [sharicov/keybind-menu](https://github.com/sharicov/keybind-menu) (`lua`, `wofi`, `wtype`): searchable shortcut menu on `SUPER + ALT + K`. Runs after `plugins` because it needs Caelestia's Lua config and its loader line must stay last in `hypr-user.lua` |
| `bluetooth` | Installs `bluez`, `bluez-utils` and `blueman` (only here, not in the installer menus), `sudo systemctl enable --now bluetooth`, reloads the shell with `qs -c caelestia`, starts `blueman-applet` and adds it to the Hyprland autostart in `hypr-user.lua`. Runs before `keybinds` so the keybind-menu loader line stays last in that file |
| `containers` | Portainer (`https://localhost:9443`) and Open WebUI (`http://localhost:8080`) |
| `ollama` | Pulls `qwen3.5:9b` and `qwen3-coder`, then checks GPU use |
| `llm` | Copies `chat_web.py` and `index.html` from [sharicov/web_chat_ollama](https://github.com/sharicov/web_chat_ollama) into `~/llm` (list is `LLM_FILES` at the top of `archpost.sh`) |
| `mcconfig` | Runs [sharicov/mc_config](https://github.com/sharicov/mc_config): Midnight Commander skin, hotlist, `.exe` via gamescope + umu, ROM and archive associations, VirusTotal menu entry |
| `flightdeck` | `yay -S astra-flightdeck`: FlightDeck, a Hyprland / Caelestia configuration manager (Qt 6, builds from source, so it takes a while; set `FLIGHTDECK_PKG=astra-flightdeck-bin` at the top of `archpost.sh` for the precompiled package) |
| `gliff` | Clones [omacom/gliff](https://github.com/omacom/gliff) and runs its `bin/install --noconfirm` (makepkg, builds with cargo): Hyprland remote desktop over SSH, `gliff user@host`. Install it on both machines (the remote one runs `gliff-server`) |
| `mousepad` | `yay -S mousepad`, then `xdg-mime default org.xfce.mousepad.desktop text/plain`: text files open in Mousepad |
| `lsw` | `yay -S lsw-bin`: [LSW](https://github.com/acceleration3/linux-subsystem-windows), Windows 11 in a VM with native Wayland windows (`lsw-manager`). Warns when `/dev/kvm` is not accessible for your user. Phase 2 |
| `signed` | `yay -S signed` (PDF editor from Omarchy), then pins `application/pdf` to `signed.desktop` in every mimeapps list that applies (`~/.config/mimeapps.list`, any `~/.config/<desktop>-mimeapps.list`, the legacy `~/.local/share/applications/mimeapps.list`) and lists Chromium / Chrome under `[Removed Associations]`, so they leave the PDF "Open With" list. Handler and removed apps: `PDF_HANDLER` and `PDF_REMOVE` at the top of `archpost.sh`. Check with `gio mime application/pdf` |
| `hype` | Installs the build dependencies, clones [omacom/hype](https://github.com/omacom/hype) to `~/.local/share/hype` (must stay, the launcher rebuilds from it), runs `bin/build` and `bin/install-dev` ("Hype (Development)" launcher entry), and links `~/.local/bin/hype`. Needs Qt 6.9 or newer. Markdown presentations, export to PDF / PowerPoint |
| `themes100` | Clones [bjarneo/100-themes](https://github.com/bjarneo/100-themes) (`--depth 1`, about 4 GB) to `~/.local/share/100-themes` and runs `./install.sh --all` into `~/.config/omarchy/themes` for Hype's theme picker | The upstream `install.sh` exits 1 even on success when it runs from a clone, so success is judged by the installed theme folders instead
| `trex` | [TRex](https://github.com/amebalabs/trex-linux): screen OCR and QR codes on Wayland. Installs `grim slurp wl-clipboard tesseract zbar` and the language packs of `TREX_LANGS` (`eng heb chi_sim rus deu fra`), creates a venv in `~/.local/share/trex/venv` with `pip install trex-ocr`, and links `~/.local/bin/trex` (no `activate.fish` needed). Checks `tesseract --list-langs` and `trex --help`. Use: `trex`, `trex --qr --open-urls`, `trex -l heb+eng -o stdout` |
| `playwright` | `playwright install firefox` |
| `tailscale` | `pacman -S tailscale`, `systemctl enable tailscaled`, starts it and runs `tailscale up --operator=$USER` (prints a login URL for your browser; skipped if already logged in). If the kernel was updated earlier in the run, `tun` cannot load: the step ends as `REBOOT` and continues after a reboot |
| `opencode` | Installs the opencode CLI (it is also installed at the start of the script and by the installer, so the failure menu can use it) |

Change the models in the `MODELS=` line at the top of `archpost.sh`. The repositories for `keybinds` and `mcconfig` are `KEYBIND_MENU_REPO` and `MC_CONFIG_REPO` in the same block.

## Notes

- The network is checked before every post-install step. If it drops, the script tries to recover (restart NetworkManager, public DNS fallback) and falls back to the Wi-Fi menu.
- Inside a VM whose own network uses `192.168.122.0/24` (the libvirt default), starting libvirt would hijack that subnet and cut the VM off. `archpost.sh` moves libvirt's default network (and docker0 if `172.17.0.0/16` is taken) to a free range first.
- **UEFI only.** In a VM, use OVMF.
- GRUB is installed with `--removable` by default (safe for VMs); turn that option off on a real multi-boot PC. os-prober adds other operating systems to the GRUB menu.
- `qemu-guest-agent` has no `[Install]` section: udev starts it when the VM has the guest-agent channel, so the scripts do not try to enable it.
- Arch's `ollama` / `ollama-rocm` 0.40.17-1 shipped a mismatched ROCm backend; if that is detected the scripts install `0.40.14-1` from the Arch Linux Archive and pin it in `IgnorePkg`. Unpin when a fixed build lands.
- Installer files: `archinstall.sh`, `archpost.sh`. Nothing else is required.

## License

Add your license here.
