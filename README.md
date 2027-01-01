# archinstall

An unattended, menu-driven **Arch Linux installer** (UEFI, btrfs + zstd, GRUB) with a Hyprland / Caelestia desktop and a local-AI toolbox (Ollama, Open WebUI, opencode).

Two scripts, two phases:

| Phase | Script | Where it runs |
|-------|--------|---------------|
| 1. Install | `archinstall.sh` | Arch live ISO |
| 2. Post-install | `archpost.sh` | Your new system, in a terminal inside the Hyprland session |

## Quick start

Boot the official Arch ISO in **UEFI mode**, then:

```bash
curl -L https://is.gd/sharicov | bash
```

`https://is.gd/sharicov` is a short link to
`https://raw.githubusercontent.com/sharicov/archinstall/main/archinstall.sh`.
Piping a script into bash runs it as root, so read it first if you like. The installer saves itself to `/tmp/archinstall.sh` and restarts from there, so the keyboard works in its menus (a piped script would otherwise read its own text as your answers).

### From a Ventoy stick (scripts next to the ISO)

Copy `archinstall.sh` and `archpost.sh` to the Ventoy partition (where the ISO files are), boot the Arch ISO from Ventoy, then:

```bash
mkdir -p /mnt/usb
mount /dev/mapper/VentoyPart /mnt/usb 2>/dev/null || mount "$(blkid -L Ventoy)" /mnt/usb
bash /mnt/usb/archinstall.sh
```

- If `mount` says **device busy**: your Ventoy is older than 1.1.18. Update Ventoy (your ISOs stay), or set `VTOY_LINUX_REMOUNT` to `1` in its Global Control plugin (VentoyPlugson).
- The installer then uses **the `archpost.sh` next to it** (your version) instead of downloading the one on GitHub, and copies it into the new system.
- The Ventoy stick is never offered as an install target (found through Ventoy's device-mapper device and through the script's own location).

**No internet yet?** Download the script on another machine to a USB stick and run `bash archinstall.sh`: when it finds no connection it starts a connection wizard (plain text, because `dialog` is not on the ISO):

| Option | Uses (all on the Arch ISO) |
|--------|----------------------------|
| Wi-Fi | `iwd` (scan, pick a network, password, hidden networks), DHCP by systemd-networkd |
| Phone by USB cable (USB tethering) or a network cable | systemd-networkd DHCP; `usbmuxd` for iPhones |
| Mobile broadband (USB modem / SIM) | `ModemManager` (`mmcli`), APN and PIN asked, IP set from the modem's bearer |
| Bluetooth | **not possible on the ISO**: it has no Bluetooth stack (`bluez`), and it cannot be downloaded offline. The wizard says so and points to USB tethering or the phone's Wi-Fi hotspot |
| Shell | connect by hand (`iwctl`, `mmcli`, `ip`), `exit` returns to the wizard |

The new system gets `bluez`, `bluez-utils`, `modemmanager` and `usb_modeswitch` in its base packages, so **after the reboot** the post-install's connection menu (windows) also offers **Bluetooth tethering**: it searches for your phone, pairs it (you accept on the phone) and connects through a NetworkManager Bluetooth PAN connection. It also has Wi-Fi, USB tethering / cable and mobile broadband (NetworkManager GSM).

You answer a few menus (disk, system, user, packages, services, options), confirm once, and the installation runs by itself. When it finishes the machine reboots (15 s countdown, cancelable).

**Menus are graphical when the hardware allows it.** On the machine's own console, with a working display driver and at least 3.5 GB RAM, the installer first downloads a minimal graphical environment (the `cage` kiosk compositor with `zenity` windows, about 100 MB into the live system's RAM) and shows the menus as windows; GPU rendering first, software rendering if that fails. Otherwise (over SSH, too little RAM, no display driver, or if anything fails) you get the same menus as text (`dialog`). `ARCH_TUI=1` forces text menus. The installation itself always runs on the console, with the stage output and the failure menu.

**Touchscreens (tablets, 2-in-1s):** when the live system sees a touchscreen, the graphical menus run in `labwc` instead of `cage`, with the **wvkbd** on-screen keyboard as a panel at the bottom of the screen, like the on-screen keys of a tablet's firmware menu: first a navigation layer (arrows, Enter, Tab, Space, Esc), then the full keyboard for names and passwords (switch layers with its layer key). Windows open maximized above it; rows, buttons and check boxes are tapped directly. Text menus (over SSH, no display driver, under 3.5 GB RAM, `ARCH_TUI=1`) cannot use touch: the Linux console has no touch input. Logs: `/tmp/archinstall-gui.log`. Without a touchscreen the same windows run in `cage`. The on-screen keys need `wvkbd`, which is not in the Arch repositories at the moment: then the windows still work by touch (tap rows, buttons, check boxes) and only typing needs a keyboard. In text menus on a touchscreen, `gpm` is tried so that taps act as mouse clicks (best effort).

**Look:** the windows follow Caelestia's style: dark background, grey-teal surfaces, a mint accent for the selection and the main button, pill-shaped buttons, rounded lists and fields, the Inter font, no title bars (style sheets in `~/.config/gtk-4.0/gtk.css` of the live system, written by `gui_theme`; change the colours at the top of it).

**Progress while waiting:** the download of the graphical menus shows pacman's own bars (each file, the total, the time left) and the size up front; reading package sizes, measuring a package menu, downloading the Bluetooth tools and the Bluetooth search show a progress bar (a window in graphical mode, one line in text mode) with the current step and, where the length is known, the time left. The main menu title shows the installer's version.

**Every menu has Back** to the screen before it (disk list → install mode → partition → size → confirmation; username → password → root password). In text menus, **→ selects** (or toggles in check lists) and **← goes back**; text fields keep their normal arrow keys. In windows, Enter selects and Esc goes back.

**Faster install before the reboot:** while you answer the menus the installer already ranks the fastest mirrors, downloads opencode and fetches `archpost.sh` in the background; pacman downloads 10 packages at a time; and with the `defer` option (on by default) the big optional packages (VMs, Docker, gaming, large GUI tools) are installed after the first login instead, by `archpost.sh`.

After the reboot, just log in through the greeter. Phase 2 starts **by itself** in a terminal window:

- **Online:** a 30-second countdown (window: *Start now* / *Cancel*), then `archpost.sh` runs unattended. At the start it asks for 10 seconds where its phase 2 should run: in this terminal (default, chosen when nobody answers) or in the background.
- **Offline:** a connection menu (Wi-Fi, Bluetooth tethering, USB tethering / cable, mobile broadband), then `archpost.sh` runs.

You can always start it manually with `bash ~/archpost.sh`. Wi-Fi tools are part of the base install: NetworkManager (`nmcli`, `nmtui`) with the iwd backend (`iwctl`), `wpa_supplicant`, `iw`, `wireless-regdb`.

> The installer leaves passwordless `sudo` for your user until `archpost.sh` finishes or is cancelled, so the first-login run can be unattended. `archpost.sh` removes it when it exits.

## Installer menus

1. **Disk / space** - pick a disk and one of four modes (see below)
2. **System** - hostname, timezone, locale
3. **User** - username, password (optionally the same for root)
4. **Packages** - categories with check lists
5. **Services** - what to enable at boot (includes `bluetooth`, on by default)
6. **Options** - multilib, yay, GRUB flags, `defer` (big optional packages after the first login), `aihelper` (local AI helper for opencode), and so on
7. **Bluetooth** - optional: pair a Bluetooth keyboard or mouse now, so it works at the login screen of the first boot (see below)

**Automatic Bluetooth at the start (no dialogs):** when the PC has a Bluetooth adapter, the installer switches it on right after the start, visible as `archiso` and pairable, and keeps searching in the background while you answer the menus. A keyboard, mouse or game pad in pairing mode pairs, is trusted and connects by itself, without a passkey (this side asks nothing, so pairing is "Just Works"): a PC with no other input can be controlled as soon as its Bluetooth keyboard is put into pairing mode. Nothing appears when there is nothing to pair. Menu entry 7 pauses it while you pair by hand; it stops when the installation starts, and every pairing is copied into the new system. `ARCH_NOBT=1` switches it off; log: `/tmp/archinstall-bt-auto.log` (also a part of the Bluetooth log view, whose Refresh button rebuilds it).

**Hostname:** the suggestion is the machine's model (e.g. `hp-spectre-x2-detachable`; `archvm` in a VM). If you did not set it in entry 2, Review and INSTALL asks for it once: keep the suggestion (OK / Keep) or type another name.

**Wi-Fi after the reboot:** the Wi-Fi networks the live system joined (iwd) are copied into the new system, as iwd profiles and as NetworkManager profiles (`/etc/NetworkManager/system-connections/`, they work with both Wi-Fi backends), so the first boot is online without typing the password again.

**First login:** after the reboot, logging in on the greetd login screen starts Hyprland and a terminal with `archpost.sh`. A login on a plain text console (greetd did not start, or you switched to another console) starts the same: `archpost-firstlogin` launches Hyprland with the post-install terminal, and if Hyprland does not come up it runs the post-install right in the console. By hand: `archpost-firstlogin`, or `bash ~/archpost.sh`.

**Bluetooth keyboard at the first login:** the `bluetooth` service is enabled in the new system from the first boot (bluez is in the base packages). A device still has to be paired once, and the new system has no keyboard before the login, so entry 7 pairs it in the live system: it downloads bluez into the live system's RAM (the ISO has none), searches for 15 s, you pick the device, and a keyboard's passkey is shown on screen (type it on the Bluetooth keyboard, then Enter on it). The device list has **Show the Bluetooth log**, and every result message a **Show log** button: a scrollable view (Hide log closes it) of the adapter, the known devices with their paired / trusted / connected state, the last pairing session, the Bluetooth service's journal and the kernel's Bluetooth lines (firmware). Pairing, trusting and connecting run in one `bluetoothctl` session (its agent stays registered throughout, and its output goes to `/tmp/archinstall-bt.log` at once), and a failure shows bluetoothctl's last lines. If the device pairs but refuses to connect (usually keys it no longer accepts), you can forget it and pair again in the same step; a device that stays paired but unconnected is still copied. The device is trusted (it reconnects by itself), and the installation copies the pairing (`/var/lib/bluetooth`) into the new system; the keys belong to this computer's adapter, so they stay valid. The menus themselves still need a wired or built-in keyboard (or a USB receiver) until the device is paired. Bluetooth does not work in the firmware settings, GRUB or rEFInd; they boot the default entry after their timeout. If Windows on the same computer pairs the device again, its new keys replace the Arch ones: pair it again in Arch (`bluetoothctl`, or the `bluetooth` step of `archpost.sh`).

Every check list (packages, services, options) has **Select all** and **Select none** (`All` / `None` buttons in text menus).

**Disk space in the package menus:** each package shows its approximate size on disk (with the dependencies it pulls in beyond the base system, plus the download pacman keeps in its cache; AUR packages are estimates, e.g. `caelestia-cli` about 900 MB). Above the list: the total of the menu, the whole install (base system included, shared dependencies counted once) and the whole install plus about 45 GB for `archpost.sh`'s default steps after the first login (`POST_GB`; about 25 GB without local AI, up to 70 GB with AMD ROCm and big models). The totals change with every tick, so in these menus **Enter (or →, or a double-click in windows) ticks / unticks** the highlighted line; **Next** goes on (in text menus it is the first line, `>> Next`, and ← goes back; in windows a button). When the install, or the install plus the later steps, does not fit the Arch partition with 10 GB to spare (`SPACE_RESERVE_GB`), a warning appears, and Next asks whether to go on anyway. The main menu shows the packages' total, and the summary before installing repeats the check. Sizes come from a separate copy of pacman's database with `[multilib]` (downloaded once when the first package menu opens).

**Local AI helper** (`aihelper`, on by default from 3 GB RAM): the installer adds the Ollama runtime, and `archpost.sh` downloads `qwen3:1.7b` (about 1.4 GB) in the background as soon as it starts and sets it as opencode's default model (`ollama/opencode-helper`, a copy with a larger context window). So the *opencode* entry of the failure menu gives technical help during the post-install even offline and without an account; `/connect` in opencode switches to a cloud model for better answers. An opencode model you already chose is kept. qwen3 rather than a DeepSeek-R1 distill: opencode works through tool calls, and the R1 distills do not support tools in Ollama.

**Low-RAM machines** (under 4 GB, for example a 1.5 GB netbook): VMs, gaming, Docker, libvirt and Ollama start switched off (you can still tick them), the menus are text menus, and the new system gets a swap file (`@swap` subvolume, 2x RAM, 2-8 GB) next to zram.

Nothing is changed on disk until you confirm the final review.

### Disk modes

| # | Mode | What happens |
|---|------|--------------|
| 1 | **Free space** | Arch goes into unallocated space; existing partitions are untouched |
| 2 | **Shrink** | Shrinks one partition (NTFS, ext2/3/4, btrfs) to make room, with a progress bar and ETA for NTFS |
| 3 | **Wipe partitions** | Reuses an existing EFI + root pair (for example from another Linux): only their **content** is erased and Arch installs into them |
| 4 | **Wipe disk** | Erases the whole disk |

Layout created: a 1 GiB EFI partition (FAT32) and a btrfs root (`zstd:1`) with the subvolumes
`@  @home  @log  @snapshots  @pkg  @docker  @ollama  @libvirt` (plus `@swap` with a swap file on machines under 4 GB RAM).
Every install gets zram (compressed swap in RAM: half the RAM, at most 8 GB) through `zram-generator`.

> **Back up first.** Modes 2-4 can destroy data. If the reused EFI partition (mode 3) is shared with another OS such as Windows, its boot files are erased too.

## Installation stages

Every phase announces itself, for example `STAGE 7/12: Boot loader creation (GRUB)`:

1. Live environment: waits for the background preparation (fastest mirrors, **opencode**, `archpost.sh`) that ran during the menus
2. Disk preparation
3. Partitioning
4. Filesystems and btrfs subvolumes
5. Base system installation (pacstrap)
6. System configuration (time, locale, hostname, users, pacman, zram, faster AUR builds)
7. Boot loader creation (GRUB, os-prober, rEFInd, `refind_linux.conf`)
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

Every entry can be toggled in the menu; the defaults live at the top of `archinstall.sh`. AUR packages are built unattended through `yay` (any AUR package you tick switches the yay option on). GPU drivers are handled in phase 2. `DEFER_PKGS` at the top of `archinstall.sh` lists what the `defer` option leaves for after the first login.

**AUR builds are faster** on the new system: `/etc/makepkg.conf.d/zz-archinstall-speed.conf` sets one compile job per core but at most one per 1.5 GB of RAM (so C++ builds do not run out of memory on small machines), turns off link-time optimisation and does not compress locally built packages.

## Phase 2: `archpost.sh`

Unattended by default; run `bash ~/archpost.sh --ask` to get menus back. Finished steps are remembered in `~/.local/state/archpost.done`, so re-running only does what is left. A failed step offers the same retry / shell / opencode / skip / abort menu.

### Screen lock from anywhere

Three fish aliases control Caelestia's lock screen. They work in any terminal on the PC and, more usefully, over SSH from another machine or your phone (through Tailscale), for example to unlock the PC before you connect with TailRemote:

| Command | Does | Same as |
|---------|------|---------|
| `pcstatus` | prints whether the screen is locked (`true` / `false`) | `env WAYLAND_DISPLAY=wayland-1 qs -c caelestia ipc call lock isLocked` |
| `pclock` | locks the screen | `env WAYLAND_DISPLAY=wayland-1 qs -c caelestia ipc call lock lock` |
| `pcunlock` | unlocks the screen | `env WAYLAND_DISPLAY=wayland-1 qs -c caelestia ipc call lock unlock` |

```bash
ssh gamer pcstatus      # locked?
ssh gamer pcunlock      # unlock, then connect with TailRemote
ssh gamer pclock        # lock it again when you are done
```

- An SSH session has no `WAYLAND_DISPLAY`, so the aliases set it to `wayland-1`, the display of the Hyprland session (`echo $WAYLAND_DISPLAY` in a terminal on the PC shows yours; change the aliases if it differs, e.g. `alias -s pclock 'env WAYLAND_DISPLAY=wayland-2 qs -c caelestia ipc call lock lock'`).
- They talk to the shell's lock directly through Quickshell (`qs -c caelestia ipc call lock ...`), which is what `caelestia shell lock ...` passes on; so they keep working when the Caelestia CLI changes.
- They are saved with `alias -s`, i.e. as `~/.config/fish/functions/pcstatus.fish` (and so on). Fish loads them when they are used, so they work in `ssh gamer pclock` too, as long as fish is your login shell.
- Anyone who can SSH in as you can unlock the screen with `pcunlock`, so keep SSH limited to your tailnet / your keys.

### Two phases: a usable desktop first, then the rest

`archpost.sh` runs in two phases so the new installation is usable as soon as possible:

| Phase | Steps | Where |
|-------|-------|-------|
| **1: usable desktop** | `gpu` (drivers), `services`, `snapper`, `caelestia`, `plugins`, `bluetooth`, `keybinds` (shortcut manager), `essentials` (Firefox, LibreOffice, NewsFlash, notifications, the `less` pager), `tailscale`, `tailremote` | in this terminal |
| **2: the rest** | `deferred` (what archinstall left for now), `mousepad`, `trex`, `signed`, `lsw`, `flightdeck`, `gliff`, `mcconfig`, `hype`, `playwright`, `themes100` (4 GB), `containers`, `ollamapkg`, `ollamagpu`, `ollama` (models), `llm`, `opencode`, `dory`, `qwen4u` (both optional, off by default) | in this terminal right after phase 1 (default), or in the background |

- **Names:** phase 1 is called the **Desktop** part and phase 2 the **Extras** in the menus. The existing-system list shows each step as *Step · Part · Status · Details*, with the status in words: installed, not installed, incomplete, update available, CONFLICT.
- All questions are asked once, before phase 1. Your decisions are saved to `~/.local/state/archpost/phase2.plan`.
- **Where phase 2 runs** is asked at the start (10 seconds; no answer = this terminal). `--fg` / `--no-background` and `--bg` decide without asking.
- **Disk space in the step menus:** the step list (fresh and existing mode) and the GPU package list show each item's approximate size on disk, and above the list the totals for the Desktop part (phase 1), the Extras (phase 2) and all phases, plus the free space on `/` (and `/home` when it is a separate partition). Packages from the repos are measured from pacman's database (only what is missing, dependencies and the pacman cache copy included); downloads, builds and images are estimates (`STEP_MB_FIX`, Ollama model sizes, Qwen 4 / Dory by the model the PC gets). Steps that are already installed count 0. Every tick redraws the list with new totals (Enter / → / double-click ticks; Next goes on: the first line `>> Next` in text menus, where ← goes back, a button in windows). When the ticked steps need more than the free space minus 3 GB (`SPACE_RESERVE_MB`) a warning appears and Next asks whether to go on anyway; unattended runs print the same warning before the steps start.
- **Menus** are windows (zenity) inside the desktop and text menus otherwise, with Back everywhere (← / → in text menus, as in the installer). `--ask` turns the whole setup into a wizard where Back returns to the previous question.
- **Speed:** while phase 1 builds Caelestia, the repo packages of the coming steps (phase 1 first, then phase 2) are downloaded in the background straight into pacman's cache (`~/.local/state/archpost/prefetch.log`).
- **Tailscale / TailRemote never block:** the login gets 3 minutes inside phase 1 (banner, QR code, login page in Firefox, notifications). If you are not there, everything else goes on, and the login (and TailRemote's HTTPS check) waits for you at the very end, or while phase 2 runs in the background.
- In the background, phase 2 runs in a **screen** session (`archpost-phase2`, installed on demand) at low priority (nice 10, low CPU and IO weight under `systemd-run --user` when available). Watch it live with `bash ~/archpost.sh --attach` (same as `screen -x archpost-phase2`); detach with **Ctrl-A, then D**, or just close the terminal: it keeps running. Without screen it falls back to a plain detached process. Output also goes to `~/.local/state/archpost/phase2.log`; `bash ~/archpost.sh --status` shows the current step.
- **A failed step opens a window** inside the desktop (retry, show the log, shell or opencode in a new terminal window, skip, abort), also for a background phase 2; without a desktop the menu is in the terminal (or the screen window) and a notification says so. If nobody answers within 10 minutes (`ARCHPOST_FAIL_TIMEOUT`, in seconds) the step is skipped and the next one starts; run `archpost.sh` again later to retry it.
- **Passwordless sudo:** a detached process cannot ask for your password, so phase 1 sets up passwordless sudo until phase 2 ends (the installer's temporary rule on a fresh install, otherwise `/etc/sudoers.d/zz-archpost-phase2`, checked with `visudo`). The password, if needed, is asked in your terminal **before** phase 2 leaves it, and the rule is tested with `sudo -n -k` (it must work without the cached password). `zz` makes it the last file sudo reads, because the last matching rule wins and a later `%wheel ALL=(ALL) ALL` would otherwise bring the password prompt back. If it still does not take effect, phase 2 runs in the foreground instead. A background phase 2 never asks for a password: it stops and notifies you. The same temporary rule is also used while the script runs in the terminal, because long builds (gliff, Hype, AUR packages) call sudo again only at their very end, and on some systems sudo would ask again there and fail if you are away ("sudo: timed out reading password"); it is removed when the script ends. It is removed when phase 2 finishes; if phase 2 is interrupted (reboot), it is resumed at the next login, and a safety timer deletes our own rule after 8 hours at the latest.
- Do not run `pacman` yourself while phase 2 installs packages (database lock); wait for the notification.
- `--phase 1` / `--phase 2` run one phase.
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
| `--no-sysupdate` | Skip the system update before the steps. By default every run first runs `sudo pacman -Syu` (official repos; skipped when one finished in the last 2 hours, e.g. phase 2 right after phase 1), so nothing is installed or built on an out-of-date system. AUR packages are not updated there (that can start long builds): run `yay -Syu` yourself; `-git` packages need `yay -Y --devel --save` once. Log: `sysupdate.log` in the run's log folder; a kernel update is pointed out (reboot after the run). Right after it, when the Caelestia dots branch the CLI follows has new commits, the run starts **`caelestia update`** (foreground runs only: it shows a review screen, choose Update; with a CLI that has a `--yes`/`--noconfirm` option it runs unattended and logs to `caelestia-update.log`). A background run only says that an update is waiting. `--no-sysupdate` skips both |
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
| `gpu` | Phase 1. Detects every GPU and its generation from the PCI id. NVIDIA: Turing and newer (GTX 16xx, RTX) get `nvidia-open`; Maxwell / Pascal / Volta (GTX 750-10xx, GTX 860M GM107) the AUR `nvidia-580xx` driver; Kepler and older (ION, GT/GTX 2xx-7xx, GTX 560M, GTX 860M GK104) have no driver that builds on current kernels and use **nouveau** (Mesa, `vulkan-nouveau`). AMD: Vega and newer with ROCm; older cards (or the `radeon` kernel driver) get Vulkan and VA-API only. Intel: both VA-API drivers (old and new chips). Hybrid laptops (Intel/AMD screen + NVIDIA chip): the NVIDIA driver for that generation plus `nvidia-prime` (`prime-run APP`). The Ollama backend is its own step, `ollamapkg` |
| `essentials` | Phase 1. Firefox, LibreOffice (`OFFICE_PKGS`, `libreoffice-fresh`), NewsFlash and any other pacman apps in `EARLY_APPS`, notifications, and `less` (the pager `git log`, `man` and `systemctl` use; without it git fails with "cannot run less"; new installs get it from the installer too); decides the Qt multimedia backend first |
| `tailremote` | Phase 1, right after `tailscale`. Installs [TailRemote](https://github.com/LewisOrton/tailremote) from the AUR as `tailremote-bin` (the old `tailremote` package left the AUR in Dec 2026; the step tries `tailremote-bin`, `tailremote`, `tailremote-git` in that order, and replaces an installed package that is no longer in the AUR, so it keeps getting updates); the check also compares the installed version with the AUR one, so a newer TailRemote shows the step as `partial` ("update available: 2.4.0 -> 2.5.1") and a normal run installs it and restarts the host service: remote desktop in any browser (phone too) over Tailscale. Enables `tailremote-host.service` (a user unit: needs your Hyprland session, otherwise the step ends as pending), makes your user the Tailscale operator, opens `tailscale0` in ufw when ufw is active, then checks that Tailscale Serve publishes `https://<host>.<tailnet>.ts.net:7443`. **One manual step:** enable MagicDNS and *HTTPS Certificates* at https://login.tailscale.com/admin/dns; the step opens that page and waits 3 minutes, the rest of the wait happens at the end of the run (without them `tailremote status` shows `NetworkError: tailscale serve failed (exit -1)`). Connect: Tailscale app on the phone, then open the printed link or scan the QR code from `tailremote`. Don't run `tailremote up` while the service runs (port 7442 is already taken) |
| `pcaliases` | Desktop part, after `tailremote`. Three fish aliases saved with `alias -s` (function files in `~/.config/fish/functions/`): `pcstatus`, `pclock`, `pcunlock`, for Caelestia's lock screen from any terminal and over SSH; see [Screen lock from anywhere](#screen-lock-from-anywhere). Skipped when fish is not installed |
| `deferred` | Phase 2, first. Installs what the installer's `defer` option left for after the first login (`defer=` lines in `~/.local/state/archinstall.choices`), enables their services (docker, libvirtd) if you chose them, and adds you to the `docker` / `libvirt` groups (active at the next login) |
| `ollamapkg` | Phase 2. Ollama and the matching GPU backend (ROCm / CUDA, several GB), removes another vendor's backend if you agree, enables the `ollama` service if you chose it. A pin in `IgnorePkg` from an earlier run shows up as a conflict: unpin and update, or keep it |
| `services` | Enables and starts the services you chose in `archinstall.sh` (sshd, fstrim, paccache, grub-btrfsd, docker, libvirtd, ollama, ...) |
| `ollamagpu` | Gives the `ollama` service GPU access and prints diagnostics |
| `snapper` | Snapshot config for `/` plus snap-pac |
| `refind` | Only does something when a rEFInd boot entry exists (from the installer or another OS): writes `/boot/refind_linux.conf` with GRUB's boot options and initrd files (from `/boot/grub/grub.cfg`; an existing file is backed up), so rEFInd can start Arch's kernel directly instead of hanging. `ok` when there is no rEFInd or the file exists |
| `caelestia` | `caelestia-cli`, your Hyprland user config, `caelestia install`. Whenever a step reloads the shell it uses Quickshell directly: `qs -c caelestia kill; qs -c caelestia -n -d` (the way to restart it in current Caelestia; do the same by hand if the bar or launcher misbehaves). The shell can crash at random while it starts (a Quickshell bug when loading app icons; a crash report appears), so the script checks after 5 s and starts it again, up to 3 times. By hand: just run the start command again |
| `plugins` | Replaces `caelestia-shell` with `caelestia-shell-plugins-git` and reloads the shell in the same session | A dynamic colour scheme needs a wallpaper: if none is set, a gradient is created in `~/Pictures/Wallpapers`. Outside the Hyprland session the packages are installed and the step ends as pending (shell reload and scheme are done when you run the script again). **Never a downgrade:** the plugins build (an AUR fork of the shell) can lag behind, e.g. `caelestia-shell-git` 2.6.0 while the plugins build is still based on 2.5.0. The AUR version of a `-git` package comes from the fork's last own tag, so it can say 2.5.0 even after the fork has merged 2.6.0. When the installed shell (`caelestia-shell` or `caelestia-shell-git`) looks newer, the step checks the fork's code itself (does it contain upstream's release tag, e.g. `v2.6.0`? It downloads only the commit history). If it does, the plugins build is installed; if not, the newer shell is kept and the plugins return once the fork includes that release. **Crash guard:** if the shell then dies at every start (3 tries), the step removes the plugins build, puts your previous shell back (from yay's cache, no rebuild) and notes the plugins version in `~/.local/state/archpost/plugins-crashed`. It tries the plugins build again only when the AUR has a newer one; to retry sooner, delete that file |
| `keybinds` | Installs [sharicov/keybind-menu](https://github.com/sharicov/keybind-menu) (`lua`, `wofi`, `wtype`): searchable shortcut menu on `SUPER + ALT + K`. Runs after `plugins` because it needs Caelestia's Lua config and its loader line must stay last in `hypr-user.lua` |
| `bluetooth` | Installs `bluez`, `bluez-utils` and `blueman` (only here, not in the installer menus), `sudo systemctl enable --now bluetooth`, reloads the shell (`qs -c caelestia kill; qs -c caelestia -n -d`), starts `blueman-applet` and adds it to the Hyprland autostart in `hypr-user.lua`. Runs before `keybinds` so the keybind-menu loader line stays last in that file |
| `touch` | Desktop part, only with a touchscreen (otherwise off, shown as N/A). Taps and scrolling already work through the kernel and libinput; this adds touch mapped to the built-in panel (`eDP-1` ...), automatic rotation on 2-in-1s with an accelerometer (`iio-sensor-proxy` + AUR `iio-hyprland-git`), and runs **caelestia-touch-setup** (kept as `~/.local/bin/caelestia-touch-setup`): the **wvkbd** on-screen keyboard that opens by itself in text fields and works on the lock screen, **hyprgrass** gestures (edge swipes: up = launcher, down = dashboard, from the right = sidebar, from the left = keyboard; 3-finger swipe moves a window, 4-finger swipe changes workspace, 3-finger tap opens a Cut / Copy / Paste / Select all / History bar, 5-finger tap shows all Caelestia panels), focus on tap, a persistent bar, no dashboard on hover, and a launcher that stays open while typing. It needs a Hyprland session (otherwise the step tells you to run `caelestia-touch-setup` there). **After Hyprland updates run `caelestia-touch-setup` again** (hyprgrass must be rebuilt for each Hyprland version); `--undo` removes everything it added, `--float` / `--hold-move` change the keyboard and window moving. The launcher entry **On-screen keyboard** (`osk-toggle`) shows / hides the keyboard by hand. Before you put the keyboard away, lock the screen once and type the password on the on-screen keyboard. |
| `containers` | Portainer (`https://localhost:9443`) and Open WebUI (`http://localhost:8080`) |
| `carbonyl` | Extras, after `containers` (needs Docker). [Carbonyl](https://github.com/fathyb/carbonyl): Chromium rendered in the terminal, with video and audio. Pulls the `fathyb/carbonyl` Docker image and adds the command `carbonyl [URL]` (`~/.local/bin/carbonyl`, wraps `docker run --rm -ti fathyb/carbonyl URL`; falls back to `sudo docker` until your docker group membership is active). Example: `carbonyl https://youtube.com`. On by default when Docker is chosen |
| `menus` | Extras, last. The Caelestia launcher only lists programs with a `.desktop` file, so this adds one (`~/.local/share/applications/archpost-*.desktop`) for each tool the script installed that has none: **Carbonyl**, **opencode**, **Ollama chat** (`ollama-chat`: the K2-Horizon model if present, else the first one), **Open WebUI** and **Portainer** (open in the browser), **LLM web chat** (`~/llm/chat_web.py`), **TRex: text from screen** and **TRex: QR code**, **Midnight Commander**, **Keybind menu**, **TailRemote** and **gliff** (asks for `user@host`). Only for what is installed, and never when a package already brings an entry (Signed, FlightDeck, LSW, Hype, Mousepad, mpv, Waydroid have their own). Terminal programs open through `archpost-term` (kitty, foot, ghostty, alacritty ...), which keeps the window open after an error. Before it runs you get a check list of the missing entries (all ticked; Select all / Select none): only the ticked ones are added. Unticked ones are remembered as declined (`~/.local/state/archpost/menus-declined`) and no longer mark the step incomplete; tick the step in the list to choose again. Reloads the Caelestia shell when something was added |
| `ollama` | Pulls models that fit your graphics memory (`MODELS=auto`): 40 GB+ `qwen4`; 24 GB `qwen3.8:27b` + `qwen3-coder:30b`; 20 GB `qwen3.8:27b` + `qwen2.5-coder:14b`; 12-16 GB `qwen3.5:9b` + `qwen2.5-coder:14b`; 10 GB `qwen3.5:9b` + `qwen2.5-coder:7b`; 6-8 GB `qwen3:8b` + `qwen2.5-coder:7b`; 4 GB `qwen3:4b` + `qwen2.5-coder:3b`. Without a usable GPU (nouveau, Intel) a small CPU model sized by RAM; under 4 GB RAM none. Then checks GPU use Plus **K2-Horizon-3.7B** (`ifm/k2-horizon`, tool calling, built for agentic/terminal work and long context): 10 GB+ VRAM gets the q8_0 download (5.4 GB), 6-9 GB the q4_K_M one (3.5 GB), CPU-only machines with 8 GB+ RAM q4_K_M too. Because Ollama's default context (4096 tokens below 24 GB VRAM) is too small for it, the step creates `k2-horizon-long` with a 32K context (16K on smaller machines) and adds it to opencode's model list (`/models` in opencode). Needs Ollama 0.40.4 or newer, otherwise it is skipped |
| `llm` | Copies `chat_web.py` and `index.html` from [sharicov/web_chat_ollama](https://github.com/sharicov/web_chat_ollama) into `~/llm` (list is `LLM_FILES` at the top of `archpost.sh`) |
| `mcconfig` | Runs [sharicov/mc_config](https://github.com/sharicov/mc_config): Midnight Commander skin, hotlist, `.exe` via gamescope + umu, ROM and archive associations, VirusTotal menu entry |
| `flightdeck` | `yay -S astra-flightdeck`: FlightDeck, a Hyprland / Caelestia configuration manager (Qt 6, builds from source, so it takes a while; set `FLIGHTDECK_PKG=astra-flightdeck-bin` at the top of `archpost.sh` for the precompiled package) |
| `gliff` | Clones [omacom/gliff](https://github.com/omacom/gliff) and runs its `bin/install --noconfirm` (makepkg, builds with cargo): Hyprland remote desktop over SSH, `gliff user@host`. Install it on both machines (the remote one runs `gliff-server`) |
| `mousepad` | `yay -S mousepad`, then `xdg-mime default org.xfce.mousepad.desktop text/plain`: text files open in Mousepad |
| `lsw` | `yay -S lsw-bin`: [LSW](https://github.com/acceleration3/linux-subsystem-windows), Windows 11 in a VM with native Wayland windows (`lsw-manager`). Warns when `/dev/kvm` is not accessible for your user. Phase 2 |
| `waydroid` | Extras. [Waydroid](https://waydro.id): Android apps in a Hyprland window (no Weston needed). Checks that the kernel has the binder driver (Arch kernels do; otherwise it tells you to use `linux-zen` or `binder_linux-dkms`), installs `waydroid dnsmasq nftables python-pyclip kernel-modules-hook`, loads the nftables modules at every boot, opens DNS/DHCP/forwarding in ufw when ufw is active, lets Android's bridge (`waydroid0`) through Docker's FORWARD drop policy when Docker is installed (a `waydroid-container` drop-in adds `DOCKER-USER` accept rules; without it Android has no network), enables `waydroid-container`, downloads Android with Google apps (`waydroid init -s GAPPS`, about 1 GB) and adds a window rule to `hypr-user.lua` (Android floats, centred, 1280x800; inserted before the keybind-menu loader). Start it from the **Caelestia app menu ("Waydroid")**: the step installs `~/.local/bin/waydroid-launch` and makes the menu entry use it. One click starts the Android session in the background (if it is not running), waits until Android is ready (a notification says it is starting), then opens the window; no terminals. `waydroid-launch com.package.name` opens a single app. Closing the window leaves Android running in the background (the next start is instant); **"Waydroid stop"** in the menu stops it and frees its memory. Play Store "not Play Protect certified": `sudo waydroid shell`, read `android_id` from `/data/data/com.google.android.gsf/databases/gservices.db`, register it at https://www.google.com/android/uncertified, then restart Waydroid. Off by default under 4 GB RAM |
| `mpv` | Extras. Installs mpv and sets in `~/.config/mpv/mpv.conf` (other lines are kept): `vo=gpu-next`, `gpu-api=vulkan`, `gpu-context=waylandvk`, `hwdec=auto-safe`, `target-colorspace-hint=yes`, `target-colorspace-hint-mode=source`. mpv becomes the **default video player in cosmic-files and Thunar** (and `xdg-open`): every `video/*` type in `mpv.desktop` is pinned to mpv in all the `mimeapps.list` files those file managers read. GPUs without hardware Vulkan (older NVIDIA on nouveau, Intel GMA, pre-GCN Radeon) get `gpu-api=opengl` / `gpu-context=wayland` instead. Then reads the EDID of every connected monitor and, for each one that announces HDR10 (CTA-861 HDR static metadata with PQ), adds `hl.monitor({ output = "...", mode = "preferred", position = "auto", scale = 1, bitdepth = 10 })` to `hypr-user.lua` (before the keybind-menu loader). A monitor you already configured with your own one-line `hl.monitor` gets `bitdepth = 10` added to that line (your mode, position and scale stay; backup `hypr-user.lua.before-hdr`); an `hl.monitor` spread over several lines is left alone with a note |
| `signed` | `yay -S signed` (PDF editor from Omarchy), then pins `application/pdf` to `signed.desktop` in every mimeapps list that applies (`~/.config/mimeapps.list`, any `~/.config/<desktop>-mimeapps.list`, the legacy `~/.local/share/applications/mimeapps.list`) and lists Chromium / Chrome under `[Removed Associations]`, so they leave the PDF "Open With" list. Handler and removed apps: `PDF_HANDLER` and `PDF_REMOVE` at the top of `archpost.sh`. Check with `gio mime application/pdf` |
| `hype` | Installs the build dependencies, clones [omacom/hype](https://github.com/omacom/hype) to `~/.local/share/hype` (must stay, the launcher rebuilds from it), runs `bin/build` and `bin/install-dev` ("Hype (Development)" launcher entry), and links `~/.local/bin/hype`. Needs Qt 6.9 or newer. Markdown presentations, export to PDF / PowerPoint |
| `themes100` | Clones [bjarneo/100-themes](https://github.com/bjarneo/100-themes) (`--depth 1`, about 4 GB) to `~/.local/share/100-themes` and runs `./install.sh --all` into `~/.config/omarchy/themes` for Hype's theme picker | The upstream `install.sh` exits 1 even on success when it runs from a clone, so success is judged by the installed theme folders instead
| `trex` | [TRex](https://github.com/amebalabs/trex-linux): screen OCR and QR codes on Wayland. Installs `grim slurp wl-clipboard tesseract zbar` and the language packs of `TREX_LANGS` (`eng heb chi_sim rus deu fra`), creates a venv in `~/.local/share/trex/venv` with `pip install trex-ocr`, and links `~/.local/bin/trex` (no `activate.fish` needed). Checks `tesseract --list-langs` and `trex --help`. Use: `trex`, `trex --qr --open-urls`, `trex -l heb+eng -o stdout` |
| `playwright` | `playwright install firefox` |
| `tailscale` | Phase 1. `pacman -S tailscale`, `systemctl enable tailscaled`, then `tailscale up --operator=$USER --qr`: a banner and a QR code in the terminal, the login page opens in Firefox, and a notification with the link comes every 3 minutes. It waits 3 minutes here; if nobody logs in, the rest goes on and the login is asked again at the end of the run (30 minutes), with a red reminder plus a notification if it is still open. Already logged in: only the operator is set (TailRemote needs it). If the kernel was updated earlier in the run, `tun` cannot load: the step ends as `REBOOT` and continues after a reboot |
| `opencode` | Installs the opencode CLI (it is also installed at the start of the script and by the installer, so the failure menu can use it) |
| `dory` | **Optional, off by default: tick it in the step list.** NVIDIA Nemotron-Labs **Dory 2.0** 4B, a small local model that Ollama cannot load yet (it needs llama.cpp PR 32766). Builds `llama-server` from the `nemotron-academia` branch of [shan18/llama.cpp](https://github.com/shan18/llama.cpp), pinned to the tested commit, in `~/llama.cpp-dory` (nothing is installed into the system except missing build packages). **Backend:** an AMD GPU with ROCm gets a ROCm build for its own `gfx` code (tested: RX 6900 XT, `gfx1030`; installs `rocminfo hip-runtime-amd rocblas hipblas rocsolver` if missing); NVIDIA with CUDA already installed (`/opt/cuda`) gets a CUDA build (untested); everything else a CPU build. **Model by memory:** 10 GB+ VRAM `Q8_0` (4.4 GB) with a 32K context, 8 GB `Q8_0` 16K, 6 GB `Q4_K_M` (2.8 GB) 16K, less or CPU `Q4_K_M` 8-16K. Creates the user service `dory` (port 8081, local only) that is **not** started at login, so it never takes graphics memory from Ollama unasked, plus launcher entries **Dory 2** (`dory-chat`: starts the service, opens http://localhost:8081) and **Dory stop** (`dory-stop`: frees the memory). Starting Dory or Qwen 4 from the launcher first frees the graphics memory: the other local model service stops and Ollama unloads its models (they load again on the next request). The step starts it once to download the model (about 4.4 GB, up to 30 min) and asks a test question (180 km in 2.5 h: 72 km/h), then stops it. Re-runs only rebuild when the pinned commit or the GPU backend changes. Settings (num_loops, `--reasoning on`, context) are in `~/.config/systemd/user/dory.service`; after editing run `systemctl --user daemon-reload`. Log: `journalctl --user -u dory -f`. In Open WebUI: Admin Panel → Settings → Connections → OpenAI API, add `http://127.0.0.1:8081/v1` with the key `none` (the script runs Open WebUI with host networking, so `127.0.0.1` is this PC). Remove: `systemctl --user stop dory; rm -rf ~/llama.cpp-dory ~/.config/systemd/user/dory.service ~/.local/bin/dory-* ~/.local/share/applications/archpost-dory*.desktop` plus the model in `~/.cache/llama.cpp` or `~/.cache/huggingface/hub`. Replace it with Ollama once a release supports Dory 2.0 |
| `qwen4u` | **Optional, off by default.** **Qwen4-35B-A3B Unbound** ([nokeepai/Qwen4-35B-A3B-Unbound-GGUF](https://huggingface.co/nokeepai/Qwen4-35B-A3B-Unbound-GGUF)), an unofficial edit of Qwen 4 with most refusals removed. It is not smarter than the normal model, can still refuse or be confidently wrong, and is less likely to warn about danger: double-check anything about medicine, law, chemicals or electricity. Uses Arch's own `llama-cpp` with `ggml-vulkan` (works on AMD, NVIDIA and Intel) and `python-huggingface-hub` (the `hf` downloader); an AUR `llama.cpp*` package clashes with them and is shown as a conflict (remove it, or keep it and skip the step). **Model by memory** (the guide's starting points; only 16 GB was tested, RX 6900 XT): 24 GB+ VRAM `IQ4_XS` all on the GPU; 16 GB `IQ4_XS` with `--n-cpu-moe 20` and 32 GB+ RAM; 12 GB `IQ3_XXS` `--n-cpu-moe 28`, 24 GB+ RAM; 8 GB `IQ3_XXS` `--cpu-moe`, 32 GB+ RAM; less: not offered (the step says why). Downloads to `~/models/unbound` (IQ4_XS: 32.2 GB; needs 50 GB free), resumes after an interruption, then checks every file against `SHA256SUMS.txt` and downloads damaged ones again. Runs on demand like Dory: user service `qwen4u` on **port 8082** (Dory has 8081), only on this PC (`--host 127.0.0.1`), launcher entries **Qwen 4 Unbound** (`qwen-chat`) and **Qwen stop** (`qwen-stop`), and the commands **`qwen`** (no internet access) and **`qwen_internet`** (with web search) to run it in a terminal instead (Ctrl+C stops it; extra options go at the end: `qwen --reasoning on`, `qwen --n-cpu-moe 18`). The launcher entry always has web search when it is set up. The step loads it once and asks a test question, then stops it. Reasoning is off (faster replies); turn it on for hard coding, maths or agents. **Tune:** with the model running, `cat /sys/class/drm/card*/device/mem_info_vram_used` (AMD); on a 16 GB card under 13 GiB lower `--n-cpu-moe` by 2-4, over 15 GiB or crashing raise it by 4: edit `~/.config/systemd/user/qwen4u.service` and `~/.local/bin/qwen`, then `systemctl --user daemon-reload`. **Web search, built in:** when the installed llama.cpp supports it (`--mcp-servers-config`), the step adds the DuckDuckGo tool server [duckduckgo-mcp-server](https://github.com/nickclyde/duckduckgo-mcp-server) (tools `search` and `fetch_content`, no API key; run by `uvx` from the `uv` package) in `~/.config/qwen4u/mcp.json`. llama-server starts it itself, so Llama Chat at port 8082 can search with no setup in the page: ask something current. Add more MCP servers to that file (Cursor format), then restart the model. Do **not** add llama.cpp's own `--tools` / `--agent` for this: they are file and shell tools (`exec_shell_command`, `write_file` ...), not web search. Open WebUI works too: Connections → OpenAI API, `http://127.0.0.1:8082/v1`, key `none`; Settings → Web Search with DuckDuckGo; the model's Function Calling set to Native; then Web Search in the chat's + menu. Connected to an agent that runs commands: use manual approvals and a sandbox. Update: delete `~/models/unbound/.archpost-verified` and run the step again. Remove: `systemctl --user stop qwen4u; rm -r ~/models/unbound ~/.config/systemd/user/qwen4u.service ~/.local/bin/qwen ~/.local/bin/qwen_internet ~/.local/bin/qwen-* ~/.local/share/applications/archpost-qwen*.desktop` (and `sudo pacman -Rs llama-cpp ggml-vulkan python-huggingface-hub` if nothing else uses them) |

`MODELS=auto` at the top of `archpost.sh` picks the models by graphics memory; put a space-separated list of tags there (or in the `--ask` wizard) to choose your own. The repositories for `keybinds` and `mcconfig` are `KEYBIND_MENU_REPO` and `MC_CONFIG_REPO` in the same block.

## Notes

- The network is checked before every post-install step. If it drops, the script tries to recover (restart NetworkManager, public DNS fallback) and falls back to the connection menu (Wi-Fi, Bluetooth, USB tethering, mobile broadband).
- Inside a VM whose own network uses `192.168.122.0/24` (the libvirt default), starting libvirt would hijack that subnet and cut the VM off. `archpost.sh` moves libvirt's default network (and docker0 if `172.17.0.0/16` is taken) to a free range first.
- **UEFI only.** In a VM, use OVMF. 64-bit CPUs only (Arch has no 32-bit version; some early ION netbooks have a 32-bit Atom N270).
- **Old or slow hardware:** Hyprland and the Caelestia shell need working OpenGL ES 3. On very old GPUs (ION and other pre-Kepler NVIDIA, nouveau) they run, but slowly; on under 4 GB RAM the heavy extras (Ollama, containers, VMs, Hype, gliff, 100 themes) start switched off in `archpost.sh` and FlightDeck uses its prebuilt package.
- **Boot loaders:** GRUB always gets its own entry (`EFI/Arch/grubx64.efi`, shown as "Arch"). The `removable` option (on by default) also copies it to the fallback path `EFI/BOOT/BOOTX64.EFI` (for VMs and firmware that forgets entries), without touching the firmware entries. os-prober adds other operating systems to the GRUB menu.
- **rEFInd** (option `refind`, on by default): installed on the same EFI partition as GRUB (`EFI/refind`; no extra partition), put first in the boot order, with the btrfs driver so it can see the kernel on the btrfs root. GRUB stays reachable from rEFInd's menu. If the PC already has a rEFInd (installed by another OS, on any EFI partition), it is not installed a second time.
- **`/boot/refind_linux.conf`** is always written, from the generated `grub.cfg` (GRUB's exact `root=UUID=… rw rootflags=subvol=@ …` options and its initrd files, microcode first). Without it, rEFInd still finds `vmlinuz-linux` and offers to start it directly, but the kernel hangs during boot because it gets no root/subvolume options. Two entries: normal and fallback initramfs. After changing kernel options in `/etc/default/grub`, run `grub-mkconfig` and the `refind` step of `archpost.sh` (or edit the file).
- `qemu-guest-agent` has no `[Install]` section: udev starts it when the VM has the guest-agent channel, so the scripts do not try to enable it.
- Arch's `ollama` / `ollama-rocm` 0.40.17-1 shipped a mismatched ROCm backend; if that is detected the scripts install `0.40.14-1` from the Arch Linux Archive and pin it in `IgnorePkg`. Unpin when a fixed build lands.
- **"There are N providers available for caelestia-shell / caelestia-cli":** yay asks this when a package depends on `caelestia-shell` or `caelestia-cli` by name. Answer with the package you have (`caelestia-shell-plugins-git`, `caelestia-cli-git`); the default (1) is the stable package and would replace your git build. The script's own `yay -S --needed` calls now name the installed providers in the same command, so yay resolves to them without asking (with `--noconfirm` it would silently have taken the stable one). A prompt that comes from `caelestia update` itself is the CLI's own question: answer it the same way.
- **Caelestia git channel (`caelestia-cli-git`, Dec 2026):** the git CLI needs the dots branch whose `manifest.toml` uses `[hooks]`. Until Dec 30, 2026 that was **`unstable`**; it was then merged into **`main`** and deleted (a CLI still set to `unstable` stops at ":: Fetching dots repo... fatal: couldn't find remote ref unstable"). With dots that do not match, two things break: the shell does not start at login (`caelestia shell -d` → "unrecognized arguments: -d"; the git CLI has `caelestia shell start -d`, `stop`, `restart -d`), and `caelestia update` stops at "Legacy top-level key 'post_install' is not supported; use [hooks]". The CLI records the branch it follows in `~/.config/caelestia/dots.json` (`"branch"`); older setups only had `dots.branch` in `~/.config/caelestia/cli.json`. To move it, use `caelestia update --branch main`, not a hand edit. **The `caelestia` step handles this when `caelestia-cli-git` is installed:** it uses `unstable` only while GitHub still has it, otherwise `main`; writes that branch to `cli.json` (merged into an existing file, with a backup), switches the dots folder to it (local changes are stashed first), replaces the old `~/.config/hypr` link with real files (only missing tracked files are copied, nothing is overwritten), reloads Hyprland and asks you to run `caelestia update --branch <branch>` once yourself (it migrates its state, records the branch and shows a review screen: choose Update). The Caelestia update at the start of a run notices when the followed branch has vanished and runs `caelestia update --branch` itself. Do **not** just `git switch` while `~/.config/hypr` is still the link: Hyprland then loses its config until the files are copied. With the stable `caelestia-cli` the step keeps the link and the `main` dots, and if those dots use start commands the CLI lacks, it updates the dots or patches the lines (originals kept as `*.archpost-orig`). Firefox: the CLI looks for profiles in `~/.mozilla/firefox`, so with Firefox's newer `~/.config/mozilla/firefox` it warns "Dest glob matched nothing" and skips the Caelestia Firefox styling (harmless). Updating the git programs needs `yay -Syu --devel`; `caelestia -v` shows program versions, not the dots.
- **Caelestia plugins:**
  - *Settings → About shows 2.5.0:* the version is baked in at build time from the fork's last own tag. The plugins build can already contain a newer upstream release. To check the build yay made: `cd ~/.cache/yay/caelestia-shell-plugins-git/src/caelestia-shell-plugins-git; git fetch -q https://github.com/caelestia-dots/shell tag v2.6.0; git merge-base --is-ancestor v2.6.0 HEAD && echo contains`. Ignore direnv's "`.envrc` is blocked" message there; don't `direnv allow` a downloaded repo.
  - *The shell crashes at every start* (a crash report in `IconImageProvider` / `QIcon::pixmap`): usually one plugin. Move `~/.local/share/caelestia/plugins` aside, create an empty folder, restart the shell, then install the plugins one at a time from Settings → Plugins and restart after each (`qs -c caelestia kill; qs -c caelestia -n -d`). The one that brings the crash back is the culprit. As of December 2026 that was `deeadly137-dock`; the other deeadly137 plugins (dashterminal, desktoppet, tailscale, visualiser, wallfinder, welcome) and Dashboard++ / GPU visualiser worked.
- Installer files: `archinstall.sh`, `archpost.sh`. Nothing else is required.

## License

Add your license here.
