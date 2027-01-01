#!/usr/bin/env bash
# ──────────────────────────────────────────────────────────────────────────────
# Arch Linux installer (btrfs + zstd + subvolumes, GRUB/UEFI). Menus are graphical when the hardware allows it
# (a tiny Wayland kiosk, cage, with zenity windows), otherwise text menus (dialog). The install itself always runs on
# the console. Run from the Arch live ISO:
#   curl -L https://is.gd/sharicov | bash
# (is.gd/sharicov points at https://raw.githubusercontent.com/sharicov/archinstall/main/archinstall.sh)
# Text menus only:  ARCH_TUI=1 bash archinstall.sh        Log: /tmp/archinstall.log
# ──────────────────────────────────────────────────────────────────────────────
set -u
VERSION="2027-01-01 wifi-copy"   # shown in the main menu: tells which copy is running
LOG=/tmp/archinstall.log
SELF_URL="https://raw.githubusercontent.com/sharicov/archinstall/main/archinstall.sh"
SELF=/tmp/archinstall.sh

# "curl ... | bash" feeds this script through bash's standard input: any command that reads input would eat the rest
# of the script, and there is no file to restart from (the graphical menus run a second copy). So save a copy and run
# that, with the keyboard as input. The same happens for "bash <(curl ...)".
if [[ ! -f $0 || ! -t 0 ]] && [[ ${ARCHINSTALL_REEXEC:-0} != 1 ]]; then
  if [[ -f $0 ]]; then cp -f "$0" "$SELF"; else curl -fsSL --retry 3 "$SELF_URL" -o "$SELF" || { echo "Could not save the installer to $SELF."; exit 1; }; fi
  export ARCHINSTALL_REEXEC=1
  exec bash "$SELF" "$@" </dev/tty
fi
[[ -f $0 ]] && SELF=$(readlink -f "$0")
GUI_MENUS=0; [[ ${1:-} == --gui-menus ]] && GUI_MENUS=1   # internal: this copy runs inside the graphical session
ANSWERS=/tmp/archinstall.answers GUI_QUIT=/tmp/archinstall.gui-quit
RAM_MB=$(awk '/^MemTotal/{print int($2/1024)}' /proc/meminfo)

[[ $EUID -eq 0 ]]          || { echo "Run as root (live ISO default)."; exit 1; }
[[ -d /sys/firmware/efi ]] || { echo "UEFI boot required (set the VM to OVMF)."; exit 1; }
# ── no internet? a connection wizard (plain text: dialog is not on the ISO and cannot be downloaded yet) ──
# The ISO has iwd (Wi-Fi), systemd-networkd (DHCP on cable, USB tethering, Wi-Fi), ModemManager + usb_modeswitch
# (mobile broadband) and usbmuxd (iPhone USB tethering). It has no Bluetooth stack (bluez), so Bluetooth tethering
# is offered after the installation (archpost.sh), not here.
iso_online() { curl -fsI --max-time 8 https://archlinux.org >/dev/null 2>&1 || ping -c1 -W3 archlinux.org &>/dev/null; }
wait_online() { local i; for i in $(seq 1 "${1:-20}"); do iso_online && return 0; sleep 1; done; return 1; }
pause() { read -rp "Press Enter to go back " _; }
wifi_iwd() {
  local dev c i ssid pw hidden; local -a nets=()
  rfkill unblock all 2>/dev/null; systemctl start iwd 2>/dev/null; sleep 2
  dev=$(iw dev 2>/dev/null | awk '$1=="Interface"{print $2; exit}')
  [[ -n $dev ]] || { echo "No Wi-Fi adapter found (or its firmware is missing)."; pause; return 1; }
  while true; do
    echo "Scanning on $dev ..."; iwctl station "$dev" scan 2>/dev/null; sleep 4
    mapfile -t nets < <(iw dev "$dev" scan 2>/dev/null | awk '/^BSS /{if(s!="")print sig"\t"s; s=""; sig=-100} /signal:/{sig=$2} /^\tSSID: /{sub(/^\tSSID: /,""); s=$0} END{if(s!="")print sig"\t"s}' \
                       | sort -t$'\t' -k1,1nr | awk -F'\t' '!seen[$2]++{print $2}')
    echo; echo "Wi-Fi networks (strongest first):"
    for i in "${!nets[@]}"; do printf '  %2d) %s\n' $((i + 1)) "${nets[$i]}"; done
    echo "   r) rescan   h) hidden network   0) back"
    read -rp "Network: " c
    hidden=0
    case $c in
      0|"") return 1 ;; r|R) continue ;;
      h|H) read -rp "Network name (SSID): " ssid; [[ -n $ssid ]] || continue; hidden=1 ;;
      *) [[ $c =~ ^[0-9]+$ ]] && (( c >= 1 && c <= ${#nets[@]} )) || continue; ssid=${nets[$((c - 1))]} ;;
    esac
    read -rsp "Password for \"$ssid\" (empty = open network): " pw; echo
    local -a a=(); [[ -n $pw ]] && a=(--passphrase "$pw")
    if (( hidden )); then iwctl "${a[@]}" station "$dev" connect-hidden "$ssid"; else iwctl "${a[@]}" station "$dev" connect "$ssid"; fi
    echo "Waiting for an address ..."; wait_online 25 && { echo "Connected."; return 0; }
    echo "No internet through \"$ssid\" (wrong password?)."
  done
}
usb_tether() {
  systemctl start usbmuxd 2>/dev/null
  cat <<'TXT'

Connect your phone with a USB cable and switch on USB tethering:
  Android: Settings > Network (& internet) > Hotspot & tethering > USB tethering
  iPhone:  Settings > Personal Hotspot > Allow Others to Join, then "Trust this computer"
A network cable works the same way: just plug it in.
TXT
  echo "Waiting up to 90 seconds for the connection (Ctrl-C = back) ..."
  wait_online 90 && { echo "Connected."; return 0; }
  echo "No connection. Links seen:"; ip -br link | grep -v '^lo'; pause; return 1
}
modem_connect() {
  local m apn pin b k v addr pfx gw dns iface
  systemctl start ModemManager 2>/dev/null; echo "Looking for a modem ..."; sleep 5
  m=$(mmcli -L 2>/dev/null | grep -oE '/Modem/[0-9]+' | head -n1 | grep -oE '[0-9]+$')
  [[ -n $m ]] || { echo "No modem found (plug it in, wait a few seconds, try again)."; pause; return 1; }
  read -rp "APN of your provider (often: internet): " apn; [[ -n $apn ]] || apn=internet
  read -rsp "SIM PIN (empty = none): " pin; echo
  [[ -n $pin ]] && mmcli -i "$(mmcli -m "$m" | grep -oE '/SIM/[0-9]+' | grep -oE '[0-9]+$')" --pin="$pin"
  mmcli -m "$m" --enable; mmcli -m "$m" --simple-connect="apn=$apn" || { pause; return 1; }
  b=$(mmcli -m "$m" | grep -oE '/Bearer/[0-9]+' | tail -n1 | grep -oE '[0-9]+$')
  while IFS=: read -r k v; do
    k=${k//[[:space:]]/}; v=${v# }
    case $k in bearer.status.interface) iface=$v ;; bearer.ipv4-config.address) addr=$v ;; bearer.ipv4-config.prefix) pfx=$v ;;
               bearer.ipv4-config.gateway) gw=$v ;; bearer.ipv4-config.dns.value\[1\]) dns=$v ;; esac
  done < <(mmcli -b "$b" -K 2>/dev/null)
  if [[ -n $iface && -n $addr && $addr != "--" ]]; then      # static (most modems): configure it ourselves
    ip link set "$iface" up; ip addr add "$addr/${pfx:-32}" dev "$iface" 2>/dev/null
    [[ -n $gw && $gw != "--" ]] && ip route replace default via "$gw" dev "$iface" || ip route replace default dev "$iface"
    [[ -n $dns && $dns != "--" ]] && echo "nameserver $dns" > /etc/resolv.conf
  fi
  wait_online 30 && { echo "Connected."; return 0; }
  echo "The modem is connected but there is no internet."; pause; return 1
}
bt_note() {
  if command -v bluetoothctl >/dev/null; then
    echo "Bluetooth: pair your phone with  bluetoothctl  (option 5, shell), then enable Bluetooth tethering on the phone."
  else
    cat <<'TXT'

Bluetooth is not possible here: the Arch Linux ISO has no Bluetooth tools (bluez), and they
cannot be downloaded without internet. Instead:
  - USB tethering (option 2): phone + USB cable, the fastest way, or
  - your phone's Wi-Fi hotspot (option 1).
After the installation the post-install wizard can connect over Bluetooth tethering too.
TXT
  fi
  pause; return 1
}
net_wizard() {
  local c
  while ! iso_online; do
    echo
    echo "══════ No internet connection ══════"
    echo "  1) Wi-Fi"
    echo "  2) Phone by USB cable (USB tethering), or a network cable"
    echo "  3) Mobile broadband (USB modem / SIM card)"
    echo "  4) Bluetooth (phone tethering)"
    echo "  5) Shell: connect by hand (iwctl, mmcli, ip ...), type exit when done"
    echo "  q) Quit"
    read -rp "Choose: " c
    case $c in
      1) wifi_iwd ;; 2) usb_tether ;; 3) modem_connect ;; 4) bt_note ;;
      5) PS1='(connect, exit = back) # ' bash --norc -i ;;
      q|Q) echo "Installer closed."; exit 1 ;;
    esac
  done
  echo "Internet connection: OK."
}

if (( ! GUI_MENUS )); then
iso_online || net_wizard
# faster downloads for everything below (pacstrap uses this file too); the new system gets the same setting
sed -i -E 's/^#?ParallelDownloads.*/ParallelDownloads = 10/' /etc/pacman.conf
# an older ISO has an older keyring: new packages would fail their signature check (pacstrap included)
pacman -Sy --needed --noconfirm archlinux-keyring >/dev/null 2>&1 || echo "warning: could not refresh archlinux-keyring"
for t in dialog:dialog ntfsresize:ntfs-3g parted:parted sgdisk:gptfdisk; do
  command -v "${t%%:*}" >/dev/null || pacman -S --needed --noconfirm "${t##*:}"
done
fi

# ══════════════════════════ EDIT YOUR DEFAULTS HERE ══════════════════════════
# Format per line:  name|description|on/off

# Part 2 script, copied to the new user's home so you can run it after reboot (leave empty to skip):
# NOTE: if this still contains YOUR_USER the download is skipped; the installer then looks for archpost.sh
# next to this script, in $PWD, /root or /tmp (put it there, or use the Shell entry of the failure menu).
POST_URL="https://raw.githubusercontent.com/sharicov/archinstall/main/archpost.sh"

# opencode (https://github.com/anomalyco/opencode): downloaded first so you have AI help during the install.
# Alt+F2 opens a second console; run "opencode" there (installed to ~/.opencode/bin).
OPENCODE_INSTALL="https://opencode.ai/v2/install"

# Arch's ollama/ollama-rocm 0.40.17-1 were mismatched (backend needs libggml-base.so.1, ollama ships .so.0),
# so ROCm silently fell back to CPU. If that is detected after install, these versions are installed from
# the Arch Linux Archive and pinned in IgnorePkg. Unpin when a fixed build lands.
OLLAMA_PIN="0.40.14-1"

# GPU-specific packages (Vulkan driver, amdgpu_top, Ollama backend, NVIDIA drivers...) are installed by
# archpost.sh after the first boot, where you choose NVIDIA / Radeon / Intel or automatic detection.

# Always installed by pacstrap (not selectable):
BASE_PKGS="base linux linux-firmware zram-generator btrfs-progs grub efibootmgr grub-btrfs inotify-tools pacman-contrib networkmanager iwd wpa_supplicant iw wireless_tools wireless-regdb bluez bluez-utils modemmanager usb_modeswitch dialog vim nano less sudo git base-devel openssh os-prober ntfs-3g"

PKG_CATS=(vm gfx desktop mon game files netfs fs virt)
declare -A CAT_TITLE=(
  [vm]="VM guest" [gfx]="Graphics & audio" [desktop]="Desktop & login"
  [mon]="Monitoring" [game]="Gaming" [files]="File managers & archives"
  [netfs]="Network filesystems" [fs]="Filesystem & disk tools" [virt]="Containers, VMs & AI")
declare -A CAT_PKGS
CAT_PKGS[vm]='qemu-guest-agent|QEMU guest agent (for Unraid/KVM)|on'
CAT_PKGS[gfx]='mesa|Mesa|on
lib32-mesa|Mesa 32-bit|on
pipewire|PipeWire|on
pipewire-pulse|PipeWire PulseAudio|on
pipewire-jack|PipeWire JACK (avoids jack2)|on
wireplumber|WirePlumber|on'
CAT_PKGS[desktop]='hyprland|Hyprland compositor|on
xdg-desktop-portal-hyprland|Hyprland portal|on
fish|Fish shell|on
kitty|Kitty terminal|on
firefox|Firefox|on
greetd|Login manager|on
greetd-tuigreet|TUI greeter for greetd|on
zenity|Graphical dialogs (archpost.sh menus in the desktop)|on
caelestia-cli|Caelestia CLI (AUR)|on'
CAT_PKGS[mon]='nvtop|GPU top|on
btop|btop|on
glances|glances|on
ncdu|Disk usage|on
duf|Disk free|on
mission-center|Mission Center|on
lm_sensors|Sensors|on'
CAT_PKGS[game]='gamemode|GameMode|on
lib32-gamemode|GameMode 32-bit|on
gamescope|Gamescope|on
mangohud|MangoHud|on
lib32-mangohud|MangoHud 32-bit|on
goverlay|GOverlay|on
joystickwake|Joystick wake|on
umu-launcher|umu-run launcher|on'
CAT_PKGS[files]='cosmic-files|COSMIC Files|on
gvfs|GVfs|on
gvfs-nfs|GVfs NFS|on
gvfs-smb|GVfs SMB|on
mc|Midnight Commander|on
unzip|unzip|on
7zip|7zip|on
xarchiver|Xarchiver (archive manager GUI)|on
unrar|unrar|on
udiskie|Automount|on'
CAT_PKGS[netfs]='nfs-utils|NFS|on
cifs-utils|CIFS/SMB mount|on
smbclient|smbclient|on
sshfs|sshfs|on'
CAT_PKGS[fs]='btrfs-assistant|Btrfs GUI|on
compsize|Btrfs compression stats|on
duperemove|Dedupe|on
downgrade|Package downgrade|on
xfsprogs|XFS|on
f2fs-tools|F2FS|on
exfatprogs|exFAT|on
ntfs-3g|NTFS|on
dosfstools|FAT|on
mtools|mtools|on
gptfdisk|gdisk/sgdisk|on
gparted|GParted|on
testdisk|TestDisk|on
ddrescue|ddrescue|on'
CAT_PKGS[virt]='docker|Docker|on
docker-compose|Docker Compose|on
qemu-full|QEMU|on
libvirt|libvirt|on
virt-manager|virt-manager|on
dnsmasq|dnsmasq|on
edk2-ovmf|OVMF UEFI|on
swtpm|swtpm|on
python-playwright|Playwright|on'

SVC_LIST='NetworkManager|Networking (keep this on)|on
iwd|Wi-Fi daemon: iwctl, also used by NetworkManager|on
sshd|SSH server|on
qemu-guest-agent|QEMU guest agent|on
fstrim.timer|Weekly TRIM|on
paccache.timer|Pacman cache cleanup|on
grub-btrfsd|Btrfs snapshots in GRUB menu|on
greetd|TUI login manager|on
bluetooth|Bluetooth from the first boot (keyboards and mice work at the login screen)|on
docker|Docker daemon|on
libvirtd|libvirt daemon|on
ollama|Ollama server|on'

OPT_LIST='multilib|Enable [multilib] repo|on
yay|Install yay (needed for AUR packages)|on
removable|Also install GRUB as the fallback loader EFI/BOOT/BOOTX64.EFI (for VMs and firmware that forgets boot entries)|on
refind|rEFInd boot menu next to GRUB (on the same EFI partition, no extra partition)|on
osprober|Detect other OSes (Windows etc.) in the GRUB menu|on
sleepmask|Mask sleep/suspend/hibernate targets|on
fishshell|Use fish as default shell (if fish selected)|on
greetcfg|Write greetd config (tuigreet + Hyprland)|on
groups|Add user to render,video,docker,libvirt|on
ollamachown|Ollama: chown data dir + GPU access (render,video)|on
opencode|Download opencode in the live environment (AI help during install)|on
autoreboot|Reboot automatically when finished (15 s countdown)|on
defer|Faster install: VMs, Docker, gaming and big GUI tools install after the first login|on
aihelper|Local AI helper for opencode: Ollama + qwen3:1.7b (about 1.5 GB, works offline)|on'
# With the "defer" option these chosen packages are NOT installed before the reboot: archpost.sh installs them after
# the first login (its "deferred" step, phase 2), enables their services and adds you to their groups. The install
# before the reboot then only carries what the desktop needs, which makes it several minutes shorter.
DEFER_PKGS="docker docker-compose qemu-full libvirt virt-manager dnsmasq edk2-ovmf swtpm python-playwright
gamemode lib32-gamemode gamescope mangohud lib32-mangohud goverlay joystickwake umu-launcher
mission-center glances btrfs-assistant gparted testdisk ddrescue duperemove downgrade"
# ═════════════════════════════════════════════════════════════════════════════

declare -A PSEL SSEL OSEL
init_sel() { local -n S=$2; local k d s; while IFS='|' read -r k d s; do [[ -n $k ]] && S[$k]=$s; done <<<"$1"; }
for c in "${PKG_CATS[@]}"; do init_sel "${CAT_PKGS[$c]}" PSEL; done
init_sel "$SVC_LIST" SSEL
init_sel "$OPT_LIST" OSEL
# Low RAM (under 4 GB, e.g. 1.5 GB netbooks): VMs, Docker, gaming and Ollama make no sense there, so they start
# switched off (you can still tick them). The install adds zram plus a swap file, and archpost.sh limits parallel
# compile jobs so AUR builds do not run out of memory.
if (( RAM_MB < 4096 )); then
  while IFS='|' read -r _k _d _s; do [[ -n $_k ]] && PSEL[$_k]=off; done <<<"${CAT_PKGS[virt]}"$'\n'"${CAT_PKGS[game]}"
  for _k in docker libvirtd ollama; do SSEL[$_k]=off; done
fi
(( RAM_MB < 3072 )) && OSEL[aihelper]=off     # the helper model needs about 2 GB of free memory

GiB=1073741824; MiB=1048576
LIVE_DISK="" LIVE_DISKS=" "
_src=$(findmnt -no SOURCE /run/archiso/bootmnt 2>/dev/null || true)
[[ -n $_src ]] && LIVE_DISK=/dev/$(lsblk -no PKNAME "$_src" 2>/dev/null | head -1)
# Disks that must never be offered as the install target: the one the ISO booted from, and the one this script runs
# from. With Ventoy the ISO is a device-mapper device ("ventoy"), so its real USB stick is found through the mapping's
# underlying devices (/sys/block/dm-*/slaves), and the stick's data partition is where the scripts usually sit.
live_disks() {
  local d s b
  [[ -n $LIVE_DISK && $LIVE_DISK != /dev/ ]] && echo "$LIVE_DISK"
  for d in /sys/block/dm-*; do
    [[ -r $d/dm/name && $(<"$d/dm/name") == [Vv]entoy* ]] || continue
    for s in "$d"/slaves/*; do b=$(lsblk -no PKNAME "/dev/${s##*/}" 2>/dev/null | head -1); echo "/dev/${b:-${s##*/}}"; done
  done
  s=$(findmnt -no SOURCE -T "$SELF" 2>/dev/null)
  if [[ $s == /dev/* ]]; then
    if [[ $s == /dev/mapper/* || $s == /dev/dm-* ]]; then
      for b in /sys/class/block/"$(basename "$(readlink -f "$s")")"/slaves/*; do echo "/dev/$(lsblk -no PKNAME "/dev/${b##*/}" 2>/dev/null | head -1)"; done
    else b=$(lsblk -no PKNAME "$s" 2>/dev/null | head -1); [[ -n $b ]] && echo "/dev/$b"; fi
  fi
}
LIVE_DISKS=" $(live_disks 2>/dev/null | grep -v '^/dev/$' | sort -u | tr '\n' ' ')"
MODE="" ARCH_GIB=0 SHRINK_PART="" SHRINK_GIB=0 SHRINK_START_B=0
# default hostname: the machine's model (e.g. "hp-spectre-x2"), "archvm" in VMs or without a model name
host_default() {
  local m v
  m=$(cat /sys/class/dmi/id/product_name 2>/dev/null); v=$(cat /sys/class/dmi/id/sys_vendor 2>/dev/null)
  case "${v,,} ${m,,}" in *qemu*|*virtualbox*|*vmware*|*kvm*|*bochs*|*"virtual machine"*|" ") echo archvm; return ;; esac
  v=${v%% *}; v=${v%,}
  [[ -z $v || ${m,,} == *"${v,,}"* ]] || m="$v $m"           # vendor first, unless the model already names it
  m=$(tr 'A-Z' 'a-z' <<<"$m" | sed -E 's/[^a-z0-9]+/-/g; s/^-+|-+$//g')
  (( ${#m} > 30 )) && { m=${m:0:30}; m=${m%-*}; }            # at most 30 characters, cut at a word
  echo "${m:-archvm}"
}
HOST_SET=0      # 1 = the hostname was chosen in entry 2 (otherwise Review asks for it once)
DISK="" HOST_NAME=$(host_default) TZ_NAME="UTC" LOCALE="en_US.UTF-8"
USERNAME="" USERPASS="" ROOTPASS="" PASS_OK=0
EFI_PART="" ROOT_PART="" SHRINK_ORIG="" LBL="" startB=0 P1="" P2="" SHRINK_START_B=0
CH="arch-chroot /mnt"

# ═══════════════════════════ menus: graphical or text ═══════════════════════════
# One set of functions for every question. UI_GUI=1: zenity windows (needs a Wayland/X display); otherwise dialog in
# the terminal. Every function returns 0 = OK and 1 = Back / Cancel / Esc, so each menu can go back to the one before.
# Text mode keys in lists: Right arrow = select (menus) or toggle (check lists), Left arrow = Back.
# Text fields keep their normal arrow keys. Graphical mode: Enter = select, Esc = Back, or the buttons.
UI_GUI=${UI_GUI:-0}
UI_KEYS="→ select   ← back"
ui_dialogrc() {   # dialog's rc file: bindkey WIDGET CURSES_KEY DIALOG_KEY
  export DIALOGRC=${TMPDIR:-/tmp}/archinstall-$EUID.dialogrc
  cat > "$DIALOGRC" <<'RC'
bindkey menubox   LEFT  CANCEL
bindkey menu      LEFT  CANCEL
bindkey menubox   RIGHT OK
bindkey menu      RIGHT OK
bindkey checklist LEFT  CANCEL
bindkey checklist RIGHT TOGGLE
bindkey radiolist LEFT  CANCEL
bindkey radiolist RIGHT TOGGLE
RC
}
ui_dialogrc
_dlg() { dialog "$@" 2>&1 >/dev/tty; }
_gtxt() {   # dialog text -> zenity text: no \Z colour codes, markup characters escaped
  local t=$1
  t=$(sed -E 's/\\Z[0-7bBuUrRn]//g' <<<"$t")
  t=${t//&/&amp;}; t=${t//</&lt;}; t=${t//>/&gt;}
  printf '%s' "$t"
}
_zen() { zenity "$@" 2>/dev/null; }

# ui_menu TITLE TEXT BACK_LABEL DEFAULT_TAG  tag item  tag item ...   -> prints the chosen tag
ui_menu() {
  local title=$1 text=$2 back=$3 def=$4 out; shift 4
  if (( UI_GUI )); then
    # UI_EXTRA="LABEL|TAG": a button of its own for one entry (easier to hit on a touchscreen than a list line)
    local -a extra=(); [[ -n ${UI_EXTRA:-} ]] && extra=(--extra-button="${UI_EXTRA%%|*}")
    out=$(_zen --list --title="$title" --text="$(_gtxt "$text")" --ok-label="Select" --cancel-label="$back" "${extra[@]}" \
          --width=860 --height=560 --column=tag --column="Choice" --hide-column=1 --print-column=1 "$@")
    local rc=$?
    if [[ -n ${UI_EXTRA:-} && $out == "${UI_EXTRA%%|*}" ]]; then out=${UI_EXTRA#*|}
    elif (( rc != 0 )); then return 1; fi
    out=${out%%|*}
  else
    out=$(_dlg --title "$title" --ok-label "Select" --cancel-label "$back" ${def:+--default-item "$def"} \
          --menu "$text\n$UI_KEYS" 0 0 0 "$@") || return 1
  fi
  [[ -n $out ]] || return 1
  printf '%s\n' "$out"
}

# Size-aware check list: UI_SIZEFN=FUNC (FUNC TAG prints the tag's approximate disk space in MB, -1 = unknown) switches
# ui_check to this version. A check list cannot update text while you tick, so here every tick redraws the list:
# ENTER (or → in text menus, double-click in windows) ticks / unticks the highlighted line, and the totals above the
# list follow. Text menus: the first line ">> Next" goes on, ← = Back. Windows: a Next button. UI_SUMFN=FUNC (FUNC MENU_MB "TICKED TAGS") prints the total lines and returns 1 when the space is not
# enough; Next then asks whether to go on anyway.
fmt_mb() {   # 850 MB / 4.4 GB / ? (unknown)
  local m=${1:-0}
  if (( m < 0 )); then echo "?"
  elif (( m < 1024 )); then echo "$m MB"
  else awk -v m="$m" 'BEGIN{printf "%.1f GB", m/1024}'; fi
}
_ui_sum_plain() { echo "Selected here: about $(fmt_mb "$1")"; }
_ui_check_sized() {
  local title=$1 text=$2 back=$3 i k d out rc cur="" ticked sum status short; shift 3
  local -a tags=() items=() states=() sz=() hs=()
  while (($#)); do tags+=("$1"); items+=("$2"); states+=("$3"); shift 3; done
  for i in "${!tags[@]}"; do sz[$i]=$("$UI_SIZEFN" "${tags[$i]}"); done
  [[ -n ${UI_COLS:-} ]] && IFS='|' read -ra hs <<<"$UI_COLS"
  while true; do
    ticked="" sum=0
    for i in "${!tags[@]}"; do
      [[ ${states[$i]} == on ]] || continue
      ticked+="${tags[$i]} "; (( ${sz[$i]:-0} > 0 )) && sum=$(( sum + sz[i] ))
    done
    short=0; status=$("${UI_SUMFN:-_ui_sum_plain}" "$sum" "$ticked") || short=1
    if (( UI_GUI )); then
      local -a rows=() cols=(--column=tag --column="On" --column="Size")
      if ((${#hs[@]})); then for k in "${hs[@]}"; do cols+=(--column="$k"); done; else cols+=(--column="Item"); fi
      for i in "${!tags[@]}"; do
        rows+=("${tags[$i]}" "$([[ ${states[$i]} == on ]] && echo "✔" || echo "")" "$(fmt_mb "${sz[$i]}")")
        if ((${#hs[@]})); then
          local -a fs=(); IFS='|' read -ra fs <<<"${items[$i]}"
          while (( ${#fs[@]} < ${#hs[@]} )); do fs+=(""); done
          rows+=("${fs[@]:0:${#hs[@]}}")
        else rows+=("${items[$i]}"); fi
      done
      out=$(_zen --list --title="$title" --text="$(_gtxt "$text

$status

Double-click a line (or select it and press Toggle) to tick / untick it.")" --ok-label="Toggle" --cancel-label="$back" \
           --extra-button="Next" --extra-button="Select all" --extra-button="Select none" --width=1020 --height=680 \
           "${cols[@]}" --hide-column=1 --print-column=1 "${rows[@]}"); rc=$?
      case $out in "Next") rc=3 ;; "Select all") out=__all; rc=0 ;; "Select none") out=__none; rc=0 ;; esac
      out=${out%%|*}
    else
      # no extra button: with one, dialog ignores the ← = Back binding of this menu; Next is a line of the list instead
      local -a args=(__next ">> Next: go on with these ticks" __all "   Select all" __none "   Select none")
      for i in "${!tags[@]}"; do
        d=${items[$i]}
        if ((${#hs[@]})); then
          local -a fs=(); IFS='|' read -ra fs <<<"$d"; while (( ${#fs[@]} < 4 )); do fs+=(""); done
          d=$(printf '%-22.22s %-8s %-16s %s' "${fs[@]:0:4}")
        fi
        args+=("${tags[$i]}" "$([[ ${states[$i]} == on ]] && echo "[x]" || echo "[ ]") $(printf '%8s' "$(fmt_mb "${sz[$i]}")")  ${d:0:100}")
      done
      out=$(_dlg --colors --title "$title" --ok-label "Select" --cancel-label "$back" \
            ${cur:+--default-item "$cur"} \
            --menu "$text\n\n$status\n\nENTER or → = tick / untick (on \">> Next\": go on)   ← = back" 0 0 0 "${args[@]}"); rc=$?
      [[ $rc == 0 && $out == __next ]] && rc=3
    fi
    case $rc in
      0) case $out in
           __all)  for i in "${!states[@]}"; do states[$i]=on; done ;;
           __none) for i in "${!states[@]}"; do states[$i]=off; done ;;
           "") ;;
           *) for i in "${!tags[@]}"; do
                [[ ${tags[$i]} == "$out" ]] || continue
                [[ ${states[$i]} == on ]] && states[$i]=off || states[$i]=on
              done ;;
         esac
         [[ -n $out ]] && cur=$out ;;
      3) if (( short )); then
           ui_yesno "Not enough disk space" "$status\n\nGo on anyway?" "Go on anyway" "Back" defaultno || continue
         fi
         for i in "${!tags[@]}"; do [[ ${states[$i]} == on ]] && printf '%s\n' "${tags[$i]}"; done
         return 0 ;;
      *) return 1 ;;
    esac
  done
}

# ui_check TITLE TEXT BACK_LABEL  tag item on|off ...   -> prints the ticked tags, one per line
# "Select all" / "Select none" buttons redraw the list. UI_COLS="Head1|Head2|..." = each item is "f1|f2|..." and is
# shown as columns (windows) or as one line (text menus).
ui_check() {
  local title=$1 text=$2 back=$3 k d s rc out i; shift 3
  [[ -n ${UI_SIZEFN:-} ]] && { _ui_check_sized "$title" "$text" "$back" "$@"; return; }
  local -a tags=() items=() states=()
  while (($#)); do tags+=("$1"); items+=("$2"); states+=("$3"); shift 3; done
  while true; do
    if (( UI_GUI )); then
      local -a rows=() cols=(--column="On" --column=tag); local IFS_OLD=$IFS
      if [[ -n ${UI_COLS:-} ]]; then IFS='|' read -ra hs <<<"$UI_COLS"; for k in "${hs[@]}"; do cols+=(--column="$k"); done
      else cols+=(--column="Item"); fi
      IFS=$IFS_OLD
      for i in "${!tags[@]}"; do
        rows+=("$([[ ${states[$i]} == on ]] && echo TRUE || echo FALSE)" "${tags[$i]}")
        if [[ -n ${UI_COLS:-} ]]; then
          # every row needs exactly one value per column: read -a drops a trailing empty field ("a|b|c|"),
          # and one missing value shifts all later rows (their tick ends up in the Details column)
          IFS='|' read -ra fs <<<"${items[$i]}"
          while (( ${#fs[@]} < ${#hs[@]} )); do fs+=(""); done
          rows+=("${fs[@]:0:${#hs[@]}}")
        else rows+=("${items[$i]}"); fi
      done
      out=$(_zen --list --checklist --title="$title" --text="$(_gtxt "$text")" --ok-label="Next" --cancel-label="$back" \
           --extra-button="Select all" --extra-button="Select none" --width=980 --height=640 "${cols[@]}" \
           --hide-column=2 --print-column=2 --separator=$'\n' "${rows[@]}"); rc=$?
      case $out in "Select all") rc=3 ;; "Select none") rc=4 ;; esac
    else
      local -a args=()
      for i in "${!tags[@]}"; do
        d=${items[$i]}
        if [[ -n ${UI_COLS:-} ]]; then
          IFS='|' read -ra fs <<<"$d"; while (( ${#fs[@]} < 4 )); do fs+=(""); done
          d=$(printf '%-22.22s %-8s %-16s %s' "${fs[@]:0:4}")
        fi
        args+=("${tags[$i]}" "${d:0:110}" "${states[$i]}")
      done
      out=$(_dlg --title "$title" --ok-label "Next" --cancel-label "$back" --extra-button --extra-label "All" \
            --help-button --help-label "None" --separate-output \
            --checklist "$text\nSPACE or → = toggle   ENTER = next   ← = back   All / None = tick everything / nothing" 0 0 0 "${args[@]}"); rc=$?
      case $rc in 3) rc=3 ;; 2) rc=4 ;; esac
    fi
    case $rc in
      0) printf '%s\n' "$out"; return 0 ;;
      3) for i in "${!states[@]}"; do states[$i]=on; done ;;
      4) for i in "${!states[@]}"; do states[$i]=off; done ;;
      *) return 1 ;;
    esac
  done
}

# ui_yesno TITLE TEXT YES_LABEL NO_LABEL [defaultno] [timeout_s]   (0 = yes; 1 = no/back; 5 = timeout)
ui_yesno() {
  local title=$1 text=$2 yes=$3 no=$4 dno=${5:-} tmo=${6:-} rc
  if (( UI_GUI )); then
    _zen --question --title="$title" --text="$(_gtxt "$text")" --ok-label="$yes" --cancel-label="$no" \
         --width=640 ${dno:+--default-cancel} ${tmo:+--timeout="$tmo"}; rc=$?
  else
    dialog --colors --title "$title" --yes-label "$yes" --no-label "$no" ${dno:+--defaultno} ${tmo:+--timeout "$tmo"} \
           --yesno "$text" 0 0 >/dev/tty; rc=$?
    (( rc == 255 )) && [[ -n $tmo ]] && rc=5    # dialog: 255 = Esc or timeout
  fi
  return $rc
}

ui_msg() {   # ui_msg TITLE TEXT
  if (( UI_GUI )); then _zen --info --title="$1" --text="$(_gtxt "$2")" --width=600
  else dialog --colors --title "$1" --msgbox "$2" 0 0 >/dev/tty; fi
  return 0
}

ui_text() {   # ui_text TITLE FILE: a scrollable text (arrows, PgUp/PgDn, or touch / wheel in windows)
  # 0 = Refresh pressed (windows only: their text view always has two buttons, so the second one refreshes), 1 = Hide
  if (( UI_GUI )); then
    _zen --text-info --title="$1" --filename="$2" --width=980 --height=640 --ok-label="Refresh" --cancel-label="Hide log" --font="monospace 9"
  else dialog --title "$1" --exit-label "Hide log" --textbox "$2" 0 0 >/dev/tty; return 1; fi
}

ui_input() {   # ui_input TITLE TEXT DEFAULT [BACK_LABEL]   -> prints the text
  if (( UI_GUI )); then
    _zen --entry --title="$1" --text="$(_gtxt "$2")" --entry-text="$3" --ok-label="OK" --cancel-label="${4:-Back}" --width=600
  else _dlg --title "$1" --ok-label "OK" --cancel-label "${4:-Back}" --inputbox "$2" 0 0 "$3"; fi
}

ui_secret() {   # ui_secret TITLE TEXT [BACK_LABEL]   -> prints the typed secret
  if (( UI_GUI )); then
    _zen --entry --hide-text --title="$1" --text="$(_gtxt "$2")" --ok-label="OK" --cancel-label="${3:-Back}" --width=600
  else _dlg --title "$1" --ok-label "OK" --cancel-label "${3:-Back}" --insecure --passwordbox "$2" 0 0; fi
}
# ═══════════════════════════════════════════════════════════════════════════════

msg() { ui_msg "Arch Linux installer" "$1"; }
gib() { awk -v b="$1" 'BEGIN{printf "%.1f", b/1073741824}'; }
align_up() { echo $(( ($1 + MiB - 1) / MiB * MiB )); }

pick() {  # pick "Title" "data" ARRAYNAME: check list; Back keeps the old selection
  local title=$1 data=$2; local -n S=$3
  local -a args=(); local k d s out
  while IFS='|' read -r k d s; do [[ -n $k ]] && args+=("$k" "$d" "${S[$k]}"); done <<<"$data"
  out=$(ui_check "$title" "Tick what you want." "Back" "${args[@]}") || return 0
  while IFS='|' read -r k d s; do [[ -n $k ]] && S[$k]=off; done <<<"$data"
  while read -r k; do [[ -n $k ]] && S[$k]=on; done <<<"$out"
}

# ── approximate disk space: the package menus show each package's size (with the dependencies it pulls in beyond
# the base system), the total of the menu, of the whole install and with archpost.sh's steps after the first login,
# and warn when the Arch partition is too small. Sizes come from pacman's database (a separate copy, with [multilib]).
# ── progress for waits: a bar with the step and a time estimate (windows: zenity --progress; text: one line) ──
PROG_FD="" PROG_T0=0 PROG_N=0
prog_begin() {   # prog_begin TITLE STEPS
  PROG_N=$2 PROG_T0=$(date +%s) PROG_FD=""
  if (( UI_GUI )); then
    exec {PROG_FD}> >(zenity --progress --title="$1" --text="$1" --percentage=0 --auto-close --no-cancel --width=640 >/dev/null 2>&1)
  else { printf '%s\n' "$1" >/dev/tty; } 2>/dev/null || true; fi
}
prog_step() {    # prog_step DONE TEXT
  local d=$1 el eta="" pct bar
  (( PROG_N > 0 )) || return 0
  pct=$(( d * 100 / PROG_N )); (( pct > 99 )) && pct=99       # 100 closes the window: prog_end does that
  el=$(( $(date +%s) - PROG_T0 ))
  (( d > 0 && d < PROG_N )) && eta=" · about $(( el * (PROG_N - d) / d + 1 )) s left"
  if [[ -n $PROG_FD ]]; then printf '%d\n# %s  (%d/%d%s)\n' "$pct" "$2" "$d" "$PROG_N" "$eta" >&"$PROG_FD" 2>/dev/null || true
  else
    bar=$(printf '%*s' $(( pct * 30 / 100 )) '' | tr ' ' '#')
    { printf '\r  [%-30s] %3d%%  %s%s\033[K' "$bar" "$pct" "$2" "$eta" >/dev/tty; } 2>/dev/null || true
  fi
}
prog_end() {
  if [[ -n $PROG_FD ]]; then printf '100\n' >&"$PROG_FD" 2>/dev/null; exec {PROG_FD}>&-; PROG_FD=""
  else { printf '\n' >/dev/tty; } 2>/dev/null || true; fi
}
prog_wait() {    # prog_wait SECONDS TITLE CMD...: SECONDS > 0 = known length (a Bluetooth search): countdown;
  # 0 = unknown (a download): the bar fills slowly and shows the seconds so far
  local n=$1 t=$2 i=0 pid; shift 2
  "$@" >/dev/null 2>&1 & pid=$!
  if (( n > 0 )); then
    prog_begin "$t" "$n"
    for (( i = 0; i < n; i++ )); do kill -0 "$pid" 2>/dev/null || break; prog_step "$i" "$t"; sleep 1; done
  else
    prog_begin "$t" 100
    while kill -0 "$pid" 2>/dev/null; do
      PROG_T0=$(date +%s)                                        # no estimate for an unknown length
      prog_step $(( i < 90 ? i : 90 )) "$t: ${i} s so far"; sleep 1; i=$((i + 1))
    done
  fi
  wait "$pid" 2>/dev/null; prog_end
}

POST_GB=45                # rough space of archpost.sh's default steps (drivers, Caelestia, Ollama + models, containers,
                          # themes, builds); from about 25 GB (no local AI) to 70 GB (AMD ROCm + big models)
SPACE_RESERVE_GB=10       # kept free on top: snapshots, logs, updates
declare -A PKG_MB=() REPO_PKG=() AUR_MB=([caelestia-cli]=900)
PKGDB="" BASE_MB=0; declare -a BASE_RES=()
_pm() { pacman --config "$PKGDB/pacman.conf" --dbpath "$PKGDB" "$@"; }
pkgdb_prep() {   # once: a pacman database as if the disk were empty (so dependencies count), with [multilib]
  [[ -n $PKGDB ]] && return 0
  local p
  PKGDB=$(mktemp -d); mkdir -p "$PKGDB/local"; echo 9 > "$PKGDB/local/ALPM_DB_VERSION"
  sed '/^#\[multilib\]/,/^#Include/ s/^#//' /etc/pacman.conf > "$PKGDB/pacman.conf"
  prog_begin "Reading package sizes (once)" 3
  prog_step 0 "Downloading the package lists (with multilib)"
  _pm -Sy --logfile /dev/null >/dev/null 2>&1 || { rm -rf "$PKGDB/sync"; ln -s /var/lib/pacman/sync "$PKGDB/sync"; }
  prog_step 1 "Listing the packages"
  while read -r p; do REPO_PKG[$p]=1; done < <(_pm -Slq 2>/dev/null)
  prog_step 2 "Measuring the base system"
  mapfile -t BASE_RES < <(res_names $BASE_PKGS)
  BASE_MB=$(names_mb "${BASE_RES[@]}")
  prog_end
}
res_names() {   # res_names PKG...: repo/name of the packages plus every dependency (repo packages only)
  local p; local -a r=()
  for p; do [[ -n ${REPO_PKG[$p]:-} ]] && r+=("$p"); done
  ((${#r[@]})) || return 0
  _pm -Sp --print-format '%r/%n' "${r[@]}" 2>/dev/null | grep / || true
}
names_mb() {    # names_mb repo/name...: installed size + the download pacman keeps in its cache, in MB
  (($#)) || { echo 0; return; }
  LC_ALL=C _pm -Si "$@" 2>/dev/null | awk -F': *' '/^(Download|Installed) Size/ {
      split($2, a, " "); v = a[1]; u = a[2]
      s += (u == "GiB") ? v * 1024 : (u == "KiB") ? v / 1024 : (u == "B") ? v / 1048576 : v
    } END { printf "%d", s + 0.5 }'
}
pkg_mb_calc() {  # one package with the dependencies the base system does not already have; AUR: estimate
  local p=$1
  if [[ -z ${REPO_PKG[$p]:-} ]]; then echo "${AUR_MB[$p]:-300}"; return; fi
  names_mb $(res_names "$p" | grep -vxF -f <(printf '%s\n' "${BASE_RES[@]}") || true)
}
size_prep_pkgs() {
  local p i=0; local -a todo=()
  pkgdb_prep
  for p; do [[ -n ${PKG_MB[$p]:-} ]] || todo+=("$p"); done
  ((${#todo[@]})) || return 0
  prog_begin "Measuring the packages of this menu" "${#todo[@]}"
  for p in "${todo[@]}"; do prog_step "$i" "$p"; PKG_MB[$p]=$(pkg_mb_calc "$p" 2>/dev/null || echo -1); i=$((i + 1)); done
  prog_end
}
pkg_size() { echo "${PKG_MB[$1]:-0}"; }
install_mb() {   # install_mb PKG...: base system + these packages, shared dependencies counted once
  local p a=0; local -a r=()
  for p; do [[ -n ${REPO_PKG[$p]:-} ]] && r+=("$p") || a=$(( a + ${AUR_MB[$p]:-300} )); done
  echo $(( $(names_mb $( { printf '%s\n' "${BASE_RES[@]}"; res_names "${r[@]}"; } | sort -u)) + a ))
}
target_gib() { [[ -n $MODE ]] && echo "$ARCH_GIB" || echo 0; }
space_lines() {  # space_lines INSTALL_MB: the install + archpost totals against the Arch partition; 1 = too small
  local i=$1 all t rc=0
  all=$(( i + POST_GB * 1024 )); t=$(target_gib)
  echo "Whole install: about $(fmt_mb "$i") (base system included) · with archpost.sh's default steps after the first login: about $(fmt_mb "$all")"
  if (( t == 0 )); then echo "Choose the disk (entry 1) to check whether it fits."; return 0; fi
  echo "Arch partition: $t GiB"
  if (( i > (t - SPACE_RESERVE_GB) * 1024 )); then
    echo "\Z1\ZbWARNING: the Arch partition is too small for these packages (keep $SPACE_RESERVE_GB GB free for snapshots and updates).\Zn"; rc=1
  elif (( all > (t - SPACE_RESERVE_GB) * 1024 )); then
    echo "\Z1\ZbWARNING: the packages fit, but archpost.sh's steps after the first login need about $POST_GB GB more: choose a bigger Arch partition, or fewer archpost.sh steps later.\Zn"; rc=1
  fi
  return $rc
}
PKG_MENU_TAGS=""        # the tags of the package menu that is open (its ticks replace PSEL's in the totals)
pkgs_sum() {     # UI_SUMFN of the package menus
  local k; local -a all=()
  for k in "${!PSEL[@]}"; do [[ ${PSEL[$k]} == on && " $PKG_MENU_TAGS " != *" $k "* ]] && all+=("$k"); done
  all+=($2)
  echo "Ticked in this menu: about $(fmt_mb "$1") (each package with what it pulls in)"
  space_lines "$(install_mb "${all[@]}")"
}

psel_on() { local k; for k in "${!PSEL[@]}"; do [[ ${PSEL[$k]} == on ]] && echo "$k"; done; return 0; }
pkgs_note() { [[ -n $PKGDB ]] && echo ", about $(fmt_mb "$(install_mb $(psel_on))") with the base system"; return 0; }   # after the first package menu
# ── Bluetooth keyboard / mouse: paired here, in the live system, and copied into the new system, so it works at the
# login screen of the first boot. The pairing keys belong to this computer's Bluetooth adapter, so they stay valid.
# The ISO has no bluez: it is downloaded into the live system's RAM (needs the internet, which the install needs anyway).
# ── automatic Bluetooth at the start, no dialogs: the adapter goes on, visible as "archiso" and pairable, and it keeps
# searching in the background while you answer the menus. Any keyboard, mouse or game pad in pairing mode pairs,
# is trusted and connects by itself ("Just Works": this side asks nothing, so no passkey is needed), so a PC without
# any other input can be controlled once its Bluetooth keyboard is in pairing mode. Skips itself without an adapter.
# ARCH_NOBT=1 switches it off. Log: /tmp/archinstall-bt-auto.log. Menu entry 7 (manual pairing) pauses it.
BT_AUTO_PID="" BT_AUTO_LOG=/tmp/archinstall-bt-auto.log BT_MANUAL=/tmp/archinstall-bt.manual
bt_auto_start() {
  [[ ${ARCH_NOBT:-0} == 1 ]] && return 0
  compgen -G '/sys/class/bluetooth/hci*' >/dev/null || return 0
  ( bt_auto_loop ) >>"$BT_AUTO_LOG" 2>&1 </dev/null &
  BT_AUTO_PID=$!
}
bt_auto_stop() {
  [[ -n $BT_AUTO_PID ]] || return 0
  kill "$BT_AUTO_PID" 2>/dev/null; pkill -f 'archinstall-bt-auto.session' 2>/dev/null; BT_AUTO_PID=""
  bluetoothctl scan off >/dev/null 2>&1 || true
}
bt_auto_loop() {
  local fifo fd mac name info i now; local -A last=()
  echo "$(date +%T) automatic Bluetooth: start"
  for i in $(seq 1 30); do                                    # the pacman lock: another download may be running
    command -v bluetoothctl >/dev/null && break
    [[ -e /var/lib/pacman/db.lck ]] && { sleep 2; continue; }
    pacman -S --needed --noconfirm bluez bluez-utils && break; sleep 3
  done
  command -v bluetoothctl >/dev/null || { echo "bluez not available: stop"; exit 0; }
  rfkill unblock bluetooth 2>/dev/null || true
  systemctl start bluetooth || { echo "the Bluetooth service does not start: stop"; exit 0; }
  sleep 1
  bluetoothctl power on || { echo "adapter does not power on: stop"; exit 0; }
  bluetoothctl pairable on; bluetoothctl discoverable-timeout 0; bluetoothctl discoverable on
  fifo=$(mktemp -u); mkfifo "$fifo"
  script -qfc bluetoothctl /tmp/archinstall-bt-auto.session <"$fifo" >/dev/null 2>&1 &
  exec {fd}>"$fifo"
  printf '%s\n' "agent NoInputNoOutput" "default-agent" "scan on" >&"$fd"
  trap 'printf "%s\n" "scan off" quit >&'"$fd"' 2>/dev/null; rm -f '"$fifo"'; exit 0' TERM INT
  while true; do
    sleep 3
    if [[ -e $BT_MANUAL ]]; then continue; fi                 # menu entry 7 is pairing by hand
    now=$(date +%s)
    while read -r _ mac name; do
      [[ $mac =~ ^([0-9A-F]{2}:){5}[0-9A-F]{2}$ ]] || continue
      info=$(bluetoothctl info "$mac" 2>/dev/null)
      grep -qE 'Icon: input-(keyboard|mouse|gaming|tablet)' <<<"$info" || continue
      (( now - ${last[$mac]:-0} >= 20 )) || continue          # one attempt per device every 20 s
      if ! grep -q 'Paired: yes' <<<"$info"; then
        echo "$(date +%T) pairing $name ($mac)"; printf 'pair %s\n' "$mac" >&"$fd"; last[$mac]=$now
      elif ! grep -q 'Trusted: yes' <<<"$info"; then
        echo "$(date +%T) trusting $name"; printf 'trust %s\n' "$mac" >&"$fd"
      elif ! grep -q 'Connected: yes' <<<"$info"; then
        echo "$(date +%T) connecting $name"; printf 'connect %s\n' "$mac" >&"$fd"; last[$mac]=$now
      fi
    done < <(bluetoothctl devices 2>/dev/null)
    printf 'scan on\n' >&"$fd" 2>/dev/null || true             # scans end by themselves after a while
  done
}
bt_paired_list() {   # "MAC name" of every device paired in the live system (automatically or in entry 7)
  command -v bluetoothctl >/dev/null || return 0
  systemctl is-active -q bluetooth || return 0
  bluetoothctl devices Paired 2>/dev/null | awk '$1 == "Device" { $1 = ""; sub(/^ /, ""); print }'
}

BT_PAIRED=()                  # "MAC name" of the devices paired here
bt_live() {
  command -v bluetoothctl >/dev/null || prog_wait 0 "Downloading the Bluetooth tools (bluez) into RAM" pacman -S --needed --noconfirm bluez bluez-utils
  command -v bluetoothctl >/dev/null \
    || { msg "The Bluetooth tools (bluez) could not be downloaded. Check the internet connection."; return 1; }
  rfkill unblock bluetooth 2>/dev/null || true
  systemctl start bluetooth 2>/dev/null || { msg "The Bluetooth service does not start: no Bluetooth adapter?"; return 1; }
  sleep 1
  bluetoothctl power on >/dev/null 2>&1 || { msg "No Bluetooth adapter found (or it is switched off in the firmware settings)."; return 1; }
  bluetoothctl pairable on >/dev/null 2>&1 || true
  bluetoothctl discoverable-timeout 0 >/dev/null 2>&1 || true
  bluetoothctl discoverable on >/dev/null 2>&1 || true      # visible as "archiso" while the installer runs
}
bt_wait_box() {   # a message that does not wait for OK (the keyboard being paired cannot press it); prints a PID to kill
  if (( UI_GUI )); then zenity --info --title="$1" --text="$(_gtxt "$2")" --width=600 --no-wrap >/dev/null 2>&1 & echo $!
  else dialog --colors --title "$1" --infobox "$2" 0 0 >/dev/tty; echo 0; fi
}
BT_LOG=/tmp/archinstall-bt.log
bt_is()   { bluetoothctl info "$1" 2>/dev/null | grep -q "^\s*$2: yes"; }       # bt_is MAC Paired|Trusted|Connected
bt_clean() { sed -E 's/\x1b\[[0-9;?]*[A-Za-z]//g; s/\r//g; s/\x01|\x02//g' "$BT_LOG" 2>/dev/null; }
bt_tail() { bt_clean | grep -vE '^\s*$|^\[bluetooth\]# *$' | grep -iE 'pair|connect|fail|error|passkey|trust|authent|not available|refused|timeout|br-connection' | tail -n 6; }
bt_wait() {   # bt_wait SECONDS REGEX: until the log shows REGEX (0) or the time is up (1)
  local i; for (( i = 0; i < $1 * 2; i++ )); do bt_clean | grep -qE "$2" && return 0; sleep 0.5; done; return 1
}
bt_session() {   # bt_session MAC NAME: one bluetoothctl session (its agent stays registered from pairing to connecting),
  # on a pseudo terminal so its output reaches the log at once (into a plain file it is buffered until it exits,
  # and the passkey a keyboard needs would only appear after the pairing had timed out)
  local mac=$1 name=$2 fifo fd pid pk box=0 said=""
  fifo=$(mktemp -u); mkfifo "$fifo"; : > "$BT_LOG"
  script -qfc bluetoothctl "$BT_LOG" <"$fifo" >/dev/null 2>&1 & pid=$!
  exec {fd}>"$fifo"
  bt_send() { printf '%s\n' "$1" >&"$fd"; sleep 0.3; }
  bt_send "agent KeyboardDisplay"; bt_send "default-agent"
  if ! bt_is "$mac" Paired; then
    bt_send "pair $mac"
    # a keyboard shows a passkey to type on it; some devices ask to confirm a number; others just pair
    if bt_wait 20 'Passkey: ?[0-9]{6}|Confirm passkey|Pairing successful|Failed to pair|AuthenticationFailed|not available'; then
      pk=$(bt_clean | grep -oE 'Passkey:? ?[0-9]{6}' | grep -oE '[0-9]{6}' | tail -n1)
      if bt_clean | grep -q 'Confirm passkey'; then bt_send yes; said="confirmed the number $pk"; fi
      if [[ -n $pk && -z $said ]]; then
        box=$(bt_wait_box "Bluetooth pairing" "On the Bluetooth keyboard $name, type\n\n        $pk\n\nand press Enter (on that keyboard). Waiting up to a minute ...")
      else
        box=$(bt_wait_box "Bluetooth pairing" "Pairing with $name ...")
      fi
      bt_wait 60 'Pairing successful|Failed to pair|AuthenticationFailed|AuthenticationCanceled|AuthenticationTimeout' || true
      (( box > 0 )) && kill "$box" 2>/dev/null
    fi
  fi
  if bt_is "$mac" Paired; then
    bt_send "trust $mac"                                   # trusted: it reconnects by itself at every boot
    if bt_is "$mac" Connected; then :
    elif bluetoothctl info "$mac" 2>/dev/null | grep -q 'Icon: phone'; then
      # a phone used as keyboard / mouse (an app in HID mode) connects by itself: the computer connecting to it
      # only reaches its audio / HID services and is refused ("Connection refused (111)", "br-connection-create-socket")
      bt_send "discoverable on"
      local box2; box2=$(bt_wait_box "Bluetooth: phone as keyboard / mouse" "Now, in the keyboard / mouse app on $name, choose this computer (\"archiso\") and connect.\n\nIf the app shows an error (e.g. \"input mode is not responding\"), switch airplane mode on and off on the phone, or restart it, then connect again.\n\nWaiting up to 90 seconds ...")
      bt_wait 90 "Device $mac Connected: yes|BREDR $mac Connected: yes" || true
      (( box2 > 0 )) && kill "$box2" 2>/dev/null
    else
      bt_send "connect $mac"; bt_wait 20 'Connection successful|Failed to connect|br-connection' || true
    fi
    # a connection request from the device itself may need an answer
    bt_clean | grep -qE 'Authorize service.*\(yes/no\)' && bt_send yes
    sleep 2
  fi
  bt_send quit; exec {fd}>&-; rm -f "$fifo"
  wait "$pid" 2>/dev/null || true
}
bt_note() { ui_yesno "Bluetooth" "$1" "OK" "Show log" || bt_show_log; }   # a result, with a button for the whole log
bt_show_log() {   # everything about Bluetooth in one scrollable view: bluetoothctl session, the service's journal, devices
  local f=/tmp/archinstall-bt-view.log mac
  while true; do
  { echo "══ Bluetooth log · $(date '+%H:%M:%S') ══"
    echo; echo "── adapter ──"; bluetoothctl show 2>/dev/null | grep -E 'Controller|Name:|Powered|Discoverable|Pairable' || echo "(no adapter / service not running)"
    echo; echo "── devices ──"
    while read -r _ mac _; do
      [[ $mac =~ ^([0-9A-F]{2}:){5}[0-9A-F]{2}$ ]] || continue
      bluetoothctl info "$mac" 2>/dev/null | grep -E '^Device|Name:|Icon:|Paired:|Bonded:|Trusted:|Connected:' | sed 's/^\s*/  /'
    done < <(bluetoothctl devices 2>/dev/null)
    echo; echo "── last pairing session (bluetoothctl, $BT_LOG) ──"
    if [[ -s $BT_LOG ]]; then bt_clean | grep -vE '^\s*$|^\[bluetooth\]# *$' | tail -n 200; else echo "(no pairing attempt yet)"; fi
    echo; echo "── automatic pairing ($BT_AUTO_LOG) ──"
    if [[ -s $BT_AUTO_LOG ]]; then tail -n 60 "$BT_AUTO_LOG"; else echo "(not running: no adapter, or ARCH_NOBT=1)"; fi
    echo; echo "── bluetooth service (journal) ──"
    journalctl -b -u bluetooth --no-pager -o short-monotonic 2>/dev/null | tail -n 150 || true
    echo; echo "── kernel (btusb, firmware) ──"
    dmesg 2>/dev/null | grep -iE 'bluetooth|btusb|btintel|btrtl|btmtk|hci' | tail -n 60 || true
  } > "$f" 2>&1
  ui_text "Bluetooth log (scroll; the newest lines are at the end of each part)" "$f" || break
  done
}
bt_pair() {   # main menu entry: pauses the automatic pairing while it runs
  touch "$BT_MANUAL"; bt_pair_manual; local rc=$?; rm -f "$BT_MANUAL"; return $rc
}
bt_pair_manual() {   # search, pick, pair (passkey shown), trust, connect
  local c mac name kind; local -a devs=()
  bt_live || return 0
  ui_msg "Bluetooth keyboard / mouse" "Put the keyboard or mouse into pairing mode now (usually: hold its Bluetooth / connect key until the light blinks fast).\n\nAfter OK the computer searches for 15 seconds."
  while true; do
    prog_wait 15 "Searching for Bluetooth devices" bluetoothctl --timeout 15 scan on
    devs=(); local -a other=(); local info kind st
    while read -r _ mac name; do
      [[ $mac =~ ^([0-9A-F]{2}:){5}[0-9A-F]{2}$ ]] || continue
      [[ -n $name && $name != "${mac//:/-}" ]] || continue          # unnamed devices: rarely a keyboard
      info=$(bluetoothctl info "$mac" 2>/dev/null)
      kind=$(sed -n 's/^\s*Icon: //p' <<<"$info"); kind=${kind#input-}; kind=${kind:-device}
      # "Connected" without "Paired" is only a short link (a phone or the scan reading the device's name), no pairing
      st=""; grep -q 'Paired: yes' <<<"$info" && st="paired"
      [[ -n $st ]] && grep -q 'Connected: yes' <<<"$info" && st+=", connected"
      if [[ $kind =~ ^(keyboard|mouse|gaming|tablet)$ ]]; then devs+=("$mac" "$name  [$kind${st:+, $st}]")
      else other+=("$mac" "$name  [$kind${st:+, $st}]"); fi
    done < <(bluetoothctl devices 2>/dev/null)
    devs+=("${other[@]}")                                         # keyboards and mice first
    c=$(ui_menu "Bluetooth keyboard / mouse" "Pick the device (search again if it is missing):" "Back" "" "${devs[@]}" rescan "Search again" log "Show the Bluetooth log") || return 0
    [[ $c == rescan ]] && continue
    [[ $c == log ]] && { bt_show_log; continue; }
    break
  done
  mac=$c; name=$(bluetoothctl info "$mac" 2>/dev/null | sed -n 's/^\s*Name: //p'); name=${name:-$mac}
  kind=$(bluetoothctl info "$mac" 2>/dev/null | sed -n 's/^\s*Icon: //p')
  if [[ -n $kind && ! $kind =~ ^input- ]]; then
    ui_yesno "Bluetooth" "$name is a ${kind//-/ }, not a keyboard or mouse.\n\nThis entry is for an input device at the first login. A phone paired here is not needed: internet over the phone is set up in the new system (archpost.sh), and the ISO's own connection is already working.\n\nPair it anyway?" "Pair anyway" "Back" defaultno || return 0
  fi
  bt_session "$mac" "$name"
  if ! bt_is "$mac" Paired; then
    bt_note "Pairing with $name did not work.\n\nLast lines of bluetoothctl:\n$(bt_tail)\n\nPut it into pairing mode again and retry (entry 7)."
    return 0
  fi
  if ! bt_is "$mac" Connected; then
    # usually stale keys: the device forgot this computer (or paired with another system since) and refuses them
    if ui_yesno "Bluetooth" "$name is paired, but it did not connect.\n\nLast lines of bluetoothctl:\n$(bt_tail)\n\nForget it and pair again? (Put it into pairing mode first.)" "Pair again" "Keep it"; then
      bluetoothctl remove "$mac" >/dev/null 2>&1 || true
      bt_wait_box "Bluetooth" "Searching for $name (10 s) ..." >/dev/null
      bluetoothctl --timeout 10 scan on >/dev/null 2>&1 || true
      bt_session "$mac" "$name"
    fi
  fi
  if ! bt_is "$mac" Paired; then
    bt_note "Pairing with $name did not work.\n\nLast lines of bluetoothctl:\n$(bt_tail)\n\nRetry entry 7 with the device in pairing mode."
    return 0
  fi
  if ! bt_is "$mac" Connected; then
    [[ " ${BT_PAIRED[*]} " == *" $mac "* ]] || BT_PAIRED+=("$mac" "$name")
    SSEL[bluetooth]=on
    bt_note "$name is paired but not connected now. The pairing is copied into the new system anyway: press a key on it at the login screen, it may connect there.\n\nLast lines of bluetoothctl:\n$(bt_tail)"
    return 0
  fi
  [[ " ${BT_PAIRED[*]} " == *" $mac "* ]] || BT_PAIRED+=("$mac" "$name")
  SSEL[bluetooth]=on
  bt_note "$name is paired and trusted. It is copied into the new system, and the Bluetooth service starts at boot, so it works at the login screen.\n\nNote: if this computer also runs Windows (or another system) with the same device, pairing there again replaces the keys: then pair it again in Arch (bluetoothctl, or the Bluetooth step of archpost.sh)."
}
bt_menu_line() {
  local i n="" m l
  while read -r m l; do [[ -n $m ]] && n+="${n:+, }${l:-$m}"; done < <(bt_paired_list)
  [[ -z $n ]] && for (( i = 1; i < ${#BT_PAIRED[@]}; i += 2 )); do n+="${n:+, }${BT_PAIRED[$i]}"; done
  echo "${n:-none paired (optional: a Bluetooth keyboard / mouse for the first login)}"
}
bt_copy() {   # in the install: the pairings of the live system into the new one
  local d
  # everything paired in the live system: by hand (entry 7) or automatically
  compgen -G '/var/lib/bluetooth/*/[0-9A-F][0-9A-F]:*' >/dev/null || return 0
  install -d -m 700 /mnt/var/lib/bluetooth
  cp -a /var/lib/bluetooth/. /mnt/var/lib/bluetooth/
  # the adapter switches itself on at boot (bluez default; set in case an older main.conf says otherwise)
  [[ -f /mnt/etc/bluetooth/main.conf ]] && sed -i -E 's/^#?\s*AutoEnable\s*=.*/AutoEnable=true/' /mnt/etc/bluetooth/main.conf
  for d in /mnt/var/lib/bluetooth/*/; do echo "   Bluetooth pairings copied for adapter $(basename "$d")"; done
}

count_on() { local -n S=$1; local n=0 v; for v in "${S[@]}"; do [[ $v == on ]] && ((n++)); done; echo $n; }

ask_pass() {  # sets REPLY_PASS; 1 = Back
  local a b
  while true; do
    a=$(ui_secret "Password" "$1") || return 1
    b=$(ui_secret "Password" "Repeat the password") || continue
    if [[ -n $a && $a == "$b" ]]; then REPLY_PASS=$a; return 0; fi
    msg "The passwords are empty or do not match."
  done
}

# free blocks >= 64 MiB on a disk: "startB endB sizeB". Blank disk = one block. Non-GPT disks: none.
free_regions() {
  local d=$1 pt sz
  pt=$(lsblk -dno PTTYPE "$d")
  if [[ -z $pt ]]; then sz=$(blockdev --getsize64 "$d"); echo "$MiB $((sz-MiB)) $((sz-2*MiB))"; return 0; fi
  [[ $pt == gpt ]] || return 0
  parted -m -s "$d" unit B print free 2>/dev/null | awk -F: '$5 ~ /^free/ {
    gsub(/B/,"",$2); gsub(/B/,"",$3); gsub(/B/,"",$4); if ($4+0 >= 67108864) print $2, $3, $4 }'
}
largest_free() { free_regions "$1" | sort -k3,3nr | head -1; }

# Ask for the Arch root size (GiB); a 1 GiB EFI partition is added on top.
ask_size() {  # max default
  local v
  while true; do
    v=$(ui_input "Arch Linux size" "Size of the Arch Linux (btrfs root) partition in GiB: 16 to $1.\nA 1 GiB EFI (FAT32) partition is added.\nWhatever remains stays free." "$2") || return 1
    if [[ $v =~ ^[0-9]+$ ]] && (( v >= 16 && v <= $1 )); then echo "$v"; return 0; fi
    msg "Enter a whole number between 16 and $1."
  done
}

# minimal filesystem size in bytes (read-only probe); fails if unsupported or not clean
shrink_min() {
  local p=$1 fs out bc fb bs
  fs=$(lsblk -no FSTYPE "$p")
  case $fs in
    ntfs)
      out=$(ntfsresize --info --force --no-progress-bar "$p" 2>&1 | grep -oE 'resize at [0-9]+ bytes' | grep -oE '[0-9]+' | head -1) ;;
    ext2|ext3|ext4)
      bc=$(dumpe2fs -h "$p" 2>/dev/null | awk -F: '/^Block count/{gsub(/ /,"",$2);print $2}')
      fb=$(dumpe2fs -h "$p" 2>/dev/null | awk -F: '/^Free blocks/{gsub(/ /,"",$2);print $2}')
      bs=$(dumpe2fs -h "$p" 2>/dev/null | awk -F: '/^Block size/{gsub(/ /,"",$2);print $2}')
      [[ -n $bc && -n $fb && -n $bs ]] && out=$(( (bc - fb) * bs * 11 / 10 + 64 * MiB )) ;;
    btrfs)
      mkdir -p /tmp/probe; mount -o ro "$p" /tmp/probe 2>/dev/null || return 1
      out=$(btrfs inspect-internal min-dev-size /tmp/probe 2>/dev/null | awk '{print $1}')
      umount /tmp/probe ;;
    *) return 1 ;;
  esac
  [[ ${out:-} =~ ^[0-9]+$ ]] || return 1
  echo "$out"
}

pick_free() {  # disk
  local d=$1 reg largest max size
  reg=$(largest_free "$d")
  [[ -n $reg ]] || { msg "No usable free space (64 MiB or more) on $d, or the disk does not use a GPT partition table."; return 1; }
  largest=${reg##* }
  max=$(( (largest - 4 * MiB) / GiB - 1 ))
  (( max >= 16 )) || { msg "The largest free block is only $(gib "$largest") GiB.\nNeed at least 17 GiB (16 GiB Arch + 1 GiB EFI)."; return 1; }
  size=$(ask_size "$max" "$max") || return 1
  DISK=$d MODE=free ARCH_GIB=$size SHRINK_PART="" SHRINK_GIB=0
}

pick_shrink() {  # disk
  local d=$1 line name size fs lbl min psize max sz
  local -a f items=()
  [[ $(lsblk -dno PTTYPE "$d") == gpt ]] || { msg "Shrinking is only supported on GPT disks."; return 1; }
  while read -r line; do
    read -ra f <<<"$line"
    [[ ${f[-1]} == part ]] || continue
    fs=""; (( ${#f[@]} == 4 )) && fs=${f[2]}
    items+=("${f[0]}" "${f[1]}  ${fs:-unknown}  $(lsblk -no LABEL "${f[0]}")")
  done < <(lsblk -lnpo NAME,SIZE,FSTYPE,TYPE "$d")
  (( ${#items[@]} )) || { msg "No partitions on $d."; return 1; }
  while true; do
    name=$(ui_menu "Shrink which partition?" "The freed space will sit right after this partition.\nSupported: NTFS, ext2/3/4, btrfs.\n(Shrinking several partitions would scatter the free space, and Arch needs one contiguous block.)" \
      "Back" "" "${items[@]}") || return 1
    min=$(shrink_min "$name") || { msg "Cannot shrink $name: unsupported filesystem or it is not clean.\nFor Windows: shut down completely (no hibernation / Fast Startup), run chkdsk, then retry."; continue; }
    psize=$(blockdev --getsize64 "$name")
    max=$(( (psize - min - 512 * MiB) / GiB - 2 ))
    (( max >= 16 )) || { msg "$name can only free about $(( max + 2 )) GiB; Arch needs at least 18 GiB (16 + 1 EFI + 1 spare)."; continue; }
    while true; do
      sz=$(ask_size "$max" "$max") || continue 2
      ui_yesno "Confirm shrink plan" "$name will be shrunk by $((sz + 2)) GiB at install time\n(filesystem first, then partition). Nothing is changed until you start the installation.\n\nBack up important data first.\n\nUse this plan?" "Use it" "Back" defaultno && break 2
    done
  done
  DISK=$d MODE=shrink ARCH_GIB=$sz SHRINK_PART=$name SHRINK_GIB=$((sz + 2))
}


# Reuse the EFI + root partitions of an existing install (e.g. another Linux): only their CONTENT is wiped.
ESP_GUID=c12a7328-f81f-11d2-ba4b-00a0c93ec93b
part_items() {  # disk [exclude] -> fills PITEMS
  local d=$1 ex=${2:-} p tag
  PITEMS=()
  while read -r p; do
    [[ $p == "$ex" ]] && continue
    tag=""; [[ $(lsblk -dno PARTTYPE "$p") == "$ESP_GUID" ]] && tag="[EFI System]"
    PITEMS+=("$p" "$(lsblk -dno SIZE "$p")  $(lsblk -dno FSTYPE "$p")  $(lsblk -dno LABEL "$p")  $tag")
  done < <(lsblk -lnpo NAME,TYPE "$d" | awk '$2=="part"{print $1}')
}

pick_parts() {  # disk
  local d=$1 efi root esz rsz
  [[ $(lsblk -dno PTTYPE "$d") == gpt ]] || { msg "Reusing partitions needs a GPT disk."; return 1; }
  part_items "$d"
  (( ${#PITEMS[@]} >= 4 )) || { msg "Need at least two partitions on $d (an EFI and a root partition)."; return 1; }
  while true; do
    part_items "$d"
    efi=$(ui_menu "1/2  EFI partition to reuse" "Pick the EFI System Partition. Its CONTENT will be erased and re-formatted (FAT32)." \
      "Back" "" "${PITEMS[@]}") || return 1
    esz=$(blockdev --getsize64 "$efi")
    (( esz >= 100 * MiB )) || { msg "$efi is only $(( esz / MiB )) MiB; an EFI partition needs at least 100 MiB."; continue; }
    while true; do
      part_items "$d" "$efi"
      root=$(ui_menu "2/2  Root partition to reuse" "Pick the partition that holds the old system. Its CONTENT will be erased and re-formatted (btrfs)." \
        "Back" "" "${PITEMS[@]}") || continue 2
      rsz=$(blockdev --getsize64 "$root")
      (( rsz >= 16 * GiB )) || { msg "$root is only $(gib "$rsz") GiB; need at least 16 GiB."; continue; }
      ui_yesno "WARNING: DATA LOSS" "The content of these two partitions will be PERMANENTLY ERASED when you start the installation:\n\n$(lsblk -no NAME,SIZE,FSTYPE,LABEL "$efi" "$root")\n\nOther partitions are not touched.\nIf this EFI partition is shared with another OS (e.g. Windows), its boot files are erased too.\n\nUse these partitions?" "Erase them" "Back" defaultno && break 2
    done
  done
  DISK=$d MODE=parts EFI_PART=$efi ROOT_PART=$root ARCH_GIB=$(( rsz / GiB )) SHRINK_PART="" SHRINK_GIB=0
}

pick_wipe() {  # disk
  local d=$1 dsize max size
  dsize=$(blockdev --getsize64 "$d")
  max=$(( dsize / GiB - 2 ))
  (( max >= 16 )) || { msg "$d is too small (need at least 18 GiB)."; return 1; }
  while true; do
    ui_yesno "WARNING: DATA LOSS" "\Z1\ZbALL DATA ON $d WILL BE PERMANENTLY ERASED\Zn when you start the installation.\n\n$(lsblk -no NAME,SIZE,FSTYPE,LABEL "$d" | head -12)\n\nChoose this option?" "Erase it" "Back" defaultno || return 1
    size=$(ask_size "$max" "$max") && break
  done
  DISK=$d MODE=wipe ARCH_GIB=$size SHRINK_PART="" SHRINK_GIB=0
}

choose_mode() {  # disk; 0 = a plan was set, 1 = Back
  local d=$1 reg largest m
  reg=$(largest_free "$d"); largest=${reg##* }
  while true; do
  m=$(ui_menu "Install target: $d" "$(lsblk -o NAME,SIZE,FSTYPE,LABEL "$d")

Largest free block: $( [[ -n $reg ]] && echo "$(gib "$largest") GiB" || echo none )

Nothing is changed until you start the installation." "Back" "${m:-}" \
    free   "1. Use free space (existing partitions untouched)" \
    shrink "2. Shrink one partition to make room" \
    parts  "3. Wipe partitions: reuse an existing EFI + root (e.g. old Linux)" \
    wipe   "4. ERASE the whole disk") || return 1
  case $m in
    free)   pick_free "$d"   && return 0 ;;
    shrink) pick_shrink "$d" && return 0 ;;
    parts)  pick_parts "$d"  && return 0 ;;
    wipe)   pick_wipe "$d"   && return 0 ;;
  esac
  done
}

choose_disk() {
  local -a items=(); local n s m pt fr
  while read -r n s m; do
    [[ $LIVE_DISKS == *" $n "* ]] && continue      # the live USB / Ventoy stick / the stick this script runs from
    pt=$(lsblk -dno PTTYPE "$n"); fr=$(largest_free "$n" | awk '{print $3}')
    items+=("$n" "$s  ${m:-disk}  [${pt:-no table}]  free: $( [[ -n $fr ]] && echo "$(gib "$fr") GiB" || echo none )")
  done < <(lsblk -dpno NAME,SIZE,MODEL -e7,11)
  (( ${#items[@]} )) || { msg "No installable disks found."; return 0; }
  local d=""
  while true; do
    d=$(ui_menu "Select disk" "Disk, size, model, partition table, largest free block.\n(The live USB is hidden.)" "Back" "${d:-${DISK:-}}" "${items[@]}") || return 0
    choose_mode "$d" && return 0
  done
}

disk_plan() {
  case $MODE in
    free)   echo "$DISK: use free space, Arch ${ARCH_GIB} GiB" ;;
    shrink) echo "$DISK: shrink $SHRINK_PART by ${SHRINK_GIB} GiB, Arch ${ARCH_GIB} GiB" ;;
    parts)  echo "$DISK: wipe + reuse EFI $EFI_PART and root $ROOT_PART" ;;
    wipe)   echo "$DISK: ERASE disk, Arch ${ARCH_GIB} GiB" ;;
    *)      echo "<not set>" ;;
  esac
}

edit_system() {
  local h=$HOST_NAME t=$TZ_NAME l=$LOCALE out err stage=1; local -a f
  while true; do
    if (( ! UI_GUI )); then
      out=$(_dlg --ok-label "OK" --cancel-label "Back" --title "System" --form "Edit values, TAB / up / down to move, ENTER = OK" 12 66 3 \
        "Hostname:" 1 1 "$h" 1 14 32 0 \
        "Timezone:" 2 1 "$t" 2 14 32 0 \
        "Locale:"   3 1 "$l" 3 14 32 0) || return 0
      mapfile -t f <<<"$out"; h=${f[0]:-} t=${f[1]:-} l=${f[2]:-}
    else
      case $stage in
        1) h=$(ui_input "System 1/3" "Hostname:" "$h") || return 0; stage=2; continue ;;
        2) t=$(ui_input "System 2/3" "Timezone (Region/City, e.g. Europe/Berlin):" "$t") || { stage=1; continue; }; stage=3; continue ;;
        3) l=$(ui_input "System 3/3" "Locale (e.g. en_US.UTF-8):" "$l") || { stage=2; continue; } ;;
      esac
    fi
    err=""
    [[ $h =~ ^[a-zA-Z0-9]([a-zA-Z0-9-]{0,62})$ ]] || err+="Invalid hostname (letters, digits, -).\n"
    [[ -f /usr/share/zoneinfo/$t && $t != *..* ]] || err+="Unknown timezone (use Region/City, e.g. Europe/Berlin).\n"
    grep -q "^#\?${l//./\\.} UTF-8" /etc/locale.gen || err+="Unknown locale (e.g. en_US.UTF-8).\n"
    [[ -z $err ]] && { HOST_NAME=$h TZ_NAME=$t LOCALE=$l HOST_SET=1; return 0; }
    msg "$err"; stage=1
  done
}

edit_user() {
  local u=$USERNAME up r stage=1
  while true; do
    case $stage in
      1) u=$(ui_input "User" "Username (lowercase):" "$u") || return 0
         if [[ $u =~ ^[a-z_][a-z0-9_-]{0,31}$ ]]; then stage=2; else msg "Invalid username (lowercase letters, digits, _ and -)."; fi ;;
      2) ask_pass "Password for $u" && { up=$REPLY_PASS; stage=3; } || stage=1 ;;
      3) r=$(ui_menu "Root password" "Root account password:" "Back" "" \
             same "Same as $u's password" separate "A separate root password") || { stage=2; continue; }
         if [[ $r == same ]]; then ROOTPASS=$up; break; fi
         stage=4 ;;
      4) ask_pass "Root password" && { ROOTPASS=$REPLY_PASS; break; } || stage=3 ;;
    esac
  done
  USERNAME=$u USERPASS=$up PASS_OK=1
}

menu_packages() {
  local sel=${PKG_CATS[0]} c
  while true; do
    local -a items=(); local n tot
    for c in "${PKG_CATS[@]}"; do
      n=0; tot=0; local k d s
      while IFS='|' read -r k d s; do [[ -n $k ]] || continue; ((tot++)); [[ ${PSEL[$k]} == on ]] && ((n++)); done <<<"${CAT_PKGS[$c]}"
      items+=("$c" "${CAT_TITLE[$c]}  ($n/$tot)")
    done
    sel=$(ui_menu "Packages" "Pick a category:" "Back" "$sel" "${items[@]}") || return 0
    PKG_MENU_TAGS=$(cut -d'|' -f1 <<<"${CAT_PKGS[$sel]}" | tr '\n' ' ')
    size_prep_pkgs $PKG_MENU_TAGS
    UI_SIZEFN=pkg_size UI_SUMFN=pkgs_sum pick "${CAT_TITLE[$sel]}" "${CAT_PKGS[$sel]}" PSEL
  done
}

main_menu() {
  local sel=disk
  while true; do
    sel=$(UI_EXTRA="Review and INSTALL|go" ui_menu "Arch Linux Installer ($VERSION)" "Go through each entry, then choose Install." "Quit" "$sel" \
      disk "1. Disk/space : $(disk_plan)" \
      sys  "2. System     : $HOST_NAME | $TZ_NAME | $LOCALE" \
      user "3. User       : ${USERNAME:-<not set>}" \
      pkgs "4. Packages   : $(count_on PSEL) selected$(pkgs_note)" \
      svcs "5. Services   : $(count_on SSEL) to enable" \
      opts "6. Options    : $(count_on OSEL) active" \
      bt   "7. Bluetooth  : $(bt_menu_line)" \
      go   ">> Review and INSTALL") || {
        if ui_yesno "Quit" "Quit the installer?" "Quit" "Back" defaultno; then (( UI_GUI )) && : > "$GUI_QUIT"; exit 0; fi
        sel=disk; continue; }
    case $sel in
      disk) choose_disk ;;
      sys)  edit_system ;;
      user) edit_user ;;
      pkgs) menu_packages ;;
      svcs) pick "Services to enable at boot" "$SVC_LIST" SSEL ;;
      opts) pick "Options" "$OPT_LIST" OSEL ;;
      bt)   bt_pair ;;
      go)   review && return 0 ;;
    esac
  done
}

parts_line() {
  if [[ $MODE == parts ]]; then echo "Reused: EFI $EFI_PART (FAT32) + root $ROOT_PART (btrfs zstd:1), content wiped"
  else echo "New partitions: 1 GiB EFI (FAT32) + ${ARCH_GIB} GiB btrfs (zstd:1)"; fi
}

review() {
  [[ -n $DISK && -n $MODE ]]          || { msg "Choose a disk and an install mode first (entry 1)."; return 1; }
  [[ -n $USERNAME && $PASS_OK == 1 ]] || { msg "Set a username and password first (entry 3)."; return 1; }
  if [[ ${OSEL[yay]} != on ]]; then
    local k aur=""
    for k in "${!PSEL[@]}"; do [[ ${PSEL[$k]} == on ]] && ! pacman -Si "$k" &>/dev/null && aur+=" $k"; done
    [[ -z $aur ]] || { OSEL[yay]=on; msg "These packages come from the AUR, so the yay option was switched on:\n$aur"; }
  fi
  if (( ! HOST_SET )); then   # optional: the suggestion stays with OK or Keep
    local h
    while true; do
      h=$(ui_input "Hostname (optional)" "The name of this computer on the network. Keep the suggestion or type another one (letters, digits, -):" "$HOST_NAME" "Keep") || h=$HOST_NAME
      [[ $h =~ ^[a-zA-Z0-9]([a-zA-Z0-9-]{0,62})$ ]] && break
      msg "Invalid hostname (letters, digits, -)."
    done
    HOST_NAME=$h HOST_SET=1
  fi
  local space; pkgdb_prep; space=$(space_lines "$(install_mb $(psel_on))") || true
  ui_yesno "Summary" "Target:   $(disk_plan)
Host:     $HOST_NAME   TZ: $TZ_NAME   Locale: $LOCALE
User:     $USERNAME
Packages: $(count_on PSEL)   Services: $(count_on SSEL)   Options: $(count_on OSEL)
Bluetooth: $( [[ -n $(bt_paired_list) ]] || (( ${#BT_PAIRED[@]} )) && echo "$(bt_menu_line) (copied into the new system)" || echo "service $( [[ ${SSEL[bluetooth]:-off} == on ]] && echo "on at boot" || echo "off" ), nothing paired" )
$( [[ ${OSEL[defer]} == on ]] && echo "After the first login: VMs, Docker, gaming, big GUI tools (option defer)" )

$(parts_line)
Subvolumes: @ @home @log @snapshots @pkg @docker @ollama @libvirt$( (( RAM_MB < 4096 )) && echo " @swap (swap file: low RAM)" )

Disk space (approximate):
$space

Continue?" "Continue" "Back" || return 1
  case $MODE in
    parts)
      ui_yesno "WARNING: DATA LOSS" "\Z1\ZbThe content of $EFI_PART and $ROOT_PART will be PERMANENTLY ERASED.\Zn

Other partitions on $DISK are not touched. Arch Linux is installed into these two partitions.

Erase them and install?" "Erase and install" "Back" defaultno ;;
    wipe)
      ui_yesno "WARNING: DATA LOSS" "\Z1\ZbALL DATA ON $DISK WILL BE PERMANENTLY ERASED.\Zn

$(lsblk -no NAME,SIZE,FSTYPE,LABEL "$DISK" | head -12)

Erase the disk and install Arch Linux?" "Erase and install" "Back" defaultno ;;
    shrink)
      ui_yesno "WARNING: RESIZING A PARTITION" "$SHRINK_PART will be shrunk by $SHRINK_GIB GiB (filesystem, then partition table), then Arch is installed in the freed space.

Resizing can destroy data if it is interrupted. Make sure you have a backup.

Proceed?" "Shrink and install" "Back" defaultno ;;
    free)
      ui_yesno "Partition table change" "Two new partitions will be added to the free space on $DISK. Existing partitions are not modified.

Proceed?" "Install" "Back" defaultno ;;
  esac
}

# ───────────────────────────── installation ───────────────────────────────────
# Every phase is a numbered STAGE. If a stage fails you get a menu: open a shell or opencode to fix the
# problem, then RETRY that stage (nothing before it is repeated), skip it, or abort.
# Values later stages need are saved with persist() and re-read after every stage.
VARS=/tmp/archinstall.vars
STAGE_NO=0 STAGE_TOTAL=12 CUR_STAGE=""
C_B=$'\e[1;36m' C_R=$'\e[1;31m' C_G=$'\e[1;32m' C_Y=$'\e[1;33m' C_0=$'\e[0m'
MNT_OPTS="noatime,compress=zstd:1,space_cache=v2"

persist() { local v; for v in "$@"; do printf '%s=%q\n' "$v" "${!v}" >> "$VARS"; done; }
fmt_t() { printf '%02d:%02d:%02d' $(( $1 / 3600 )) $(( $1 % 3600 / 60 )) $(( $1 % 60 )); }
find_part() { lsblk -lnpo NAME,PARTLABEL "$DISK" | awk -v l="$1" '$2==l{print $1}'; }

# unmount / swapoff / close device-mapper holders of a partition so it can be wiped
release_part() {
  local p=$1 h n
  while umount "$p" 2>/dev/null; do :; done
  swapoff "$p" 2>/dev/null || true
  for h in /sys/class/block/"${p##*/}"/holders/*; do
    [[ -e $h/dm/name ]] || continue
    n=$(<"$h/dm/name"); dmsetup remove --force "$n" 2>/dev/null || true
  done
}

# ── opencode (AI help during the install) ──
install_opencode() {
  export PATH="$HOME/.opencode/bin:$PATH"
  if command -v opencode >/dev/null; then echo "opencode already available: $(command -v opencode)"; return 0; fi
  # the live ISO keeps files in RAM (cowspace); give it room for the binary
  mount -o remount,size=1G /run/archiso/cowspace 2>/dev/null || true
  echo "Downloading opencode (https://github.com/anomalyco/opencode) ..."
  if ! curl -fsSL "$OPENCODE_INSTALL" | bash; then
    echo "Install script failed, trying the Arch repo package instead ..."
    pacman -S --needed --noconfirm opencode || true
  fi
  command -v opencode >/dev/null
}

# ── failure menu helpers ──
fix_shell() {
  cat >/dev/tty <<EOF

${C_Y}Shell: fix the problem, then type  exit  to come back to the installer menu.${C_0}
  The new system is mounted at /mnt  (enter it with:  arch-chroot /mnt )
  Log: $LOG      Failed stage: $CUR_STAGE
EOF
  PS1='(installer fix) \w # ' bash --noprofile --norc -i </dev/tty >/dev/tty 2>&1 || true
}

fix_opencode() {
  local oc
  export PATH="$HOME/.opencode/bin:$PATH"
  command -v opencode >/dev/null || install_opencode >/dev/tty 2>&1 || true
  oc=$(command -v opencode || true)
  [[ -n $oc ]] || { printf '%s\n' "opencode is not available (no network or no space)." >/dev/tty; return 0; }
  cat >/dev/tty <<EOF

${C_Y}opencode: log in to a provider first (type /connect). Suggested first message:${C_0}
  The Arch installer failed at stage "$CUR_STAGE". Read $LOG, find the cause and fix it.
  The target system is mounted at /mnt (use arch-chroot /mnt). Do not reformat anything.
Quit opencode to return to the installer menu.
EOF
  ( cd /tmp && "$oc" </dev/tty >/dev/tty 2>&1 ) || true
}

fail_menu() {  # returns 0 = retry, 1 = skip, 2 = abort
  local c
  printf '\n%s!!! STAGE FAILED: %s%s\n    Details are in the output above and in %s\n' "$C_R" "$CUR_STAGE" "$C_0" "$LOG" >/dev/tty
  while true; do
    printf '\n  [r] retry this stage   [s] shell   [o] opencode (AI help)   [k] skip stage   [a] abort\n  choose (Enter = retry): ' >/dev/tty
    read -r -n1 c </dev/tty || c=a
    echo >/dev/tty
    case ${c:-r} in
      r|R) return 0 ;;
      s|S) fix_shell ;;
      o|O) fix_opencode ;;
      k|K) return 1 ;;
      a|A) return 2 ;;
    esac
  done
}

# run_stage <function> "<title>"   (returns 1 only when the user aborts)
run_stage() {
  local fn=$1 title=$2 rc act
  STAGE_NO=$((STAGE_NO + 1)); CUR_STAGE=$title
  while true; do
    printf '\n%s══════════════════════════════════════════════════════════════════════\n' "$C_B"
    printf '  STAGE %d/%d: %s\n' "$STAGE_NO" "$STAGE_TOTAL" "$title"
    printf '══════════════════════════════════════════════════════════════════════%s\n' "$C_0"
    ( set -eEo pipefail; "$fn" ); rc=$?
    [[ -f $VARS ]] && source "$VARS"
    if (( rc == 0 )); then printf '%s✔ stage done: %s%s\n' "$C_G" "$title" "$C_0"; return 0; fi
    fail_menu; act=$?
    case $act in
      0) echo "Retrying stage: $title" ;;
      1) printf '%sSkipping stage: %s%s\n' "$C_Y" "$title" "$C_0"; return 0 ;;
      *) return 1 ;;
    esac
  done
}

# ── ntfsresize with a progress bar and ETA ──
draw_bar() {  # percent*100  elapsed_s
  local p100=$1 el=$2 w=32 f eta="--:--:--"
  f=$(( p100 * w / 10000 ))
  (( p100 >= 100 && el >= 2 )) && eta=$(fmt_t $(( el * (10000 - p100) / p100 )))
  printf '\r\033[K  ntfsresize [%s%s] %3d.%02d%%  elapsed %s  ETA %s' \
    "$(printf '%*s' "$f" '' | tr ' ' '#')" "$(printf '%*s' $(( w - f )) '' | tr ' ' '.')" \
    $(( p100 / 100 )) $(( p100 % 100 )) "$(fmt_t "$el")" "$eta" >/dev/tty
}

ntfs_resize_progress() {  # size_bytes partition
  local size=$1 part=$2 cmd chunk t0 now last=0 rc=1 p100
  cmd=$(printf 'echo y | ntfsresize --force --size %q %q' "$size" "$part")
  t0=$(date +%s)
  # `script` gives ntfsresize a pty so it prints its progress even though we capture the output
  while IFS= read -r -d $'\r' chunk || [[ -n $chunk ]]; do
    if [[ $chunk =~ ([0-9]+)\.([0-9]+)\ percent\ completed ]]; then
      p100=$(( 10#${BASH_REMATCH[1]} * 100 + 10#${BASH_REMATCH[2]:0:2} ))
      (( p100 < last )) && t0=$(date +%s)          # a new phase started: restart the ETA clock
      last=$p100; now=$(date +%s)
      draw_bar "$p100" $(( now - t0 ))
    elif [[ $chunk =~ @@RC=([0-9]+)@@ ]]; then
      rc=${BASH_REMATCH[1]}
    else
      chunk=${chunk//$'\n'/ }; chunk=${chunk//[$'\t ']/ }
      [[ -n ${chunk// /} ]] && { printf '\r\033[K%s\n' "$chunk"; printf '%s\n' "$chunk" >> "$LOG"; }
    fi
  done < <(script -qefc "$cmd" /dev/null; printf '\r@@RC=%d@@\r' "$?")
  printf '\n' >/dev/tty
  return "$rc"
}

do_shrink() {
  local part=$SHRINK_PART fs newsize fssize newsec start SS
  SS=$(blockdev --getss "$DISK")
  fs=$(lsblk -no FSTYPE "$part")
  # remember the ORIGINAL size once: a retry then aims at the same absolute size instead of shrinking twice
  if [[ -z $SHRINK_ORIG ]]; then SHRINK_ORIG=$(blockdev --getsize64 "$part"); persist SHRINK_ORIG; fi
  newsize=$(( (SHRINK_ORIG - SHRINK_GIB * GiB) / MiB * MiB ))
  fssize=$(( newsize - MiB ))
  echo "Shrinking $part ($fs): $(( SHRINK_ORIG / MiB )) MiB -> $(( newsize / MiB )) MiB"
  while umount "$part" 2>/dev/null; do :; done
  [[ -e /tmp/partition-table-before.dump ]] || sfdisk --dump "$DISK" > /tmp/partition-table-before.dump
  echo "(partition table backup: /tmp/partition-table-before.dump)"
  case $fs in
    ntfs)
      echo "Dry run, nothing is changed yet ..."
      echo y | ntfsresize --force --no-action --no-progress-bar --size "$fssize" "$part"
      echo "Resizing the NTFS filesystem (can take a long time) ..."
      ntfs_resize_progress "$fssize" "$part" ;;
    ext2|ext3|ext4)
      e2fsck -f -y "$part" || [[ $? -le 1 ]]
      resize2fs "$part" "$((fssize / 1024))K" ;;
    btrfs)
      mkdir -p /tmp/rs; mount "$part" /tmp/rs
      btrfs filesystem resize "$fssize" /tmp/rs
      umount /tmp/rs ;;
    *) echo "Unsupported filesystem: $fs"; return 1 ;;
  esac
  echo "Shrinking the partition table entry ..."
  sfdisk --dump "$DISK" > /tmp/partition-table-current.dump
  newsec=$(( newsize / SS ))
  start=$(awk -v p="$part" '$1==p { match($0,/start= *[0-9]+/); s=substr($0,RSTART,RLENGTH); gsub(/[^0-9]/,"",s); print s }' /tmp/partition-table-current.dump)
  [[ -n $start ]] || { echo "Could not read partition start."; return 1; }
  awk -v p="$part" -v n="$newsec" '$1==p { sub(/size= *[0-9]+/, "size=" n) } { print }' /tmp/partition-table-current.dump > /tmp/partition-table-new.dump
  sfdisk --no-reread "$DISK" < /tmp/partition-table-new.dump
  partprobe "$DISK"; udevadm settle; sleep 1
  SHRINK_START_B=$(align_up $(( (start + newsec) * SS )))
  persist SHRINK_START_B
}

mount_target() {  # idempotent: (re)mounts the new system under /mnt
  local m
  mountpoint -q /mnt/boot/efi && return 0
  umount -R /mnt 2>/dev/null || true
  mount -o "$MNT_OPTS,subvol=@" "$P2" /mnt
  for m in home:@home var/log:@log .snapshots:@snapshots var/cache/pacman/pkg:@pkg \
           var/lib/docker:@docker var/lib/ollama:@ollama var/lib/libvirt:@libvirt; do
    mount --mkdir -o "$MNT_OPTS,subvol=${m#*:}" "$P2" "/mnt/${m%%:*}"
  done
  if [[ $(btrfs subvolume list /mnt 2>/dev/null) == *" path @swap"* ]]; then
    mountpoint -q /mnt/swap || mount --mkdir -o "noatime,subvol=@swap" "$P2" /mnt/swap
  fi
  mount --mkdir "$P1" /mnt/boot/efi
}

# archpost.sh: from POST_URL, or from a local copy (next to this script, $PWD, /root, /tmp)
fetch_post() {
  local f src="${SELF%/*}"
  [[ -s /tmp/archpost.sh ]] && { echo "Using /tmp/archpost.sh"; return 0; }
  # a copy next to this script (USB stick, Ventoy partition ...) is your own version: it wins over the download
  for f in "$src/archpost.sh" "$PWD/archpost.sh" /root/archpost.sh; do
    [[ -s $f ]] && { cp "$f" /tmp/archpost.sh; echo "Using the local copy $f"; return 0; }
  done
  if [[ -n $POST_URL && $POST_URL != *YOUR_USER* ]]; then
    curl -fsSL --retry 3 "$POST_URL" -o /tmp/archpost.sh && [[ -s /tmp/archpost.sh ]] && { echo "Downloaded archpost.sh from $POST_URL"; return 0; }
    echo "Download from $POST_URL failed."
  fi
  echo "archpost.sh NOT FOUND. Fix: put it next to archinstall.sh or at /tmp/archpost.sh"
  echo "(use the shell entry of the failure menu, e.g. scp it over), then choose retry."
  return 1
}

# While you answer the menus: rank the mirrors, download opencode and archpost.sh (st_live waits for it and shows the log)
PREP_LOG=/tmp/archinstall-prep.log
prep_bg() {
  exec >"$PREP_LOG" 2>&1 </dev/null
  if command -v reflector >/dev/null; then
    cp /etc/pacman.d/mirrorlist /tmp/mirrorlist.iso 2>/dev/null || true
    if timeout 90 reflector --latest 20 --protocol https --sort rate --save /etc/pacman.d/mirrorlist; then
      echo "Mirrors ranked (fastest 20 of the latest)."
    else
      cp /tmp/mirrorlist.iso /etc/pacman.d/mirrorlist 2>/dev/null || true; echo "Mirror ranking failed: the ISO's list is kept."
    fi
  fi
  install_opencode || echo "opencode download failed (retried in stage 1)."
  fetch_post || true
  echo "Background preparation done."
}

# ───────────────────────────────── stages ─────────────────────────────────────
st_live() {
  local i
  if [[ -n ${PREP_PID:-} ]] && kill -0 "$PREP_PID" 2>/dev/null; then
    echo "Waiting for the background preparation (mirror ranking, opencode, archpost.sh) ..."
    for i in $(seq 1 180); do kill -0 "$PREP_PID" 2>/dev/null || break; sleep 1; done
  fi
  [[ -s $PREP_LOG ]] && { echo "--- background preparation:"; tail -n 8 "$PREP_LOG"; echo "---"; }
  echo "Installer tools are ready (dialog, ntfs-3g, parted, gptfdisk)."
  timedatectl set-ntp true 2>/dev/null || true
  if [[ ${OSEL[opencode]} == on ]]; then
    install_opencode || echo "WARNING: opencode could not be installed; continuing without AI help."
    echo "TIP: Alt+F2 opens a second console. Run 'opencode' there if you need AI help during the install."
  else
    echo "opencode download disabled in Options."
  fi
  fetch_post
}

st_disk() {
  local reg rsize pt p
  umount -R /mnt 2>/dev/null || true
  swapoff -a 2>/dev/null || true
  pt=$(lsblk -dno PTTYPE "$DISK")
  case $MODE in
    free)
      echo "Mode: use free space on $DISK (existing partitions are not touched)"
      reg=$(largest_free "$DISK"); [[ -n $reg ]] || { echo "No free space found."; exit 1; }
      read -r startB _ rsize <<<"$reg"; startB=$(align_up "$startB")
      (( rsize >= (ARCH_GIB + 1) * GiB + 2 * MiB )) || { echo "Free block is too small now."; exit 1; }
      [[ -n $pt ]] || sgdisk -o "$DISK" ;;
    shrink)
      echo "Mode: shrink $SHRINK_PART by $SHRINK_GIB GiB"
      do_shrink
      startB=$SHRINK_START_B ;;
    parts)
      echo "Mode: wipe the content of the reused partitions: EFI $EFI_PART, root $ROOT_PART"
      for p in "$EFI_PART" "$ROOT_PART"; do
        release_part "$p"
        wipefs -af "$p"
        dd if=/dev/zero of="$p" bs=1M count=16 status=none conv=fsync
      done
      startB=0 ;;
    wipe)
      echo "Mode: erase the whole disk $DISK"
      for p in $(lsblk -lnpo NAME,TYPE "$DISK" | awk '$2=="part"{print $1}'); do release_part "$p"; done
      wipefs -af "$DISK"; sgdisk -Z "$DISK"; sgdisk -o "$DISK"
      startB=$MiB ;;
    *) echo "Unknown mode '$MODE'"; exit 1 ;;
  esac
  persist startB
}

st_partition() {
  local SS s1 per
  if [[ $MODE == parts ]]; then
    P1=$EFI_PART; P2=$ROOT_PART
    [[ -b $P1 && -b $P2 ]] || { echo "Chosen partitions are gone: $P1 $P2"; exit 1; }
    echo "Keeping the partition table. EFI: $P1   root: $P2"
    sgdisk -t "$(<"/sys/class/block/${P1##*/}/partition"):ef00" "$DISK"   # make sure it is flagged as ESP
    partprobe "$DISK"; udevadm settle; sleep 1
    persist P1 P2
    return 0
  fi
  SS=$(blockdev --getss "$DISK")
  s1=$(( startB / SS )); per=$(( GiB / SS ))
  echo "Creating partitions at byte $startB"
  [[ -n $(find_part "${LBL}-efi") ]] || sgdisk -n "0:${s1}:+1G" -t 0:ef00 -c "0:${LBL}-efi" "$DISK"
  [[ -n $(find_part "${LBL}-root") ]] || sgdisk -n "0:$((s1 + per)):+${ARCH_GIB}G" -t 0:8300 -c "0:${LBL}-root" "$DISK"
  partprobe "$DISK"; udevadm settle; sleep 1
  P1=$(find_part "${LBL}-efi"); P2=$(find_part "${LBL}-root")
  [[ -b $P1 && -b $P2 ]] || { echo "New partitions not found."; exit 1; }
  echo "EFI: $P1   root: $P2"
  persist P1 P2
}

st_fs() {
  local s
  umount -R /mnt 2>/dev/null || true
  echo "Formatting EFI ($P1) as FAT32 and root ($P2) as btrfs"
  mkfs.fat -F32 "$P1"
  mkfs.btrfs -f -L arch "$P2"
  mount "$P2" /mnt
  for s in @ @home @log @snapshots @pkg @docker @ollama @libvirt; do btrfs subvolume create /mnt/$s; done
  (( RAM_MB < 4096 )) && btrfs subvolume create /mnt/@swap
  umount /mnt
  mount_target
  chattr +C /mnt/var/lib/libvirt
  if (( RAM_MB < 4096 )); then
    # low RAM: a swap file next to zram, so big package builds and a busy desktop do not get killed (2x RAM, 2..8 GiB)
    local gb=$(( RAM_MB * 2 / 1024 )); (( gb < 2 )) && gb=2; (( gb > 8 )) && gb=8
    [[ -f /mnt/swap/swapfile ]] || btrfs filesystem mkswapfile --size "${gb}g" /mnt/swap/swapfile
    swapon /mnt/swap/swapfile   # active now: genfstab writes it into the new fstab
  fi
}

st_base() {
  mount_target
  echo "pacstrap: base system + $BASE_PKGS"
  pacstrap -K /mnt $BASE_PKGS
  genfstab -U /mnt > /mnt/etc/fstab
}

write_makepkg_speed() {   # write_makepkg_speed ROOT: AUR builds use every core the RAM allows, no LTO, no compression
  mkdir -p "$1/etc/makepkg.conf.d"
  cat > "$1/etc/makepkg.conf.d/zz-archinstall-speed.conf" <<'MK'
# archinstall: faster AUR builds (sourced by makepkg after /etc/makepkg.conf)
# one compile job per core, but at most one per 1.5 GB of RAM: C++ builds (quickshell, Qt) run out of memory otherwise
_ram_mb=$(awk '/^MemTotal/{print int($2/1024)}' /proc/meminfo)
_jobs=$(( _ram_mb / 1536 )); (( _jobs < 1 )) && _jobs=1; (( _jobs > $(nproc) )) && _jobs=$(nproc)
MAKEFLAGS="--jobs=$_jobs"
export CMAKE_BUILD_PARALLEL_LEVEL=$_jobs CARGO_BUILD_JOBS=$_jobs
unset _ram_mb _jobs
OPTIONS=("${OPTIONS[@]/#lto/!lto}")        # link-time optimisation doubles build times
OPTIONS=("${OPTIONS[@]/#debug/!debug}")    # no -debug split packages
PKGEXT='.pkg.tar'                          # do not compress packages built here (they are installed right away)
MK
}

st_config() {
  mount_target
  $CH ln -sf "/usr/share/zoneinfo/$TZ_NAME" /etc/localtime
  $CH hwclock --systohc
  sed -i "s/^#\(${LOCALE} UTF-8\)/\1/" /mnt/etc/locale.gen
  $CH locale-gen
  echo "LANG=$LOCALE" > /mnt/etc/locale.conf
  echo "$HOST_NAME"   > /mnt/etc/hostname

  $CH id "$USERNAME" &>/dev/null || $CH useradd -mG wheel -s /bin/bash "$USERNAME"
  printf '%s:%s\n' "$USERNAME" "$USERPASS" | $CH chpasswd
  printf 'root:%s\n' "$ROOTPASS"            | $CH chpasswd
  echo '%wheel ALL=(ALL:ALL) ALL' > /mnt/etc/sudoers.d/10-wheel
  chmod 440 /mnt/etc/sudoers.d/10-wheel

  if [[ ${OSEL[multilib]} == on ]]; then
    sed -i '/^#\[multilib\]/,/^#Include/ s/^#//' /mnt/etc/pacman.conf
    # its package list: without it every later pacman call fails with "could not find database"
    $CH pacman -Sy --noconfirm
  fi
  # no *-debug split packages: they pin exact versions and block later AUR package swaps
  sed -i -E '/^OPTIONS=/ s/(^|[ (])!?debug/\1!debug/' /mnt/etc/makepkg.conf
  sed -i -E 's/^#?ParallelDownloads.*/ParallelDownloads = 10/' /mnt/etc/pacman.conf
  write_makepkg_speed /mnt
  # zram: compressed swap in RAM (half the RAM, at most 8 GB); a swap file is added on low-RAM machines (st_fs)
  printf '[zram0]\nzram-size = min(ram / 2, 8192)\ncompression-algorithm = zstd\n' > /mnt/etc/systemd/zram-generator.conf

  # temporary passwordless sudo for the unattended AUR builds and the unattended first-login post-install;
  # archpost.sh removes it when it finishes (or is cancelled)
  echo "$USERNAME ALL=(ALL) NOPASSWD: ALL" > /mnt/etc/sudoers.d/99-installer-tmp
  chmod 440 /mnt/etc/sudoers.d/99-installer-tmp
}

# Boot options exactly as GRUB passes them (root=UUID, rootflags=subvol=@, rw, ...), from the generated grub.cfg:
# rEFInd's own detection would take them from the live ISO's /proc/cmdline, and without root/subvol the kernel hangs
grub_kernel_opts() {
  awk '$1 == "linux" { for (i = 3; i <= NF; i++) printf "%s%s", (i > 3 ? " " : ""), $i; print ""; exit }' /mnt/boot/grub/grub.cfg
}
grub_initrd_opts() {   # GRUB's initrd line as rEFInd options: /@/boot/intel-ucode.img -> initrd=@\boot\intel-ucode.img
  awk '$1 == "initrd" { for (i = 2; i <= NF; i++) { p = $i; sub(/^\//, "", p); gsub(/\//, "\\", p); printf "%sinitrd=%s", (i > 2 ? " " : ""), p }; print ""; exit }' /mnt/boot/grub/grub.cfg
}
write_refind_linux_conf() {
  # explicit initrd= lines (microcode first, as GRUB loads them): with any initrd= given, rEFInd adds none itself
  local o i; o=$(grub_kernel_opts); i=$(grub_initrd_opts)
  [[ $o == *root=* ]] || { echo "warning: no kernel options found in grub.cfg: /boot/refind_linux.conf not written"; return 0; }
  printf '"Arch Linux"            "%s %s"\n"Arch Linux (fallback)" "%s %s"\n' "$o" "$i" "$o" "${i/initramfs-linux.img/initramfs-linux-fallback.img}" > /mnt/boot/refind_linux.conf
  echo "/boot/refind_linux.conf: $o $i"
}
st_refind() {   # rEFInd on the same EFI partition as GRUB (EFI/refind), first in the boot order; GRUB stays in its menu
  if efibootmgr 2>/dev/null | grep -qi refind; then
    echo "rEFInd is already installed on this PC (firmware entry found): not installed again; it finds Arch through"
    echo "/boot/refind_linux.conf (written below) or the GRUB entry EFI/Arch/grubx64.efi."
    return 0
  fi
  $CH pacman -S --needed --noconfirm refind
  $CH refind-install --yes || $CH refind-install
  # the kernel lives on btrfs (/@/boot): rEFInd needs the btrfs driver to find it (refind-install usually adds it)
  local drv=/mnt/boot/efi/EFI/refind/drivers_x64
  mkdir -p "$drv"; [[ -f $drv/btrfs_x64.efi ]] || cp /mnt/usr/share/refind/drivers_x64/btrfs_x64.efi "$drv/"
}

st_boot() {
  mount_target
  # a named entry (EFI/Arch, shown as "Arch" by the firmware and rEFInd), plus the removable fallback if chosen
  $CH grub-install --target=x86_64-efi --efi-directory=/boot/efi --bootloader-id=Arch
  [[ ${OSEL[removable]} == on ]] && $CH grub-install --target=x86_64-efi --efi-directory=/boot/efi --removable --no-nvram
  if [[ ${OSEL[osprober]} == on ]]; then
    if grep -q '^#\?GRUB_DISABLE_OS_PROBER' /mnt/etc/default/grub; then
      sed -i 's/^#\?GRUB_DISABLE_OS_PROBER=.*/GRUB_DISABLE_OS_PROBER=false/' /mnt/etc/default/grub
    else
      echo 'GRUB_DISABLE_OS_PROBER=false' >> /mnt/etc/default/grub
    fi
  fi
  $CH grub-mkconfig -o /boot/grub/grub.cfg
  if [[ ${OSEL[refind]} == on ]]; then st_refind; fi
  # always: lets any rEFInd (this one or one installed by another OS) start Arch's kernel directly
  write_refind_linux_conf
}

st_aur() {
  mount_target
  if [[ ${OSEL[yay]} != on ]]; then echo "yay disabled in Options: skipped."; return 0; fi
  if $CH command -v yay >/dev/null 2>&1; then echo "yay is already installed."; return 0; fi
  $CH runuser -l "$USERNAME" -c 'cd ~ && rm -rf yay-bin && git clone https://aur.archlinux.org/yay-bin.git && cd yay-bin && makepkg -si --noconfirm && cd .. && rm -rf yay-bin'
}

deferred_list() {   # chosen packages that archpost.sh installs after the first login
  local k
  [[ ${OSEL[defer]} == on ]] || return 0
  for k in "${!PSEL[@]}"; do [[ ${PSEL[$k]} == on && " ${DEFER_PKGS//$'\n'/ } " == *" $k "* ]] && echo "$k"; done
  return 0
}

st_packages() {
  local k; local -a pk=()
  mount_target
  $CH pacman -Sy --noconfirm        # package lists of every enabled repo (also when an earlier stage was skipped)
  for k in "${!PSEL[@]}"; do
    [[ ${PSEL[$k]} == on ]] || continue
    if [[ ${OSEL[defer]} == on && " ${DEFER_PKGS//$'\n'/ } " == *" $k "* ]]; then continue; fi   # after the first login
    pk+=("$k")
  done
  [[ ${OSEL[defer]} == on ]] && echo "Deferred to after the first login (archpost.sh): $(deferred_list | tr '\n' ' ')"
  # local AI helper: the Ollama runtime now (small, CPU); archpost.sh pulls the model at the first login
  [[ ${OSEL[aihelper]:-off} == on ]] && pk+=(ollama)

  # Audio stack first, with pipewire-jack named explicitly. Otherwise a package such as qemu-full pulls in
  # jack2 (the default provider under --noconfirm), which conflicts with pipewire-jack and aborts the
  # whole transaction with "conflicting dependencies".
  if [[ ${PSEL[pipewire-jack]:-off} == on ]]; then
    echo "Audio stack (pipewire-jack before everything else)"
    $CH pacman -S --needed --noconfirm pipewire pipewire-pulse pipewire-jack wireplumber
  fi

  if (( ${#pk[@]} )); then
    # repo packages with pacman, AUR packages with yay, separately: one failing package (an AUR build, a package
    # that left the repos) must not take the others along, as a single transaction would (no login screen, no
    # Hyprland). When the batch fails, each package is tried alone; only the essential ones fail the stage.
    local -a repo=() aur=() failed=() need=(greetd greetd-tuigreet hyprland kitty)
    for k in "${pk[@]}"; do if $CH pacman -Si "$k" &>/dev/null; then repo+=("$k"); else aur+=("$k"); fi; done
    echo "Installing ${#repo[@]} packages from the repositories (unattended)"
    if ! $CH pacman -S --needed --noconfirm "${repo[@]}"; then
      echo "   the batch failed: one package at a time"
      for k in "${repo[@]}"; do $CH pacman -S --needed --noconfirm "$k" >/dev/null 2>&1 || failed+=("$k"); done
    fi
    if (( ${#aur[@]} )); then
      if [[ ${OSEL[yay]} == on ]]; then
        echo "Building ${#aur[@]} AUR packages: ${aur[*]}"
        for k in "${aur[@]}"; do
          $CH runuser -l "$USERNAME" -c "yay -S --needed --noconfirm --answerdiff None --answerclean None --answeredit None --answerupgrade None --removemake $k" || failed+=("$k")
        done
      else
        failed+=("${aur[@]}"); echo "   not in the repositories and the yay option is off: ${aur[*]}"
      fi
    fi
    if (( ${#failed[@]} )); then
      echo "${C_Y}Packages that did not install: ${failed[*]}  (archpost.sh or yay can add them later)${C_0}"
      for k in "${need[@]}"; do
        [[ " ${failed[*]} " == *" $k "* && ${PSEL[$k]:-off} == on ]] && { echo "Essential package missing: $k"; exit 1; }
      done
    fi
  fi

  if [[ ${OSEL[opencode]} == on ]]; then
    echo "Installing opencode into the new system (AI help for the post-install)"
    $CH pacman -S --needed --noconfirm opencode || echo "WARNING: opencode not installed; archpost.sh will retry."
  fi

  if [[ ${PSEL[ollama-rocm]:-off} == on ]]; then
    echo "Checking the ollama-rocm backend"
    if $CH bash -c 'for f in /usr/lib/ollama/rocm_*/libggml-hip.so; do ldd "$f" 2>&1 | grep -q "not found" && exit 1; done; exit 0'; then
      echo "ollama-rocm backend loads fine."
    else
      echo "ollama-rocm backend is broken (missing libggml-base) -> installing $OLLAMA_PIN from the Arch archive"
      local A=https://archive.archlinux.org/packages/o
      if $CH pacman -U --noconfirm "$A/ollama/ollama-$OLLAMA_PIN-x86_64.pkg.tar.zst" "$A/ollama-rocm/ollama-rocm-$OLLAMA_PIN-x86_64.pkg.tar.zst"; then
        if ! grep -qE '^IgnorePkg.*ollama' /mnt/etc/pacman.conf; then
          if grep -q '^IgnorePkg' /mnt/etc/pacman.conf; then
            sed -i -E '/^IgnorePkg/ s/$/ ollama ollama-rocm/' /mnt/etc/pacman.conf
          else
            sed -i '/^\[options\]/a IgnorePkg = ollama ollama-rocm' /mnt/etc/pacman.conf
          fi
        fi
      else
        echo "WARNING: could not install the pinned version; Ollama will run on CPU until this is fixed."
      fi
    fi
  fi
}

st_post() {
  local g
  mount_target
  if [[ ${OSEL[greetcfg]} == on && ${PSEL[greetd]:-off} == on ]]; then
    mkdir -p /mnt/etc/greetd
    cat > /mnt/etc/greetd/config.toml <<EOF
[terminal]
vt = 1

[default_session]
command = "tuigreet --remember --cmd /usr/local/bin/archpost-session"
user = "greeter"
EOF
  fi
  # Session wrapper: starts Hyprland; on the first login it also opens a terminal running archpost.sh
  mkdir -p /mnt/usr/local/bin
  cat > /mnt/usr/local/bin/archpost-session <<'WRAP'
#!/bin/bash
if [[ -e $HOME/.local/state/archpost.pending && -f $HOME/archpost.sh ]]; then
  (
    for _ in $(seq 1 90); do
      sock=$(ls "$XDG_RUNTIME_DIR"/wayland-* 2>/dev/null | grep -v '\.lock$' | head -n1)
      [[ -n $sock ]] && break
      sleep 1
    done
    [[ -n ${sock:-} ]] || exit 0
    sleep 4
    export WAYLAND_DISPLAY=${sock##*/}
    for t in kitty foot alacritty; do command -v "$t" >/dev/null && term=$t && break; done
    [[ -n ${term:-} ]] || exit 0
    exec "$term" bash -c 'bash ~/archpost.sh --firstrun; echo; read -rp "Press Enter to close this window " _'
  ) >/dev/null 2>&1 &
fi
if command -v start-hyprland >/dev/null; then exec start-hyprland; else exec Hyprland; fi
WRAP
  chmod 755 /mnt/usr/local/bin/archpost-session
  if [[ ${SSEL[iwd]:-off} == on ]]; then
    # NetworkManager drives Wi-Fi through iwd (iwctl keeps working); only when iwd.service is enabled
    mkdir -p /mnt/etc/NetworkManager/conf.d
    printf '[device]\nwifi.backend=iwd\n' > /mnt/etc/NetworkManager/conf.d/wifi_backend.conf
  fi
  if [[ ${OSEL[groups]} == on ]]; then
    for g in render video docker libvirt; do
      if grep -q "^$g:" /mnt/etc/group; then $CH usermod -aG "$g" "$USERNAME"; fi
    done
  fi
  if [[ ${OSEL[ollamachown]} == on ]] && grep -q '^ollama:' /mnt/etc/passwd; then
    $CH chown ollama:ollama /var/lib/ollama
    # the service runs as user "ollama": without render/video it silently falls back to CPU
    $CH usermod -aG render,video ollama
    mkdir -p /mnt/etc/systemd/system/ollama.service.d
    printf '[Service]\nSupplementaryGroups=render video\n' > /mnt/etc/systemd/system/ollama.service.d/gpu.conf
  fi
  if [[ ${OSEL[fishshell]} == on && ${PSEL[fish]:-off} == on ]]; then
    $CH chsh -s /usr/bin/fish "$USERNAME"
  fi
  if [[ ${OSEL[sleepmask]} == on ]]; then
    $CH systemctl mask sleep.target suspend.target hibernate.target hybrid-sleep.target
  fi
}

wifi_copy() {   # in the install: the Wi-Fi networks the live system joined (iwd) into the new one, for iwd and as
  # NetworkManager profiles (they work with both Wi-Fi backends), so the first boot is online without typing again
  local f name ssid psk hex hidden out safe n=0
  compgen -G '/var/lib/iwd/*.psk' >/dev/null || compgen -G '/var/lib/iwd/*.open' >/dev/null || return 0
  install -d -m 700 /mnt/var/lib/iwd /mnt/etc/NetworkManager/system-connections
  for f in /var/lib/iwd/*.psk /var/lib/iwd/*.open; do
    [[ -f $f ]] || continue
    cp -a "$f" /mnt/var/lib/iwd/
    name=$(basename "$f"); ssid=${name%.*}
    if [[ $ssid == =* ]]; then                               # iwd writes names with special characters as =hex
      hex=${ssid#=}; ssid=$(printf "$(sed 's/../\\x&/g' <<<"$hex")")
    fi
    psk=$(sed -n 's/^Passphrase=//p' "$f" | head -n1)
    [[ -z $psk ]] && psk=$(sed -n 's/^PreSharedKey=//p' "$f" | head -n1)     # 64 hex digits: NetworkManager takes it too
    hidden=false; grep -q '^Hidden=true' "$f" && hidden=true
    safe=$(tr -c 'A-Za-z0-9._-' '_' <<<"$ssid" | sed 's/_*$//')
    out=/mnt/etc/NetworkManager/system-connections/${safe:-wifi}.nmconnection
    {
      printf '[connection]\nid=%s\nuuid=%s\ntype=wifi\nautoconnect=true\n\n' "$ssid" "$(cat /proc/sys/kernel/random/uuid)"
      printf '[wifi]\nmode=infrastructure\nssid=%s\nhidden=%s\n\n' "$ssid" "$hidden"
      [[ $name == *.psk && -n $psk ]] && printf '[wifi-security]\nkey-mgmt=wpa-psk\npsk=%s\n\n' "$psk"
      printf '[ipv4]\nmethod=auto\n\n[ipv6]\nmethod=auto\n'
    } > "$out"
    chmod 600 "$out"; n=$((n + 1))
    echo "   Wi-Fi network copied into the new system: $ssid"
  done
  (( n )) || true
}

st_services() {
  local u unit f d
  mount_target
  bt_copy
  wifi_copy
  [[ ${OSEL[aihelper]:-off} == on ]] && SSEL[ollama]=on     # the AI helper needs the Ollama server
  for u in "${!SSEL[@]}"; do
    [[ ${SSEL[$u]} == on ]] || continue
    unit=$u; [[ $u == *.* ]] || unit="$u.service"
    f=""
    for d in /mnt/usr/lib/systemd/system /mnt/etc/systemd/system; do
      if [[ -e $d/$unit ]]; then f=$d/$unit; fi
    done
    if [[ -z $f ]]; then
      echo "   skip $unit (not installed)"
    elif ! grep -q '^\[Install\]' "$f"; then
      # e.g. qemu-guest-agent: started on demand by udev when the VM has the guest-agent channel
      echo "   skip $unit: no [Install] section, it is started on demand (nothing to enable)"
    else
      $CH systemctl enable "$unit"
    fi
  done
}

st_final() {
  local home=/mnt/home/$USERNAME k
  mount_target
  if [[ -s /tmp/archpost.sh ]]; then
    install -m 755 /tmp/archpost.sh "$home/archpost.sh"
    $CH chown "$USERNAME:$USERNAME" "/home/$USERNAME/archpost.sh"
    [[ -s $home/archpost.sh ]] || { echo "archpost.sh was not saved to $home"; exit 1; }
    echo "Part 2 saved to ~/archpost.sh"
    # first login: the greetd session wrapper opens a terminal with archpost.sh --firstrun; these hooks cover
    # logins that do not go through greetd (they start it from the first terminal). All need the marker below.
    mkdir -p "$home/.local/state" "$home/.config/fish/conf.d"
    touch "$home/.local/state/archpost.pending"
    if ! grep -q archpost-autostart "$home/.bashrc" 2>/dev/null; then
      cat >> "$home/.bashrc" <<'HOOK'

# archpost-autostart: first terminal in the desktop session starts the post-install (marker removed when done)
if [[ $- == *i* && -n ${WAYLAND_DISPLAY:-} && -e ~/.local/state/archpost.pending && -f ~/archpost.sh ]]; then
  bash ~/archpost.sh --firstrun
fi
HOOK
    fi
    # a text-console login (greetd did not start, or it was left): start the desktop with the post-install from
    # there; if the desktop does not come up, the post-install runs right in the console
    if ! grep -q archpost-autostart "$home/.bash_profile" 2>/dev/null; then
      cat >> "$home/.bash_profile" <<'HOOK'

# archpost-autostart: a login on a text console before the post-install ran starts the desktop with it
[[ -f ~/.bashrc ]] && . ~/.bashrc
if [[ -z ${WAYLAND_DISPLAY:-} && $(tty) == /dev/tty[1-6] && -e ~/.local/state/archpost.pending && -f ~/archpost.sh ]]; then
  /usr/local/bin/archpost-firstlogin
fi
HOOK
    fi
    cat > "$home/.config/fish/conf.d/archpost-autostart.fish" <<'HOOK'
# archpost-autostart: first terminal in the desktop session starts the post-install (marker removed when done);
# a login on a text console starts the desktop with it
if status is-interactive; and test -e ~/.local/state/archpost.pending; and test -f ~/archpost.sh
    if set -q WAYLAND_DISPLAY
        bash ~/archpost.sh --firstrun
    else if status is-login; and string match -qr '^/dev/tty[1-6]$' (tty)
        /usr/local/bin/archpost-firstlogin
    end
end
HOOK
    cat > /mnt/usr/local/bin/archpost-firstlogin <<'FIRST'
#!/bin/bash
# archpost-firstlogin: from a text console, start Hyprland with the post-install terminal (archpost-session);
# when Hyprland does not start (it ends within 20 s), run the post-install here in the console instead
echo "First login: starting the desktop with the post-install (archpost.sh) ..."
t0=$SECONDS
bash /usr/local/bin/archpost-session
if (( SECONDS - t0 < 20 )) && [[ -e $HOME/.local/state/archpost.pending ]]; then
  echo
  echo "The desktop did not start (see above; log: ~/.local/share/hyprland/hyprland.log)."
  echo "Running the post-install here in the console instead."
  bash ~/archpost.sh --firstrun
fi
FIRST
    chmod 755 /mnt/usr/local/bin/archpost-firstlogin
    # hand the choices over: archpost.sh enables the chosen services and pre-selects its steps from this file
    {
      for k in "${!SSEL[@]}"; do [[ ${SSEL[$k]} == on ]] && echo "svc=$k"; done
      for k in "${!PSEL[@]}"; do [[ ${PSEL[$k]} == on ]] && echo "pkg=$k"; done
      for k in "${!OSEL[@]}"; do [[ ${OSEL[$k]} == on ]] && echo "opt=$k"; done
      deferred_list | sed 's/^/defer=/' 
    } | sort > "$home/.local/state/archinstall.choices"
    $CH chown -R "$USERNAME:$USERNAME" "/home/$USERNAME/.local" "/home/$USERNAME/.config" "/home/$USERNAME/.bashrc" "/home/$USERNAME/.bash_profile"
  else
    echo "archpost.sh is missing (/tmp/archpost.sh). Put it there, then retry this stage."
    exit 1
  fi
  cp "$LOG" "$home/archinstall.log" 2>/dev/null || true
  sync
  umount -R /mnt
}

run_install() {
  exec > >(tee -a "$LOG") 2>&1
  clear
  : > "$VARS"
  LBL="arch$(date +%s)"; persist LBL
  run_stage st_live      "Live environment: installer tools + opencode AI helper + archpost.sh" || return 1
  run_stage st_disk      "Disk preparation ($MODE)"                                             || return 1
  run_stage st_partition "Partitioning"                                                         || return 1
  run_stage st_fs        "Filesystems and btrfs subvolumes"                                     || return 1
  run_stage st_base      "Base system installation (pacstrap)"                                  || return 1
  run_stage st_config    "System configuration (time, locale, hostname, users, pacman)"         || return 1
  run_stage st_boot      "Boot loader creation (GRUB)"                                          || return 1
  run_stage st_aur       "AUR helper (yay)"                                                     || return 1
  run_stage st_packages  "Packages installation"                                                || return 1
  run_stage st_post      "Post-configuration (greetd, groups, Ollama GPU, shell)"               || return 1
  run_stage st_services  "Enabling services"                                                    || return 1
  run_stage st_final     "Finishing (archpost.sh, cleanup, unmount)"                            || return 1
  printf '\n%s==> ALL STAGES DONE%s\n' "$C_G" "$C_0"
}

# ── graphical menus: a minimal Wayland session in the live system's RAM, with zenity windows. The menus run in a
# second copy of this script (--gui-menus) inside it; that copy writes the answers to $ANSWERS, this one reads them.
# Without a touchscreen the session is cage (a kiosk: one window at a time). With a touchscreen it is labwc, which
# can show an on-screen keyboard at the bottom of the screen (wvkbd; cage cannot show panels): like the on-screen
# keys of a tablet's firmware menu, with arrows, Enter, Tab, Space and Esc, plus letters for the text fields.
# Any failure (no display driver, too little RAM, SSH, download error, crash) = text menus, as before.
GUI_LOG=/tmp/archinstall-gui.log
TOUCH=0
live_touch() { udevadm info --export-db 2>/dev/null | grep -q '^E: ID_INPUT_TOUCHSCREEN=1'; }
touch_dev() {   # the touchscreen's event device (/dev/input/eventN)
  local d
  for d in /sys/class/input/event*; do
    udevadm info -q property -p "$d" 2>/dev/null | grep -q '^ID_INPUT_TOUCHSCREEN=1' && { echo "/dev/input/${d##*/}"; return 0; }
  done
  return 1
}
text_touch() {   # text menus on a touchscreen: gpm turns taps into mouse clicks, which dialog understands
  # (select a line, press a button). Best effort: nothing changes if it does not work.
  local dev t
  live_touch || return 0
  dev=$(touch_dev) || return 0
  command -v gpm >/dev/null || pacman -S --needed --noconfirm gpm >>"$GUI_LOG" 2>&1 || { echo "Touch in text menus: gpm could not be downloaded." | tee -a "$GUI_LOG"; return 0; }
  pkill -x gpm 2>/dev/null; sleep 0.5
  for t in "evdev -o type=touchscreen" "evdev -o type=absolute" "evdev"; do
    gpm -m "$dev" -t $t >>"$GUI_LOG" 2>&1 && sleep 1 && pgrep -x gpm >/dev/null && {
      echo "Touch in text menus: taps act as mouse clicks (gpm -t $t on $dev). Tap a line to select it, tap a button to press it." | tee -a "$GUI_LOG"
      sleep 3; return 0; }
  done
  echo "Touch in text menus: gpm did not accept the touchscreen ($dev); use the keyboard." | tee -a "$GUI_LOG"; sleep 3
}
# ── look of the graphical menus: Caelestia's style (dark, grey-teal surfaces, mint accent, large rounded corners,
# pill buttons, Inter). zenity (GTK 4 / libadwaita, GTK 3 on old ISOs) reads these style sheets.
GUI_FONTS=(inter-font ttf-jetbrains-mono)
gui_theme() {
  local css d
  css=$(cat <<'CSS'
/* archinstall: Caelestia-like colours (Material You, teal scheme) */
@define-color c_bg        #141b1a;
@define-color c_surface   #1f2927;
@define-color c_card      #2a3533;
@define-color c_card_hi   #34403e;
@define-color c_fg        #dce5e2;
@define-color c_muted     #a3b1ad;
@define-color c_accent    #a3d4ca;
@define-color c_on_accent #0f2420;
@define-color c_tertiary  #c4c3ea;
@define-color window_bg_color    @c_bg;        @define-color window_fg_color    @c_fg;
@define-color view_bg_color      @c_surface;   @define-color view_fg_color      @c_fg;
@define-color dialog_bg_color    @c_surface;   @define-color dialog_fg_color    @c_fg;
@define-color card_bg_color      @c_card;      @define-color card_fg_color      @c_fg;
@define-color popover_bg_color   @c_card;      @define-color popover_fg_color   @c_fg;
@define-color headerbar_bg_color @c_bg;        @define-color headerbar_fg_color @c_fg;
@define-color accent_bg_color    @c_accent;    @define-color accent_fg_color    @c_on_accent;
@define-color accent_color       @c_accent;
:root {   /* libadwaita 1.6+ */
  --window-bg-color: #141b1a; --window-fg-color: #dce5e2; --view-bg-color: #1f2927; --view-fg-color: #dce5e2;
  --dialog-bg-color: #1f2927; --dialog-fg-color: #dce5e2; --card-bg-color: #2a3533; --card-fg-color: #dce5e2;
  --popover-bg-color: #2a3533; --headerbar-bg-color: #141b1a; --headerbar-fg-color: #dce5e2;
  --accent-bg-color: #a3d4ca; --accent-fg-color: #0f2420; --accent-color: #a3d4ca;
  --window-radius: 28px;
}
* { font-family: "Inter", "DejaVu Sans", sans-serif; }
window, .background, dialog, messagedialog, .message-dialog, alertdialog { background-color: @c_bg; color: @c_fg; }
window.dialog, messagedialog, .message-dialog, alertdialog > .dialog-contents, alertdialog sheet, floating-sheet > sheet {
  background-color: @c_surface; border-radius: 28px; }
headerbar, .titlebar { background: @c_bg; box-shadow: none; border: none; min-height: 56px; }
headerbar .title, .title-1, .title-2, .title { font-weight: 700; font-size: 1.15em; color: @c_fg; }
label { color: @c_fg; }
.dim-label, .caption, .subtitle { color: @c_muted; }
/* lists: rounded cards, mint selection */
scrolledwindow, columnview, listview, treeview, textview, textview text, list, .view {
  background-color: @c_surface; color: @c_fg; border-radius: 22px; }
columnview, treeview { padding: 8px; }
columnview > header > button, treeview > header > button { background: transparent; color: @c_muted; border: none; font-weight: 600; }
columnview > listview > row, listview > row, treeview.view, list > row { border-radius: 16px; padding: 6px 4px; margin: 2px 0; }
columnview > listview > row:hover, listview > row:hover, list > row:hover { background-color: @c_card; }
columnview > listview > row:selected, listview > row:selected, treeview.view:selected, list > row:selected,
textview text selection { background-color: @c_accent; color: @c_on_accent; }
columnview > listview > row:selected label, listview > row:selected label { color: @c_on_accent; }
/* buttons: pills; the main one filled with the accent */
button { border-radius: 999px; padding: 10px 26px; min-height: 28px; background-color: @c_card; color: @c_fg;
  border: none; box-shadow: none; font-weight: 600; }
button:hover { background-color: @c_card_hi; }
button.suggested-action, button.default, button:default, .response-area button:last-child, dialog .dialog-action-area button:last-child {
  background-color: @c_accent; color: @c_on_accent; }
button.suggested-action:hover, button.default:hover { background-color: shade(@c_accent, 1.08); }
button.destructive-action { background-color: #f2b8b5; color: #3c0f0e; }
/* text fields, check boxes, radio buttons, progress */
entry, spinbutton, passwordentry, text { background-color: @c_card; color: @c_fg; border-radius: 16px; border: none;
  min-height: 40px; padding: 0 14px; caret-color: @c_accent; }
entry:focus-within, passwordentry:focus-within { outline: 2px solid @c_accent; outline-offset: -2px; }
check, radio { background-color: @c_card_hi; border: none; min-width: 20px; min-height: 20px; }
check { border-radius: 7px; }
check:checked, radio:checked { background-color: @c_accent; color: @c_on_accent; }
progressbar > trough { background-color: @c_card; border-radius: 999px; min-height: 12px; }
progressbar > trough > progress { background-color: @c_accent; border-radius: 999px; min-height: 12px; }
scrollbar slider { background-color: @c_card_hi; border-radius: 999px; min-width: 6px; }
scrollbar slider:hover { background-color: @c_muted; }
image.dialog-icon, .message-dialog image { color: @c_accent; -gtk-icon-size: 48px; }
separator { background-color: @c_card; }
CSS
)
  # touchscreen: taller lines and larger text, so a finger hits the intended line
  (( TOUCH )) && css+=$'\n''columnview > listview > row, listview > row, treeview.view, list > row { padding: 14px 8px; margin: 4px 0; font-size: 1.15em; }
button { min-height: 44px; padding: 12px 30px; font-size: 1.1em; }
check, radio { min-width: 28px; min-height: 28px; }'
  for d in gtk-4.0 gtk-3.0; do mkdir -p "$HOME/.config/$d"; printf '%s\n' "$css" > "$HOME/.config/$d/gtk.css"; done
  printf '[Settings]\ngtk-application-prefer-dark-theme=1\ngtk-font-name=Inter 11\n' > "$HOME/.config/gtk-3.0/settings.ini"
  cp "$HOME/.config/gtk-3.0/settings.ini" "$HOME/.config/gtk-4.0/settings.ini"
  export ADW_DEBUG_COLOR_SCHEME=prefer-dark GTK_THEME=Adwaita:dark
}

gui_bootstrap() {
  local why="" t
  # the terminal of this process: "tty" would print /dev/tty (this copy reads from /dev/tty after the restart)
  t=$(ps -o tty= -p $$ 2>/dev/null | tr -d ' ')
  if   [[ ${ARCH_TUI:-0} == 1 ]]; then why="ARCH_TUI=1"
  elif [[ -n ${SSH_CONNECTION:-} || $t == pts/* ]]; then why="not on the machine's own screen (SSH or a terminal window: $t)"
  elif ! compgen -G '/dev/dri/card*' >/dev/null; then why="no display driver (/dev/dri/card* missing)"
  elif (( RAM_MB < 3584 )); then why="only $RAM_MB MB RAM (3584 needed: everything lands in RAM)"
  fi
  if [[ -n $why ]]; then echo "text menus: $why" | tee -a "$GUI_LOG"; sleep 2; return 1; fi
  live_touch && TOUCH=1
  local -a pk=(zenity ttf-dejavu "${GUI_FONTS[@]}")
  if (( TOUCH )); then pk+=(labwc); else pk+=(cage); fi
  echo "Preparing the graphical menus (${pk[*]}, into RAM)$( (( TOUCH )) && echo ", touchscreen found" ) ..." | tee -a "$GUI_LOG"
  mount -o remount,size=75% /run/archiso/cowspace 2>/dev/null || true
  # the keyring step above refreshed the package lists; if it could not, refresh them here
  compgen -G '/var/lib/pacman/sync/extra.db' >/dev/null || pacman -Sy >>"$GUI_LOG" 2>&1 || true
  local mb
  mb=$(pacman -Sp --needed --print-format '%s' "${pk[@]}" 2>/dev/null | awk '{s+=$1} END{printf "%d", s/1048576+0.5}')
  echo "   about ${mb:-?} MB to download; pacman shows each file and the total with the time left:"
  # script: pacman keeps a terminal (its progress bars need one) while everything also goes to the log
  if ! script -qefc "pacman -S --needed --noconfirm ${pk[*]}" -a "$GUI_LOG" >/dev/tty 2>&1; then
    echo "Graphical menus not available, the download failed:"; grep -E '^error|target not found|not enough|failed' "$GUI_LOG" | tail -n 4 | sed 's/^/   /'
    echo "Text menus instead (log: $GUI_LOG)."; sleep 8; return 1
  fi
  # on-screen keys: optional. Without them the windows still work by touch (tap rows, buttons, check boxes);
  # only typing (names, passwords) then needs the keyboard
  if (( TOUCH )); then
    if pacman -Si wvkbd &>/dev/null && script -qefc "pacman -S --needed --noconfirm wvkbd" -a "$GUI_LOG" >/dev/tty 2>&1; then
      echo "On-screen keys: wvkbd." | tee -a "$GUI_LOG"
    else
      echo "On-screen keys not available (wvkbd is not in the repositories of this ISO): tap the windows; typing needs the keyboard." | tee -a "$GUI_LOG"; sleep 4
    fi
  fi
  return 0
}
save_answers() {   # in the graphical copy: everything the menus decided
  ( umask 077
    declare -p PSEL SSEL OSEL BT_PAIRED MODE ARCH_GIB SHRINK_PART SHRINK_GIB SHRINK_START_B DISK HOST_NAME TZ_NAME LOCALE \
      USERNAME USERPASS ROOTPASS PASS_OK EFI_PART ROOT_PART SHRINK_ORIG LBL startB P1 P2 2>/dev/null \
      | sed -E 's/^declare -(-|[a-zA-Z]+) /declare -g\1 /; s/^declare -g- /declare -g /' > "$ANSWERS.tmp" )
  mv "$ANSWERS.tmp" "$ANSWERS"
}
gui_session() {    # gui_session [software]: runs the graphical copy, returns the compositor's exit code
  local rc
  export XDG_RUNTIME_DIR=/run/user/0; mkdir -p -m 700 "$XDG_RUNTIME_DIR"
  gui_theme
  [[ ${1:-} == software ]] && export WLR_RENDERER=pixman WLR_NO_HARDWARE_CURSORS=1
  if (( TOUCH )); then
    # labwc: windows in the middle, the on-screen keyboard as a panel at the bottom (windows keep the keyboard focus);
    # layers: nav first (arrows, Enter, Tab, Space, Esc, Home/End), then the full keyboard for names and passwords
    mkdir -p /tmp/labwc
    cat > /tmp/labwc/rc.xml <<'XML'
<?xml version="1.0"?>
<labwc_config>
  <placement><policy>center</policy></placement>
  <theme><cornerRadius>28</cornerRadius></theme>
  <windowRules><windowRule identifier="*" serverDecoration="no"><action name="Maximize"/></windowRule></windowRules>
</labwc_config>
XML
    cat > /tmp/labwc/start.sh <<START
#!/bin/sh
# on-screen keys (a layout this wvkbd does not know: its default layouts instead), then the menus; labwc ends with them
command -v wvkbd-mobintl >/dev/null && { wvkbd-mobintl -L 260 -l nav,full,special || wvkbd-mobintl -L 260; } >/dev/null 2>&1 &
bash "$SELF" --gui-menus
labwc --exit
START
    chmod +x /tmp/labwc/start.sh
    labwc -C /tmp/labwc -s /tmp/labwc/start.sh >>"$GUI_LOG" 2>&1; rc=$?
  else
    cage -s -- bash "$SELF" --gui-menus >>"$GUI_LOG" 2>&1; rc=$?
  fi
  unset WLR_RENDERER WLR_NO_HARDWARE_CURSORS
  return $rc
}
gui_menus() {      # 0 = answers are there; quitting in the windows quits the installer; 1 = use the text menus
  rm -f "$ANSWERS" "$GUI_QUIT"
  local mode
  for mode in gpu software; do
    gui_session "$mode" || true
    [[ -f $GUI_QUIT ]] && { rm -f "$GUI_QUIT"; clear; echo "Installer quit."; exit 0; }
    [[ -s $ANSWERS ]] && return 0
    echo "The graphical session ended without answers ($mode rendering, see $GUI_LOG)$( [[ $mode == gpu ]] && echo "; trying software rendering" )."
  done
  echo "Text menus instead."; sleep 2
  return 1
}

# ───────────────────────────────── main ───────────────────────────────────────
if (( GUI_MENUS )); then        # this copy runs inside cage / labwc: menus only, then hand the answers over
  UI_GUI=1; export GDK_BACKEND=wayland
  main_menu; save_answers; exit 0
fi
GUI_OK=0; gui_bootstrap && GUI_OK=1
bt_auto_start
prep_bg & PREP_PID=$!
if (( GUI_OK )) && gui_menus; then
  source "$ANSWERS"; rm -f "$ANSWERS"
else
  text_touch || true
  main_menu
fi
bt_auto_stop
run_install
rc=$?
if (( rc == 0 )); then
  if [[ ${OSEL[autoreboot]} == on ]]; then
    dialog --title "Installation finished" --pause "Detach the ISO.\nLog in after the reboot: the post-install starts by itself in a terminal (30 s countdown; Wi-Fi menu if offline).\n\nRebooting automatically; Cancel to stay in the live system." 14 70 15 >/dev/tty && reboot
  else
    dialog --msgbox "Installation finished.\n\nDetach the ISO, then reboot.\nAfter you log in, the post-install starts by itself in a terminal\n(30 s countdown, Wi-Fi menu if offline). Manual start: bash ~/archpost.sh" 12 62 >/dev/tty
    dialog --yesno "Reboot now?" 6 24 >/dev/tty && reboot
  fi
else
  echo "Installation aborted. Log: $LOG"
fi
