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
# Two phases: phase 1 = what you need to start working (drivers, Caelestia shell, shortcut manager, Bluetooth, Firefox,
# LibreOffice); it ends with your desktop ready. Phase 2 = everything with a long download or build (Tailscale, TRex, Signed,
# FlightDeck, gliff, Hype, themes, containers, Ollama and its models) and continues in the background while you work: log
# ~/.local/state/archpost/phase2.log, progress with --status, a desktop notification when it is done or a step failed.
#   --phase 1|2        run only one phase       --no-background   run phase 2 right after phase 1, in this terminal
#   --status           show how phase 2 is doing    --attach   watch it live in its screen session (detach: Ctrl-A D)
# Hyprland notifications (hyprctl notify and notify-send) tell you when the script waits for your input: a dialog, the
# failure menu, the sudo password, the Tailscale login; again every 3 minutes until you answer.
# Logs: every step writes ~/.local/state/archpost/logs/<run>/<step>.log; each phase ends with a detailed report (results,
# times, error-like and warning-like lines, the tail of failed steps); --report shows the last ones again.
# Existing system (every run that is not the first login): each step is probed first (read-only); you see what is
# already there, what is missing and what is in conflict, and decide per step. Flags: --existing / --fresh force a mode,
# --yes asks nothing (installs what is missing, skips conflicts), --update also refreshes what is already ok.
# Extras: keybind-menu (sharicov/keybind-menu, SUPER + ALT + K) and mc_config (sharicov/mc_config) are cloned from GitHub
# and run by their own installers; keybind-menu runs after the Caelestia steps because it needs Caelestia's Lua config.
# Caelestia: "caelestia install" runs first, then the plugin step in the same session
# (caelestia-shell is replaced by caelestia-shell-plugins-git and the new shell is loaded at once).
# ──────────────────────────────────────────────────────────────────────────────
set -u
AUTO=1 FIRSTRUN=0 MODE_FORCE="" YES=0 UPDATE=0 PHASE=both BG=1 BACKGROUND=0 PLAN_FILE="" STATUS=0 REPORT=0 ATTACH=0 FAIL_WAIT=""
while (($#)); do case $1 in
  --ask) AUTO=0 ;; --firstrun) FIRSTRUN=1 ;; --fresh) MODE_FORCE=fresh ;; --existing) MODE_FORCE=existing ;;
  --yes) YES=1 ;; --update) UPDATE=1 ;;
  --phase) PHASE=${2:-}; shift ;; --phase=*) PHASE=${1#*=} ;;
  --no-background) BG=0 ;; --background) BACKGROUND=1 ;; --plan) PLAN_FILE=${2:-}; shift ;; --status) STATUS=1 ;; --report) REPORT=1 ;; --attach) ATTACH=1 ;;
  -h|--help) sed -n '2,/^set -u/p' "$0" | sed '$d;s/^# \{0,1\}//'; exit 0 ;;
esac; shift; done
[[ $PHASE == 1 || $PHASE == 2 || $PHASE == both ]] || { echo "--phase takes 1 or 2."; exit 1; }
chmod +x "$0" 2>/dev/null || true
SELF=$(readlink -f "$0")
[[ $EUID -ne 0 ]] || { echo "Run as your normal user, not root."; exit 1; }
STATE=$HOME/.local/state/archpost.done
mkdir -p "${STATE%/*}"; touch "$STATE"
RUNDIR=$HOME/.local/state/archpost; mkdir -p "$RUNDIR"
lock_alive() {   # lock_alive DIR: true while the process that took the lock still lives; a lock left by a killed run is removed
  local d=$1 p
  [[ -d $d ]] || return 1
  p=$(cat "$d/pid" 2>/dev/null || true)
  if [[ -n $p ]] && kill -0 "$p" 2>/dev/null; then return 0; fi
  rm -rf "$d"; return 1
}
SCREEN_DIR=${XDG_RUNTIME_DIR:-/tmp}/archpost-screen    # used when the system socket dir /run/screen is not there (new screen, no reboot yet)
PLAN_FILE=${PLAN_FILE:-$RUNDIR/phase2.plan}; P2_LOG=$RUNDIR/phase2.log; P2_STATUS=$RUNDIR/phase2.status
if (( STATUS )); then      # bash ~/archpost.sh --status
  echo "── phase 2 status ──"; cat "$P2_STATUS" 2>/dev/null || echo "(phase 2 has not run)"
  lock_alive "${XDG_RUNTIME_DIR:-/tmp}/archpost.2.lock" && echo "(running now: bash ~/archpost.sh --attach to watch it)"
  echo "── last lines of $P2_LOG ──"; tail -n 15 "$P2_LOG" 2>/dev/null; exit 0
fi
if (( ATTACH )); then      # bash ~/archpost.sh --attach: watch phase 2 live, detach with Ctrl-A D (it keeps running)
  command -v screen >/dev/null || { echo "screen is not installed: sudo pacman -S screen"; exit 1; }
  if screen -ls 2>/dev/null | grep -q '\.archpost-phase2'; then
    echo "Attaching to phase 2. Detach with Ctrl-A, then D: it keeps running without you."; sleep 1
    exec screen -x archpost-phase2
  fi
  if SCREENDIR=$SCREEN_DIR screen -ls 2>/dev/null | grep -q '\.archpost-phase2'; then
    echo "Attaching to phase 2. Detach with Ctrl-A, then D: it keeps running without you."; sleep 1
    export SCREENDIR=$SCREEN_DIR; exec screen -x archpost-phase2
  fi
  if lock_alive "${XDG_RUNTIME_DIR:-/tmp}/archpost.2.lock"; then   # running, but as a plain background process
    echo "Phase 2 is running without a screen session: showing its log (Ctrl-C stops only this view)."
    exec tail -n 40 -f "$P2_LOG"
  fi
  echo "Phase 2 is not running (finished, or not started yet)."
  cat "$P2_STATUS" 2>/dev/null; echo "Report of the last runs: bash ~/archpost.sh --report"; exit 0
fi
if (( REPORT )); then      # bash ~/archpost.sh --report: the detailed report of the last runs
  for f in "$RUNDIR"/report-phase1.txt "$RUNDIR"/report-phase2.txt; do
    [[ -f $f ]] && { echo "══ $f ══"; cat "$f"; echo; }
  done
  [[ -f $RUNDIR/report-phase1.txt || -f $RUNDIR/report-phase2.txt ]] || echo "No report yet: archpost.sh has not finished a run."
  exit 0
fi
if (( BACKGROUND )); then  # phase 2 detached from your terminal
  if [[ -t 0 ]]; then
    # inside screen: the window is a real terminal (you can attach and answer), and everything is logged as well
    exec > >(tee -a "$P2_LOG") 2>&1
    FAIL_WAIT=${ARCHPOST_FAIL_TIMEOUT:-600}      # a failed step waits this long for your decision, then it is skipped
  else
    exec >>"$P2_LOG" 2>&1 </dev/null
  fi
  echo "══ phase 2 started $(date '+%F %T') ══"
fi
C_B=$'\e[1;36m' C_R=$'\e[1;31m' C_G=$'\e[1;32m' C_Y=$'\e[1;33m' C_0=$'\e[0m'

# one instance at a time (the lock lives in the runtime dir, so it disappears at logout/reboot)
LOCKN=1; [[ $PHASE == 2 ]] && LOCKN=2
LOCK=${XDG_RUNTIME_DIR:-/tmp}/archpost.$LOCKN.lock
if [[ $LOCKN == 1 ]] && lock_alive "${XDG_RUNTIME_DIR:-/tmp}/archpost.2.lock"; then
  echo "Phase 2 is still running in the background (bash ~/archpost.sh --status). Run this again when it has finished."; exit 0
fi
lock_alive "$LOCK" && { echo "archpost is already running (lock: $LOCK)."; exit 0; }
mkdir "$LOCK" 2>/dev/null || { echo "archpost is already running (lock: $LOCK)."; exit 0; }
echo $$ > "$LOCK/pid"
KEEP_PENDING=0   # 1 = a reboot is needed first: keep the autostart marker (and passwordless sudo) for the next login
HANDOFF=0        # 1 = phase 2 was started in the background: it owns the sudo rule and the marker now
P2_DONE=0        # background phase 2 reached its end (an interrupted one is resumed at the next login)
cleanup() {
  notify_done
  local drop=1
  (( KEEP_PENDING || HANDOFF )) && drop=0
  (( BACKGROUND && ! P2_DONE )) && drop=0
  if (( drop )); then
    sudo -n rm -f /etc/sudoers.d/99-installer-tmp /etc/sudoers.d/99-archpost-phase2 2>/dev/null   # temporary passwordless sudo
    rm -f "$HOME/.local/state/archpost.pending"                                                   # first-login autostart marker
  fi
  rm -rf "$LOCK" 2>/dev/null
}
trap cleanup EXIT

# ── notifications: Hyprland's own (hyprctl notify: works before any notification daemon runs) and notify-send ──
hypr_sig() { printf '%s' "${HYPRLAND_INSTANCE_SIGNATURE:-$(ls -1t "${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/hypr" 2>/dev/null | head -n1)}"; }
notify() {   # notify "title" "text" [info|critical|wait]: never fatal
  local level=${3:-info} sig icon=1 col="rgb(7aa2f7)" ms=8000 urg=normal
  case $level in
    critical) icon=3; col="rgb(f7768e)"; ms=20000; urg=critical ;;
    wait)     icon=5; col="rgb(e0af68)"; ms=20000; urg=critical ;;
  esac
  sig=$(hypr_sig)
  if command -v hyprctl >/dev/null && [[ -n $sig ]]; then
    HYPRLAND_INSTANCE_SIGNATURE=$sig hyprctl notify "$icon" "$ms" "$col" "archpost: $1: $2" &>/dev/null || true
  fi
  if command -v notify-send >/dev/null; then notify-send -a archpost -u "$urg" "$1" "$2" 2>/dev/null || true; fi
  return 0
}
export -f hypr_sig notify      # the caelestia installer runner (python) calls it too
NOTIFY_PID=""
notify_done() {
  [[ -n $NOTIFY_PID ]] || return 0
  pkill -P "$NOTIFY_PID" 2>/dev/null; kill "$NOTIFY_PID" 2>/dev/null; wait "$NOTIFY_PID" 2>/dev/null
  NOTIFY_PID=""; return 0
}
notify_waiting() {   # notify_waiting "what" [delay s]: if nobody answers within the delay, a notification says the script waits for you; again every 3 min
  notify_done
  local what=$1 delay=${2:-15}
  ( sleep "$delay"; while :; do notify "Waiting for your input" "$what" wait; sleep 180; done ) &>/dev/null &
  NOTIFY_PID=$!
  return 0
}

if ! sudo -n true 2>/dev/null; then notify_waiting "the sudo password is asked in the terminal"; sudo -v || exit 1; notify_done; fi
( while true; do sudo -n true; sleep 50; kill -0 "$$" 2>/dev/null || exit; done ) &

# ── network: check, recover, Wi-Fi TUI ──
online() { getent hosts archlinux.org >/dev/null 2>&1 && curl -fsI --max-time 8 https://archlinux.org >/dev/null 2>&1; }

status_set() { printf '%s  %s\n' "$(date '+%F %T')" "$*" > "$P2_STATUS"; }

# ── per-step logs and the detailed report ──
declare -A STEP_RES=() STEP_SECS=()
LOGDIR=""; LOGPH=1
new_logdir() {   # one folder per run and phase: <step>.log for every step, report.txt at the end
  LOGPH=$1; LOGDIR=$RUNDIR/logs/$(date +%Y%m%d-%H%M%S)-phase$1
  mkdir -p "$LOGDIR"; ln -sfn "$LOGDIR" "$RUNDIR/latest"
  ls -1dt "$RUNDIR"/logs/* 2>/dev/null | tail -n +25 | xargs -r rm -rf      # keep the last 24 runs
}
strip_ansi() { sed -E 's/\x1b\[[0-9;?]*[A-Za-z]//g' | tr '\r' '\n'; }
ERR_RE='(^|[^[:alpha:]])(error|fatal|failed|failure|cannot|can.t|could not|unable to|permission denied|traceback|exception|no such file|not found|segmentation|timed out|refused)([^[:alpha:]]|$)'
WARN_RE='(^|[^[:alpha:]])(warning|warn|deprecated|skipping|skipped)([^[:alpha:]]|$)'
NOISE_RE='is up to date -- reinstalling|(^|[^[:alpha:]])(0|no) (errors?|warnings?)|error_reporting|-- skipping'
log_hits() {     # log_hits err|warn FILE: the distinct lines that look like errors / warnings
  if [[ $1 == err ]]; then
    strip_ansi < "$2" 2>/dev/null | grep -i -E "$ERR_RE" | grep -v -i -E "$NOISE_RE" | awk '!seen[$0]++' | cut -c1-170
  else
    strip_ansi < "$2" 2>/dev/null | grep -i -E "$WARN_RE" | grep -v -i -E "$ERR_RE|$NOISE_RE" | awk '!seen[$0]++' | cut -c1-170
  fi
}
print_report() {
  local id f e w res rep=$LOGDIR/report.txt out ran=0
  for id in "${RUN_ORDER[@]}"; do [[ -n ${STEP_RES[$id]:-} ]] && ran=1; done
  if (( ! ran )); then
    echo; echo "${PH_LABEL}Nothing ran: every step was already there or switched off, so there is no report."
    return 0
  fi
  out=$(
    echo "Detailed report · ${PH_LABEL% · }   $(date '+%F %T')"
    echo "logs: $LOGDIR"
    echo
    printf '%-12s %-8s %6s %5s %5s\n' STEP RESULT TIME WARN ERR
    for id in "${RUN_ORDER[@]}"; do
      [[ -n ${STEP_RES[$id]:-} ]] || continue
      f=$LOGDIR/$id.log; e=0; w=0
      if [[ -f $f ]]; then e=$(log_hits err "$f" | wc -l); w=$(log_hits warn "$f" | wc -l); fi
      printf '%-12s %-8s %6s %5s %5s\n' "$id" "${STEP_RES[$id]}" \
        "$(printf '%d:%02d' $((${STEP_SECS[$id]:-0} / 60)) $((${STEP_SECS[$id]:-0} % 60)))" "$w" "$e"
    done
    for id in "${RUN_ORDER[@]}"; do
      [[ -n ${STEP_RES[$id]:-} ]] || continue
      f=$LOGDIR/$id.log; res=${STEP_RES[$id]}
      [[ -f $f ]] || continue
      e=$(log_hits err "$f"); w=$(log_hits warn "$f")
      [[ $res == FAILED || $res == PENDING || -n $e || -n $w ]] || continue
      echo; echo "▸ $id: $res   ($f)"
      if [[ $res == FAILED ]]; then echo "  last lines of the log:"; strip_ansi < "$f" | grep -v '^\s*$' | tail -n 12 | cut -c1-170 | sed 's/^/    /'; fi
      if [[ -n $e ]]; then echo "  lines that look like errors:"; head -n 6 <<<"$e" | sed 's/^/    /'; fi
      if [[ -n $w ]]; then echo "  lines that look like warnings:"; head -n 6 <<<"$w" | sed 's/^/    /'; fi
    done
    echo
    echo "All logs: $LOGDIR/<step>.log     again later: bash ~/archpost.sh --report"
  )
  printf '%s\n' "$out" > "$rep"; cp "$rep" "$RUNDIR/report-phase$LOGPH.txt"
  echo; echo "══════════════════════════════════════════════════════════════════════"
  printf '%s\n' "$out" | sed "s/ FAILED /${C_R} FAILED ${C_0}/; s/ OK  /${C_G} OK  ${C_0}/"
}

# ── GitHub revisions: which commit a step installed, and is there a newer one ──
remote_rev() { timeout 12 git ls-remote "$1" HEAD 2>/dev/null | cut -f1; }
rev_note() { printf '%s\n' "$2" > "$RUNDIR/rev.$1"; }          # rev_note ID HASH, after a step installed from a clone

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
  type -P dialog >/dev/null || { nmtui connect; online; return; }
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
# every dialog is a place where the script waits for you: a Hyprland notification says so when nobody answers in 15 s
dialog() { notify_waiting "a question is waiting in the terminal"; command dialog "$@"; local rc=$?; notify_done; return $rc; }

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
    printf 'Reboot now? [y/N] '; notify_waiting "reboot needed: answer in the terminal"; read -rn1 k </dev/tty; notify_done; echo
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
net_ok() {   # a background run cannot ask for Wi-Fi: it waits for the network instead
  local i
  if (( BACKGROUND )); then for i in $(seq 1 20); do online && return 0; sleep 15; done; return 1; fi
  ensure_net
}
net_ok || { echo "No internet connection: cannot continue. Connect, then run  bash ~/archpost.sh"; exit 1; }
type -P dialog >/dev/null || sudo pacman -S --needed --noconfirm dialog >/dev/null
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
# yay asks for a provider number even with --noconfirm: feed it Enter (the default) so no build ever waits for input
yay() { command yay "$@" < <(yes ''); }

# ══════════════════════════ EDIT YOUR DEFAULTS HERE ══════════════════════════
# ollama/ollama-rocm 0.40.17-1 on Arch were mismatched (ROCm backend needs libggml-base.so.1) -> CPU fallback.
# If the backend is broken, this version is installed from the Arch archive and pinned in IgnorePkg.
OLLAMA_PIN="0.40.14-1"
LLM_REPO=https://github.com/sharicov/web_chat_ollama
LLM_FILES=(chat_web.py index.html)   # files of sharicov/web_chat_ollama copied to ~/llm (add more names here)
KEYBIND_MENU_REPO=https://github.com/sharicov/keybind-menu   # searchable Hyprland shortcut menu (runs its install.sh)
HYPE_REPO=https://github.com/omacom/hype.git      # Markdown presentations (PDF / PowerPoint export); built in place, the checkout must stay
HYPE_DIR=$HOME/.local/share/hype
THEMES_REPO=https://github.com/bjarneo/100-themes  # 100 Omarchy themes x 5 variants for Hype; the clone is about 4 GB (backgrounds)
THEMES_DIR=$HOME/.local/share/100-themes
EARLY_APPS="newsflash"            # more apps installed in phase 1 with the essentials (pacman names, space-separated)
OFFICE_PKGS="libreoffice-fresh"   # office suite installed in phase 1 (libreoffice-still for the stable branch)
TREX_LANGS="eng heb chi_sim rus deu fra"   # Tesseract language packs for TRex (tesseract-data-<lang>); use e.g. -l heb+eng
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

STEP_LIST='gpu|Graphics drivers (NVIDIA / Radeon / Intel / auto)|on
essentials|Essentials: Firefox, LibreOffice, NewsFlash, notifications (phase 1)|on
tailremote|TailRemote: remote desktop over Tailscale (AUR tailremote, phase 1)|on
ollamapkg|Ollama + GPU backend, large download (phase 2, background)|on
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
lsw|LSW: Windows 11 in a VM with native Wayland windows (AUR lsw-bin)|on
hype|Hype: Markdown presentations, export to PDF / PowerPoint (built from source)|on
themes100|100 Omarchy themes for Hype (about 4 GB download, plus the installed copies)|on
trex|TRex: screen OCR in 6 languages + QR codes (Python venv)|on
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
# exact package name. "pacman -Q name" also succeeds for a package that merely PROVIDES the name (caelestia-shell-plugins-git
# provides caelestia-shell), which made the plugins step try to remove a caelestia-shell that is not installed.
# (grep without -q: it must read everything, or pipefail turns pacman's SIGPIPE into "not installed")
inst() { pacman -Qq 2>/dev/null | grep -Fx -- "$1" >/dev/null; }
is_vm() { systemd-detect-virt --quiet 2>/dev/null; }
wants_pkg() { if [[ -f $CHOICES ]]; then chose pkg "$1"; else inst "$1"; fi; }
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
  if [[ ${STEP[caelestia]} == on ]] || ! inst caelestia-shell-plugins-git; then STEP[plugins]=on; fi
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


# Two phases. Phase 1 is what you need to start working (drivers, desktop shell, shortcut manager, browser, office);
# phase 2 is everything with a long download or compilation and runs in the background while you use the system.
ORDER1=(gpu services snapper caelestia plugins keybinds bluetooth essentials tailremote mousepad)
ORDER2=(tailscale trex signed lsw flightdeck gliff mcconfig hype playwright themes100 containers ollamapkg ollamagpu ollama llm opencode)
ORDER=("${ORDER1[@]}" "${ORDER2[@]}")
phase_of() { local i; for i in "${ORDER2[@]}"; do [[ $i == "$1" ]] && { echo 2; return; }; done; echo 1; }
declare -A TITLE=(
  [gpu]="Graphics drivers"                       [essentials]="Essentials (Firefox, LibreOffice, NewsFlash)"  [tailremote]="TailRemote"  [ollamapkg]="Ollama + GPU backend"
  [services]="Starting and enabling services"
  [ollamagpu]="Ollama GPU access + diagnostics"  [snapper]="Btrfs snapshots (snapper + snap-pac)"
  [caelestia]="Caelestia CLI + desktop shell"    [containers]="Docker containers (Portainer, Open WebUI)"
  [ollama]="Pulling Ollama models"               [playwright]="Playwright browser"
  [llm]="web_chat_ollama scripts -> ~/llm"
  [keybinds]="keybind-menu (Hyprland shortcut menu)"  [bluetooth]="Bluetooth service, blueman applet, shell reload"  [mcconfig]="Midnight Commander setup (mc_config)"  [flightdeck]="FlightDeck (Hyprland config manager)"  [gliff]="gliff (remote desktop)"  [tailscale]="Tailscale"  [mousepad]="Mousepad (text editor)"  [signed]="Signed (PDF editor)"  [hype]="Hype (presentations)"  [themes100]="100 Omarchy themes"  [trex]="TRex (OCR and QR)"  [lsw]="LSW (Windows in a VM)"
  [opencode]="opencode AI CLI"                   [plugins]="Caelestia shell plugins")

SEL_ORDER=("${ORDER[@]}")                                  # steps that get a decision now
[[ $PHASE == 2 ]] && SEL_ORDER=("${ORDER2[@]}")            # phase 2 on its own decides about its own steps only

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
{ [[ -t 0 && -t 1 ]] && type -P dialog >/dev/null; } || YES=1     # no terminal: never ask

declare -A PST=() PINFO=() PCONF=() ACTION=() RES=()
declare -a KEPT=()
SOFTKEEP=" mousepad signed "      # "keep" for these still runs the step: it installs the package, only the association stays
YNEED=(--needed)                  # AUR installs: --needed normally, nothing (= reinstall) for an update

st()   { PST[$1]=$2; PINFO[$1]=$3; }                       # st ID missing|ok|partial|conflict "text"
mime_default() {                  # current [Default Applications] entry of a MIME type (first desktop file)
  awk -v k="$1" '/^\[/{s=$0} s=="[Default Applications]" && index($0,k"=")==1 {sub(/^[^=]*=/,""); sub(/;.*/,""); print; exit}' \
    "${XDG_CONFIG_HOME:-$HOME/.config}/mimeapps.list" 2>/dev/null
}
svc_units() {                     # units the services step enables: chosen in archinstall, else the SVC defaults
  local u
  if [[ -f $CHOICES ]]; then sed -n 's/^svc=//p' "$CHOICES" | grep -v -x -E 'NetworkManager|iwd|greetd' || true
  else for u in "${!SVC[@]}"; do [[ ${SVC[$u]} == on ]] && echo "$u"; done; fi
}

gpu_class() {   # gpu_class: vendor class of this machine (radeon | nvidia | nvidia_legacy | intel); fails without a GPU
  local det c; det=$(detect_gpu)
  case $det in amd) c=radeon ;; nvidia) c=nvidia ;; intel) c=intel ;; *) return 1 ;; esac
  [[ $c == nvidia ]] && nvidia_is_legacy && c=nvidia_legacy
  echo "$c"
}

probe_gpu() {   # graphics drivers only; the Ollama backend is probe_ollamapkg
  local c k d sel; local -a miss=()
  c=$(gpu_class) || { st gpu ok "no NVIDIA/AMD/Intel GPU detected: nothing to do"; return; }
  local -n D="GPU_$c"
  while IFS='|' read -r k d sel; do
    if [[ -n $k && $sel == on && ! $k =~ ^(ollama|rocm) ]]; then inst "$k" || miss+=("$k"); fi
  done <<<"$D"
  if ((${#miss[@]})); then st gpu partial "missing: ${miss[*]}"; else st gpu ok "$c graphics drivers installed"; fi
}

probe_ollamapkg() {
  local c k d sel; local -a miss=() wrong=()
  c=$(gpu_class) || { st ollamapkg ok "no GPU detected: nothing to do"; return; }
  local -n D="GPU_$c"
  while IFS='|' read -r k d sel; do
    if [[ -n $k && $sel == on && $k =~ ^(ollama|rocm) ]]; then inst "$k" || miss+=("$k"); fi
  done <<<"$D"
  case ${c%%_*} in
    radeon) inst ollama-cuda && wrong+=(ollama-cuda) ;;
    nvidia) inst ollama-rocm && wrong+=(ollama-rocm) ;;
    intel)  inst ollama-cuda && wrong+=(ollama-cuda); inst ollama-rocm && wrong+=(ollama-rocm) ;;
  esac
  if grep -qE '^IgnorePkg.*ollama' /etc/pacman.conf 2>/dev/null; then
    st ollamapkg conflict "ollama is pinned in IgnorePkg ($(pacman -Q ollama 2>/dev/null)): an earlier run pinned it, it gets no updates"
    PCONF[ollamapkg]=$'unpin|Remove the pin and update ollama and ollama-rocm to the current version\nkeep|Keep the pin'
  elif ((${#wrong[@]})); then
    st ollamapkg conflict "$c GPU, but ${wrong[*]} (another vendor's Ollama backend) is installed"
    PCONF[ollamapkg]=$'replace|Remove '"${wrong[*]}"$' and install the right backend\nkeep|Keep what is installed, skip this step'
  elif ((${#miss[@]})); then st ollamapkg partial "missing: ${miss[*]}"
  else st ollamapkg ok "Ollama and the $c backend are installed"; fi
}

probe_essentials() {
  local p; local -a miss=()
  for p in firefox $OFFICE_PKGS $EARLY_APPS libnotify; do inst "$p" || miss+=("$p"); done
  if ((${#miss[@]})); then st essentials missing "not installed: ${miss[*]}"; else st essentials ok "Firefox, $OFFICE_PKGS, $EARLY_APPS installed"; fi
}

probe_tailremote() {
  inst tailremote || { st tailremote missing "not installed"; return; }
  if ! systemctl --user show-environment &>/dev/null; then st tailremote ok "installed (no user session to check tailremote-host.service)"
  elif systemctl --user is-enabled --quiet tailremote-host.service && systemctl --user is-active --quiet tailremote-host.service; then
    st tailremote ok "installed, tailremote-host.service enabled and running"
  else st tailremote partial "installed, tailremote-host.service is not enabled or not running"; fi
}

probe_services() {
  local u; local -a down=() absent=()
  for u in $(svc_units); do
    systemctl cat "$u" &>/dev/null || { absent+=("$u"); continue; }
    [[ $u == qemu-guest-agent* ]] && ! is_vm && continue          # only meaningful inside a virtual machine
    if ! { systemctl is-active --quiet "$u" && systemctl is-enabled --quiet "$u"; }; then down+=("$u"); fi
  done
  if ((${#down[@]})); then st services partial "not enabled or not running: ${down[*]}"
  elif ((${#absent[@]})); then st services ok "all running (not installed: ${absent[*]})"
  else st services ok "all chosen services run"; fi
}

probe_ollamagpu() {
  id ollama &>/dev/null || { st ollamagpu missing "no ollama user (the Ollama step installs it)"; return; }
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
  local p=0 s=0 sch=""; inst caelestia-shell-plugins-git && p=1; inst caelestia-shell && s=1
  if ((s)); then
    st plugins conflict "the repo caelestia-shell is installed; the plugins build replaces it"
    PCONF[plugins]=$'replace|Remove caelestia-shell, install caelestia-shell-plugins-git, reload the shell\nkeep|Keep the repo shell (no plugins), skip this step'
  elif ((p)); then
    command -v caelestia >/dev/null && sch=$(caelestia scheme get -n 2>/dev/null)
    if [[ -n $sch && $sch != dynamic ]]; then st plugins partial "plugins build installed, colour scheme is '$sch' (not dynamic)"
    else st plugins ok "plugins build installed, repo shell absent"; fi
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
  mark_outdated keybinds "$KEYBIND_MENU_REPO"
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
  mark_outdated llm "$LLM_REPO"
}

probe_mcconfig() {
  if [[ -f $HOME/.config/mc/mc.ext.ini && -x $HOME/bin/umu-run-wrapper ]]; then st mcconfig ok "mc config and umu wrapper present"
  elif [[ -e $HOME/.config/mc || -e $HOME/bin/umu-run-wrapper ]]; then st mcconfig partial "mc_config only partly applied"
  else st mcconfig missing "not applied"; fi
  mark_outdated mcconfig "$MC_CONFIG_REPO"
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

probe_gliff() { if inst gliff; then st gliff ok "gliff installed"; mark_outdated gliff "$GLIFF_REPO"; else st gliff missing "not installed"; fi; }

probe_lsw() {
  inst lsw-bin || { st lsw missing "lsw-bin is not installed"; return; }
  if [[ -r /dev/kvm && -w /dev/kvm ]]; then st lsw ok "lsw-bin installed, /dev/kvm accessible"
  else st lsw partial "lsw-bin installed, /dev/kvm is not accessible for your user"; fi
}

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
  elif [[ -x $HYPE_DIR/build/hype && -L $HOME/.local/bin/hype ]]; then st hype ok "built, linked in ~/.local/bin"; mark_outdated_dir hype "$HYPE_DIR" "$HYPE_REPO"
  else st hype partial "checkout exists, not built or not linked"; fi
}

probe_themes100() {
  local n; n=$(find "$HOME/.config/omarchy/themes" -maxdepth 2 -name .100-themes 2>/dev/null | wc -l)
  if ((n >= 100)); then st themes100 ok "$n themes installed"; mark_outdated_dir themes100 "$THEMES_DIR" "$THEMES_REPO"
  elif ((n > 0)); then st themes100 partial "only $n themes installed"
  else st themes100 missing "not installed"; fi
}

probe_trex() {
  local l; local -a miss=()
  if [[ ! -x $HOME/.local/share/trex/venv/bin/trex ]]; then st trex missing "not installed"; return; fi
  for l in $TREX_LANGS; do inst "tesseract-data-$l" || miss+=("$l"); done
  if [[ ! -e $HOME/.local/bin/trex ]]; then st trex partial "installed in the venv, ~/.local/bin/trex link missing"
  elif ((${#miss[@]})); then st trex partial "language packs missing: ${miss[*]}"
  else st trex ok "installed (venv), languages: $TREX_LANGS"; fi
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
  for id in "${SEL_ORDER[@]}"; do
    if declare -F "probe_$id" >/dev/null; then "probe_$id"; else st "$id" missing "(no check for this step)"; fi
  done
}

state_tag() { case $1 in ok) echo "ok     " ;; missing) echo "missing" ;; partial) echo "partial" ;; outdated) echo "outdated" ;; conflict) echo "CONFLICT" ;; esac; }

mark_outdated() {          # mark_outdated ID REPO: an ok step becomes "outdated" when GitHub has a newer commit
  [[ ${PST[$1]} == ok ]] || return 0
  local want have; want=$(remote_rev "$2"); [[ -n $want ]] || return 0      # offline: cannot tell
  have=$(cat "$RUNDIR/rev.$1" 2>/dev/null || true)
  [[ $have == "$want" ]] && return 0
  if [[ -z $have ]]; then st "$1" outdated "${PINFO[$1]}; installed revision unknown, update to be sure"
  else st "$1" outdated "newer version on GitHub (${have:0:7} -> ${want:0:7})"; fi
}
mark_outdated_dir() {      # mark_outdated_dir ID DIR REPO: the same for a persistent checkout (hype, themes)
  [[ ${PST[$1]} == ok ]] || return 0
  local want have; want=$(remote_rev "$3"); [[ -n $want ]] || return 0
  have=$(git -C "$2" rev-parse HEAD 2>/dev/null || true)
  [[ $have == "$want" ]] || st "$1" outdated "newer version on GitHub (${have:0:7} -> ${want:0:7})"
}

show_scan() {
  local id c
  echo; echo "════════ Existing system: what is already there ════════"
  for id in "${SEL_ORDER[@]}"; do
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
  for id in "${SEL_ORDER[@]}"; do
    s=${PST[$id]}; def=on
    [[ $s == ok ]] && def=off
    (( UPDATE )) && [[ $s == ok ]] && def=on
    [[ ${NOWANT[$id]:-0} == 1 ]] && def=off
    STEP[$id]=$def
  done
  if (( ! YES )); then
    for id in "${SEL_ORDER[@]}"; do
      lbl=$(printf 'p%s %s  %s' "$(phase_of "$id")" "$(state_tag "${PST[$id]}")" "${PINFO[$id]}")
      args+=("$id" "${lbl:0:64}" "${STEP[$id]}")
    done
    out=$(dlg --separate-output --title "Existing system: what should run?" --cancel-label "Quit" \
        --checklist "ok = already there (select = update/reinstall)   missing/partial = install   CONFLICT = you decide next" \
        24 80 15 "${args[@]}") || exit 0
    for id in "${SEL_ORDER[@]}"; do STEP[$id]=off; done
    while read -r k; do [[ -n $k ]] && STEP[$k]=on; done <<<"$out"
  fi
  for id in "${SEL_ORDER[@]}"; do
    s=${PST[$id]}
    if [[ ${STEP[$id]} != on ]]; then
      [[ $s == ok ]] && KEPT+=("KEEP  $id (already there: ${PINFO[$id]})")
      [[ $s == conflict && $YES == 1 && ${NOWANT[$id]:-0} != 1 ]] && KEPT+=("KEEP  $id (conflict skipped, run without --yes to decide: ${PINFO[$id]})")
      continue
    fi
    case $s in
      ok|outdated) ACTION[$id]=update ;;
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
  if ! command -v ollama >/dev/null && [[ ${STEP[ollamapkg]} != on ]]; then
    [[ ${STEP[ollamagpu]} == on ]] && dep_off ollamagpu "Ollama is not installed and the Ollama step is not running"
    [[ ${STEP[ollama]} == on ]]    && dep_off ollama    "Ollama is not installed and the Ollama step is not running"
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
# Phase 2 (background) never asks: it loads the decisions phase 1 saved. Run on its own (no plan) it asks like phase 1.
save_plan() {
  declare -p STEP ACTION RES GSEL SVC MODELS GPU_VENDOR GPU_LEGACY WRITE_HYPR 2>/dev/null > "$PLAN_FILE" || true
}
load_plan() { source "$PLAN_FILE"; }
USE_PLAN=0
if [[ $PHASE == 2 && -f $PLAN_FILE ]]; then load_plan; USE_PLAN=1; echo "Phase 2: using the decisions saved by phase 1."; fi
if (( ! USE_PLAN )); then
if (( EXISTING )); then
  existing_flow
  echo "Existing system mode: $( (( YES )) && echo 'no questions (--yes)' || echo 'you decide per step')."
fi
if (( AUTO )); then
  (( EXISTING )) || echo "Unattended mode (run with --ask for menus)."
  if [[ ${STEP[gpu]} == on || ${STEP[ollamapkg]} == on ]] && ! auto_gpu; then
    echo "No NVIDIA/AMD/Intel GPU detected (virtual GPU?): graphics and Ollama package steps skipped."; STEP[gpu]=off; STEP[ollamapkg]=off
  fi
  (( EXISTING )) || { [[ ${STEP[caelestia]} == on ]] && WRITE_HYPR=1; }
else
  (( EXISTING )) || pick "Post-install steps: phase 1 (desktop essentials) runs first, phase 2 (long downloads/builds) in the background" "$STEP_LIST" STEP || exit 0
  if [[ ${STEP[gpu]} == on || ${STEP[ollamapkg]} == on ]]; then choose_gpu || { STEP[gpu]=off; STEP[ollamapkg]=off; }; fi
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
[[ $PHASE == 2 ]] || save_plan        # phase 2 (started by phase 1 or later by hand) reads this
fi                                     # (! USE_PLAN)

# ─────────────────────────────── steps ────────────────────────────────────────
ollama_backend_missing() {   # prints the libraries the ROCm backend cannot resolve (nothing = fine)
  # libggml-base.so lives in /usr/lib/ollama, which is NOT on the default library path: Ollama's runner starts with
  # LD_LIBRARY_PATH=/usr/lib/ollama:<backend dir>. A plain ldd always reports it missing, so check the same way.
  local f d out; local -a bk=(/usr/lib/ollama/rocm_*/libggml-hip.so)
  [[ -e ${bk[0]} ]] || { echo "libggml-hip.so (the ROCm backend files are missing)"; return; }
  for f in "${bk[@]}"; do
    d=${f%/*}
    out=$(LD_LIBRARY_PATH=/usr/lib/ollama:$d ldd "$f" 2>&1 | awk '/not found/ {print $1}' | sort -u | tr '\n' ' ')
    [[ -z $out ]] || echo "$out"
  done
}
ollama_backend_ok() { [[ -z $(ollama_backend_missing) ]]; }

ollama_unpin() {   # remove ollama / ollama-rocm from IgnorePkg (a pin an earlier run set) and return to the repo versions
  sudo sed -i -E '/^IgnorePkg/ { s/(^|[[:space:]=])ollama-rocm([[:space:]]|$)/\1\2/g; s/(^|[[:space:]=])ollama([[:space:]]|$)/\1\2/g; s/[[:space:]]{2,}/ /g }' /etc/pacman.conf
  sudo sed -i -E '/^IgnorePkg[[:space:]]*=[[:space:]]*$/d' /etc/pacman.conf
}
ollama_backend_fix() {
  local miss; miss=$(ollama_backend_missing)
  if [[ -z $miss ]]; then echo "ollama-rocm backend loads fine ($(pacman -Q ollama-rocm 2>/dev/null))."; return 0; fi
  echo "ollama-rocm: the dynamic linker cannot resolve: $miss"
  # only the known packaging bug (ROCm backend built for a libggml-base soname the ollama package does not ship) is
  # worth an older version; anything else is left alone, the discovery log below tells what really happens
  if ! grep -q 'libggml-base' <<<"$miss"; then
    echo "   not the known libggml-base problem: the packages stay as they are (see the discovery log below)."; return 0
  fi
  local A=https://archive.archlinux.org/packages/o
  echo "Installing $OLLAMA_PIN from the Arch archive and pinning it..."
  sudo pacman -U --noconfirm "$A/ollama/ollama-$OLLAMA_PIN-x86_64.pkg.tar.zst" "$A/ollama-rocm/ollama-rocm-$OLLAMA_PIN-x86_64.pkg.tar.zst"
  if ! grep -qE '^IgnorePkg.*ollama' /etc/pacman.conf; then
    if grep -q '^IgnorePkg' /etc/pacman.conf; then sudo sed -i -E '/^IgnorePkg/ s/$/ ollama ollama-rocm/' /etc/pacman.conf
    else sudo sed -i '/^\[options\]/a IgnorePkg = ollama ollama-rocm' /etc/pacman.conf; fi
  fi
  if ! ollama_backend_ok; then
    # the older build does not help either: do not leave the system downgraded and pinned
    echo "Still broken after pinning ($(ollama_backend_missing)): going back to the current packages and removing the pin."
    ollama_unpin
    sudo pacman -S --noconfirm ollama ollama-rocm || true
    echo "   warning: ROCm backend check still failing; the Ollama discovery log below decides whether the GPU is used."
    return 0
  fi
  echo "Pinned. Remove 'ollama ollama-rocm' from IgnorePkg once Arch ships a fixed build."
}

avoid_subnet_conflicts() {
  # libvirt's default network (virbr0) is 192.168.122.0/24 and docker0 is 172.17.0.0/16. In a VM on a
  # libvirt/QEMU host the real network often uses the same range: starting libvirtd/docker then hijacks
  # the route and the machine loses its network (DNS "unresolvable", mirrors unreachable).
  local used n new="" f=/etc/libvirt/qemu/networks/default.xml
  used=$(ip -4 route show | grep -v -E 'virbr|docker0|br-' || true)
  if sudo test -f "$f" && sudo grep -q '192\.168\.122\.' "$f" && grep -q '^192\.168\.122\.' <<<"$used"; then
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

svc_run() {   # svc_run enable|start UNIT: never waits for ever (a hanging unit used to need Ctrl-C), logs why it failed
  local rc=0
  if [[ $1 == enable ]]; then sudo timeout 120 systemctl enable --now "$2" || rc=$?
  else sudo timeout 120 systemctl start "$2" || rc=$?; fi
  (( rc == 0 )) && return 0
  if (( rc == 124 )); then echo "   warning: $2 did not finish starting within 120 s"; else echo "   warning: could not $1 $2 (exit $rc)"; fi
  echo "   journal of $2:"; sudo journalctl -u "$2" -n 12 --no-pager 2>&1 | sed 's/^/     /' || true
}

step_services() {
  local u f st; local -a units=()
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
    st=$(systemctl is-enabled "$u" 2>/dev/null || true)        # "static" = no [WantedBy=]: enable cannot work
    if [[ $st == static ]] || { [[ -n $f ]] && ! grep -q '^\[Install\]' "$f"; }; then
      # no [Install] section: "systemctl enable" cannot work. Such units are started on demand
      # (udev, socket, D-Bus), so only start them when what they need is present.
      echo "   $u has no [Install] section: not enabling it"
      case $u in
        qemu-guest-agent|qemu-guest-agent.service)
          if ! is_vm; then
            echo "   $u: this is a physical machine, nothing to start."
          elif [[ -e /dev/virtio-ports/org.qemu.guest_agent.0 ]]; then
            svc_run start "$u"
          else
            echo "   $u: this VM has no guest-agent channel yet (org.qemu.guest_agent.0 missing), so it stays stopped."
            echo "   In the VM settings add the QEMU guest agent channel, then reboot: udev starts it by itself."
          fi ;;
        *) svc_run start "$u" ;;
      esac
      continue
    fi
    svc_run enable "$u"
  done
}

step_gpu() {
  # graphics drivers only; the Ollama backend (ROCm / CUDA, several GB) is the ollamapkg step of phase 2
  local -a pk=(); local k
  for k in "${!GSEL[@]}"; do [[ ${GSEL[$k]} == on && ! $k =~ ^(ollama|rocm) ]] && pk+=("$k"); done
  ((${#pk[@]})) || { echo "No GPU packages selected."; return 0; }
  yay -S "${YNEED[@]}" "${YAY_OPTS[@]}" "${pk[@]}"
  if [[ ${GPU_VENDOR:-} == nvidia ]]; then
    printf 'options nvidia_drm modeset=1 fbdev=1\n' | sudo tee /etc/modprobe.d/nvidia.conf >/dev/null
    echo "NVIDIA: reboot before using the driver (the Hyprland session needs it loaded)."
  fi
  echo "GPU family: ${GPU_VENDOR:-?}"
}

step_ollamapkg() {
  # Ollama and its GPU backend: a large download, so it runs in phase 2 (background)
  local -a pk=(); local k old
  for k in "${!GSEL[@]}"; do [[ ${GSEL[$k]} == on && $k =~ ^(ollama|rocm) ]] && pk+=("$k"); done
  ((${#pk[@]})) || { echo "No Ollama packages for this machine."; return 0; }
  if [[ ${RES[ollamapkg]:-} == replace ]]; then   # you chose to drop another vendor's Ollama backend
    case ${GPU_VENDOR:-} in
      radeon) old=$(pacman -Qq | grep -x 'ollama-cuda' || true) ;;
      nvidia) old=$(pacman -Qq | grep -x 'ollama-rocm' || true) ;;
      *)      old=$(pacman -Qq | grep -E -x 'ollama-(cuda|rocm)' || true) ;;
    esac
    [[ -z $old ]] || sudo pacman -Rdd --noconfirm $old
  fi
  if [[ ${GPU_LEGACY:-0} == 1 ]]; then
    # prebuilt CUDA 12 Ollama conflicts with the repo packages: remove those first (models in /var/lib/ollama stay)
    old=$(pacman -Qq | grep -E '^ollama(-cuda|-rocm|-vulkan)?$' || true)
    [[ -z $old ]] || sudo pacman -Rdd --noconfirm $old
  fi
  if [[ ${RES[ollamapkg]:-} == unpin ]]; then ollama_unpin; echo "ollama / ollama-rocm are no longer pinned."; YNEED=(); fi
  yay -S "${YNEED[@]}" "${YAY_OPTS[@]}" "${pk[@]}"
  # the service: the installer could not enable it, the package was not there yet
  local want=0
  if [[ -f $CHOICES ]]; then chose svc ollama && want=1; else [[ ${SVC[ollama]:-off} == on ]] && want=1; fi
  if (( want )); then sudo systemctl enable --now ollama || echo "   warning: could not enable/start ollama"; fi
  return 0
}

ensure_qt_backend() {
  # Qt multimedia needs one backend and two packages provide it: pacman / yay would ask which. Decide once: ffmpeg
  # (Qt's default and what Hype uses), unless gstreamer is already installed.
  if inst qt6-multimedia-ffmpeg || inst qt6-multimedia-gstreamer; then return 0; fi
  sudo pacman -S --needed --noconfirm qt6-multimedia-ffmpeg
}

step_essentials() {
  # what a desktop needs on day one: web browser, office suite, desktop notifications
  local p
  ensure_qt_backend
  sudo pacman -S --needed --noconfirm firefox $OFFICE_PKGS $EARLY_APPS libnotify xdg-utils
  for p in firefox $OFFICE_PKGS $EARLY_APPS; do inst "$p" || { echo "$p was not installed."; exit 1; }; done
}

step_tailremote() {
  # TailRemote: low-latency remote desktop built on Tailscale (the Tailscale daemon itself is the tailscale step, phase 2)
  yay -S "${YNEED[@]}" "${YAY_OPTS[@]}" tailremote
  command -v tailremote >/dev/null || inst tailremote || { echo "tailremote was not installed."; exit 1; }
  # the host service: a systemd USER unit, so it needs your session (systemctl --user)
  local u=tailremote-host.service
  if ! systemctl --user show-environment &>/dev/null; then
    echo "No systemd user session here: log in to Hyprland and run archpost.sh again, it enables $u then."
    exit 75
  fi
  systemctl --user daemon-reload
  if ! systemctl --user cat "$u" &>/dev/null; then
    echo "   warning: $u does not exist: the tailremote package did not install it."
  elif ! timeout 60 systemctl --user enable --now "$u"; then
    echo "   warning: could not enable and start $u; trying to enable it only"
    timeout 60 systemctl --user enable "$u" || { echo "Could not enable $u."; exit 1; }
    echo "   journal of $u:"; journalctl --user -u "$u" -n 12 --no-pager 2>&1 | sed 's/^/     /' || true
    echo "   (it starts at the next login; it probably needs Tailscale logged in first: the tailscale step of phase 2)"
  fi
  echo "TailRemote installed: run  tailremote  (needs Tailscale logged in: the tailscale step does that)"
}

ensure_wallpaper() {
  # "caelestia scheme set -n dynamic" builds the colours from the wallpaper and fails without one (a fresh system has none)
  local cur d=${CAELESTIA_WALLPAPERS_DIR:-$HOME/Pictures/Wallpapers} f
  cur=$(caelestia wallpaper 2>/dev/null | head -n1)
  [[ -f $cur ]] && return 0
  mkdir -p "$d"
  f=$(find "$d" -type f \( -iname '*.jpg' -o -iname '*.jpeg' -o -iname '*.png' -o -iname '*.webp' \) 2>/dev/null | head -n1)
  if [[ -z $f ]]; then
    f=$d/archpost-default.png
    python3 - "$f" <<'WPPY'
import struct, sys, zlib
w, h = 1920, 1080
top, bot = (26, 27, 46), (72, 52, 120)
rows = b''
for y in range(h):
    t = y / (h - 1)
    rows += b'\x00' + bytes(int(top[i] + (bot[i] - top[i]) * t) for i in range(3)) * w
def chunk(tag, data):
    return struct.pack('>I', len(data)) + tag + data + struct.pack('>I', zlib.crc32(tag + data) & 0xffffffff)
png = (b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', w, h, 8, 2, 0, 0, 0))
       + chunk(b'IDAT', zlib.compress(rows, 6)) + chunk(b'IEND', b''))
open(sys.argv[1], 'wb').write(png)
WPPY
    echo "   no wallpaper found: created $f (a gradient; change it any time: caelestia wallpaper -f FILE)"
  fi
  caelestia wallpaper -f "$f"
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
import fcntl, os, pty, re, select, subprocess, sys, termios, time, tty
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
idle = 0
last_note = 0.0
try:
    while True:
        r, _, _ = select.select([fd] + ([0] if watch_stdin else []), [], [], 5)
        if not r:
            # nothing for a while and the output ends like a question: tell the desktop that the installer waits for you
            idle += 5
            if idle >= 20 and re.search(r'[?:\]]\s*$', buf) and time.time() - last_note > 180:
                last_note = time.time()
                subprocess.run(["bash", "-c", "notify 'Waiting for your input' 'caelestia install is waiting for an answer in the terminal' wait"], check=False)
            continue
        idle = 0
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
  git clone --depth 1 "$LLM_REPO" "$tmp/repo"
  rev_note llm "$(git -C "$tmp/repo" rev-parse HEAD)"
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
  rev_note keybinds "$(git -C "$tmp/repo" rev-parse HEAD)"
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
    qs -c caelestia -d >/dev/null 2>&1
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
  rev_note mcconfig "$(git -C "$tmp/repo" rev-parse HEAD)"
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
  rev_note gliff "$(git -C "$tmp/gliff" rev-parse HEAD)"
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
    if (( BACKGROUND )); then
      # no terminal: the login URL goes to a desktop notification and the log
      local out pid url=""; out=$(mktemp)
      ( timeout 900 sudo tailscale up --operator="${USER:-$(id -un)}" >"$out" 2>&1 ) & pid=$!
      for i in $(seq 1 45); do
        url=$(grep -o 'https://login\.tailscale\.com/[^[:space:]]*' "$out" | head -n1 || true)
        [[ -n $url ]] && break
        kill -0 "$pid" 2>/dev/null || break
        sleep 2
      done
      if [[ -n $url ]]; then echo "Tailscale login: $url"; notify "Tailscale: log in" "$url" critical; fi
      wait "$pid" || true; rm -f "$out"
    else
      notify_waiting "Tailscale login: open the URL printed in the terminal" 5
      timeout 600 sudo tailscale up --operator="${USER:-$(id -un)}"   # --operator: later "tailscale ..." needs no sudo
      notify_done
    fi
  fi
  tailscale ip -4 &>/dev/null || { echo "Tailscale is not logged in."; exit 1; }
  echo "Tailscale up: $(tailscale ip -4 | head -n1)"
}

step_lsw() {
  # LSW (acceleration3/linux-subsystem-windows): Windows 11 in a VM, its apps as native Wayland windows. lsw-bin is the
  # prebuilt AUR package; it brings its own QEMU. The VMs run in your libvirt session: no system libvirtd needed.
  yay -S "${YNEED[@]}" "${YAY_OPTS[@]}" lsw-bin
  command -v lsw-manager >/dev/null || { echo "lsw-manager was not installed."; exit 1; }
  if [[ ! -r /dev/kvm || ! -w /dev/kvm ]]; then
    echo "   warning: /dev/kvm is not accessible for your user. LSW needs KVM: virtualization on in the BIOS, and access to /dev/kvm (group kvm)."
  fi
  echo "LSW installed: start LSW Manager from the application menu, or run: lsw-manager"
}

step_trex() {
  # TRex (amebalabs/trex-linux) on Wayland: grim + slurp select and capture, wl-clipboard copies, tesseract reads the
  # text, zbar the QR codes. A venv instead of "pip install" on the system (Arch: externally-managed-environment),
  # and a ~/.local/bin/trex link so the command works without activating it (fish: no activate.fish needed).
  local d=$HOME/.local/share/trex l have; local -a pk=(grim slurp wl-clipboard tesseract zbar python)
  for l in $TREX_LANGS; do pk+=("tesseract-data-$l"); done
  sudo pacman -S --needed --noconfirm "${pk[@]}"
  # a venv whose python vanished (Arch moved to a newer Python) is rebuilt
  [[ -d $d/venv ]] && ! "$d/venv/bin/python" -c 'import sys' &>/dev/null && rm -rf "$d/venv"
  [[ -d $d/venv ]] || python -m venv "$d/venv"
  "$d/venv/bin/pip" install --upgrade trex-ocr
  mkdir -p "$HOME/.local/bin"
  ln -sf "$d/venv/bin/trex" "$HOME/.local/bin/trex"
  command -v fish >/dev/null && fish -c "fish_add_path $HOME/.local/bin" || true
  have=$(tesseract --list-langs 2>/dev/null)
  for l in $TREX_LANGS; do grep -qx "$l" <<<"$have" || { echo "Tesseract language '$l' is missing."; exit 1; }; done
  "$d/venv/bin/trex" --help >/dev/null || { echo "trex does not start."; exit 1; }
  echo "TRex installed: trex (select, OCR, clipboard), trex --qr --open-urls, trex -l heb+eng -o stdout"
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
  command -v caelestia >/dev/null || { echo "caelestia is not installed: run the caelestia step first."; exit 1; }
  sudo snapper -c root create -d "before caelestia plugins" 2>/dev/null || true
  if inst caelestia-shell-plugins-git && ! inst caelestia-shell && [[ ${ACTION[plugins]:-install} != update ]]; then
    echo "caelestia-shell-plugins-git is already installed and the repo shell is absent: nothing to install."
  else
    # caelestia-shell-plugins-git conflicts with caelestia-shell. A --noconfirm build would answer the
    # "remove caelestia-shell?" prompt with No, so remove it first (-Rdd: ignore dependents such as the meta package).
    if inst caelestia-shell-debug; then sudo pacman -Rdd --noconfirm caelestia-shell-debug; fi
    if inst caelestia-shell; then sudo pacman -Rdd --noconfirm caelestia-shell; fi
    yay -S "${YAY_OPTS[@]}" caelestia-shell-plugins-git
    # the end state must be: plugins build installed, repo shell gone (a later install can pull the repo shell back)
    inst caelestia-shell-plugins-git || { echo "caelestia-shell-plugins-git is not installed."; exit 1; }
    if inst caelestia-shell; then
      echo "caelestia-shell came back next to the plugins build: removing it and installing the plugins again"
      sudo pacman -Rdd --noconfirm caelestia-shell
      yay -S "${YAY_OPTS[@]}" caelestia-shell-plugins-git
    fi
  fi
  # the shell can only be (re)started inside the Hyprland session
  if [[ -z ${WAYLAND_DISPLAY:-} ]]; then
    echo "Not inside the Hyprland session: the plugins build is installed, the shell was not reloaded."
    echo "Log in to Hyprland and run archpost.sh again: it continues here (shell reload and colour scheme)."
    exit 75
  fi
  # load the new shell right away: stop the old one, then start the new one detached
  caelestia shell -k || true
  caelestia shell -d >/dev/null 2>&1      # its own log: qs log -c caelestia
  # dynamic colours: the choice is stored by caelestia (it survives reboots); also re-applied at every
  # Hyprland start through hypr-user.lua, so it stays enabled whatever happens to the state file
  local i ok=0
  ensure_wallpaper || echo "   warning: could not set a wallpaper"
  for i in 1 2 3 4 5 6; do
    sleep 5
    caelestia scheme set -n dynamic &>/dev/null || true
    if [[ $(caelestia scheme get -n 2>/dev/null) == dynamic ]]; then ok=1; break; fi
    echo "   scheme is not 'dynamic' yet (attempt $i/6) ..."
  done
  if ((ok)); then echo "dynamic colour scheme is set"
  else echo "warning: the dynamic scheme is not set yet (it needs the shell and a wallpaper). It is re-applied at every Hyprland start; by hand: caelestia scheme set -n dynamic"; fi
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
  local c rc
  printf '\n%s!!! STEP FAILED: %s%s\n' "$C_R" "$CUR" "$C_0"
  notify_waiting "Step failed: $CUR. Decide in the terminal${FAIL_WAIT:+ (no answer in $(( FAIL_WAIT >= 60 ? FAIL_WAIT / 60 : FAIL_WAIT )) $( (( FAIL_WAIT >= 60 )) && echo min || echo s) = skip)}${BACKGROUND:+; bash ~/archpost.sh --attach}" "$((BACKGROUND ? 0 : 5))"
  while true; do
    printf '\n  [r] retry   [s] shell   [o] opencode (AI help)   [k] skip step   [a] abort\n  choose (Enter = retry): '
    if [[ -n $FAIL_WAIT ]]; then
      read -r -n1 -t "$FAIL_WAIT" c </dev/tty; rc=$?
      if (( rc > 128 )); then echo " (no answer: skipping this step)"; notify_done; return 1; fi
      (( rc )) && c=a
    else
      read -r -n1 c </dev/tty || c=a
    fi
    echo
    case ${c:-r} in
      r|R) notify_done; return 0 ;; s|S) fix_shell ;; o|O) fix_opencode ;; k|K) notify_done; return 1 ;; a|A) notify_done; return 2 ;;
    esac
  done
}

declare -a RESULT=()
n=0 ABORT=0 CUR="" PH_LABEL=""

run_steps() {
  local id total=0 rc act t0
  n=0
  for id in "${RUN_ORDER[@]}"; do [[ ${STEP[$id]} == on ]] && total=$((total + 1)); done
  for id in "${RUN_ORDER[@]}"; do
    [[ ${STEP[$id]} == on ]] || continue
    n=$((n + 1)); CUR=${TITLE[$id]}
    (( BACKGROUND )) && status_set "running: $id ($n/$total)"
    while true; do
      printf '\n%s══════════════════════════════════════════════════════════════════════\n' "$C_B"
      printf '  %sSTEP %d/%d: %s\n' "$PH_LABEL" "$n" "$total" "$CUR"
      printf '══════════════════════════════════════════════════════════════════════%s\n' "$C_0"
      YNEED=(--needed); [[ ${ACTION[$id]:-install} == update ]] && YNEED=()
      t0=$SECONDS
      if net_ok; then
        ( set -eEuo pipefail; "step_$id" ) 2>&1 | tee -a "$LOGDIR/$id.log"; rc=${PIPESTATUS[0]}
      else rc=1; echo "No internet connection." | tee -a "$LOGDIR/$id.log"; fi
      STEP_SECS[$id]=$(( ${STEP_SECS[$id]:-0} + SECONDS - t0 ))
      if ((rc == 0)); then echo "$id" >> "$STATE"; RESULT+=("OK    $id"); STEP_RES[$id]=OK; printf '%s✔ done: %s%s\n' "$C_G" "$CUR" "$C_0"; break; fi
      if ((rc == 75)); then
        STEP_RES[$id]=PENDING
        RESULT+=("PENDING $id (reboot or Hyprland session needed, then run archpost.sh again)")
        printf '%s↻ %s: pending (reboot or Hyprland session needed first)%s\n' "$C_Y" "$CUR" "$C_0"; break
      fi
      if (( BACKGROUND )) && [[ ! -t 0 ]]; then
        # no terminal, so no menu: note it, tell you, go on with the next step
        STEP_RES[$id]=FAILED; RESULT+=("FAIL  $id (see $P2_LOG)"); printf '%s✘ failed: %s%s\n' "$C_R" "$CUR" "$C_0"
        notify "archpost: $CUR failed" "Details: $P2_LOG   Retry later: bash ~/archpost.sh" critical
        break
      fi
      fail_menu; act=$?
      case $act in
        0) echo "Retrying: $CUR" ;;
        1) STEP_RES[$id]=SKIPPED; RESULT+=("SKIP  $id"); break ;;
        *) STEP_RES[$id]=FAILED; RESULT+=("FAIL  $id"); ABORT=1; break ;;
      esac
    done
    ((ABORT)) && break
  done
}

print_summary() {
  echo; echo "════════ ${PH_LABEL}Summary ════════"
  printf '%s\n' "${RESULT[@]}"
  if (( ! BACKGROUND )) && [[ ${PH_LABEL} != "Phase 2 · " ]]; then ((${#KEPT[@]})) && printf '%s\n' "${KEPT[@]}"; fi
  echo
  echo "Skipped, failed and pending steps are retried by running this script again."
  [[ -d /usr/lib/modules/$(uname -r) ]] || echo "The kernel was updated during this run: reboot soon (modules of the running kernel are gone)."
}

start_phase2() {   # 0 = started in the background, 1 = nothing to do, 2 = cannot run in the background
  local id n2=0 me=${USER:-$(id -un)}
  local -a cmd=(bash "$SELF" --phase 2 --background --plan "$PLAN_FILE") pre=(nice -n 10 ionice -c3)
  for id in "${ORDER2[@]}"; do [[ ${STEP[$id]} == on ]] && n2=$((n2 + 1)); done
  (( n2 )) || return 1
  # a detached process has no terminal and cannot ask for the sudo password: passwordless sudo until phase 2 is done
  # (the installer's temporary rule when it exists, otherwise our own; both are removed when phase 2 ends)
  if ! sudo -n test -f /etc/sudoers.d/99-installer-tmp 2>/dev/null; then
    if printf '%s ALL=(ALL) NOPASSWD: ALL\n' "$me" | sudo tee /etc/sudoers.d/99-archpost-phase2 >/dev/null \
       && sudo chmod 440 /etc/sudoers.d/99-archpost-phase2 \
       && sudo visudo -cf /etc/sudoers.d/99-archpost-phase2 >/dev/null; then
      # safety net: whatever happens to phase 2, the rule is gone after 8 hours
      sudo systemd-run --on-active=8h --unit=archpost-sudo-cleanup rm -f /etc/sudoers.d/99-archpost-phase2 >/dev/null 2>&1 || true
    else
      sudo rm -f /etc/sudoers.d/99-archpost-phase2
      echo "Could not set up passwordless sudo for a background run."; return 2
    fi
  fi
  : > "$P2_LOG"; status_set "starting ($n2 steps)"
  HANDOFF=1
  # low priority for the desktop you are working in
  if command -v systemd-run >/dev/null && systemctl --user show-environment &>/dev/null; then
    pre=(systemd-run --user --scope --quiet -p CPUWeight=20 -p IOWeight=20 nice -n 10 ionice -c3)
  fi
  # preferred: a screen session, so you can watch it (bash ~/archpost.sh --attach) and detach without stopping it
  command -v screen >/dev/null || sudo pacman -S --needed --noconfirm screen &>/dev/null || true
  if command -v screen >/dev/null; then
    # screen keeps its sockets in /run/screen, which a freshly installed screen only gets after a reboot
    sudo systemd-tmpfiles --create /usr/lib/tmpfiles.d/screen.conf >/dev/null 2>&1 || true
    launch_screen() {   # launch_screen PREFIX...: true when the session is listed; the reason of a failure goes to the log
      local err
      err=$("$@" screen -dmS archpost-phase2 -h 20000 "${cmd[@]}" 2>&1) || { printf '   screen start failed (%s): %s\n' "$1" "$err" >> "$P2_LOG"; return 1; }
      sleep 1; screen -ls 2>/dev/null | grep -q '\.archpost-phase2'
    }
    launch_screen "${pre[@]}" && return 0
    [[ ${pre[0]} == systemd-run ]] && launch_screen nice -n 10 ionice -c3 && return 0
    mkdir -p -m 700 "$SCREEN_DIR"; export SCREENDIR=$SCREEN_DIR     # a socket dir of our own (--attach looks there too)
    launch_screen nice -n 10 ionice -c3 && return 0
    unset SCREENDIR
    echo "screen could not start phase 2: starting it as a plain background process. Reason:"; tail -n 3 "$P2_LOG" | sed 's/^/   /'
  fi
  nohup setsid "${pre[@]}" "${cmd[@]}" >/dev/null 2>&1 </dev/null &
  return 0
}

finish_background() {
  local ok fail pend
  ok=$(printf '%s\n' "${RESULT[@]}" | grep -c '^OK' || true)
  fail=$(printf '%s\n' "${RESULT[@]}" | grep -c '^FAIL' || true)
  pend=$(printf '%s\n' "${RESULT[@]}" | grep -c '^PENDING' || true)
  status_set "finished: $ok done, $fail failed, $pend pending (log: $P2_LOG)"
  if (( fail || pend )); then
    notify "archpost: phase 2 finished" "$ok done, $fail failed, $pend pending. Report: bash ~/archpost.sh --report" critical
  else
    notify "archpost: everything is installed" "Phase 2 finished: $ok step(s) done."
  fi
  P2_DONE=1
  if [[ -t 0 && -n ${STY:-} ]] && screen -ls 2>/dev/null | grep -q 'archpost-phase2.*Attached'; then
    read -r -t 300 -p "Phase 2 is finished. Press Enter to close this window. " _ || true
  fi
}

case $PHASE in 1|both) RUN_ORDER=("${ORDER1[@]}"); PH_LABEL="Phase 1 · " ;; 2) RUN_ORDER=("${ORDER2[@]}"); PH_LABEL="Phase 2 · " ;; esac
[[ $PHASE == 1 ]] && PH_LABEL="Phase 1 · "
ensure_qt_backend || true      # decided once, so no build ever asks which Qt multimedia backend to use
[[ $PHASE == 2 ]] && new_logdir 2 || new_logdir 1
run_steps
print_summary
print_report

if (( BACKGROUND )); then
  finish_background
elif [[ $PHASE == both ]] && (( ! ABORT )); then
  p2=1
  if (( BG )); then start_phase2; p2=$?; else p2=2; fi
  case $p2 in
    1) echo; echo "Phase 2: nothing to install either." ;;
    0) echo
       echo "${C_G}Phase 1 is done: the desktop is ready to use.${C_0}"
       echo "Phase 2 (long downloads and builds) continues in the background. A notification tells you when it is done"
       echo "or when it needs you (a step failed and waits for your decision)."
       echo "  watch it live:  bash ~/archpost.sh --attach      (screen: detach with Ctrl-A, then D; it keeps running)"
       echo "  progress:       bash ~/archpost.sh --status       log:  tail -f $P2_LOG"
       notify "Phase 1 is done" "The desktop is ready. Phase 2 runs in the background: bash ~/archpost.sh --attach to watch it." ;;
    2) RUN_ORDER=("${ORDER2[@]}"); RESULT=(); PH_LABEL="Phase 2 · "; ABORT=0; new_logdir 2
       run_steps; print_summary; print_report ;;
  esac
fi
