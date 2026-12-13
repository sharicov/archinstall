#!/usr/bin/env bash
# ──────────────────────────────────────────────────────────────────────────────
# Arch post-install (part 2). Run AFTER the first reboot, as your normal user,
# from a terminal INSIDE the Hyprland session (log in via tuigreet first):
#
#   curl -fsSL https://raw.githubusercontent.com/sharicov/archinstall/main/archpost.sh -o ~/archpost.sh && bash ~/archpost.sh
#
# Unattended by default (AUTO=1): no menus, GPU auto-detected, every step that is not done yet runs.
# Run with  --ask  to get the menus back.
# If a step fails you get a menu: shell / opencode to fix it, then retry, skip or abort.
# Network: checked before every step; if it is down the script tries to recover, then shows a Wi-Fi menu.
# First login: started automatically by the installer (--firstrun): 30 s countdown (Enter = now, c = cancel)
# when online, otherwise the Wi-Fi menu first.
# Resumable: finished steps are remembered in ~/.local/state/archpost.done.
# Existing system (every run that is not the first login): each step is probed first (read-only); you see what is
# already there, what is missing and what is in conflict, and decide per step. Flags: --existing / --fresh force a mode,
# --yes asks nothing (installs what is missing, skips conflicts), --update also refreshes what is already ok.
# Extras: keybind-menu (sharicov/keybind-menu, SUPER + ALT + K) and mc_config (sharicov/mc_config) are cloned from GitHub
# and run by their own installers; keybind-menu runs after the Caelestia steps because it needs Caelestia's Lua config.
# Caelestia: "caelestia install" runs first, then the plugin step in the same session
# (caelestia-shell is replaced by caelestia-shell-plugins-git and the new shell is loaded at once).
# ──────────────────────────────────────────────────────────────────────────────
set -u
AUTO=1 FIRSTRUN=0 MODE_FORCE="" YES=0 UPDATE=0
for a in "$@"; do case $a in
  --ask) AUTO=0 ;; --firstrun) FIRSTRUN=1 ;; --fresh) MODE_FORCE=fresh ;; --existing) MODE_FORCE=existing ;;
  --yes) YES=1 ;; --update) UPDATE=1 ;;
  -h|--help) sed -n '2,/^set -u/p' "$0" | sed '$d;s/^# \{0,1\}//'; exit 0 ;;
esac; done
chmod +x "$0" 2>/dev/null || true
[[ $EUID -ne 0 ]] || { echo "Run as your normal user, not root."; exit 1; }
STATE=$HOME/.local/state/archpost.done
mkdir -p "${STATE%/*}"; touch "$STATE"
C_B=$'\e[1;36m' C_R=$'\e[1;31m' C_G=$'\e[1;32m' C_Y=$'\e[1;33m' C_0=$'\e[0m'

# one instance at a time (the lock lives in the runtime dir, so it disappears at logout/reboot)
LOCK=${XDG_RUNTIME_DIR:-/tmp}/archpost.lock
mkdir "$LOCK" 2>/dev/null || { echo "archpost is already running (lock: $LOCK)."; exit 0; }
KEEP_PENDING=0   # 1 = a reboot is needed first: keep the autostart marker (and passwordless sudo) for the next login
cleanup() {
  if (( ! KEEP_PENDING )); then
    sudo -n rm -f /etc/sudoers.d/99-installer-tmp 2>/dev/null   # temporary passwordless sudo from the installer
    rm -f "$HOME/.local/state/archpost.pending"                 # first-login autostart marker
  fi
  rmdir "$LOCK" 2>/dev/null
}
trap cleanup EXIT

sudo -v || exit 1
( while true; do sudo -n true; sleep 50; kill -0 "$$" 2>/dev/null || exit; done ) &

# ── network: check, recover, Wi-Fi TUI ──
online() { getent hosts archlinux.org >/dev/null 2>&1 && curl -fsI --max-time 8 https://archlinux.org >/dev/null 2>&1; }

net_recover() {
  echo "Network check failed, trying to recover ..."
  if ! ping -c1 -W3 1.1.1.1 >/dev/null 2>&1; then
    # no IP connectivity at all: libvirt's virbr0 may have taken over the subnet of the real network
    if ip link show virbr0 >/dev/null 2>&1 && command -v virsh >/dev/null; then
      echo "  stopping the default libvirt network (virbr0 can collide with the LAN subnet)"
      sudo virsh net-destroy default >/dev/null 2>&1 || true
    fi
    sudo systemctl restart NetworkManager || true
    sleep 6
    # wired adapters (e.g. a USB network adapter) that NetworkManager left disconnected
    local d
    for d in $(nmcli -t -f DEVICE,TYPE,STATE device 2>/dev/null | awk -F: '$2=="ethernet" && $3!="connected"{print $1}'); do
      echo "  bringing up $d"; sudo nmcli device connect "$d" >/dev/null 2>&1 || true
    done
    sleep 5
  fi
  if ping -c1 -W3 1.1.1.1 >/dev/null 2>&1 && ! getent hosts archlinux.org >/dev/null 2>&1; then
    echo "  IP works but DNS does not: falling back to public DNS servers"
    [[ -L /etc/resolv.conf ]] || printf 'nameserver 1.1.1.1\nnameserver 9.9.9.9\n' | sudo tee /etc/resolv.conf >/dev/null
  fi
  online
}

wifi_tui() {  # returns 0 once the internet works
  command -v nmcli >/dev/null || { echo "NetworkManager (nmcli) is missing."; return 1; }
  command -v dialog >/dev/null || { nmtui connect; online; return; }
  sudo rfkill unblock wifi 2>/dev/null || true
  nmcli radio wifi on 2>/dev/null || true
  local dev sig sec ssid pw pick hidden i
  local -a nets items args
  local -A secs
  dev=$(nmcli -t -f DEVICE,TYPE device | awk -F: '$2=="wifi"{print $1; exit}')
  if [[ -z $dev ]]; then
    dialog --msgbox "No Wi-Fi adapter found.\n\nPlug in an Ethernet cable (it connects by itself) or attach a Wi-Fi adapter, then run  bash ~/archpost.sh  again." 10 64 >/dev/tty
    return 1
  fi
  while true; do
    echo "Scanning Wi-Fi networks ..."
    nmcli device wifi rescan ifname "$dev" 2>/dev/null || true
    sleep 4
    nets=(); secs=()
    while IFS=: read -r sig sec ssid; do
      [[ -n $ssid && -z ${secs[$ssid]+x} ]] || continue
      secs[$ssid]=${sec:---}
      nets+=("$ssid" "${sig}%   ${sec:-open}")
    done < <(nmcli -t --escape no -f SIGNAL,SECURITY,SSID device wifi list ifname "$dev" --rescan no | sort -t: -k1,1nr)
    items=("${nets[@]}" "__rescan" "Rescan" "__hidden" "Connect to a hidden network" "__skip" "Skip - I will connect later")
    pick=$(dialog --title "Wi-Fi" --menu "Select a network (strongest first):" 22 72 14 "${items[@]}" 2>&1 >/dev/tty) || return 1
    hidden=0
    case $pick in
      __rescan) continue ;;
      __skip)   return 1 ;;
      __hidden) ssid=$(dialog --inputbox "Network name (SSID):" 8 56 2>&1 >/dev/tty) || continue; hidden=1 ;;
      *)        ssid=$pick ;;
    esac
    pw=""
    if (( hidden )) || [[ -n ${secs[$ssid]:-} && ${secs[$ssid]} != "--" ]]; then
      pw=$(dialog --insecure --passwordbox "Password for \"$ssid\"  (leave empty for an open network):" 9 64 2>&1 >/dev/tty) || continue
    fi
    clear
    args=(device wifi connect "$ssid" ifname "$dev")
    [[ -n $pw ]] && args+=(password "$pw")
    (( hidden )) && args+=(hidden yes)
    echo "Connecting to \"$ssid\" ..."
    if sudo nmcli "${args[@]}"; then
      for i in {1..15}; do online && return 0; sleep 2; done
      dialog --msgbox "Connected to \"$ssid\" but there is no internet access.\n\nPick the network again or another one." 9 60 >/dev/tty
    else
      dialog --msgbox "Could not connect to \"$ssid\".\n\nWrong password? Try again." 8 52 >/dev/tty
    fi
  done
}

net_diag() {
  echo "--- network diagnostics ---"
  ip -br link; ip -4 -br addr; ip -4 route
  nmcli device status 2>/dev/null
  sudo journalctl -k -b --no-pager 2>/dev/null | grep -i -E 'usb|eth|enx|r8152|ax88|cdc_|link is' | tail -n 12
  echo "---------------------------"
}

ensure_net() {  # 0 = online (recovers or asks for Wi-Fi when needed)
  local k
  online && return 0
  echo "No internet connection."
  net_recover && return 0
  net_diag 2>&1 | tee -a "$HOME/.local/state/archpost.net.log"
  # a system upgrade replaces the running kernel's module directory: drivers (USB NIC, ...) can no longer load
  if [[ ! -d /usr/lib/modules/$(uname -r) ]]; then
    echo "${C_Y}The running kernel ($(uname -r)) was replaced by an upgrade, so its drivers cannot load any more.${C_0}"
    echo "A reboot fixes this; the post-install continues by itself after you log in."
    KEEP_PENDING=1
    printf 'Reboot now? [y/N] '; read -rn1 k </dev/tty; echo
    [[ $k == [yY] ]] && sudo reboot
    return 1
  fi
  wifi_tui
}

countdown() {  # countdown <seconds>: Enter = start now, c = cancel (returns 1)
  local n=$1 k
  while (( n > 0 )); do
    printf '\r\033[K  Post-install starts in %2d s    [Enter] start now    [c] cancel ' "$n"
    if read -rsn1 -t1 k </dev/tty; then
      case $k in c|C) echo; return 1 ;; "") break ;; esac
    fi
    n=$((n - 1))
  done
  echo; return 0
}

if (( FIRSTRUN )); then
  clear
  printf '%s=== Arch post-install (phase 2) ===%s\n\n' "$C_B" "$C_0"
  if online; then
    echo "Internet connection: OK."
    countdown 30 || { echo "Cancelled. Run  bash ~/archpost.sh  when you are ready."; exit 0; }
  else
    echo "No internet connection: choose a Wi-Fi network (or plug in a cable)."
    ensure_net || { echo "No network. Connect (nmtui / iwctl), then run  bash ~/archpost.sh"; exit 0; }
  fi
fi
ensure_net || { echo "No internet connection: cannot continue. Connect, then run  bash ~/archpost.sh"; exit 1; }
command -v dialog >/dev/null || sudo pacman -S --needed --noconfirm dialog >/dev/null
command -v lua    >/dev/null || sudo pacman -S --needed --noconfirm lua    >/dev/null

# opencode first, so the "o" entry of the failure menu works from the very first step
export PATH="$HOME/.opencode/bin:$PATH"
if ! command -v opencode >/dev/null; then
  echo "Installing opencode (AI help if a step fails) ..."
  sudo pacman -S --needed --noconfirm opencode >/dev/null 2>&1 \
    || curl -fsSL https://opencode.ai/v2/install 2>/dev/null | bash >/dev/null 2>&1 || true
  if command -v opencode >/dev/null; then echo "opencode is ready."; else echo "warning: opencode could not be installed (no AI help)."; fi
fi
command -v yay >/dev/null || { echo "yay not found (install it first)."; exit 1; }

# ══════════════════════════ EDIT YOUR DEFAULTS HERE ══════════════════════════
# ollama/ollama-rocm 0.40.17-1 on Arch were mismatched (ROCm backend needs libggml-base.so.1) -> CPU fallback.
# If the backend is broken, this version is installed from the Arch archive and pinned in IgnorePkg.
OLLAMA_PIN="0.40.14-1"
LLM_FILES=(chat_web.py index.html)   # files of sharicov/web_chat_ollama copied to ~/llm (add more names here)
KEYBIND_MENU_REPO=https://github.com/sharicov/keybind-menu   # searchable Hyprland shortcut menu (runs its install.sh)
HYPE_REPO=https://github.com/omacom/hype.git      # Markdown presentations (PDF / PowerPoint export); built in place, the checkout must stay
HYPE_DIR=$HOME/.local/share/hype
THEMES_REPO=https://github.com/bjarneo/100-themes  # 100 Omarchy themes x 5 variants for Hype; the clone is about 4 GB (backgrounds)
THEMES_DIR=$HOME/.local/share/100-themes
PDF_HANDLER=signed.desktop   # default PDF app (jsignpdf.desktop would be JSignPdf)
PDF_REMOVE='chromium.desktop;google-chrome.desktop;google-chrome-stable.desktop;google-chrome-beta.desktop;google-chrome-unstable.desktop;org.chromium.Chromium.desktop'   # browsers dropped from the PDF "Open With" list
GLIFF_REPO=https://github.com/omacom/gliff.git   # Hyprland remote desktop over SSH (built with makepkg via its bin/install)
FLIGHTDECK_PKG=astra-flightdeck   # AUR: Hyprland/Caelestia config manager (builds from source; astra-flightdeck-bin is precompiled)
MC_CONFIG_REPO=https://github.com/sharicov/mc_config         # Midnight Commander setup for games/ROMs (runs mc_config.sh)
# "caelestia install" is answered by reading its prompts: whenever the output matches a pattern below
# (regex, case-insensitive) the answer is sent ('' = just Enter). Prompts that match nothing are left to you:
# type your answer in the same window. Patterns are checked in the order the text appears.
CAELESTIA_RULES=(
  'press enter|enter to continue'  ''     # first prompt
  'back up the config'             'n'    # Back up the config directory? [Y/n]
  'components to enable'           ''
  'clean ?build'                   ''     # Package(s) to cleanBuild?
  'diffs to show'                  ''
  'remove make dependencies'       'y'    # Remove make dependencies after install [y/N]
  'import\?'                       'y'    # PGP keys
  'remove caelestia-shell-plugins-git\?'  'y'   # repo caelestia-shell replaces the plugins build; the plugins step puts it back
  'proceed with installation'      ''     # asked twice (or more): Enter every time
)
MODELS="qwen3.5:9b qwen3-coder"   # space-separated tags from ollama.com/library

# unattended yay: no diff/clean/edit prompts, build deps removed automatically
YAY_OPTS=(--noconfirm --answerclean None --answerdiff None --answeredit None --answerupgrade None --removemake)

STEP_LIST='gpu|Graphics drivers + Ollama backend (NVIDIA / Radeon / Intel / auto)|on
services|Start and enable services|on
ollamagpu|Ollama GPU access + diagnostics (for the chosen GPU)|on
snapper|Configure snapper for / (+ snap-pac, timers)|on
caelestia|Caelestia: CLI, hypr-user.lua, caelestia install, hypr link|on
containers|Docker: Portainer + Open WebUI|on
ollama|Pull Ollama models + GPU check|on
playwright|playwright install firefox|on
llm|Copy the web_chat_ollama files (chat_web.py, index.html) to ~/llm|on
keybinds|keybind-menu: searchable Hyprland shortcut menu (SUPER + ALT + K)|on
bluetooth|Bluetooth: service, blueman tray applet (autostart), Caelestia shell reload|on
mcconfig|mc_config: Midnight Commander for games and ROMs|on
flightdeck|FlightDeck: Hyprland / Caelestia configuration manager (AUR)|on
gliff|gliff: Hyprland remote desktop over SSH (built from source)|on
mousepad|Mousepad text editor, default for text files|on
signed|Signed: PDF editor from Omarchy (default for PDF files)|on
hype|Hype: Markdown presentations, export to PDF / PowerPoint (built from source)|on
themes100|100 Omarchy themes for Hype (about 4 GB download, plus the installed copies)|on
tailscale|Tailscale: install, enable tailscaled, log in (opens a login URL)|on
opencode|Install opencode (AI CLI for fixing the OS)|on
plugins|Caelestia shell plugins (right after caelestia install, same session)|on'

SVC_LIST='sshd|SSH server|on
qemu-guest-agent|QEMU guest agent|on
fstrim.timer|Weekly TRIM|on
paccache.timer|Pacman cache cleanup|on
grub-btrfsd|Btrfs snapshots in GRUB menu|on
docker|Docker daemon|on
libvirtd|libvirt daemon|on
ollama|Ollama server|on'
GPU_radeon='vulkan-radeon|AMD Vulkan driver|on
lib32-vulkan-radeon|AMD Vulkan driver 32-bit|on
amdgpu_top|AMD GPU monitor|on
ollama-rocm|Ollama ROCm backend|on
rocm-hip-runtime|ROCm HIP runtime|on
rocminfo|ROCm device info|on'
GPU_nvidia='nvidia-open|NVIDIA open kernel modules (Turing / RTX 20 and newer)|on
nvidia-utils|NVIDIA userspace driver|on
lib32-nvidia-utils|NVIDIA userspace driver 32-bit|on
nvidia-settings|NVIDIA settings GUI|on
ollama-cuda|Ollama CUDA backend|on'
GPU_nvidia_legacy='nvidia-580xx-dkms|NVIDIA legacy driver for GTX 900/1000 (AUR)|on
nvidia-580xx-utils|NVIDIA legacy userspace (AUR)|on
lib32-nvidia-580xx-utils|NVIDIA legacy userspace 32-bit (AUR)|on
linux-headers|Kernel headers (needed for DKMS)|on
ollama-bin|Ollama prebuilt binary (replaces repo ollama)|on
ollama-cuda12-bin|Ollama CUDA 12 backend for Maxwell/Pascal|on'
GPU_intel='vulkan-intel|Intel Vulkan driver|on
lib32-vulkan-intel|Intel Vulkan driver 32-bit|on
intel-media-driver|VA-API video acceleration|on
intel-gpu-tools|intel_gpu_top and friends|on
ollama-vulkan|Ollama Vulkan backend|on'
# (greetd and NetworkManager are deliberately not here: restarting them would
#  kill your session or network.)
# ═════════════════════════════════════════════════════════════════════════════

declare -A STEP SVC
init_sel() { local -n S=$2; local k d s; while IFS='|' read -r k d s; do [[ -n $k ]] && S[$k]=$s; done <<<"$1"; }
init_sel "$STEP_LIST" STEP
init_sel "$SVC_LIST" SVC

done_before() { grep -qx "$1" "$STATE"; }
for k in "${!STEP[@]}"; do done_before "$k" && STEP[$k]=off; done

# What was chosen in archinstall.sh (it writes this file into the new home). Without it (older install, other
# installer) the answer comes from what is actually installed.
CHOICES=$HOME/.local/state/archinstall.choices
chose() { [[ -f $CHOICES ]] && grep -qx "$1=$2" "$CHOICES"; }       # chose pkg docker, chose svc ollama
wants_pkg() { if [[ -f $CHOICES ]]; then chose pkg "$1"; else pacman -Q "$1" &>/dev/null; fi; }
# step defaults follow those choices (any step can still be switched on in the menu)
declare -A NOWANT=()            # steps whose package you did not choose in archinstall (also used by the existing-system menu)
nowant() { local i; for i in "$@"; do STEP[$i]=off; NOWANT[$i]=1; done; }
wants_pkg caelestia-cli     || nowant caelestia plugins keybinds
wants_pkg docker            || nowant containers
wants_pkg python-playwright || nowant playwright
wants_pkg mc                || nowant mcconfig
# "caelestia install" pulls the repo caelestia-shell, which replaces the plugins build: the plugins step must run
# again whenever the shell is not the plugins build, whatever the done-list says
if wants_pkg caelestia-cli; then
  if [[ ${STEP[caelestia]} == on ]] || ! pacman -Q caelestia-shell-plugins-git &>/dev/null; then STEP[plugins]=on; fi
fi

dlg() { dialog "$@" 2>&1 >/dev/tty; }
msg() { dialog --msgbox "$1" 10 66 >/dev/tty; }

GPU_VENDOR="" GPU_LEGACY=0
GPU_STATE=$HOME/.local/state/archpost.gpu
declare -A GSEL

# prints amd | nvidia | intel (the boot/primary GPU if known, else the first one found); empty if none
detect_gpu() {
  local d cls v first="" pick=""
  for d in "${PCI_SYSFS:-/sys/bus/pci/devices}"/*; do
    [[ -r $d/class && -r $d/vendor ]] || continue
    cls=$(<"$d/class"); [[ $cls == 0x03* ]] || continue
    case $(<"$d/vendor") in 0x1002) v=amd ;; 0x10de) v=nvidia ;; 0x8086) v=intel ;; *) continue ;; esac
    [[ -n $first ]] || first=$v
    if [[ -r $d/boot_vga && $(<"$d/boot_vga") == 1 ]]; then pick=$v; fi
  done
  echo "${pick:-$first}"
}

choose_gpu() {
  local det c data
  det=$(detect_gpu); [[ $det == amd ]] && det=radeon
  c=$(dlg --title "Graphics" --cancel-label "Skip" --menu "Install drivers and the Ollama backend for which GPU?" 16 74 4 \
      auto   "1. Automatic (detected: ${det:-nothing recognised})" \
      nvidia "2. NVIDIA" \
      radeon "3. AMD Radeon" \
      intel  "4. Intel") || return 1
  if [[ $c == auto ]]; then
    [[ -n $det ]] || { msg "No NVIDIA, AMD or Intel GPU was detected (a virtual GPU?). Pick one manually."; return 1; }
    c=$det
  fi
  GPU_LEGACY=0
  if [[ $c == nvidia ]]; then
    dialog --title "NVIDIA generation" --yesno "Is the card Turing (GTX 16xx / RTX 20xx) or newer?\n\nYes: nvidia-open (official repo).\nNo (GTX 900/1000 or older): legacy 580xx driver from the AUR." 11 70 >/dev/tty || { c=nvidia_legacy; GPU_LEGACY=1; }
  fi
  local -n D="GPU_$c"; data=$D
  GSEL=(); init_sel "$data" GSEL
  pick "GPU packages: $c" "$data" GSEL || return 1
  GPU_VENDOR=${c%%_*}
  echo "$GPU_VENDOR" > "$GPU_STATE"
}
pick() {  # pick "Title" "data" ARRAYNAME
  local title=$1 data=$2; local -n S=$3
  local -a args=(); local k d s out
  while IFS='|' read -r k d s; do [[ -n $k ]] && args+=("$k" "$d" "${S[$k]}"); done <<<"$data"
  out=$(dlg --separate-output --title "$title" --checklist "SPACE = toggle   ENTER = confirm" 22 76 14 "${args[@]}") || return 1
  while IFS='|' read -r k d s; do [[ -n $k ]] && S[$k]=off; done <<<"$data"
  while read -r k; do [[ -n $k ]] && S[$k]=on; done <<<"$out"
}

# ─────────────────────────────── TUI / auto ───────────────────────────────────
nvidia_is_legacy() {  # Pascal/Maxwell and older (PCI device id below 0x1e00) need the 580xx driver
  local d id
  for d in "${PCI_SYSFS:-/sys/bus/pci/devices}"/*; do
    [[ -r $d/vendor && $(<"$d/vendor") == 0x10de && -r $d/class && $(<"$d/class") == 0x03* ]] || continue
    id=$(<"$d/device"); (( 16#${id#0x} < 16#1e00 )) && return 0
  done
  return 1
}

auto_gpu() {  # unattended GPU choice
  local det c="" data
  det=$(detect_gpu)
  case $det in amd) c=radeon ;; nvidia) c=nvidia ;; intel) c=intel ;; *) return 1 ;; esac
  GPU_LEGACY=0
  if [[ $c == nvidia ]] && nvidia_is_legacy; then c=nvidia_legacy; GPU_LEGACY=1; fi
  local -n D="GPU_$c"; data=$D
  GSEL=(); init_sel "$data" GSEL
  GPU_VENDOR=${c%%_*}
  echo "$GPU_VENDOR" > "$GPU_STATE"
  echo "GPU detected automatically: $c"
}


# step order and titles (used by the existing-system scan and by the runner)
ORDER=(gpu services ollamagpu snapper caelestia plugins bluetooth keybinds containers ollama llm mcconfig flightdeck gliff mousepad signed hype themes100 playwright tailscale opencode)
declare -A TITLE=(
  [gpu]="Graphics drivers + Ollama backend"      [services]="Starting and enabling services"
  [ollamagpu]="Ollama GPU access + diagnostics"  [snapper]="Btrfs snapshots (snapper + snap-pac)"
  [caelestia]="Caelestia CLI + desktop shell"    [containers]="Docker containers (Portainer, Open WebUI)"
  [ollama]="Pulling Ollama models"               [playwright]="Playwright browser"
  [llm]="web_chat_ollama scripts -> ~/llm"
  [keybinds]="keybind-menu (Hyprland shortcut menu)"  [bluetooth]="Bluetooth service, blueman applet, shell reload"  [mcconfig]="Midnight Commander setup (mc_config)"  [flightdeck]="FlightDeck (Hyprland config manager)"  [gliff]="gliff (remote desktop)"  [tailscale]="Tailscale"  [mousepad]="Mousepad (text editor)"  [signed]="Signed (PDF editor)"  [hype]="Hype (presentations)"  [themes100]="100 Omarchy themes"
  [opencode]="opencode AI CLI"                   [plugins]="Caelestia shell plugins")

# ───────────────── existing system: scan, conflicts, per-step decisions ─────────────────
# A first login after archinstall.sh (--firstrun, or the pending marker) is a FRESH system: everything runs unattended
# as before. Any other run is an UPDATE of an existing system: every step is probed read-only (no sudo, no network),
# you see what is there, what is missing and what is in conflict, and you decide per step.
#   --existing / --fresh   force a mode          --yes     no questions (install what is missing, skip conflicts)
#   --update               also refresh steps that are already ok (AUR packages are reinstalled, checkouts pulled)
PENDING=$HOME/.local/state/archpost.pending
EXISTING=1
{ (( FIRSTRUN )) || [[ -f $PENDING ]]; } && EXISTING=0
[[ $MODE_FORCE == fresh ]] && EXISTING=0
[[ $MODE_FORCE == existing ]] && EXISTING=1
{ [[ -t 0 && -t 1 ]] && command -v dialog >/dev/null; } || YES=1     # no terminal: never ask

declare -A PST=() PINFO=() PCONF=() ACTION=() RES=()
declare -a KEPT=()
SOFTKEEP=" mousepad signed "      # "keep" for these still runs the step: it installs the package, only the association stays
YNEED=(--needed)                  # AUR installs: --needed normally, nothing (= reinstall) for an update

st()   { PST[$1]=$2; PINFO[$1]=$3; }                       # st ID missing|ok|partial|conflict "text"
inst() { pacman -Q "$1" &>/dev/null; }
mime_default() {                  # current [Default Applications] entry of a MIME type (first desktop file)
  awk -v k="$1" '/^\[/{s=$0} s=="[Default Applications]" && index($0,k"=")==1 {sub(/^[^=]*=/,""); sub(/;.*/,""); print; exit}' \
    "${XDG_CONFIG_HOME:-$HOME/.config}/mimeapps.list" 2>/dev/null
}
svc_units() {                     # units the services step enables: chosen in archinstall, else the SVC defaults
  local u
  if [[ -f $CHOICES ]]; then sed -n 's/^svc=//p' "$CHOICES" | grep -v -x -E 'NetworkManager|iwd|greetd' || true
  else for u in "${!SVC[@]}"; do [[ ${SVC[$u]} == on ]] && echo "$u"; done; fi
}

probe_gpu() {
  local det c k d s; local -a miss=() wrong=()
  det=$(detect_gpu)
  case $det in amd) c=radeon ;; nvidia) c=nvidia ;; intel) c=intel ;; *) st gpu ok "no NVIDIA/AMD/Intel GPU detected: nothing to do"; return ;; esac
  [[ $c == nvidia ]] && nvidia_is_legacy && c=nvidia_legacy
  local -n D="GPU_$c"
  while IFS='|' read -r k d s; do
    if [[ -n $k && $s == on ]]; then inst "$k" || miss+=("$k"); fi
  done <<<"$D"
  case ${c%%_*} in
    radeon) inst ollama-cuda && wrong+=(ollama-cuda) ;;
    nvidia) inst ollama-rocm && wrong+=(ollama-rocm) ;;
    intel)  inst ollama-cuda && wrong+=(ollama-cuda); inst ollama-rocm && wrong+=(ollama-rocm) ;;
  esac
  if ((${#wrong[@]})); then
    st gpu conflict "$c GPU, but ${wrong[*]} (another vendor's Ollama backend) is installed"
    PCONF[gpu]=$'replace|Remove '"${wrong[*]}"$' and install the right drivers\nkeep|Keep what is installed, skip this step'
  elif ((${#miss[@]})); then st gpu partial "missing: ${miss[*]}"
  else st gpu ok "$c drivers and Ollama backend installed"; fi
}

probe_services() {
  local u; local -a down=() absent=()
  for u in $(svc_units); do
    systemctl cat "$u" &>/dev/null || { absent+=("$u"); continue; }
    if ! { systemctl is-active --quiet "$u" && systemctl is-enabled --quiet "$u"; }; then down+=("$u"); fi
  done
  if ((${#down[@]})); then st services partial "not enabled or not running: ${down[*]}"
  elif ((${#absent[@]})); then st services ok "all running (not installed: ${absent[*]})"
  else st services ok "all chosen services run"; fi
}

probe_ollamagpu() {
  id ollama &>/dev/null || { st ollamagpu missing "no ollama user (the graphics step installs Ollama)"; return; }
  local g; g=$(id -nG ollama 2>/dev/null)
  if [[ -f /etc/systemd/system/ollama.service.d/gpu.conf && " $g " == *" render "* && " $g " == *" video "* ]]; then
    st ollamagpu ok "service drop-in and render/video groups are set"
  else st ollamagpu partial "GPU access for the ollama service is not set up"; fi
}

probe_snapper() {
  if [[ $(findmnt -no FSTYPE / 2>/dev/null) != btrfs ]]; then st snapper ok "root is not btrfs: not applicable"; return; fi
  inst snapper || { st snapper missing "snapper is not installed"; return; }
  if [[ -f /etc/snapper/configs/root ]] && inst snap-pac; then st snapper ok "root config and snap-pac present"
  else st snapper partial "snapper installed, root config or snap-pac missing"; fi
}

probe_caelestia() {
  local H=$HOME/.config/hypr T=$HOME/.local/state/caelestia/dots/hypr
  inst caelestia-cli || { st caelestia missing "caelestia-cli is not installed"; return; }
  if [[ -L $H && $(readlink -f "$H") == "$(readlink -f "$T")" ]]; then st caelestia ok "installed, ~/.config/hypr links to the Caelestia dots"
  elif [[ -e $H || -L $H ]]; then
    st caelestia conflict "~/.config/hypr is not the Caelestia link (your own config?)"
    PCONF[caelestia]=$'replace|Back it up (~/.config/hypr.bak.<time>) and link the Caelestia config\nkeep|Keep it, skip this step'
  else st caelestia partial "caelestia-cli installed, config not linked"; fi
}

probe_plugins() {
  local p=0 s=0; inst caelestia-shell-plugins-git && p=1; inst caelestia-shell && s=1
  if ((s)); then
    st plugins conflict "the repo caelestia-shell is installed; the plugins build replaces it"
    PCONF[plugins]=$'replace|Remove caelestia-shell, install caelestia-shell-plugins-git, reload the shell\nkeep|Keep the repo shell (no plugins), skip this step'
  elif ((p)); then st plugins ok "plugins build installed, repo shell absent"
  else st plugins missing "no Caelestia shell installed"; fi
}

probe_bluetooth() {
  local f=$HOME/.config/caelestia/hypr-user.lua; local -a m=() pk=()
  inst bluez || pk+=(bluez); inst bluez-utils || pk+=(bluez-utils); inst blueman || pk+=(blueman)
  if ((${#pk[@]} == 3)); then st bluetooth missing "bluez, bluez-utils and blueman are not installed"; return; fi
  m+=("${pk[@]}")
  systemctl is-enabled --quiet bluetooth || m+=("service not enabled")
  systemctl is-active --quiet bluetooth || m+=("service not running")
  grep -qs 'blueman-applet' "$f" || m+=("applet autostart")
  if ((${#m[@]})); then st bluetooth partial "missing: ${m[*]}"; else st bluetooth ok "installed, service running, applet autostarts"; fi
}

probe_keybinds() {
  local f=$HOME/.config/caelestia/hypr-user.lua
  if [[ -x $HOME/.local/bin/keybind-menu ]] && grep -qs 'keybind-menu' "$f"; then st keybinds ok "installed, loader line in hypr-user.lua"
  elif [[ -x $HOME/.local/bin/keybind-menu ]]; then st keybinds partial "installed, loader line missing in hypr-user.lua"
  else st keybinds missing "not installed"; fi
}

probe_containers() {
  command -v docker >/dev/null || { st containers missing "docker is not installed"; return; }
  local names; names=$(docker ps -a --format '{{.Names}}' 2>/dev/null || sudo -n docker ps -a --format '{{.Names}}' 2>/dev/null || true)
  local p=0 o=0; grep -qx portainer <<<"$names" && p=1; grep -qx open-webui <<<"$names" && o=1
  if ((p && o)); then st containers ok "portainer and open-webui exist"
  elif ((p || o)); then st containers partial "only one of portainer / open-webui exists"
  else st containers missing "portainer and open-webui not found (or docker not reachable without sudo)"; fi
}

probe_ollama() {
  command -v ollama >/dev/null || { st ollama missing "ollama is not installed"; return; }
  local have m; local -a miss=()
  have=$(timeout 8 ollama list 2>/dev/null | awk 'NR>1{print $1}')
  if [[ -z $have ]]; then st ollama partial "no models listed (service not running, or none pulled)"; return; fi
  for m in $MODELS; do grep -qxF "$m" <<<"$have" || grep -qxF "$m:latest" <<<"$have" || miss+=("$m"); done
  if ((${#miss[@]})); then st ollama partial "models not pulled: ${miss[*]}"; else st ollama ok "all listed models are pulled"; fi
}

probe_llm() {
  local f; local -a miss=()
  for f in "${LLM_FILES[@]}"; do [[ -f $HOME/llm/$f ]] || miss+=("$f"); done
  if ((${#miss[@]} == ${#LLM_FILES[@]})); then st llm missing "~/llm has none of the files"
  elif ((${#miss[@]})); then st llm partial "missing in ~/llm: ${miss[*]}"
  else st llm ok "~/llm has ${LLM_FILES[*]}"; fi
}

probe_mcconfig() {
  if [[ -f $HOME/.config/mc/mc.ext.ini && -x $HOME/bin/umu-run-wrapper ]]; then st mcconfig ok "mc config and umu wrapper present"
  elif [[ -e $HOME/.config/mc || -e $HOME/bin/umu-run-wrapper ]]; then st mcconfig partial "mc_config only partly applied"
  else st mcconfig missing "not applied"; fi
}

probe_flightdeck() {
  local v; local -a have=()
  for v in astra-flightdeck astra-flightdeck-bin astra-flightdeck-git; do inst "$v" && have+=("$v"); done
  if ((${#have[@]} == 0)); then st flightdeck missing "not installed"
  elif [[ " ${have[*]} " == *" $FLIGHTDECK_PKG "* ]]; then st flightdeck ok "$FLIGHTDECK_PKG installed"
  else
    st flightdeck conflict "${have[*]} installed; this script installs $FLIGHTDECK_PKG (they exclude each other)"
    PCONF[flightdeck]=$'replace|Replace '"${have[*]}"' with '"$FLIGHTDECK_PKG"$'\nkeep|Keep '"${have[*]}"$', skip this step'
  fi
}

probe_gliff() { if inst gliff; then st gliff ok "gliff installed"; else st gliff missing "not installed"; fi; }

probe_mousepad() {
  inst mousepad || { st mousepad missing "mousepad is not installed"; return; }
  local cur; cur=$(mime_default text/plain)
  if [[ $cur == org.xfce.mousepad.desktop ]]; then st mousepad ok "installed, default for text files"
  elif [[ -z $cur ]]; then st mousepad partial "installed, not the default for text files"
  else
    st mousepad conflict "text files currently open in $cur"
    PCONF[mousepad]=$'replace|Make Mousepad the default for text files\nkeep|Keep '"$cur"$' as the default'
  fi
}

probe_signed() {
  inst signed || { st signed missing "signed is not installed"; return; }
  local cur; cur=$(mime_default application/pdf)
  if [[ $cur == "$PDF_HANDLER" ]]; then st signed ok "installed, default for PDF files"
  elif [[ -z $cur ]]; then st signed partial "installed, not the default for PDF files"
  else
    st signed conflict "PDF files currently open in $cur"
    PCONF[signed]=$'replace|Make '"$PDF_HANDLER"$' the default and drop Chromium/Chrome from the PDF list\nkeep|Keep '"$cur"$' as the default'
  fi
}

probe_hype() {
  local msg
  if [[ ! -e $HYPE_DIR ]]; then st hype missing "not installed"; return; fi
  if [[ ! -d $HYPE_DIR/.git ]]; then msg="$HYPE_DIR exists but is not a git checkout"
  elif [[ -n $(git -C "$HYPE_DIR" status --porcelain --untracked-files=no 2>/dev/null) ]]; then msg="local changes in $HYPE_DIR"; fi
  if [[ -n ${msg:-} ]]; then
    st hype conflict "$msg"
    PCONF[hype]=$'replace|Move it to <dir>.bak.<time> and install fresh\nkeep|Keep it as it is, skip this step'
  elif [[ -x $HYPE_DIR/build/hype && -L $HOME/.local/bin/hype ]]; then st hype ok "built, linked in ~/.local/bin"
  else st hype partial "checkout exists, not built or not linked"; fi
}

probe_themes100() {
  local n; n=$(find "$HOME/.config/omarchy/themes" -maxdepth 2 -name .100-themes 2>/dev/null | wc -l)
  if ((n >= 100)); then st themes100 ok "$n themes installed"
  elif ((n > 0)); then st themes100 partial "only $n themes installed"
  else st themes100 missing "not installed"; fi
}

probe_playwright() {
  command -v playwright >/dev/null || { st playwright missing "playwright is not installed"; return; }
  if compgen -G "$HOME/.cache/ms-playwright/firefox-*" >/dev/null; then st playwright ok "Firefox for Playwright is installed"
  else st playwright missing "Firefox for Playwright is not installed"; fi
}

probe_tailscale() {
  inst tailscale || { st tailscale missing "not installed"; return; }
  systemctl is-enabled --quiet tailscaled || { st tailscale partial "installed, tailscaled not enabled"; return; }
  if tailscale ip -4 &>/dev/null; then st tailscale ok "logged in ($(tailscale ip -4 2>/dev/null | head -n1))"
  else st tailscale partial "enabled, not logged in (tailscale up)"; fi
}

probe_opencode() {
  if command -v opencode >/dev/null || [[ -x $HOME/.opencode/bin/opencode ]]; then st opencode ok "installed"; else st opencode missing "not installed"; fi
}

scan_state() {
  local id
  for id in "${ORDER[@]}"; do
    if declare -F "probe_$id" >/dev/null; then "probe_$id"; else st "$id" missing "(no check for this step)"; fi
  done
}

state_tag() { case $1 in ok) echo "ok     " ;; missing) echo "missing" ;; partial) echo "partial" ;; conflict) echo "CONFLICT" ;; esac; }

show_scan() {
  local id c
  echo; echo "════════ Existing system: what is already there ════════"
  for id in "${ORDER[@]}"; do
    case ${PST[$id]} in ok) c=$C_G ;; conflict) c=$C_R ;; *) c=$C_Y ;; esac
    printf '%s%-9s%s %-11s %s\n' "$c" "$(state_tag "${PST[$id]}")" "$C_0" "$id" "${PINFO[$id]}"
  done
  echo
}

# dialog menu for one conflict: sets RES[id] (replace|keep) and returns 1 when the step must not run
resolve_conflict() {
  local id=$1 line k l c; local -a opts=()
  while IFS='|' read -r k l; do [[ -n $k ]] && opts+=("$k" "$l"); done <<<"${PCONF[$id]}"
  c=$(dlg --title "Conflict: ${TITLE[$id]%%:*}" --cancel-label "Skip step" \
      --menu "${PINFO[$id]}\n\nWhat should happen?" 16 78 ${#opts[@]} "${opts[@]}") || c=keep
  RES[$id]=$c
  if [[ $c == keep && $SOFTKEEP != *" $id "* ]]; then KEPT+=("KEEP  $id (conflict: ${PINFO[$id]}; kept as it is)"); return 1; fi
  return 0
}

existing_flow() {
  local id s def out k lbl; local -a args=()
  scan_state; show_scan
  # defaults: a step you did not choose at install stays off; otherwise the state decides (ok = off, the rest = on)
  for id in "${ORDER[@]}"; do
    s=${PST[$id]}; def=on
    [[ $s == ok ]] && def=off
    (( UPDATE )) && [[ $s == ok ]] && def=on
    [[ ${NOWANT[$id]:-0} == 1 ]] && def=off
    STEP[$id]=$def
  done
  if (( ! YES )); then
    for id in "${ORDER[@]}"; do
      lbl=$(printf '%s  %s' "$(state_tag "${PST[$id]}")" "${PINFO[$id]}")
      args+=("$id" "${lbl:0:64}" "${STEP[$id]}")
    done
    out=$(dlg --separate-output --title "Existing system: what should run?" --cancel-label "Quit" \
        --checklist "ok = already there (select = update/reinstall)   missing/partial = install   CONFLICT = you decide next" \
        24 80 15 "${args[@]}") || exit 0
    for id in "${ORDER[@]}"; do STEP[$id]=off; done
    while read -r k; do [[ -n $k ]] && STEP[$k]=on; done <<<"$out"
  fi
  for id in "${ORDER[@]}"; do
    s=${PST[$id]}
    if [[ ${STEP[$id]} != on ]]; then
      [[ $s == ok ]] && KEPT+=("KEEP  $id (already there: ${PINFO[$id]})")
      [[ $s == conflict && $YES == 1 && ${NOWANT[$id]:-0} != 1 ]] && KEPT+=("KEEP  $id (conflict skipped, run without --yes to decide: ${PINFO[$id]})")
      continue
    fi
    case $s in
      ok) ACTION[$id]=update ;;
      conflict)
        if (( YES )); then
          RES[$id]=keep
          if [[ $SOFTKEEP == *" $id "* ]]; then ACTION[$id]=install
          else STEP[$id]=off; KEPT+=("KEEP  $id (conflict skipped, run without --yes to decide: ${PINFO[$id]})"); fi
        else resolve_conflict "$id" && ACTION[$id]=install || STEP[$id]=off
        fi ;;
      *) ACTION[$id]=install ;;
    esac
  done
  # steps that cannot work without another step's result are switched off with a note instead of failing
  dep_off() { STEP[$1]=off; KEPT+=("KEEP  $1 ($2)"); }
  if ! command -v ollama >/dev/null && [[ ${STEP[gpu]} != on ]]; then
    [[ ${STEP[ollamagpu]} == on ]] && dep_off ollamagpu "Ollama is not installed and the graphics step is not running"
    [[ ${STEP[ollama]} == on ]]    && dep_off ollama    "Ollama is not installed and the graphics step is not running"
  fi
  if [[ ${STEP[keybinds]} == on && ${STEP[caelestia]} != on && ! -f $HOME/.config/hypr/hyprland/keybinds.lua ]]; then
    dep_off keybinds "needs the Caelestia config and the caelestia step is off"
  fi
  if [[ ${STEP[plugins]} == on && ${STEP[caelestia]} != on ]] && ! command -v caelestia >/dev/null; then
    dep_off plugins "needs caelestia-cli and the caelestia step is off"
  fi
  # Without the installer's choices file nothing says which services you want, so nothing is enabled on its own:
  # the installed-but-not-running ones are offered (none pre-selected); with --yes none are touched.
  if [[ ${STEP[services]} == on && ! -f $CHOICES ]]; then
    local data="" u d sdef
    for u in "${!SVC[@]}"; do SVC[$u]=off; done
    while IFS='|' read -r u d sdef; do
      [[ -n $u ]] || continue
      systemctl cat "$u" &>/dev/null || continue
      if systemctl is-active --quiet "$u" && systemctl is-enabled --quiet "$u"; then continue; fi
      data+="$u|$d|off"$'\n'
    done <<<"$SVC_LIST"
    if [[ -z $data ]]; then dep_off services "nothing to enable"
    elif (( YES )); then dep_off services "no archinstall choices on this system: run without --yes to pick services"
    else pick "Services to enable and start now (nothing is pre-selected)" "$data" SVC || STEP[services]=off
    fi
  fi
  # ~/.config/caelestia/hypr-user.lua holds your layouts, monitors and the hooks of other steps (keybind-menu loader,
  # blueman, FlightDeck's dofile): an existing file is only replaced when you say so
  WRITE_HYPR=0
  if [[ ${STEP[caelestia]} == on ]]; then
    if [[ ! -e $HOME/.config/caelestia/hypr-user.lua ]]; then WRITE_HYPR=1
    elif (( ! YES )); then
      out=$(dlg --title "hypr-user.lua" --menu "~/.config/caelestia/hypr-user.lua already exists.\n\nReplacing it drops the lines other steps added (keybind-menu loader, blueman applet, FlightDeck)." 14 78 2 \
          keep    "Keep my file (recommended)" \
          replace "Replace it with this script's version (a backup is made)") || out=keep
      [[ $out == replace ]] && WRITE_HYPR=1
    fi
  fi
  clear
}

WRITE_HYPR=0
if (( EXISTING )); then
  existing_flow
  echo "Existing system mode: $( (( YES )) && echo 'no questions (--yes)' || echo 'you decide per step')."
fi
if (( AUTO )); then
  (( EXISTING )) || echo "Unattended mode (run with --ask for menus)."
  if [[ ${STEP[gpu]} == on ]] && ! auto_gpu; then
    echo "No NVIDIA/AMD/Intel GPU detected (virtual GPU?): graphics step skipped."; STEP[gpu]=off
  fi
  (( EXISTING )) || { [[ ${STEP[caelestia]} == on ]] && WRITE_HYPR=1; }
else
  (( EXISTING )) || pick "Post-install steps (defaults follow your archinstall choices; done steps are off)" "$STEP_LIST" STEP || exit 0
  if [[ ${STEP[gpu]} == on ]]; then choose_gpu || STEP[gpu]=off; fi
  # with the choices file the services come from archinstall (no second menu)
  if [[ ${STEP[services]} == on && ! -f $CHOICES ]]; then pick "Services to enable and start now" "$SVC_LIST" SVC || exit 0; fi
  if [[ ${STEP[caelestia]} == on ]] && (( ! EXISTING )); then
    dialog --yesno "Write ~/.config/caelestia/hypr-user.lua (your keyboard layouts, monitors, workspaces)?\n\nAn existing file is backed up." 10 64 >/dev/tty && WRITE_HYPR=1
  fi
  if [[ ${STEP[ollama]} == on ]]; then
    MODELS=$(dlg --title "Ollama models" --inputbox "Models to pull (space-separated):" 8 60 "$MODELS") || exit 0
  fi
fi
clear

# ─────────────────────────────── steps ────────────────────────────────────────
ollama_backend_ok() {
  local f
  for f in /usr/lib/ollama/rocm_*/libggml-hip.so; do
    [[ -e $f ]] || return 1
    ldd "$f" 2>&1 | grep -q 'not found' && return 1
  done
  return 0
}

ollama_backend_fix() {
  if ollama_backend_ok; then echo "ollama-rocm backend loads fine ($(pacman -Q ollama-rocm))."; return 0; fi
  echo "ollama-rocm backend cannot load (missing libggml-base)."
  local A=https://archive.archlinux.org/packages/o
  echo "Installing $OLLAMA_PIN from the Arch archive and pinning it..."
  sudo pacman -U --noconfirm "$A/ollama/ollama-$OLLAMA_PIN-x86_64.pkg.tar.zst" "$A/ollama-rocm/ollama-rocm-$OLLAMA_PIN-x86_64.pkg.tar.zst"
  if ! grep -qE '^IgnorePkg.*ollama' /etc/pacman.conf; then
    if grep -q '^IgnorePkg' /etc/pacman.conf; then sudo sed -i -E '/^IgnorePkg/ s/$/ ollama ollama-rocm/' /etc/pacman.conf
    else sudo sed -i '/^\[options\]/a IgnorePkg = ollama ollama-rocm' /etc/pacman.conf; fi
  fi
  ollama_backend_ok || { echo "Backend still broken after pinning."; return 1; }
  echo "Pinned. Remove 'ollama ollama-rocm' from IgnorePkg once Arch ships a fixed build."
}

avoid_subnet_conflicts() {
  # libvirt's default network (virbr0) is 192.168.122.0/24 and docker0 is 172.17.0.0/16. In a VM on a
  # libvirt/QEMU host the real network often uses the same range: starting libvirtd/docker then hijacks
  # the route and the machine loses its network (DNS "unresolvable", mirrors unreachable).
  local used n new="" f=/etc/libvirt/qemu/networks/default.xml
  used=$(ip -4 route show | grep -v -E 'virbr|docker0|br-' || true)
  if [[ -f $f ]] && grep -q '192\.168\.122\.' "$f" && grep -q '^192\.168\.122\.' <<<"$used"; then
    for n in 150 151 152 153 154 155; do
      grep -q "^192\.168\.$n\." <<<"$used" || { new=192.168.$n; break; }
    done
    if [[ -n $new ]]; then
      echo "   192.168.122.0/24 is in use by this machine's real network: libvirt default network -> $new.0/24"
      sudo sed -i "s/192\.168\.122\./$new./g" "$f"
      if command -v virsh >/dev/null && systemctl is-active --quiet libvirtd; then
        sudo virsh net-destroy default >/dev/null 2>&1 || true
        sudo virsh net-define "$f" >/dev/null && sudo virsh net-start default >/dev/null || true
      fi
    fi
  fi
  if grep -q '^172\.17\.' <<<"$used" && [[ ! -s /etc/docker/daemon.json ]]; then
    echo "   172.17.0.0/16 is in use: docker0 will use 10.211.0.1/24 instead"
    sudo mkdir -p /etc/docker
    echo '{ "bip": "10.211.0.1/24" }' | sudo tee /etc/docker/daemon.json >/dev/null
  fi
}

step_services() {
  local u f; local -a units=()
  avoid_subnet_conflicts
  if [[ -f $CHOICES ]]; then
    # the services chosen in archinstall (units that did not exist yet at install time, like ollama, are done here);
    # networking and the login manager already run: restarting them would cut the session
    mapfile -t units < <(sed -n 's/^svc=//p' "$CHOICES" | grep -v -x -E 'NetworkManager|iwd|greetd' || true)
  else
    for u in "${!SVC[@]}"; do [[ ${SVC[$u]} == on ]] && units+=("$u"); done
  fi
  for u in "${units[@]}"; do
    if ! systemctl cat "$u" &>/dev/null; then echo "   skip $u (not installed)"; continue; fi
    f=$(systemctl show -p FragmentPath --value "$u" 2>/dev/null || true)
    if [[ -n $f ]] && ! grep -q '^\[Install\]' "$f"; then
      # no [Install] section: "systemctl enable" cannot work. Such units are started on demand
      # (udev, socket, D-Bus), so only start them when what they need is present.
      echo "   $u has no [Install] section: not enabling it"
      case $u in
        qemu-guest-agent|qemu-guest-agent.service)
          if [[ -e /dev/virtio-ports/org.qemu.guest_agent.0 ]]; then
            sudo systemctl start "$u" || echo "   warning: could not start $u"
          else
            echo "   no guest-agent channel in this machine (org.qemu.guest_agent.0 missing), so it cannot start."
            echo "   In the VM settings add the QEMU guest agent channel, then reboot: udev starts it by itself."
          fi ;;
        *) sudo systemctl start "$u" || echo "   warning: could not start $u" ;;
      esac
      continue
    fi
    sudo systemctl enable --now "$u" || echo "   warning: could not enable/start $u"
  done
}

step_gpu() {
  local -a pk=(); local k old
  for k in "${!GSEL[@]}"; do [[ ${GSEL[$k]} == on ]] && pk+=("$k"); done
  ((${#pk[@]})) || { echo "No GPU packages selected."; return 0; }
  if [[ ${RES[gpu]:-} == replace ]]; then   # you chose to drop another vendor's Ollama backend
    case $GPU_VENDOR in
      radeon) old=$(pacman -Qq | grep -x 'ollama-cuda' || true) ;;
      nvidia) old=$(pacman -Qq | grep -x 'ollama-rocm' || true) ;;
      *)      old=$(pacman -Qq | grep -E -x 'ollama-(cuda|rocm)' || true) ;;
    esac
    [[ -z $old ]] || sudo pacman -Rdd --noconfirm $old
  fi
  if [[ $GPU_LEGACY == 1 ]]; then
    # prebuilt CUDA 12 Ollama conflicts with the repo packages: remove those first (models in /var/lib/ollama stay)
    old=$(pacman -Qq | grep -E '^ollama(-cuda|-rocm|-vulkan)?$' || true)
    [[ -z $old ]] || sudo pacman -Rdd --noconfirm $old
  fi
  yay -S "${YNEED[@]}" "${YAY_OPTS[@]}" "${pk[@]}"
  if [[ $GPU_VENDOR == nvidia ]]; then
    printf 'options nvidia_drm modeset=1 fbdev=1\n' | sudo tee /etc/modprobe.d/nvidia.conf >/dev/null
    echo "NVIDIA: reboot before using the driver (the Hyprland session needs it loaded)."
  fi
  echo "GPU family: $GPU_VENDOR"
}

step_ollamagpu() {
  local V=${GPU_VENDOR:-}
  [[ -n $V ]] || V=$(cat "$GPU_STATE" 2>/dev/null || true)
  [[ -n $V ]] || { V=$(detect_gpu); [[ $V == amd ]] && V=radeon; }
  echo "GPU family: ${V:-unknown}"
  id ollama &>/dev/null || { echo "No ollama user: run the graphics step first (it installs the Ollama backend)."; exit 1; }
  [[ $V == radeon ]] && ollama_backend_fix
  # the service runs as user "ollama", NOT as you: it needs render+video for /dev/dri (and /dev/kfd on AMD)
  sudo usermod -aG render,video ollama
  sudo mkdir -p /etc/systemd/system/ollama.service.d
  local conf='[Service]\nSupplementaryGroups=render video\n'
  if [[ $V == intel ]]; then
    # Vulkan backend must be switched on; remove any OLLAMA_VULKAN=false left in other drop-ins
    sudo sed -i '/OLLAMA_VULKAN/d' /etc/systemd/system/ollama.service.d/*.conf 2>/dev/null || true
    conf+='Environment="OLLAMA_VULKAN=1"\n'
  fi
  printf "$conf" | sudo tee /etc/systemd/system/ollama.service.d/gpu.conf >/dev/null
  sudo chown ollama:ollama /var/lib/ollama
  sudo systemctl daemon-reload
  sudo systemctl enable ollama
  sudo systemctl restart ollama
  sleep 6
  echo "--- GPU device nodes"; ls -l /dev/kfd /dev/dri /dev/nvidia* 2>&1 || true
  case $V in
    radeon)
      echo "--- ROCm agents (6900 XT should show gfx1030)"
      (rocminfo 2>/dev/null | grep -E 'Marketing Name|gfx' | head -6) || echo "rocminfo: no ROCm agent found"
      echo "--- Ollama discovery log"
      journalctl -u ollama -b --no-pager | grep -iE 'rocm|gpu|inference compute|kfd|amdgpu|library' | tail -15 || true
      echo
      echo "If /dev/kfd is missing: the GPU is not passed through / amdgpu is not loaded (lspci -k, dmesg | grep -i amdgpu)."
      echo "If the log still says no GPU: add  Environment=HSA_OVERRIDE_GFX_VERSION=10.3.0  to the drop-in above." ;;
    nvidia)
      echo "--- nvidia-smi"
      nvidia-smi -L 2>&1 || echo "nvidia-smi failed: reboot after the driver install, then re-run this step."
      echo "--- Ollama discovery log"
      journalctl -u ollama -b --no-pager | grep -iE 'cuda|gpu|inference compute|nvidia|library' | tail -15 || true ;;
    intel)
      echo "--- Ollama discovery log (Vulkan)"
      journalctl -u ollama -b --no-pager | grep -iE 'vulkan|gpu|inference compute|library' | tail -15 || true ;;
    *) echo "GPU family unknown: no vendor-specific checks." ;;
  esac
}

step_snapper() {
  yay -S "${YNEED[@]}" "${YAY_OPTS[@]}" snapper snap-pac
  if sudo snapper list-configs | grep -q '^root'; then echo "root config already exists"; return 0; fi
  # standard procedure when /.snapshots is already a separate subvolume (@snapshots)
  mountpoint -q /.snapshots && sudo umount /.snapshots
  sudo rmdir /.snapshots
  sudo snapper -c root create-config /
  sudo btrfs subvolume delete /.snapshots
  sudo mkdir /.snapshots
  sudo mount -a
  sudo chmod 750 /.snapshots
  sudo systemctl enable --now snapper-timeline.timer snapper-cleanup.timer
  sudo snapper -c root list
}

# Runs "caelestia install" in a pty and answers prompts by matching the text it prints (see CAELESTIA_RULES).
caelestia_install_auto() {
  local PY
  PY=$(cat <<'PYEOF'
import fcntl, os, pty, re, select, sys, termios, tty
args = sys.argv[1:]
rules = [(re.compile(args[i], re.I), args[i + 1]) for i in range(0, len(args), 2)]
ansi = re.compile(r'\x1b\[[0-9;?]*[A-Za-z]|\x1b\][^\x07]*\x07')
pid, fd = pty.fork()
if pid == 0:
    os.execvp("caelestia", ["caelestia", "install"])
try:
    fcntl.ioctl(fd, termios.TIOCSWINSZ, fcntl.ioctl(1, termios.TIOCGWINSZ, b"\0" * 8))
except Exception:
    pass
tty_in = sys.stdin.isatty()
old = None
if tty_in:
    old = termios.tcgetattr(0)
    tty.setcbreak(0)          # your keystrokes go straight to the installer
buf = ""
watch_stdin = tty_in
try:
    while True:
        r, _, _ = select.select([fd] + ([0] if watch_stdin else []), [], [])
        if fd in r:
            try:
                data = os.read(fd, 4096)
            except OSError:
                break
            if not data:
                break
            os.write(1, data)
            buf = (buf + ansi.sub("", data.decode(errors="ignore")))[-4000:]
            while True:
                best = None
                for rx, ans in rules:
                    m = rx.search(buf)
                    if m and (best is None or m.start() < best[0].start()):
                        best = (m, ans)
                if not best:
                    break
                os.write(fd, (best[1] + "\r").encode())
                buf = buf[best[0].end():]
        if 0 in r:
            d = os.read(0, 1024)
            if d:
                os.write(fd, d)
            else:
                watch_stdin = False
finally:
    if old:
        termios.tcsetattr(0, termios.TCSADRAIN, old)
_, status = os.waitpid(pid, 0)
sys.exit(os.waitstatus_to_exitcode(status))
PYEOF
)
  echo "   (known prompts are answered automatically; type here to answer anything else)"
  python3 -c "$PY" "${CAELESTIA_RULES[@]}"
}

step_caelestia() {
  [[ -n ${WAYLAND_DISPLAY:-} ]] || { echo "Run this from a terminal inside the Hyprland session."; exit 1; }
  yay -S "${YNEED[@]}" "${YAY_OPTS[@]}" caelestia-cli
  if [[ $WRITE_HYPR == 1 ]]; then
    local f=$HOME/.config/caelestia/hypr-user.lua
    mkdir -p "${f%/*}"
    [[ -e $f ]] && cp "$f" "$f.bak.$(date +%s)"
    cat > "$f" <<'EOF'
-- ── Keyboard Layouts ──────────────────────────────────────────────
hl.config({
    input = {
        kb_layout = "us,ru,il",
        kb_variant = ",phonetic,",
        kb_options = "grp:alt_shift_toggle"
    }
})

-- ── Monitors ──────────────────────────────────────────────────────
-- 4K Hisense monitor, left side
-- hl.monitor({
--     output = "HDMI-A-1",
--     mode = "3840x2160@60",
--     position = "0x0",
--     scale = 1
-- })

-- LG Ultrawide to the right, aligned at the bottom
-- hl.monitor({
--     output = "DP-1",
--     mode = "2560x1080@75",
--     position = "3840x1080",
--     scale = 1
-- })

-- ── Workspaces (rules incl. per-monitor borders and gaps) ─────────
-- hl.workspace_rule({
--     workspace = "1",
--     monitor = "HDMI-A-1",
--     border_size = 2,
--     gaps_in = 2,
--     gaps_out = 5
-- })

-- hl.workspace_rule({
--     workspace = "2",
--     monitor = "DP-1",
--     border_size = 1,
--     gaps_in = 1,
--     gaps_out = 3
-- })

-- ── XWayland Primary Display Fix ──────────────────────────────────
-- Forces games running under XWayland to open on the 4K Hisense
-- hl.on("hyprland.start", function()
--     hl.exec_cmd("xrandr --output HDMI-A-1 --primary")
-- end)

-- ── Middle Mouse copy paste ───────────────────────────────────────
hl.config({
    misc = {
        middle_click_paste = true
    }
})

-- Resize borders
hl.config({
    general = {
        -- resize_on_border = true,
        extend_border_grab_area = 15,
    },
})
EOF
    luac -p "$f"
    echo "hypr-user.lua syntax OK"
  fi

  sudo pacman -Syu --noconfirm   # keep Qt/quickshell in sync before AUR builds
  caelestia_install_auto

  local H=$HOME/.config/hypr T=$HOME/.local/state/caelestia/dots/hypr
  [[ -d $T ]] || { echo "Missing $T (did caelestia install finish?)"; exit 1; }
  if [[ ( -e $H || -L $H ) && $(readlink -f "$H") != "$(readlink -f "$T")" ]]; then
    mv "$H" "$H.bak.$(date +%s)"
  fi
  [[ -L $H ]] || ln -s "$T" "$H"
  echo "~/.config/hypr -> $T"
}

step_containers() {
  local D=docker
  docker info &>/dev/null || D="sudo docker"
  if [[ ${ACTION[containers]:-} == update ]]; then   # existing containers: pull newer images and restart them
    local c img
    for c in portainer open-webui; do
      img=$($D inspect -f '{{.Config.Image}}' "$c" 2>/dev/null) || continue
      $D pull "$img" || true; $D restart "$c" || true
    done
  fi
  $D ps -a --format '{{.Names}}' | grep -qx portainer || \
    $D run -d --name portainer --restart=always -p 9443:9443 \
      -v /var/run/docker.sock:/var/run/docker.sock -v portainer_data:/data portainer/portainer-ce
  $D ps -a --format '{{.Names}}' | grep -qx open-webui || \
    $D run -d --name open-webui --restart=always --network=host \
      -e OLLAMA_BASE_URL=http://127.0.0.1:11434 -v open-webui:/app/backend/data \
      ghcr.io/open-webui/open-webui:main
  echo "Open WebUI: http://localhost:8080   Portainer: https://localhost:9443"
}

step_ollama() {
  systemctl is-active --quiet ollama || sudo systemctl enable --now ollama
  local i m first=""
  for i in {1..30}; do curl -fs http://127.0.0.1:11434 >/dev/null && break; sleep 1; done
  for m in $MODELS; do ollama pull "$m"; [[ -n $first ]] || first=$m; done
  if [[ -n $first ]]; then
    echo "--- loading $first to check GPU use (PROCESSOR column should say GPU)"
    ollama run "$first" "Reply with OK" >/dev/null || true
    ollama ps
    echo "Note: big models (qwen3-coder is ~19 GB) cannot fit fully into 16 GB VRAM, so a GPU/CPU split is normal there."
    echo "      A 9B model should show 100% GPU."
  fi
}

step_llm() {
  # copies the listed files of https://github.com/sharicov/web_chat_ollama into ~/llm
  local tmp d=$HOME/llm f n=0 miss=0
  command -v git >/dev/null || sudo pacman -S --needed --noconfirm git
  tmp=$(mktemp -d)
  git clone --depth 1 https://github.com/sharicov/web_chat_ollama "$tmp/repo"
  mkdir -p "$d"
  for f in "${LLM_FILES[@]}"; do
    if [[ ! -f $tmp/repo/$f ]]; then echo "   MISSING in the repository: $f"; miss=$((miss + 1)); continue; fi
    [[ -e $d/$f ]] && cp -p "$d/$f" "$d/$f.bak.$(date +%s)"
    cp --preserve=mode "$tmp/repo/$f" "$d/$f"
    echo "   -> $d/$f"
    n=$((n + 1))
  done
  chmod +x "$d"/*.sh 2>/dev/null || true
  # tell about repo files that are not in LLM_FILES, so nothing is forgotten silently
  for f in "$tmp"/repo/*; do
    [[ -f $f ]] || continue
    [[ " ${LLM_FILES[*]} " == *" ${f##*/} "* ]] || echo "   not copied (not in LLM_FILES): ${f##*/}"
  done
  rm -rf "$tmp"
  echo "$n file(s) copied to $d"
  (( miss == 0 ))
}

step_keybinds() {
  # sharicov/keybind-menu: needs Caelestia's Lua config (~/.config/hypr/hyprland/keybinds.lua) and its hypr-user.lua,
  # so it runs after the caelestia, plugins and bluetooth steps. The installer appends its loader line to hypr-user.lua; that line
  # must stay the LAST thing in the file, which is why this step comes after "plugins" (it appends to the same file).
  local tmp k=$HOME/.config/hypr/hyprland/keybinds.lua
  [[ -f $k ]] || { echo "Missing $k: run the caelestia step first."; exit 1; }
  [[ -n ${HYPRLAND_INSTANCE_SIGNATURE:-} ]] \
    || echo "   note: not inside the Hyprland session: the live conflict check and the reload are skipped (log in again to load it)."
  # install.sh would ask before installing these; having them already keeps it unattended
  sudo pacman -S --needed --noconfirm lua wofi wtype
  command -v git >/dev/null || sudo pacman -S --needed --noconfirm git
  tmp=$(mktemp -d); trap "rm -rf '$tmp'" EXIT   # expanded now: the local $tmp is gone when the trap fires
  git clone --depth 1 "$KEYBIND_MENU_REPO" "$tmp/repo"
  # </dev/null: never wait for a prompt (install.sh then takes its safe defaults)
  ( cd "$tmp/repo" && bash install.sh </dev/null )
  [[ -x $HOME/.local/bin/keybind-menu ]] || { echo "keybind-menu was not installed."; exit 1; }
  grep -q 'keybind-menu' "$HOME/.config/caelestia/hypr-user.lua" || { echo "Loader line missing in hypr-user.lua."; exit 1; }
  echo "keybind-menu installed: press SUPER + ALT + K, or run: keybind-menu"
}

step_bluetooth() {
  # bluetoothd must be running when the shell starts, or the Caelestia bluetooth panel stays empty
  sudo pacman -S --needed --noconfirm bluez bluez-utils blueman
  sudo rfkill unblock bluetooth 2>/dev/null || true
  sudo systemctl enable --now bluetooth
  systemctl is-active --quiet bluetooth || { echo "bluetooth.service is not running."; exit 1; }
  if command -v bluetoothctl >/dev/null && ! timeout 10 bluetoothctl list 2>/dev/null | grep -q '^Controller'; then
    echo "   note: no Bluetooth adapter found (normal in a VM without USB passthrough); the service is enabled anyway."
  fi
  # reload the shell so it picks up the running service (same as: qs -c caelestia)
  if [[ -n ${WAYLAND_DISPLAY:-} ]] && command -v qs >/dev/null; then
    qs kill -c caelestia 2>/dev/null || caelestia shell -k 2>/dev/null || true
    qs -c caelestia -d
  else
    echo "   not inside the Hyprland session: the shell is not reloaded (run: qs -c caelestia)"
  fi
  # blueman tray applet: start it now (after the shell reload, so it registers in the new tray) ...
  if [[ -n ${WAYLAND_DISPLAY:-} ]] && ! pgrep -x blueman-applet >/dev/null; then
    setsid -f blueman-applet >/dev/null 2>&1
  fi
  # ... and at every Hyprland start. Appended to hypr-user.lua like the dynamic-scheme hook; this step runs
  # BEFORE keybinds so the keybind-menu loader line stays the last line of the file.
  local f=$HOME/.config/caelestia/hypr-user.lua
  if [[ -f $f ]] && ! grep -q 'blueman-applet' "$f"; then
    cat >> "$f" <<'EOF'

-- ── Bluetooth tray applet (blueman) at every start ────────────────
hl.on("hyprland.start", function()
    hl.exec_cmd("blueman-applet")
end)
EOF
  else
    [[ -f $f ]] || echo "   warning: $f not found: run the caelestia step, then add blueman-applet to your Hyprland autostart."
  fi
}

step_mcconfig() {
  # sharicov/mc_config: mc skin, hotlist, file associations (.exe via gamescope + umu, ROMs, archives), VirusTotal entry.
  # The script installs its own packages with pacman and keeps existing mc settings.
  local tmp
  command -v git >/dev/null || sudo pacman -S --needed --noconfirm git
  tmp=$(mktemp -d); trap "rm -rf '$tmp'" EXIT   # expanded now: the local $tmp is gone when the trap fires
  git clone --depth 1 "$MC_CONFIG_REPO" "$tmp/repo"
  [[ -f $tmp/repo/mc_config.sh ]] || { echo "mc_config.sh not found in $MC_CONFIG_REPO"; exit 1; }
  bash "$tmp/repo/mc_config.sh"
  [[ -x $HOME/bin/umu-run-wrapper ]] || { echo "mc_config did not create ~/bin/umu-run-wrapper."; exit 1; }
  command -v mc >/dev/null || { echo "mc is not installed."; exit 1; }
}

step_flightdeck() {
  # AUR package builds a Qt 6 / C++20 app from source, so it takes a while; build deps are removed afterwards (--removemake)
  if [[ ${RES[flightdeck]:-} == replace ]]; then   # the other variants exclude each other: remove them first
    local o
    for o in astra-flightdeck astra-flightdeck-bin astra-flightdeck-git; do
      if [[ $o != "$FLIGHTDECK_PKG" ]] && inst "$o"; then sudo pacman -Rdd --noconfirm "$o"; fi
    done
  fi
  yay -S "${YNEED[@]}" "${YAY_OPTS[@]}" "$FLIGHTDECK_PKG"
  command -v flightdeck >/dev/null || { echo "flightdeck was not installed."; exit 1; }
  echo "FlightDeck installed: run  flightdeck  (CLI: flightdeck --help)"
}

step_gliff() {
  # Installs gliff AND gliff-server (needed on the remote machine too). bin/install = makepkg -fsi in pkgbuild/,
  # which builds with cargo from this checkout (newer than the last release). --noconfirm goes through to pacman.
  local tmp
  command -v git >/dev/null || sudo pacman -S --needed --noconfirm git
  tmp=$(mktemp -d); trap "rm -rf '$tmp'" EXIT   # expanded now: the local $tmp is gone when the trap fires
  git clone --depth 1 "$GLIFF_REPO" "$tmp/gliff"
  "$tmp/gliff/bin/install" --noconfirm
  command -v gliff >/dev/null || { echo "gliff was not installed."; exit 1; }
  echo "gliff installed: gliff user@host   (--output DP-1 mirrors one screen, --headless gives a private one)"
}

step_mousepad() {
  yay -S "${YNEED[@]}" "${YAY_OPTS[@]}" mousepad
  if [[ ${RES[mousepad]:-} == keep ]]; then echo "keeping the current text-file association"; return 0; fi
  sudo pacman -S --needed --noconfirm xdg-utils   # xdg-mime
  [[ -f /usr/share/applications/org.xfce.mousepad.desktop ]] || { echo "org.xfce.mousepad.desktop not found."; exit 1; }
  xdg-mime default org.xfce.mousepad.desktop text/plain   # written to ~/.config/mimeapps.list
  grep -qx 'text/plain=org.xfce.mousepad.desktop' "${XDG_CONFIG_HOME:-$HOME/.config}/mimeapps.list" \
    || { echo "text/plain is not associated with Mousepad."; exit 1; }
}

# Pins one MIME type to one app in EVERY mimeapps list that applies to this user, and removes the given apps from that
# type's candidate list. Every reader (GIO file managers such as Thunar, xdg-open / Chromium, cosmic-files) ends up in
# these files, but they differ in which one wins: ~/.config/<desktop>-mimeapps.list beats ~/.config/mimeapps.list, which
# beats the deprecated ~/.local/share/applications/mimeapps.list that some apps still read and write.
#   usage: mimeapps_pin MIME HANDLER.desktop "removed1.desktop;removed2.desktop"
mimeapps_pin() {
  local cfg=${XDG_CONFIG_HOME:-$HOME/.config} f
  local -a files=("$cfg/mimeapps.list")
  for f in "$cfg"/*-mimeapps.list "${XDG_DATA_HOME:-$HOME/.local/share}/applications/mimeapps.list"; do
    [[ -f $f ]] && files+=("$f")
  done
  mkdir -p "$cfg"
  python3 - "$1" "$2" "$3" "${files[@]}" <<'MIMEPY'
import os, re, sys
mime, handler = sys.argv[1], sys.argv[2]
remove = [x for x in sys.argv[3].split(';') if x and x != handler]
split = lambda v: [x for x in v.split(';') if x]
for path in sys.argv[4:]:
    text = open(path).read() if os.path.exists(path) else ''
    pre, secs, cur = [], [], None
    for line in text.split('\n'):
        m = re.match(r'^\[(.+)\]\s*$', line)
        if m:
            cur = [m.group(1), []]; secs.append(cur)
        elif cur is None:
            pre.append(line)
        else:
            cur[1].append(line)
    def section(name):
        for s in secs:
            if s[0] == name:
                return s
        s = [name, []]; secs.append(s); return s
    def setkey(name, fn, fmt):
        s = section(name)
        idx = next((i for i, l in enumerate(s[1]) if l.startswith(mime + '=')), None)
        old = split(s[1][idx].split('=', 1)[1]) if idx is not None else []
        line = mime + '=' + fmt(fn(old))
        if idx is None:
            s[1].append(line)
        else:
            s[1][idx] = line
    setkey('Default Applications', lambda o: [handler], lambda v: v[0])
    # GLib rejects [Added/Removed Associations] in <desktop>-mimeapps.list: only the plain mimeapps.list may have them
    if os.path.basename(path) == 'mimeapps.list':
        setkey('Added Associations', lambda o: [handler] + [x for x in o if x != handler and x not in remove],
               lambda v: ';'.join(v) + ';')
        setkey('Removed Associations', lambda o: remove + [x for x in o if x not in remove and x != handler],
               lambda v: ';'.join(v) + ';')
    out = '\n'.join(pre).rstrip('\n')
    out = (out + '\n\n' if out else '') + '\n\n'.join(
        '[' + n + ']\n' + '\n'.join(l for l in ls if l.strip()) for n, ls in secs) + '\n'
    open(path, 'w').write(out)
    print('   pinned', mime, '->', handler, 'in', path)
MIMEPY
}

step_signed() {
  yay -S "${YNEED[@]}" "${YAY_OPTS[@]}" signed
  command -v signed >/dev/null || { echo "signed was not installed."; exit 1; }
  if [[ ${RES[signed]:-} == keep ]]; then echo "keeping the current PDF association"; return 0; fi
  sudo pacman -S --needed --noconfirm python xdg-utils glib2   # python: stdlib only (mimeapps_pin); glib2: gio
  [[ -f /usr/share/applications/$PDF_HANDLER ]] || { echo "$PDF_HANDLER not found in /usr/share/applications."; exit 1; }
  # xdg layer (xdg-open, Chromium's "Open downloaded file") and GIO layer (Thunar and other GTK file managers):
  # both write ~/.config/mimeapps.list; failures are not fatal because mimeapps_pin writes the same data below
  xdg-mime default "$PDF_HANDLER" application/pdf || true
  # (gio refuses a .desktop whose Exec= program is not an executable it finds: "Failed to load info for handler")
  gio mime application/pdf "$PDF_HANDLER" >/dev/null || true
  # the files themselves: Default + Added (first) + Removed (browsers), in every list that applies, written last
  mimeapps_pin application/pdf "$PDF_HANDLER" "$PDF_REMOVE"
  # verify what GIO resolves (the layer Thunar uses)
  local info; info=$(gio mime application/pdf 2>/dev/null || true)
  grep -qm1 "^Default application.*$PDF_HANDLER" <<<"$info" \
    || { echo "GIO does not resolve $PDF_HANDLER as the PDF default:"; echo "$info"; exit 1; }
  grep -qiE 'chromium|chrome' <<<"$info" && echo "   note: a Chromium/Chrome entry still shows in 'gio mime application/pdf' (see PDF_REMOVE)."
  echo "PDFs open in $PDF_HANDLER (check: gio mime application/pdf)"
}

step_hype() {
  # Built in place: the launcher from bin/install-dev points at this checkout (bin/dev rebuilds it when opened),
  # so $HYPE_DIR must stay. Dependencies are the ones of the omarchy-pkgs PKGBUILD; Qt 6.9 or newer is required.
  sudo pacman -S --needed --noconfirm git cmake gcc make pkgconf python ffmpeg hicolor-icon-theme \
    qt6-base qt6-declarative qt6-multimedia qt6-imageformats qt6-svg qt6-wayland \
    source-highlight zlib libwebp xdg-desktop-portal libnotify
  local qt; qt=$(pkg-config --modversion Qt6Core 2>/dev/null || echo 0)
  if [[ $(printf '%s\n6.9\n' "$qt" | sort -V | head -n1) != 6.9 ]]; then
    echo "Hype needs Qt 6.9 or newer, found: $qt (update the system first: sudo pacman -Syu)"; exit 1
  fi
  if [[ ${RES[hype]:-} == replace && -e $HYPE_DIR ]]; then   # not a clean checkout: keep it as a backup
    mv "$HYPE_DIR" "$HYPE_DIR.bak.$(date +%s)"
  fi
  if [[ -d $HYPE_DIR/.git ]]; then git -C "$HYPE_DIR" pull --ff-only
  else git clone "$HYPE_REPO" "$HYPE_DIR"; fi
  ( cd "$HYPE_DIR" && ./bin/build && ./bin/install-dev )   # launcher entry: "Hype (Development)"
  [[ -x $HYPE_DIR/build/hype ]] || { echo "Hype build failed: $HYPE_DIR/build/hype is missing."; exit 1; }
  # so that "hype open file.md" works from any directory
  mkdir -p "$HOME/.local/bin"
  ln -sf "$HYPE_DIR/build/hype" "$HOME/.local/bin/hype"
  command -v fish >/dev/null && fish -c "fish_add_path $HOME/.local/bin" || true
  echo "Hype installed: run  hype open $HYPE_DIR/examples/welcome.md"
}

step_themes100() {
  # Hype lists the themes of ~/.config/omarchy/themes. --depth 1 because the backgrounds are huge.
  # install.sh copies every theme (5 variants each) there and can be re-run; "./install.sh --all --link" would link instead.
  command -v git >/dev/null || sudo pacman -S --needed --noconfirm git
  if [[ -d $THEMES_DIR/.git ]]; then git -C "$THEMES_DIR" pull --ff-only || echo "   (pull failed: using the existing checkout)"
  else git clone --depth 1 "$THEMES_REPO" "$THEMES_DIR"; fi
  # install.sh exits 1 even when everything went well (its EXIT trap returns 1 when it runs from a clone), so its exit
  # status is ignored: success is judged by the theme folders it marks with .100-themes (5 variants x 100 themes)
  ( cd "$THEMES_DIR" && ./install.sh --all ) || echo "   (install.sh exit status ignored: checking the result)"
  local n; n=$(find "$HOME/.config/omarchy/themes" -maxdepth 2 -name .100-themes 2>/dev/null | wc -l)
  (( n >= 100 )) || { echo "Only $n themes were installed."; exit 1; }
  echo "$n themes installed in ~/.config/omarchy/themes"
}

step_tailscale() {
  # Needs a web browser: "tailscale up" prints a login URL that you open in Firefox (or any browser)
  sudo pacman -S --needed --noconfirm tailscale
  sudo systemctl enable tailscaled   # at every boot, whatever happens below
  # The kernel may have been replaced earlier in this run (pacman -Syu in the caelestia step). The running kernel then
  # has no modules on disk, "tun" cannot load and tailscaled dies at once (start-limit-hit). Only a reboot helps.
  if ! sudo modprobe tun 2>/dev/null && [[ ! -e /dev/net/tun ]]; then
    echo "The tun module cannot be loaded: the running kernel ($(uname -r)) was replaced by an update."
    echo "tailscaled is enabled. Reboot, then run archpost.sh again: it continues here with the login (tailscale up)."
    exit 75
  fi
  sudo systemctl reset-failed tailscaled 2>/dev/null || true
  sudo systemctl start tailscaled
  local i
  for i in {1..20}; do [[ -S /var/run/tailscale/tailscaled.sock ]] && break; sleep 0.5; done
  if tailscale ip -4 &>/dev/null; then
    echo "Tailscale is already logged in: $(tailscale ip -4 | head -n1)"
  else
    echo "Open the login URL printed below in your browser ..."
    timeout 600 sudo tailscale up --operator="${USER:-$(id -un)}"   # --operator: later "tailscale ..." needs no sudo
  fi
  tailscale ip -4 &>/dev/null || { echo "Tailscale is not logged in."; exit 1; }
  echo "Tailscale up: $(tailscale ip -4 | head -n1)"
}

step_playwright() { playwright install firefox; }

step_opencode() {
  if command -v opencode >/dev/null || [[ -x $HOME/.opencode/bin/opencode ]]; then
    echo "opencode is already installed."
    [[ ${ACTION[opencode]:-} == update ]] && { opencode upgrade || true; }
  else
    curl -fsSL https://opencode.ai/v2/install | bash || yay -S --needed "${YAY_OPTS[@]}" opencode
  fi
  command -v fish >/dev/null && fish -c "fish_add_path $HOME/.opencode/bin" || true
}

step_plugins() {
  # Runs in the same session right after "caelestia install" (no logout needed).
  [[ -n ${WAYLAND_DISPLAY:-} ]] || { echo "Run this from a terminal inside the Hyprland session."; exit 1; }
  command -v caelestia >/dev/null || { echo "caelestia is not installed: run the caelestia step first."; exit 1; }
  sudo snapper -c root create -d "before caelestia plugins" 2>/dev/null || true
  # caelestia-shell-plugins-git conflicts with caelestia-shell. A --noconfirm build would answer the
  # "remove caelestia-shell?" prompt with No, so remove it first (-Rdd: ignore dependents such as the meta package).
  if pacman -Q caelestia-shell-debug &>/dev/null; then sudo pacman -Rdd --noconfirm caelestia-shell-debug; fi
  if pacman -Q caelestia-shell &>/dev/null; then sudo pacman -Rdd --noconfirm caelestia-shell; fi
  yay -S "${YAY_OPTS[@]}" caelestia-shell-plugins-git
  # the end state must be: plugins build installed, repo shell gone (a later install can pull the repo shell back)
  pacman -Q caelestia-shell-plugins-git &>/dev/null || { echo "caelestia-shell-plugins-git is not installed."; exit 1; }
  if pacman -Q caelestia-shell &>/dev/null; then
    echo "caelestia-shell came back next to the plugins build: removing it and installing the plugins again"
    sudo pacman -Rdd --noconfirm caelestia-shell
    yay -S "${YAY_OPTS[@]}" caelestia-shell-plugins-git
  fi
  # load the new shell right away: stop the old one, then start the new one detached
  caelestia shell -k || true
  caelestia shell -d
  # dynamic colours: the choice is stored by caelestia (it survives reboots); also re-applied at every
  # Hyprland start through hypr-user.lua, so it stays enabled whatever happens to the state file
  local i ok=0
  for i in 1 2 3 4 5 6; do
    sleep 5
    caelestia scheme set -n dynamic &>/dev/null || true
    if [[ $(caelestia scheme get -n 2>/dev/null) == dynamic ]]; then ok=1; break; fi
    echo "   scheme is not 'dynamic' yet (attempt $i/6) ..."
  done
  ((ok)) || { echo "Could not set the dynamic scheme. Run: caelestia scheme set -n dynamic"; exit 1; }
  echo "dynamic colour scheme is set"
  local f=$HOME/.config/caelestia/hypr-user.lua
  if [[ -f $f ]] && ! grep -q 'scheme set -n dynamic' "$f"; then
    cat >> "$f" <<'EOF'

-- ── Caelestia: dynamic colour scheme at every start ───────────────
hl.on("hyprland.start", function()
    hl.exec_cmd("sh -c 'sleep 10; caelestia scheme set -n dynamic'")
end)
EOF
  fi
}

# ─────────────────────────────── run ──────────────────────────────────────────
C_B=$'\e[1;36m' C_R=$'\e[1;31m' C_G=$'\e[1;32m' C_Y=$'\e[1;33m' C_0=$'\e[0m'
fix_shell() {
  printf '\n%sShell: fix the problem, then type  exit  to return to this menu.%s\n' "$C_Y" "$C_0"
  PS1='(archpost fix) \w $ ' bash --noprofile --norc -i || true
}

fix_opencode() {
  export PATH="$HOME/.opencode/bin:$PATH"
  command -v opencode >/dev/null || { ensure_net; ( set -e; step_opencode ); } || true
  command -v opencode >/dev/null || { echo "opencode is not available."; return 0; }
  printf '\n%sopencode: log in to a provider first (/connect). Suggested message:%s\n' "$C_Y" "$C_0"
  echo "  The Arch post-install step \"$CUR\" failed. Read the output, find the cause and fix it."
  ( cd "$HOME" && opencode ) || true
}

fail_menu() {  # 0 retry, 1 skip, 2 abort
  local c
  printf '\n%s!!! STEP FAILED: %s%s\n' "$C_R" "$CUR" "$C_0"
  while true; do
    printf '\n  [r] retry   [s] shell   [o] opencode (AI help)   [k] skip step   [a] abort\n  choose (Enter = retry): '
    read -r -n1 c </dev/tty || c=a; echo
    case ${c:-r} in
      r|R) return 0 ;; s|S) fix_shell ;; o|O) fix_opencode ;; k|K) return 1 ;; a|A) return 2 ;;
    esac
  done
}

declare -a RESULT=()
total=0; for id in "${ORDER[@]}"; do [[ ${STEP[$id]} == on ]] && total=$((total + 1)); done
n=0 ABORT=0 CUR=""
for id in "${ORDER[@]}"; do
  [[ ${STEP[$id]} == on ]] || continue
  n=$((n + 1)); CUR=${TITLE[$id]}
  while true; do
    printf '\n%s══════════════════════════════════════════════════════════════════════\n' "$C_B"
    printf '  STEP %d/%d: %s\n' "$n" "$total" "$CUR"
    printf '══════════════════════════════════════════════════════════════════════%s\n' "$C_0"
    YNEED=(--needed); [[ ${ACTION[$id]:-install} == update ]] && YNEED=()
    if ensure_net; then ( set -eEuo pipefail; "step_$id" ); rc=$?; else rc=1; echo "No internet connection."; fi
    if ((rc == 0)); then echo "$id" >> "$STATE"; RESULT+=("OK    $id"); printf '%s✔ done: %s%s\n' "$C_G" "$CUR" "$C_0"; break; fi
    if ((rc == 75)); then
      RESULT+=("REBOOT $id (reboot, then run archpost.sh again)"); printf '%s↻ %s: needs a reboot first%s\n' "$C_Y" "$CUR" "$C_0"; break
    fi
    fail_menu; act=$?
    case $act in
      0) echo "Retrying: $CUR" ;;
      1) RESULT+=("SKIP  $id"); break ;;
      *) RESULT+=("FAIL  $id"); ABORT=1; break ;;
    esac
  done
  ((ABORT)) && break
done

echo; echo "════════ Summary ════════"
printf '%s\n' "${RESULT[@]}"
((${#KEPT[@]})) && printf '%s\n' "${KEPT[@]}"
echo
echo "Skipped, failed and reboot-pending steps are retried by running this script again."
[[ -d /usr/lib/modules/$(uname -r) ]] || echo "The kernel was updated during this run: reboot soon (modules of the running kernel are gone)."

