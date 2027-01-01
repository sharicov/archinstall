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
# Network: checked before every step; if it is down the script tries to recover, then shows the connection menu.
# First login: started automatically by the installer (--firstrun): 30 s countdown (Start now / Cancel)
# when online, otherwise a connection menu first (Wi-Fi, Bluetooth tethering, USB tethering / cable, mobile broadband).
# Resumable: finished steps are remembered in ~/.local/state/archpost.done.
# Menus: graphical windows (zenity) inside the desktop, text menus (dialog) otherwise; ARCH_TUI=1 forces text menus.
# Every menu has Back. Text menus: Right arrow = select / toggle, Left arrow = Back.
# Two phases: phase 1 = a usable desktop as fast as possible (graphics drivers, Caelestia shell, shortcut menu,
# Bluetooth, Firefox, LibreOffice, Tailscale + TailRemote). Phase 2 = everything else (packages archinstall deferred,
# TRex, Signed, FlightDeck, gliff, Hype, themes, containers, Ollama and models sized for your graphics memory).
# The Tailscale login and TailRemote's HTTPS check never hold anything up: what is still open waits for you at the end.
# Speed: repo packages of coming steps download in the background while Caelestia builds; AUR builds use all cores the
# RAM allows (/etc/makepkg.conf.d/zz-archinstall-speed.conf). Low RAM (under 4 GB): heavy extras start switched off.
# Old graphics: NVIDIA Kepler and older (ION, GT/GTX 2xx-7xx, 560M) use nouveau; Maxwell/Pascal (750-10xx, 860M
# GM107) the 580xx driver; AMD without ROCm (older than Vega) uses Vulkan for Ollama.
# Background phase 2: log ~/.local/state/archpost/phase2.log, progress with --status, a notification when it is done.
#   --phase 1|2        run only one phase
#   Phase 2 runs in this terminal right after phase 1 (default), or in the background: you are asked at the start
#   (10 s, no answer = this terminal).   --fg / --no-background = this terminal, --bg = background, no question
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
AUTO=1 FIRSTRUN=0 MODE_FORCE="" YES=0 UPDATE=0 PHASE=both BG="" BACKGROUND=0 PLAN_FILE="" STATUS=0 REPORT=0 ATTACH=0 FAIL_WAIT=""
while (($#)); do case $1 in
  --ask) AUTO=0 ;; --firstrun) FIRSTRUN=1 ;; --fresh) MODE_FORCE=fresh ;; --existing) MODE_FORCE=existing ;;
  --yes) YES=1 ;; --update) UPDATE=1 ;; --no-sysupdate) NO_SYSUPDATE=1 ;;
  --phase) PHASE=${2:-}; shift ;; --phase=*) PHASE=${1#*=} ;;
  --no-background|--fg) BG=0 ;; --bg) BG=1 ;; --background) BACKGROUND=1 ;; --plan) PLAN_FILE=${2:-}; shift ;; --status) STATUS=1 ;; --report) REPORT=1 ;; --attach) ATTACH=1 ;;
  -h|--help) sed -n '2,/^set -u/p' "$0" | sed '$d;s/^# \{0,1\}//'; exit 0 ;;
esac; shift; done
[[ $PHASE == 1 || $PHASE == 2 || $PHASE == both ]] || { echo "--phase takes 1 or 2."; exit 1; }
chmod +x "$0" 2>/dev/null || true
SELF=$(readlink -f "$0")
# how to run this script again, used in every hint: its real path (with ~ for your home), so the hint works from any
# folder. Started from a pipe (bash <(curl ...)) there is no file: then the copy the installer put in your home.
if [[ -f $SELF ]]; then
  case $SELF in "$HOME"/*) SELF_CMD="bash ~/$(printf '%q' "${SELF#"$HOME"/}")" ;; *) SELF_CMD="bash $(printf '%q' "$SELF")" ;; esac
else
  SELF_CMD="bash ~/archpost.sh"
fi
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
if (( STATUS )); then      # archpost.sh --status
  echo "── phase 2 status ──"; cat "$P2_STATUS" 2>/dev/null || echo "(phase 2 has not run)"
  lock_alive "${XDG_RUNTIME_DIR:-/tmp}/archpost.2.lock" && echo "(running now: $SELF_CMD --attach to watch it)"
  echo "── last lines of $P2_LOG ──"; tail -n 15 "$P2_LOG" 2>/dev/null; exit 0
fi
if (( ATTACH )); then      # archpost.sh --attach: watch phase 2 live, detach with Ctrl-A D (it keeps running)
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
  cat "$P2_STATUS" 2>/dev/null; echo "Report of the last runs: $SELF_CMD --report"; exit 0
fi
if (( REPORT )); then      # archpost.sh --report: the detailed report of the last runs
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
    FAIL_WAIT=${ARCHPOST_FAIL_TIMEOUT:-600}      # used by the failure window (desktop); without one the step is skipped
  fi
  echo "══ phase 2 started $(date '+%F %T') ══"
fi
C_B=$'\e[1;36m' C_R=$'\e[1;31m' C_G=$'\e[1;32m' C_Y=$'\e[1;33m' C_0=$'\e[0m'

# one instance at a time (the lock lives in the runtime dir, so it disappears at logout/reboot)
LOCKN=1; [[ $PHASE == 2 ]] && LOCKN=2
LOCK=${XDG_RUNTIME_DIR:-/tmp}/archpost.$LOCKN.lock
if [[ $LOCKN == 1 ]] && lock_alive "${XDG_RUNTIME_DIR:-/tmp}/archpost.2.lock"; then
  echo "Phase 2 is still running in the background ($SELF_CMD --status). Run this again when it has finished."; exit 0
fi
lock_alive "$LOCK" && { echo "archpost is already running (lock: $LOCK)."; exit 0; }
mkdir "$LOCK" 2>/dev/null || { echo "archpost is already running (lock: $LOCK)."; exit 0; }
echo $$ > "$LOCK/pid"
KEEP_PENDING=0   # 1 = a reboot is needed first: keep the autostart marker (and passwordless sudo) for the next login
P2_SUDO=/etc/sudoers.d/zz-archpost-phase2   # our temporary rule: "zz" = read last, see start_phase2
HANDOFF=0        # 1 = phase 2 was started in the background: it owns the sudo rule and the marker now
P2_DONE=0        # background phase 2 reached its end (an interrupted one is resumed at the next login)
cleanup() {
  notify_done
  local drop=1
  (( KEEP_PENDING || HANDOFF )) && drop=0
  (( BACKGROUND && ! P2_DONE )) && drop=0
  if (( drop )); then
    sudo -n rm -f /etc/sudoers.d/99-installer-tmp "$P2_SUDO" /etc/sudoers.d/99-archpost-phase2 2>/dev/null   # temporary passwordless sudo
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
caelestia_restart() {   # restart the Caelestia shell: stop it, start it again detached. Done with quickshell itself
  # (qs -c caelestia ...), which works whatever the caelestia CLI's "shell" subcommand does in a given version.
  # -n: no second copy if one survived. Its log: qs log -c caelestia. Fails (1) outside a Wayland session.
  [[ -n ${WAYLAND_DISPLAY:-} ]] && command -v qs >/dev/null || return 1
  # Retried up to 3 times: quickshell can crash at startup while it loads app icons on its loader thread (random).
  local try
  qs -c caelestia kill >/dev/null 2>&1 || true
  for try in 1 2 3; do
    sleep 1
    setsid -f qs -c caelestia -n -d >/dev/null 2>&1 </dev/null
    sleep 5
    pgrep -u "$(id -u)" -f 'qs -c caelestia' >/dev/null && return 0
    echo "  Caelestia shell exited at startup (try $try of 3), starting it again" >&2
  done
  return 1
}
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

if ! sudo -n true 2>/dev/null; then
  if (( BACKGROUND )); then
    # phase 2 runs where nobody sees a password prompt: never ask there (start_phase2 makes sure this does not happen)
    echo "Phase 2 has no passwordless sudo (the temporary rule is gone). Run  $SELF_CMD  in a terminal."
    notify "archpost: phase 2 needs sudo" "Run  $SELF_CMD  in a terminal: it asks for the password there." critical
    exit 1
  fi
  notify_waiting "the sudo password is asked in the terminal"; sudo -v || exit 1; notify_done
fi
( while true; do sudo -n true; sleep 50; kill -0 "$$" 2>/dev/null || exit; done ) &
# Long builds (gliff, Hype, AUR packages) call sudo again only at their very end (makepkg -i, yay: pacman -U).
# On some systems sudo asks again at that point despite the keepalive above (a zero timestamp_timeout,
# per-process tickets ...), and a build that finishes while you are away fails ("sudo: timed out reading
# password"). So for this run a passwordless rule is put in place, the same one a background phase 2 uses:
# checked with visudo, removed when the script ends (cleanup) and by a timer after 8 hours whatever happens.
if (( ! BACKGROUND )) && ! sudo -n -k true 2>/dev/null; then
  if printf '%s ALL=(ALL) NOPASSWD: ALL\n' "$(id -un)" | sudo tee "$P2_SUDO" >/dev/null \
     && sudo chmod 440 "$P2_SUDO" && sudo visudo -cf "$P2_SUDO" >/dev/null; then
    sudo systemd-run --on-active=8h --unit="archpost-sudo-run-$$" rm -f "$P2_SUDO" >/dev/null 2>&1 || true
  else
    sudo rm -f "$P2_SUDO"; echo "warning: no temporary sudo rule; long builds may ask for the password again at their end"
  fi
fi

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
# harmless chatter that only looks like trouble: Wine/Proton prefix setup (mc_config's umu step), winetricks,
# Wine's Xalia accessibility helper, optional test-only CMake checks (Hype), cargo lint notes (gliff)
NOISE_RE+='|ProtonFixes|^Proton: |reg: Unable to find the specified registry key|Xalia|SdlSynchronizationContext'
NOISE_RE+='|End of inner exception stack trace|warn\.ico|possible [0-9]+ extra bytes at end of file'
NOISE_RE+='|so the tests can.t be built|Failed to find required Qt component "Pdf"|^ *package was not found\.'
NOISE_RE+='|unused (workspace )?dependenc|generated [0-9]+ warnings?$|cargo::unused_'
# more of the same: Wine pipe chatter and .NET exceptions inside Wine setup, makepkg's routine notes, CMake notes of
# builds that finished (the step result says whether it worked)
NOISE_RE+="|do not run 'tailremote up' while the service runs"
NOISE_RE+='|wine client error:[0-9a-f]+: write: Bad file descriptor|Unhandled exception: 0xe0434352'
NOISE_RE+='|failed evaluation of identifier [a-z0-9_]+ on hwnd-|InvalidOperationException: Cannot process request because the process \([0-9]+\) has exited'
NOISE_RE+='|Skipping verification of source file PGP signatures|Using existing \$srcdir/ tree|^CMake Warning at '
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
    echo "All logs: $LOGDIR/<step>.log     again later: $SELF_CMD --report"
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

# ── no internet: a connection menu (Wi-Fi, Bluetooth tethering, USB tethering / cable, mobile broadband) ──
net_menu() {   # returns 0 once the internet works
  local c
  while ! online; do
    c=$(ui_menu "No internet connection" "How do you want to connect?" "Skip" "wifi" \
          wifi  "Wi-Fi" \
          bt    "Bluetooth: phone tethering" \
          usb   "Phone by USB cable (USB tethering), or a network cable" \
          modem "Mobile broadband (USB modem / SIM card)") || return 1
    case $c in
      wifi)  wifi_tui ;;
      bt)    bt_tether ;;
      usb)   usb_tether_wait ;;
      modem) modem_nm ;;
    esac
  done
  return 0
}
usb_tether_wait() {
  local i
  ui_msg "USB tethering" "Connect your phone with a USB cable and switch on USB tethering:\n  Android: Settings > Network (& internet) > Hotspot & tethering > USB tethering\n  iPhone: Settings > Personal Hotspot > Allow Others to Join, then Trust this computer\nA network cable works the same way.\n\nAfter OK the script waits up to 90 seconds."
  echo "Waiting for USB tethering / cable ..."
  for i in $(seq 1 45); do online && return 0; sleep 2; done
  ui_msg "USB tethering" "No connection yet. Check that tethering is on, then try again."
  return 1
}
modem_nm() {
  local apn pin
  command -v mmcli >/dev/null || { ui_msg "Mobile broadband" "ModemManager is not installed (it comes with archinstall). Use Wi-Fi, Bluetooth or USB tethering."; return 1; }
  sudo systemctl start ModemManager; sleep 4
  mmcli -L 2>/dev/null | grep -q '/Modem/' || { ui_msg "Mobile broadband" "No modem found. Plug it in, wait a few seconds and try again."; return 1; }
  apn=$(ui_input "Mobile broadband" "APN of your provider (often: internet):" "internet") || return 1
  pin=$(ui_secret "Mobile broadband" "SIM PIN (leave empty if there is none):") || return 1
  sudo nmcli connection delete archpost-mobile &>/dev/null || true
  sudo nmcli connection add type gsm ifname '*' con-name archpost-mobile apn "$apn" ${pin:+gsm.pin "$pin"} >/dev/null \
    && sudo nmcli connection up archpost-mobile && { for _ in $(seq 1 15); do online && return 0; sleep 2; done; }
  ui_msg "Mobile broadband" "The modem did not connect (APN or PIN wrong?)."
  return 1
}
bt_tether() {   # pair the phone (Just Works: you accept on the phone), then a NetworkManager Bluetooth PAN connection
  local mac name i c; local -a devs=()
  command -v bluetoothctl >/dev/null || { ui_msg "Bluetooth" "The Bluetooth tools (bluez) are not installed (archinstall adds them). Use Wi-Fi or USB tethering."; return 1; }
  sudo rfkill unblock bluetooth 2>/dev/null || true
  sudo systemctl start bluetooth || { ui_msg "Bluetooth" "The Bluetooth service does not start (no adapter?)."; return 1; }
  sleep 1; bluetoothctl power on >/dev/null 2>&1
  ui_msg "Bluetooth tethering" "On your phone:\n  1. Turn on Bluetooth tethering (Android: Settings > Network > Hotspot & tethering > Bluetooth tethering;\n     iPhone: Settings > Personal Hotspot > Allow Others to Join).\n  2. Keep the phone's Bluetooth settings screen open, so this computer can find it.\n\nAfter OK the computer searches for 15 seconds."
  while true; do
    echo "Searching for Bluetooth devices ..."
    bluetoothctl --timeout 15 scan on >/dev/null 2>&1 || true
    devs=()
    while read -r _ mac name; do [[ $mac =~ ^([0-9A-F]{2}:){5}[0-9A-F]{2}$ ]] && devs+=("$mac" "${name:-$mac}"); done < <(bluetoothctl devices 2>/dev/null)
    c=$(ui_menu "Bluetooth tethering" "Pick your phone (search again if it is missing):" "Back" "" "${devs[@]}" rescan "Search again") || return 1
    [[ $c == rescan ]] && continue
    mac=$c; break
  done
  if ! bluetoothctl info "$mac" 2>/dev/null | grep -q 'Paired: yes'; then
    echo "Pairing with $mac: accept the request on the phone ..."
    notify "Bluetooth" "Accept the pairing request on your phone" critical
    { echo "agent NoInputNoOutput"; echo "default-agent"; echo "pair $mac"; sleep 20; echo "trust $mac"; echo "quit"; } \
      | timeout 40 bluetoothctl >/dev/null 2>&1 || true
    bluetoothctl info "$mac" 2>/dev/null | grep -q 'Paired: yes' \
      || { ui_msg "Bluetooth" "Pairing did not work. On the phone: forget this computer if it is listed, keep Bluetooth open, try again."; return 1; }
  fi
  bluetoothctl trust "$mac" >/dev/null 2>&1 || true
  echo "Connecting through the phone ..."
  sudo nmcli device connect "$mac" >/dev/null 2>&1 \
    || { sudo nmcli connection add type bluetooth con-name "bt-tether" ifname "$mac" bt-type panu bluetooth.bdaddr "$mac" >/dev/null 2>&1 || true
         sudo nmcli connection up "bt-tether" >/dev/null 2>&1; } || true
  for i in $(seq 1 15); do online && return 0; sleep 2; done
  ui_msg "Bluetooth" "Paired, but no internet through the phone. Is Bluetooth tethering switched on there?"
  return 1
}

wifi_tui() {  # returns 0 once the internet works
  command -v nmcli >/dev/null || { echo "NetworkManager (nmcli) is missing."; return 1; }
  { type -P dialog >/dev/null || (( UI_GUI )); } || { nmtui connect; online; return; }
  sudo rfkill unblock wifi 2>/dev/null || true
  nmcli radio wifi on 2>/dev/null || true
  local dev sig sec ssid pw pick hidden i
  local -a nets items args
  local -A secs
  dev=$(nmcli -t -f DEVICE,TYPE device | awk -F: '$2=="wifi"{print $1; exit}')
  if [[ -z $dev ]]; then
    ui_msg "Wi-Fi" "No Wi-Fi adapter found.\n\nPlug in an Ethernet cable (it connects by itself) or attach a Wi-Fi adapter, then run  $SELF_CMD  again."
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
    pick=$(ui_menu "Wi-Fi" "Select a network (strongest first):" "Back" "" "${items[@]}") || return 1
    hidden=0
    case $pick in
      __rescan) continue ;;
      __skip)   return 1 ;;
      __hidden) ssid=$(ui_input "Wi-Fi" "Network name (SSID):" "") || continue; hidden=1 ;;
      *)        ssid=$pick ;;
    esac
    pw=""
    if (( hidden )) || [[ -n ${secs[$ssid]:-} && ${secs[$ssid]} != "--" ]]; then
      pw=$(ui_secret "Wi-Fi" "Password for \"$ssid\"  (leave empty for an open network):") || continue
    fi
    (( UI_GUI )) || clear
    args=(device wifi connect "$ssid" ifname "$dev")
    [[ -n $pw ]] && args+=(password "$pw")
    (( hidden )) && args+=(hidden yes)
    echo "Connecting to \"$ssid\" ..."
    if sudo nmcli "${args[@]}"; then
      for i in {1..15}; do online && return 0; sleep 2; done
      ui_msg "Wi-Fi" "Connected to \"$ssid\" but there is no internet access.\n\nPick the network again or another one."
    else
      ui_msg "Wi-Fi" "Could not connect to \"$ssid\".\n\nWrong password? Try again."
    fi
  done
}
# every dialog is a place where the script waits for you: a Hyprland notification says so when nobody answers in 15 s
dialog() { notify_waiting "a question is waiting in the terminal"; command dialog "$@"; local rc=$?; notify_done; return $rc; }
zenity() { notify_waiting "a question is waiting in a window" 30; command zenity "$@"; local rc=$?; notify_done; return $rc; }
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
_dlg() { DIALOG_TIMEOUT=5 dialog ${UI_TIMEOUT:+--timeout "$UI_TIMEOUT"} "$@" 2>&1 >/dev/tty; }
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
    out=$(_zen --list --title="$title" --text="$(_gtxt "$text")" --ok-label="Select" --cancel-label="$back" \
          --width=860 --height=560 ${UI_TIMEOUT:+--timeout="$UI_TIMEOUT"} --column=tag --column="Choice" --hide-column=1 --print-column=1 "$@") || return $?
    out=${out%%|*}
  else
    out=$(_dlg --title "$title" --ok-label "Select" --cancel-label "$back" ${def:+--default-item "$def"} \
          --menu "$text\n$UI_KEYS" 0 0 0 "$@") || return $?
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
    DIALOG_TIMEOUT=5 dialog --colors --title "$title" --yes-label "$yes" --no-label "$no" ${dno:+--defaultno} \
           ${tmo:+--timeout "$tmo"} --yesno "$text" 0 0 >/dev/tty; rc=$?
  fi
  return $rc
}

ui_msg() {   # ui_msg TITLE TEXT
  if (( UI_GUI )); then _zen --info --title="$1" --text="$(_gtxt "$2")" --width=600
  else dialog --colors --title "$1" --msgbox "$2" 0 0 >/dev/tty; fi
  return 0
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
ui_text() {   # ui_text TITLE FILE: show a (log) file
  if (( UI_GUI )); then _zen --text-info --title="$1" --filename="$2" --width=1000 --height=700 --font=monospace
  else dialog --title "$1" --exit-label "Back" --textbox "$2" 0 0 >/dev/tty; fi
  return 0
}
# graphical menus inside the desktop (zenity; installed by archinstall, else after the network check), text menus
# otherwise. ARCH_TUI=1 forces text menus. A background phase 2 only uses them for a failed step.
gui_check() { [[ -n ${WAYLAND_DISPLAY:-}${DISPLAY:-} && ${ARCH_TUI:-0} != 1 ]] && type -P zenity >/dev/null && UI_GUI=1; return 0; }
gui_check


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
    ui_yesno "Reboot needed" "The running kernel was replaced by an upgrade, so its drivers cannot load any more.\nThe post-install continues by itself after you log in again.\n\nReboot now?" "Reboot" "Not now" defaultno && sudo reboot
    return 1
  fi
  net_menu
}

countdown() {  # countdown <seconds>: Enter = start now, c = cancel (returns 1)
  local n=$1 k rc
  if (( UI_GUI )); then
    ui_yesno "Arch post-install" "The post-install starts in $n seconds.\n\nPhase 1: graphics, Caelestia desktop, browser, office, Tailscale, TailRemote.\nPhase 2: the long downloads and builds." "Start now" "Cancel" "" "$n"; rc=$?
    (( rc == 0 || rc == 5 )); return
  fi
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
    countdown 30 || { echo "Cancelled. Run  $SELF_CMD  when you are ready."; exit 0; }
  else
    echo "No internet connection: choose how to connect (Wi-Fi, Bluetooth, USB tethering, cable, mobile broadband)."
    ensure_net || { echo "No network. Connect (nmtui / iwctl), then run  $SELF_CMD"; exit 0; }
  fi
fi
net_ok() {   # a background run cannot ask for Wi-Fi: it waits for the network instead
  local i
  if (( BACKGROUND )); then for i in $(seq 1 20); do online && return 0; sleep 15; done; return 1; fi
  ensure_net
}
net_ok || { echo "No internet connection: cannot continue. Connect, then run  $SELF_CMD"; exit 1; }
type -P dialog >/dev/null || sudo pacman -S --needed --noconfirm dialog >/dev/null
command -v lua    >/dev/null || sudo pacman -S --needed --noconfirm lua    >/dev/null
if [[ -n ${WAYLAND_DISPLAY:-}${DISPLAY:-} ]] && ! type -P zenity >/dev/null; then
  sudo pacman -S --needed --noconfirm zenity >/dev/null 2>&1 || true; gui_check
fi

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
  '(which|choose|select|pick|prefer)[^\n]{0,40}(aur|helper)|yay[^\n]{0,30}paru|paru[^\n]{0,30}yay'  '@pick:paru'  # AUR helper: paru
  'press enter|enter to continue'  ''     # first prompt
  'proceed to review\?'            ''     # paru (if SkipReview is not set): yes, the pager is closed below
  "paging with less"               '@raw:q'   # paru shows the PKGBUILDs in less: q closes it (no Enter after it)
  'accept changes\?'               ''     # paru after the review: yes
  'back up the config'             'n'    # Back up the config directory? [Y/n]
  'components to enable'           ''
  'clean ?build'                   ''     # Package(s) to cleanBuild?
  'diffs to show'                  ''
  'remove make dependencies'       'y'    # Remove make dependencies after install [y/N]
  'import\?'                       'y'    # PGP keys
  'remove caelestia-shell-plugins-git\?'  'y'   # repo caelestia-shell replaces the plugins build; the plugins step puts it back
  'proceed with installation'      ''     # asked twice (or more): Enter every time
  # provider questions of caelestia's own package installs: the builds this setup uses (the earliest match wins,
  # so these come before the general "take the default" rule below)
  'providers available for caelestia-shell:'  '@pick:caelestia-shell-plugins-git'   # the build with plugin support
  'providers available for caelestia-cli:'    '@pick:caelestia-cli-git'             # the git channel CLI
  'providers available for quickshell:'       '@pick:quickshell-git'                # what caelestia-shell-git builds against
  'enter a number \(default=[0-9]+\)'  ''  # "There are 2 providers available for cargo: 1) rust 2) rustup": the default
  'enter a selection \(default=all\)'  ''  # a group ("members in group ..."): all of it
)
# Ollama models: "auto" = chosen by the graphics memory (VRAM), so every model fits on the GPU (see auto_models);
# or a space-separated list of tags from ollama.com/library
MODELS=auto

# unattended yay: no diff/clean/edit prompts, build deps removed automatically
YAY_OPTS=(--noconfirm --answerclean None --answerdiff None --answeredit None --answerupgrade None --removemake)
# Packages that depend on caelestia-shell / caelestia-cli by name (and caelestia's own installs) make yay ask which
# provider to use, and with --noconfirm it silently takes the first one: the stable package, which would replace
# caelestia-shell-plugins-git / caelestia-cli-git. So every "yay -S --needed" here also names the installed
# providers: yay then resolves those dependencies to them, and --needed skips them (nothing is rebuilt).
cael_providers() { pacman -Qq 2>/dev/null | grep -E '^caelestia-(shell|cli)(-git|-plugins-git)?$' || true; }
yay() {
  if [[ ${1:-} == -S && " $* " == *" --needed "* ]]; then
    local -a prov; mapfile -t prov < <(cael_providers)
    command yay "$@" "${prov[@]}"
  else
    command yay "$@"
  fi
}
export -f yay cael_providers

STEP_LIST='gpu|Graphics drivers (NVIDIA / Radeon / Intel / auto)|on
essentials|Essentials: Firefox, LibreOffice, NewsFlash, notifications|on
tailremote|TailRemote: remote desktop in the browser over Tailscale (AUR tailremote)|on
deferred|Packages archinstall left for after the first login (VMs, Docker, gaming, GUI tools)|on
ollamapkg|Ollama + GPU backend, large download|on
services|Start and enable services|on
ollamagpu|Ollama GPU access + diagnostics (for the chosen GPU)|on
snapper|Configure snapper for / (+ snap-pac, timers)|on
caelestia|Caelestia: CLI, hypr-user.lua, caelestia install, hypr link|on
containers|Docker: Portainer + Open WebUI|on
carbonyl|Carbonyl: Chromium in the terminal (Docker image), command  carbonyl URL|on
ollama|Pull Ollama models + GPU check|on
playwright|playwright install firefox|on
llm|Copy the web_chat_ollama files (chat_web.py, index.html) to ~/llm|on
keybinds|keybind-menu: searchable Hyprland shortcut menu (SUPER + ALT + K)|on
pcaliases|pcstatus / pclock / pcunlock: Caelestia screen lock from any terminal or over SSH (fish)|on
bluetooth|Bluetooth: service, blueman tray applet (autostart), Caelestia shell reload|on
touch|Touchscreen: on-screen keyboard, gestures (hyprgrass), copy/paste bar, panel mapping, auto-rotation (only with a touchscreen)|on
mcconfig|mc_config: Midnight Commander for games and ROMs|on
flightdeck|FlightDeck: Hyprland / Caelestia configuration manager (AUR)|on
gliff|gliff: Hyprland remote desktop over SSH (built from source)|on
refind|rEFInd: boot options for the Arch kernel (only when rEFInd is installed)|on
dory|Dory 2.0: small local AI model Ollama cannot run yet (llama.cpp build, ~5 GB, optional)|off
qwen4u|Uncensored Qwen 4 (Qwen4-35B-A3B Unbound): llama.cpp, 32 GB download, 8 GB+ GPU, optional|off
mousepad|Mousepad text editor, default for text files|on
signed|Signed: PDF editor from Omarchy (default for PDF files)|on
lsw|LSW: Windows 11 in a VM with native Wayland windows (AUR lsw-bin)|on
waydroid|Waydroid: Android apps in a window, with Google Play (about 1 GB of Android images)|on
mpv|mpv video player (gpu-next, Vulkan, HDR passthrough), default for videos, 10-bit output on HDR monitors|on
hype|Hype: Markdown presentations, export to PDF / PowerPoint (built from source)|on
themes100|100 Omarchy themes for Hype (about 4 GB download, plus the installed copies)|on
trex|TRex: screen OCR in 6 languages + QR codes (Python venv)|on
tailscale|Tailscale: install, enable tailscaled, log in (login page in Firefox + QR code)|on
opencode|Install opencode (AI CLI for fixing the OS)|on
plugins|Caelestia shell plugins (right after caelestia install, same session)|on
menus|Launcher entries for installed tools that have none (Carbonyl, opencode, Ollama chat, Open WebUI, TRex ...)|on'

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
intel-media-driver|VA-API video acceleration (Broadwell and newer)|on
libva-intel-driver|VA-API video acceleration (older Intel, up to Coffee Lake)|on
intel-gpu-tools|intel_gpu_top and friends|on
ollama-vulkan|Ollama Vulkan backend|on'
# Older cards (see gpu_class): no proprietary driver, no ROCm/CUDA. Ollama then runs on Vulkan or on the CPU.
GPU_nvidia_nouveau='mesa|Mesa with nouveau, the open driver for older NVIDIA (ION, GT/GTX 2xx-7xx, Kepler GTX 860M)|on
lib32-mesa|Mesa 32-bit|on
vulkan-nouveau|Vulkan (NVK) for Kepler and newer|on
ollama|Ollama on the CPU (no CUDA driver for this card)|on'
GPU_radeon_legacy='vulkan-radeon|AMD Vulkan driver (GCN cards on amdgpu)|on
lib32-vulkan-radeon|AMD Vulkan driver 32-bit|on
libva-mesa-driver|VA-API video acceleration|on
ollama-vulkan|Ollama Vulkan backend (no ROCm for cards older than Vega)|on'
# hybrid laptops (Intel/AMD screen + NVIDIA chip): the NVIDIA part on top of the primary list
GPU_hybrid_open='nvidia-open|NVIDIA open kernel modules (second GPU)|on
nvidia-utils|NVIDIA userspace driver|on
nvidia-prime|prime-run: start an app on the NVIDIA GPU|on
ollama-cuda|Ollama CUDA backend (runs on the NVIDIA GPU)|on'
GPU_hybrid_legacy='nvidia-580xx-dkms|NVIDIA 580xx driver for Maxwell/Pascal (second GPU, AUR)|on
nvidia-580xx-utils|NVIDIA 580xx userspace (AUR)|on
linux-headers|Kernel headers (needed for DKMS)|on
nvidia-prime|prime-run: start an app on the NVIDIA GPU|on'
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
wants_pkg docker            || nowant carbonyl
wants_pkg python-playwright || nowant playwright
wants_pkg mc                || nowant mcconfig
nowant dory qwen4u            # optional: only when you tick them
udevadm info --export-db 2>/dev/null | grep -q '^E: ID_INPUT_TOUCHSCREEN=1' || nowant touch   # no touchscreen
deferred_pkgs() { [[ -f $CHOICES ]] && sed -n 's/^defer=//p' "$CHOICES"; return 0; }
[[ -n $(deferred_pkgs) ]]   || nowant deferred
RAM_MB=$(awk '/^MemTotal/{print int($2/1024)}' /proc/meminfo)
LOWRAM=0; (( RAM_MB < 4096 )) && LOWRAM=1
if (( LOWRAM )); then
  # under 4 GB (e.g. 1.5 GB netbooks): no local AI, no VMs or containers, no long Qt/Rust builds; you can still tick them
  nowant ollamapkg ollamagpu ollama llm dory qwen4u containers lsw waydroid playwright themes100 hype gliff
  FLIGHTDECK_PKG=astra-flightdeck-bin    # precompiled: building it needs more memory than this machine has
fi
# "caelestia install" pulls the repo caelestia-shell, which replaces the plugins build: the plugins step must run
# again whenever the shell is not the plugins build, whatever the done-list says
if wants_pkg caelestia-cli; then
  if [[ ${STEP[caelestia]} == on ]] || ! inst caelestia-shell-plugins-git; then STEP[plugins]=on; fi
fi

msg() { ui_msg "Arch post-install" "$1"; }

GPU_VENDOR="" GPU_LEGACY=0 GPU_CLASS="" GPU_SKIP=0
GPU_STATE=$HOME/.local/state/archpost.gpu
declare -A GSEL

# GPUs of this machine, one line each: "vendor device-id boot_vga kernel-driver", the primary (boot) GPU first
list_gpus() {
  local d cls v drv boot; local -a first=() rest=()
  for d in "${PCI_SYSFS:-/sys/bus/pci/devices}"/*; do
    [[ -r $d/class && -r $d/vendor ]] || continue
    cls=$(<"$d/class"); [[ $cls == 0x03* ]] || continue
    case $(<"$d/vendor") in 0x1002) v=amd ;; 0x10de) v=nvidia ;; 0x8086) v=intel ;; *) continue ;; esac
    drv=$(basename "$(readlink -f "$d/driver" 2>/dev/null)" 2>/dev/null); boot=0
    [[ -r $d/boot_vga && $(<"$d/boot_vga") == 1 ]] && boot=1
    if (( boot )); then first+=("$v $(<"$d/device") $boot ${drv:-none}"); else rest+=("$v $(<"$d/device") $boot ${drv:-none}"); fi
  done
  printf '%s\n' "${first[@]}" "${rest[@]}" | sed '/^$/d'
}
# prints amd | nvidia | intel: the boot/primary GPU if known, else the first one found; empty if none
detect_gpu() { list_gpus | head -n1 | cut -d' ' -f1; }

# NVIDIA's own driver only covers newer cards:
#   Turing and newer (GTX 16xx, RTX; PCI id 0x1e00 and up)                 -> nvidia-open
#   Maxwell, Pascal, Volta (GTX 750..10xx, GTX 860M GM107 = 0x1392, 840M)  -> nvidia-580xx (AUR, the last series for them)
#   Kepler, Fermi, Tesla (ION, 9xxx, GT/GTX 2xx..7xx, GTX 560M, 860M GK104) -> nouveau: their last drivers (470/390/340)
#     do not build on current kernels, so the open Mesa driver is the only one that works
nvidia_gen() {   # nvidia_gen 0xDEVID -> open | legacy | nouveau
  local id=$(( 16#${1#0x} ))
  if (( id >= 0x1e00 )); then echo open
  elif (( (id >= 0x1340 && id < 0x1440) || (id >= 0x15f0 && id < 0x1600) || (id >= 0x17c0 && id < 0x1800) || (id >= 0x1b00 && id < 0x1e00) )); then echo legacy
  else echo nouveau; fi
}
nvidia_is_legacy() { local l; l=$(list_gpus | awk '$1=="nvidia"{print $2; exit}'); [[ -n $l && $(nvidia_gen "$l") == legacy ]]; }
amd_has_rocm() {   # ROCm (Ollama on an AMD GPU) needs gfx9 (Vega) or newer on the amdgpu driver
  local f v=0
  for f in /sys/class/kfd/kfd/topology/nodes/*/properties; do
    [[ -r $f ]] || continue
    v=$(awk '$1=="gfx_target_version"{print $2}' "$f"); (( ${v:-0} >= 90000 )) && return 0
  done
  return 1
}
gpu_class() {   # radeon | radeon_legacy | nvidia | nvidia_legacy | nvidia_nouveau | intel; fails without a GPU
  local v id drv
  read -r v id _ drv < <(list_gpus | head -n1) || return 1
  case $v in
    amd)    if [[ $drv == amdgpu ]] && amd_has_rocm; then echo radeon; else echo radeon_legacy; fi ;;
    nvidia) case $(nvidia_gen "$id") in open) echo nvidia ;; legacy) echo nvidia_legacy ;; *) echo nvidia_nouveau ;; esac ;;
    intel)  echo intel ;;
    *) return 1 ;;
  esac
}
hybrid_nvidia() {   # a second NVIDIA GPU next to an Intel/AMD primary: prints open | legacy (nothing for nouveau-only cards)
  local v id g
  [[ $(detect_gpu) == nvidia ]] && return 0
  while read -r v id _; do
    [[ $v == nvidia ]] || continue
    g=$(nvidia_gen "$id"); [[ $g == nouveau ]] || echo "$g"; return 0
  done < <(list_gpus | tail -n +2)
}
gpu_data() {   # gpu_data CLASS: the package list (name|description|on) for this machine
  local c=$1 h; local -n D="GPU_$c"
  printf '%s\n' "$D"
  h=$(hybrid_nvidia)
  if [[ -n $h && $c != nvidia* ]]; then
    local -n H="GPU_hybrid_$h"; printf '%s\n' "$H"
  fi
}
auto_gpu() {  # unattended GPU choice
  local c
  c=$(gpu_class) || return 1
  GPU_LEGACY=0; [[ $c == nvidia_legacy ]] && GPU_LEGACY=1
  GSEL=(); init_sel "$(gpu_data "$c")" GSEL
  GPU_VENDOR=${c%%_*}; GPU_CLASS=$c
  echo "$GPU_VENDOR" > "$GPU_STATE"
  echo "GPU detected automatically: $c$( [[ -n $(hybrid_nvidia) ]] && echo " + NVIDIA ($(hybrid_nvidia)) as second GPU")"
  [[ $c == nvidia_nouveau ]] && echo "   (older NVIDIA card: the open nouveau driver; Ollama runs on the CPU)"
  return 0
}

choose_gpu() {   # 0 = chosen (or skipped: GPU_SKIP=1), 1 = Back
  local det c data stage=1
  det=$(gpu_class 2>/dev/null || true)
  GPU_SKIP=0
  while true; do
    case $stage in
      1) c=$(ui_menu "Graphics" "Install drivers and the Ollama backend for which GPU?" "Back" "auto" \
             auto   "1. Automatic (detected: ${det:-nothing recognised}$( [[ -n $(hybrid_nvidia) ]] && echo " + NVIDIA second GPU"))" \
             nvidia "2. NVIDIA" \
             radeon "3. AMD Radeon" \
             intel  "4. Intel" \
             skip   "5. Skip: no graphics packages") || return 1
         case $c in
           skip) GPU_SKIP=1; return 0 ;;
           auto) [[ -n $det ]] || { msg "No NVIDIA, AMD or Intel GPU was detected (a virtual GPU?). Pick one manually."; continue; }
                 c=$det; stage=3 ;;
           nvidia) stage=2 ;;
           radeon) c=radeon; amd_has_rocm || c=radeon_legacy; stage=3 ;;
           *) stage=3 ;;
         esac ;;
      2) c=$(ui_menu "NVIDIA generation" "Which NVIDIA card is it?" "Back" "${det#nvidia}" \
             nvidia         "Turing or newer: GTX 16xx, RTX (nvidia-open)" \
             nvidia_legacy  "Maxwell / Pascal: GTX 750-10xx, GTX 860M/960M (580xx driver, AUR)" \
             nvidia_nouveau "Older: ION, GT/GTX 2xx-7xx, GTX 560M (open nouveau driver)") || { stage=1; continue; }
         stage=3 ;;
      3) data=$(gpu_data "$c")
         GSEL=(); init_sel "$data" GSEL
         size_prep_steps "${ORDER[@]}"; size_prep_pkgs $(cut -d'|' -f1 <<<"$data")
         UI_SIZEFN=pkg_size UI_SUMFN=gpu_sum pick "GPU packages: $c" "$data" GSEL || { stage=1; continue; }
         unset 'SIZE_MB[gpu]' 'SIZE_MB[ollamapkg]'      # measured again from these ticks
         GPU_LEGACY=0; [[ $c == nvidia_legacy ]] && GPU_LEGACY=1
         GPU_VENDOR=${c%%_*}; GPU_CLASS=$c
         echo "$GPU_VENDOR" > "$GPU_STATE"
         return 0 ;;
    esac
  done
}
# ── approximate disk space per step: shown in the step menus, with totals per phase and a warning when a partition
# is too small. Repo packages are measured from pacman's database (installed size of what is missing, dependencies
# included, plus the download kept in the pacman cache); downloads, builds and images are estimates (Dec 2026).
declare -A SIZE_MB=()
SPACE_RESERVE_MB=3072     # kept free on top: snapshots, logs, temporary build files
declare -A STEP_MB_FIX=(
  [tailremote]=100 [services]=0 [ollamagpu]=0 [snapper]=60 [refind]=0 [caelestia]=900 [plugins]=50 [keybinds]=5
  [pcaliases]=0 [touch]=700 [containers]=5000 [carbonyl]=500 [playwright]=250 [llm]=1 [mcconfig]=1500 [flightdeck]=1500
  [gliff]=1500 [signed]=250 [lsw]=150 [waydroid]=1500 [hype]=1500 [themes100]=8000 [opencode]=150 [menus]=0)
step_where() {   # which filesystem a step mostly fills: home (downloads and builds in ~) or root (packages, /var)
  case $1 in themes100|dory|qwen4u|trex|llm|gliff|hype|playwright|mcconfig|flightdeck|opencode) echo home ;; *) echo root ;; esac
}
pkgs_mb() {   # pkgs_mb PKG...: MB that installing the missing ones takes (AUR packages: about 500 MB each)
  local p t=0 n; local -a repo=() names=()
  for p; do
    if pacman -Si -- "$p" &>/dev/null; then repo+=("$p"); else inst "$p" || t=$((t + 500)); fi
  done
  if ((${#repo[@]})); then
    mapfile -t names < <(pacman -Sp --needed --print-format '%r/%n' "${repo[@]}" 2>/dev/null | grep / || true)
    if ((${#names[@]})); then
      n=$(LC_ALL=C pacman -Si "${names[@]}" 2>/dev/null | awk -F': *' '/^(Download|Installed) Size/ {
            split($2, a, " "); v = a[1]; u = a[2]
            s += (u == "GiB") ? v * 1024 : (u == "KiB") ? v / 1024 : (u == "B") ? v / 1048576 : v
          } END { printf "%d", s + 0.5 }')
      t=$((t + ${n:-0}))
    fi
  fi
  echo "$t"
}
ollama_model_mb() {   # the Q4 downloads on ollama.com (Dec 2026)
  case $1 in
    qwen4|qwen4:*) echo 37000 ;;            qwen3.8:27b) echo 17000 ;;    qwen3-coder:30b) echo 19000 ;;
    qwen2.5-coder:14b) echo 9000 ;;         qwen3.5:9b) echo 6600 ;;      qwen2.5-coder:7b) echo 4700 ;;
    qwen3:8b) echo 5200 ;;                  qwen3:4b) echo 2600 ;;        qwen2.5-coder:3b) echo 1900 ;;
    qwen3:1.7b) echo 1400 ;;                ifm/k2-horizon:3.7b) echo 5400 ;;  ifm/k2-horizon:3.7b-q4_K_M) echo 3500 ;;
    *) echo 5000 ;;
  esac
}
step_mb_calc() {   # step_mb_calc ID: approximate MB the step adds (0 when it is already there)
  local id=$1 c k d s q b p t=0 have m; local -a pk=() sel=() need=()
  [[ ${PST[$id]:-} == ok || ${ACTION[$id]:-} == update ]] && { echo 0; return; }   # already there: an update adds ~nothing
  case $id in
    gpu|ollamapkg)
      if ((${#GSEL[@]})); then for k in "${!GSEL[@]}"; do [[ ${GSEL[$k]} == on ]] && pk+=("$k"); done
      else
        c=$(gpu_class 2>/dev/null) || { echo 0; return; }
        while IFS='|' read -r k d s; do [[ -n $k && $s == on ]] && pk+=("$k"); done <<<"$(gpu_data "$c")"
      fi
      for k in "${pk[@]}"; do
        if [[ $k =~ ^(ollama|rocm) ]]; then [[ $id == ollamapkg ]] && sel+=("$k"); else [[ $id == gpu ]] && sel+=("$k"); fi
      done
      pkgs_mb "${sel[@]}" ;;
    essentials) pkgs_mb firefox $OFFICE_PKGS $EARLY_APPS libnotify xdg-utils less ;;
    deferred)   pkgs_mb $(deferred_pkgs) ;;
    mousepad)   pkgs_mb mousepad ;;
    mpv)        pkgs_mb mpv ;;
    tailscale)  pkgs_mb tailscale ;;
    bluetooth)  pkgs_mb blueman ;;
    trex)
      for k in $TREX_LANGS; do pk+=("tesseract-data-$k"); done
      t=$(pkgs_mb grim slurp wl-clipboard tesseract zbar python "${pk[@]}")
      [[ -d $HOME/.local/share/trex/venv ]] || t=$((t + 300))
      echo "$t" ;;
    ollama)
      have=$(timeout 8 ollama list 2>/dev/null | awk 'NR>1{print $1}' || true)
      for m in $(models) "$AI_HELPER_MODEL"; do
        grep -qxF -e "$m" -e "$m:latest" <<<"$have" || t=$((t + $(ollama_model_mb "$m")))
      done
      echo "$t" ;;
    dory)
      b=$(dory_backend); read -r q _ <<<"$(dory_opts "$b")"
      [[ $q == Q8_0 ]] && t=4400 || t=2600
      [[ -x $(dory_bin "$b") ]] || t=$((t + 1500))
      need=(base-devel git cmake openssl curl)
      [[ $b == rocm:* ]] && need+=(rocminfo hip-runtime-amd rocblas hipblas rocsolver)
      echo $(( t + $(pkgs_mb "${need[@]}") )) ;;
    qwen4u)
      p=$(qwenu_plan); q=${p%%[| ]*}
      case $q in no) echo 0; return ;; IQ4_XS) t=32000 ;; *) t=25000 ;; esac
      [[ -s $QWENU_DIR/.archpost-verified ]] && t=0
      echo $(( t + $(pkgs_mb llama-cpp ggml-vulkan python-huggingface-hub) )) ;;
    *) echo "${STEP_MB_FIX[$id]:-0}" ;;
  esac
}
size_prep_steps() {   # measures the steps once (a few seconds: pacman reads its database)
  local id n=0
  for id; do [[ -n ${SIZE_MB[$id]:-} ]] || n=1; done
  (( n )) || return 0
  (( UI_GUI || BACKGROUND )) || { printf 'Estimating the disk space of each step...\n' >/dev/tty; } 2>/dev/null || true
  for id; do [[ -n ${SIZE_MB[$id]:-} ]] || SIZE_MB[$id]=$(step_mb_calc "$id" 2>/dev/null || echo -1); done
}
size_prep_pkgs() { local p; for p; do [[ -n ${SIZE_MB[pkg:$p]:-} ]] || SIZE_MB[pkg:$p]=$(pkgs_mb "$p" 2>/dev/null || echo -1); done; }
step_size() { echo "${SIZE_MB[$1]:-0}"; }
pkg_size()  { echo "${SIZE_MB[pkg:$1]:-0}"; }
fs_dev()      { df --output=source "$1" 2>/dev/null | tail -n1; }
fs_avail_mb() { local a; a=$(df --output=avail -BM "$1" 2>/dev/null | tail -n1 | tr -dc 0-9); echo "${a:-0}"; }
space_check() {   # space_check ROOT_MB HOME_MB: free space lines and warnings; 1 = a partition is too small
  local r=$1 h=$2 fr fh rc=0
  fr=$(fs_avail_mb /); fh=$(fs_avail_mb "$HOME")
  if [[ $(fs_dev /) == "$(fs_dev "$HOME")" ]]; then
    echo "Free: $(fmt_mb "$fr") on / (your home is on the same partition)"
    if (( r + h > fr - SPACE_RESERVE_MB )); then
      echo "\Z1\ZbWARNING: not enough space: the ticked steps need about $(fmt_mb $((r + h))), $(fmt_mb "$fr") is free (3 GB should stay free).\Zn"; rc=1
    fi
  else
    echo "Free: $(fmt_mb "$fr") on /, $(fmt_mb "$fh") on /home"
    (( r > fr - SPACE_RESERVE_MB )) && { echo "\Z1\ZbWARNING: not enough space on /: needs about $(fmt_mb "$r"), $(fmt_mb "$fr") free.\Zn"; rc=1; }
    (( h > fh - SPACE_RESERVE_MB )) && { echo "\Z1\ZbWARNING: not enough space on /home: needs about $(fmt_mb "$h"), $(fmt_mb "$fh") free.\Zn"; rc=1; }
  fi
  return $rc
}
steps_sum() {   # UI_SUMFN of the step menus: totals per phase and for all phases, free space
  local id m p1=0 p2=0 r=0 h=0
  for id in $2; do
    m=$(step_size "$id"); (( m > 0 )) || continue
    if [[ $(phase_of "$id") == 1 ]]; then p1=$((p1 + m)); else p2=$((p2 + m)); fi
    if [[ $(step_where "$id") == home ]]; then h=$((h + m)); else r=$((r + m)); fi
  done
  echo "Ticked, approximate space on disk: Desktop part (phase 1) $(fmt_mb "$p1") · Extras (phase 2) $(fmt_mb "$p2") · all phases $(fmt_mb $((p1 + p2)))"
  space_check "$r" "$h"
}
gpu_sum() {   # UI_SUMFN of the GPU package menu: this menu plus every other ticked step
  local id m o=0 h=0
  for id in "${!STEP[@]}"; do
    [[ ${STEP[$id]} == on && $id != gpu && $id != ollamapkg ]] || continue
    m=$(step_size "$id"); (( m > 0 )) || continue
    if [[ $(step_where "$id") == home ]]; then h=$((h + m)); else o=$((o + m)); fi
  done
  echo "Ticked here: about $(fmt_mb "$1") · all ticked steps with these packages: about $(fmt_mb $((o + h + $1)))"
  space_check $((o + $1)) "$h"
}
space_report() {   # space_report ID...: before the steps run (also unattended), the menus' check as plain text
  local id r=0 h=0 m out
  size_prep_steps "$@"
  for id; do
    [[ ${STEP[$id]:-off} == on ]] || continue
    m=$(step_size "$id"); (( m > 0 )) || continue
    if [[ $(step_where "$id") == home ]]; then h=$((h + m)); else r=$((r + m)); fi
  done
  out=$(space_check "$r" "$h") && return 0
  printf '%s%s%s\n' "$C_Y" "$(sed -E 's/\\Z[0-7bBuUrRn]//g' <<<"$out")" "$C_0"
  echo "${C_Y}Steps may fail when the disk fills up: free some space (yay -Sc, docker system prune) or untick the big ones.${C_0}"
}

pick() {  # pick "Title" "data" ARRAYNAME [BACK_LABEL]: 1 = Back (selection unchanged)
  local title=$1 data=$2; local -n S=$3
  local -a args=(); local k d s out
  while IFS='|' read -r k d s; do [[ -n $k ]] && args+=("$k" "$d" "${S[$k]}"); done <<<"$data"
  out=$(ui_check "$title" "Tick what you want." "${4:-Back}" "${args[@]}") || return 1
  while IFS='|' read -r k d s; do [[ -n $k ]] && S[$k]=off; done <<<"$data"
  while read -r k; do [[ -n $k ]] && S[$k]=on; done <<<"$out"
}

# ─────────────────────────────── TUI / auto ───────────────────────────────────

# Two phases. Phase 1 = a usable desktop as fast as possible: drivers, the Caelestia shell, browser + office, and the
# remote tools (Tailscale + TailRemote). Phase 2 = everything else (long downloads and builds), in the foreground by
# default or in the background (asked at the start).
# tailscale + tailremote last in phase 1: the login needs you (and Firefox), and TailRemote needs the login.
# They never block: if you do not log in right away, phase 1 goes on and the login waits for you at the end.
# bluetooth and touch before keybinds: they append to hypr-user.lua and the keybind-menu loader line must stay the last one
ORDER1=(gpu services snapper refind caelestia plugins bluetooth touch keybinds essentials tailscale tailremote pcaliases)
# deferred first: the packages archinstall left for after the first login (Docker before containers, playwright, ...)
ORDER2=(deferred mousepad trex signed lsw waydroid mpv flightdeck gliff mcconfig hype playwright themes100 containers carbonyl ollamapkg ollamagpu ollama llm opencode dory qwen4u menus)
ORDER=("${ORDER1[@]}" "${ORDER2[@]}")
phase_of() { local i; for i in "${ORDER2[@]}"; do [[ $i == "$1" ]] && { echo 2; return; }; done; echo 1; }
declare -A TITLE=(
  [deferred]="Deferred packages from archinstall (VMs, Docker, gaming, GUI tools)"
  [gpu]="Graphics drivers"                       [essentials]="Essentials (Firefox, LibreOffice, NewsFlash)"  [tailremote]="TailRemote"  [ollamapkg]="Ollama + GPU backend"
  [services]="Starting and enabling services"
  [ollamagpu]="Ollama GPU access + diagnostics"  [snapper]="Btrfs snapshots (snapper + snap-pac)"
  [caelestia]="Caelestia CLI + desktop shell"    [containers]="Docker containers (Portainer, Open WebUI)"  [carbonyl]="Carbonyl (terminal browser)"  [menus]="Launcher entries"
  [ollama]="Pulling Ollama models"               [playwright]="Playwright browser"
  [llm]="web_chat_ollama scripts -> ~/llm"
  [keybinds]="keybind-menu (Hyprland shortcut menu)"  [pcaliases]="Screen lock commands (pclock ...)"  [bluetooth]="Bluetooth service, blueman applet, shell reload"  [touch]="Touchscreen (panel mapping, on-screen keyboard)"  [mcconfig]="Midnight Commander setup (mc_config)"  [flightdeck]="FlightDeck (Hyprland config manager)"  [gliff]="gliff (remote desktop)"  [tailscale]="Tailscale"  [mousepad]="Mousepad (text editor)"  [signed]="Signed (PDF editor)"  [hype]="Hype (presentations)"  [themes100]="100 Omarchy themes"  [trex]="TRex (OCR and QR)"  [lsw]="LSW (Windows in a VM)"  [waydroid]="Waydroid (Android apps)"  [mpv]="mpv + HDR monitors"
  [opencode]="opencode AI CLI"  [refind]="rEFInd options for Arch (refind_linux.conf)"  [dory]="Dory 2.0 (local model, llama.cpp)"  [qwen4u]="Uncensored Qwen 4 (llama.cpp)"                   [plugins]="Caelestia shell plugins")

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
{ { [[ -t 0 && -t 1 ]] && type -P dialog >/dev/null; } || (( UI_GUI )); } || YES=1     # nobody to ask: never ask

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


probe_gpu() {   # graphics drivers only; the Ollama backend is probe_ollamapkg
  local c k d sel; local -a miss=()
  c=$(gpu_class) || { st gpu ok "no NVIDIA/AMD/Intel GPU detected: nothing to do"; return; }
  while IFS='|' read -r k d sel; do
    if [[ -n $k && $sel == on && ! $k =~ ^(ollama|rocm) ]]; then inst "$k" || miss+=("$k"); fi
  done < <(gpu_data "$c")
  if ((${#miss[@]})); then st gpu partial "missing: ${miss[*]}"; else st gpu ok "$c graphics drivers installed"; fi
}

probe_ollamapkg() {
  local c k d sel; local -a miss=() wrong=()
  c=$(gpu_class) || { st ollamapkg ok "no GPU detected: nothing to do"; return; }
  while IFS='|' read -r k d sel; do
    if [[ -n $k && $sel == on && $k =~ ^(ollama|rocm) ]]; then inst "$k" || miss+=("$k"); fi
  done < <(gpu_data "$c")
  case $c in
    radeon) inst ollama-cuda && wrong+=(ollama-cuda) ;;
    nvidia|nvidia_legacy) inst ollama-rocm && wrong+=(ollama-rocm) ;;
    *) [[ -n $(hybrid_nvidia) ]] || { inst ollama-cuda && wrong+=(ollama-cuda); }; inst ollama-rocm && wrong+=(ollama-rocm) ;;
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

probe_deferred() {
  local p; local -a miss=()
  while read -r p; do [[ -n $p ]] && { inst "$p" || miss+=("$p"); }; done < <(deferred_pkgs)
  if ((${#miss[@]})); then st deferred missing "not installed yet: ${miss[*]}"; else st deferred ok "nothing left from archinstall"; fi
}

probe_essentials() {
  local p; local -a miss=()
  for p in firefox $OFFICE_PKGS $EARLY_APPS libnotify less; do inst "$p" || miss+=("$p"); done
  if ((${#miss[@]})); then st essentials missing "not installed: ${miss[*]}"; else st essentials ok "Firefox, $OFFICE_PKGS, $EARLY_APPS installed"; fi
}

# ── TailRemote <-> Tailscale (read-only helpers, used by the probes and the steps) ──
# TailRemote's host (a systemd USER unit) publishes itself with "tailscale serve" on https://<host>.<tailnet>.ts.net:7443
# (local backend 127.0.0.1:7442). That needs three things, otherwise "tailremote status" shows
# "NetworkError: tailscale serve failed (exit -1)":
#   1. Tailscale logged in   2. your user as Tailscale operator (tailscale set --operator=$USER)
#   3. "HTTPS Certificates" enabled in the admin console (DNS page). Without it "tailscale serve" waits on an "enable"
#      link and gets killed. This cannot be scripted: it is a tailnet setting you switch on once in the browser.
TS_ADMIN_DNS=https://login.tailscale.com/admin/dns
TR_UNIT=tailremote-host.service
ts_logged_in()   { command -v tailscale >/dev/null && tailscale ip -4 &>/dev/null; }
ts_operator_ok() { [[ $(tailscale debug prefs 2>/dev/null) == *"\"OperatorUser\": \"${USER:-$(id -un)}\""* ]]; }
ts_cert_domain() {   # this node's HTTPS name (gamer.tailXXXX.ts.net); empty while HTTPS certificates are off
  command -v python3 >/dev/null || return 0
  tailscale status --json 2>/dev/null | python3 -c 'import json, sys
try: d = json.load(sys.stdin)
except Exception: sys.exit(0)
print(((d.get("CertDomains") or [""])[0]).rstrip("."))' 2>/dev/null || true
}
tr_net_error()   { tailremote status 2>/dev/null | sed -n 's/^NetworkError:[[:space:]]*//p' | head -n1 || true; }
TR_AUR_NAMES="tailremote-bin tailremote tailremote-git"   # AUR names, preferred first (Dec 2026: only tailremote-bin left)
tr_aur_pkg() {   # the first of TR_AUR_NAMES that the AUR has now; empty if none
  local n; for n in $TR_AUR_NAMES; do yay -Si "$n" &>/dev/null && { echo "$n"; return 0; }; done
  return 1
}
tr_update_info() {   # "OLD -> NEW" when the AUR has a newer TailRemote (or the package left the AUR); empty if current
  local pkg cur new aur
  pkg=$(tr_pkg) || return 0
  [[ $pkg == "(no package"* || $pkg == *-git ]] && return 0          # a -git build has no meaningful AUR version
  cur=$(pacman -Q "$pkg" 2>/dev/null | awk '{print $2}')
  new=$(yay -Si "$pkg" 2>/dev/null | sed -n 's/^Version *: *//p' | head -n1)
  if [[ -z $new ]] && aur=$(tr_aur_pkg); then
    new=$(yay -Si "$aur" 2>/dev/null | sed -n 's/^Version *: *//p' | head -n1)
    echo "$pkg $cur -> $aur $new ($pkg left the AUR)"; return 0
  fi
  [[ -n $cur && -n $new && $(vercmp "$new" "$cur") -gt 0 ]] && echo "$pkg $cur -> $new"
  return 0
}
tr_pkg() {   # the installed TailRemote package (tailremote, tailremote-bin, -git, a local .pkg.tar.zst ...); 1 = none
  local p b
  p=$(pacman -Qq 2>/dev/null | grep -E '^tailremote([-_].+)?$' | head -n1 || true)
  [[ -z $p ]] && b=$(command -v tailremote 2>/dev/null) && p=$(pacman -Qqo "$b" 2>/dev/null || echo "(no package: $b)")
  [[ -n $p ]] && { echo "$p"; return 0; }
  return 1
}
tr_installed() { tr_pkg >/dev/null; }
tr_serve_ok()    { [[ $(tailscale serve status 2>/dev/null) == *:7443* ]]; }
ts_login() {   # ts_login [timeout s]: log this machine in to Tailscale, made impossible to miss: a banner and a QR code in
               # the terminal, the login page opened in your browser, and a notification with the link every 3 minutes
  local tmo=${1:-900} out pid url="" i me=${USER:-$(id -un)}
  ts_logged_in && return 0
  out=$(mktemp)
  ( timeout "$tmo" sudo tailscale up --operator="$me" --qr >"$out" 2>&1 ) & pid=$!
  for i in $(seq 1 60); do
    url=$(grep -o 'https://login\.tailscale\.com/[^[:space:]]*' "$out" | head -n1 || true)
    [[ -n $url ]] && break
    kill -0 "$pid" 2>/dev/null || break
    sleep 1
  done
  if [[ -n $url ]]; then
    sleep 1   # let the QR code finish
    printf '\n%s╔══════════════════════════════════════════════════════════════════════╗\n' "$C_Y"
    printf '║  %-68s║\n' "TAILSCALE LOGIN NEEDED: log in with the page that just opened in" \
      "your browser, or with the link / QR code below (a phone works too)." "Waiting up to $((tmo / 60)) minutes ..."
    printf '╚══════════════════════════════════════════════════════════════════════╝%s\n' "$C_0"
    cat "$out"; echo
    [[ -n ${WAYLAND_DISPLAY:-} ]] && command -v xdg-open >/dev/null && { setsid xdg-open "$url" &>/dev/null & }
    notify_done
    ( while :; do notify "Tailscale: log in now" "$url" critical; sleep 180; done ) &>/dev/null &
    NOTIFY_PID=$!
  else
    cat "$out"
  fi
  wait "$pid" || true
  notify_done; rm -f "$out"
  ts_logged_in
}
finish_remote_setup() {   # the parts of tailscale / tailremote that wait for you, done last so nothing else waits
  inst tailscale && systemctl is-active --quiet tailscaled || return 0
  if ! ts_logged_in; then
    printf '\n%s── Remote access: one thing left for you ──%s\n' "$C_Y" "$C_0"
    ts_login 1800 || return 0
  fi
  ts_operator_ok || sudo tailscale set --operator="${USER:-$(id -un)}"
  if tr_installed && ! { tr_serve_ok && [[ -z $(tr_net_error) ]]; }; then
    ( set -eEuo pipefail; tailremote_link 900 ) || true
  fi
  return 0
}
ts_reminder() {   # loud reminder at the end of a phase while Tailscale is installed but still not logged in
  inst tailscale || return 0
  ts_logged_in && return 0
  printf '\n%s!!! Tailscale is NOT logged in: TailRemote and remote access do not work yet.%s\n' "$C_R" "$C_0"
  echo "    log in now:  sudo tailscale up --operator=${USER:-$(id -un)} --qr     (or run  $SELF_CMD  again)"
  notify "Tailscale is NOT logged in" "Run: sudo tailscale up --operator=${USER:-$(id -un)} --qr" critical
}

probe_tailremote() {
  tr_installed || { st tailremote missing "not installed"; return; }
  local upd; upd=$(tr_update_info)
  [[ -n $upd ]] && { st tailremote partial "update available: $upd"; return; }
  if ! systemctl --user show-environment &>/dev/null; then st tailremote ok "installed (no user session to check $TR_UNIT)"; return; fi
  if ! { systemctl --user is-enabled --quiet $TR_UNIT && systemctl --user is-active --quiet $TR_UNIT; }; then
    st tailremote partial "installed, $TR_UNIT is not enabled or not running"; return
  fi
  ts_logged_in || { st tailremote partial "host running, Tailscale not logged in (LAN / Direct mode only)"; return; }
  local err dom why=""; err=$(tr_net_error); dom=$(ts_cert_domain)
  ts_operator_ok || why+=", Tailscale operator not set"
  [[ -n $dom ]]  || why+=", HTTPS certificates off ($TS_ADMIN_DNS)"
  if [[ -n $err || -n $why ]] || ! tr_serve_ok; then
    st tailremote partial "host running, Tailscale Serve not working${err:+: $err}$why"
  else st tailremote ok "host running, https://$dom:7443"; fi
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

# The shell is started from the Caelestia dots (hypr/hyprland/execs.lua: "caelestia shell -d"). Newer caelestia-cli
# builds (caelestia-cli-git, Dec 2026) dropped "shell -d" / "shell -k", so Hyprland comes up without the shell.
# Fix: update the dots first; if they still use the old commands, call Quickshell directly (same as by hand).
CAEL_DOTS=$HOME/.local/state/caelestia/dots
cael_cli_pkg() { inst caelestia-cli-git && echo caelestia-cli-git || { inst caelestia-cli && echo caelestia-cli; }; }
cael_git() { [[ $(cael_cli_pkg) == caelestia-cli-git ]]; }
# Git channel (caelestia-cli-git): the matching config is the dots' newest branch (see cael_target_branch), followed through
# ~/.config/caelestia/cli.json, and the CLI copies real files into ~/.config/hypr (no link). With the CLI following
# "main", "caelestia update" fails: "Legacy top-level key 'post_install' is not supported; use [hooks]".
CAEL_CLI_CFG=$HOME/.config/caelestia/cli.json
# The branch the CLI follows: the git CLI keeps it in ~/.config/caelestia/dots.json (written by "caelestia update
# --branch NAME" or its migration); older setups only had cli.json's dots.branch. dots.json wins.
CAEL_DOTS_CFG=$HOME/.config/caelestia/dots.json
cael_branch() {
  local b=""
  [[ -s $CAEL_DOTS_CFG ]] && b=$(jq -r 'first(.. | objects | select(has("branch")) | .branch) // empty' "$CAEL_DOTS_CFG" 2>/dev/null)
  [[ -z $b ]] && b=$(jq -r '.dots.branch // empty' "$CAEL_CLI_CFG" 2>/dev/null)
  echo "${b:-main}"
}
cael_has_branch_opt() { caelestia update -h 2>&1 | grep -q -- '--branch'; }
# The git CLI's config lived on the dots' "unstable" branch until it was merged into "main" (Dec 30, 2026) and
# deleted: use "unstable" only while GitHub still has it. A cli.json naming a branch that is gone breaks
# "caelestia update" ("couldn't find remote ref unstable").
CAEL_TARGET=""
cael_target_branch() {
  if [[ -z $CAEL_TARGET ]]; then
    if git -C "$CAEL_DOTS" ls-remote --exit-code --heads origin unstable >/dev/null 2>&1; then CAEL_TARGET=unstable
    else CAEL_TARGET=main; fi
  fi
  echo "$CAEL_TARGET"
}
cael_hypr_dir() { if cael_git; then echo "$HOME/.config/hypr"; else echo "$CAEL_DOTS/hypr"; fi; }
cael_old_start() {   # config files that call "caelestia shell -d/-k" while the installed CLI has no -d
  command -v caelestia >/dev/null || return 0
  caelestia shell -h 2>&1 | grep -qE '(^|[ ,])-d([ ,]|$)|--daemon' && return 0
  grep -rlE 'caelestia shell -[dk]\b' "$(cael_hypr_dir)" --include='*.lua' --include='*.conf' 2>/dev/null || true
}
cael_fix_start() {
  local f files; files=$(cael_old_start)
  [[ -z $files ]] && return 0
  if ! cael_git && [[ -d $CAEL_DOTS/.git && -z $(git -C "$CAEL_DOTS" status --porcelain --untracked-files=no 2>/dev/null) ]]; then
    echo "   the Caelestia dots start the shell with an old command: updating the dots"
    git -C "$CAEL_DOTS" pull --ff-only -q 2>/dev/null || echo "   (dots update failed, patching instead)"
    files=$(cael_old_start); [[ -z $files ]] && { echo "   fixed by the dots update"; return 0; }
  fi
  local start='qs -c caelestia -n -d' stop='qs -c caelestia kill'      # the CLI's own new commands when it has them
  caelestia shell -h 2>&1 | grep -qw start && { start='caelestia shell start -d'; stop='caelestia shell stop'; }
  for f in $files; do
    [[ -e $f.archpost-orig ]] || cp "$f" "$f.archpost-orig"
    sed -i -E "s/caelestia shell -d\b/$start/g; s/caelestia shell -k\b/$stop/g" "$f"
    echo "   ${f/#$HOME/\~}: caelestia shell -d/-k -> $start / $stop (original: $(basename "$f").archpost-orig)"
  done
}
cael_git_setup() {   # git channel: CLI and dots on the target branch, ~/.config/hypr as real files
  local H=$HOME/.config/hypr f dest n=0
  mkdir -p "${CAEL_CLI_CFG%/*}"
  local tb; tb=$(cael_target_branch)
  if [[ $(cael_branch) != "$tb" ]]; then
    if [[ -s $CAEL_CLI_CFG ]]; then
      local bak; bak="$CAEL_CLI_CFG.bak.$(date +%s)"; cp "$CAEL_CLI_CFG" "$bak"
      jq --arg b "$tb" '.dots.branch = $b' "$bak" > "$CAEL_CLI_CFG"
    else printf '{ "dots": { "branch": "%s" } }\n' "$tb" > "$CAEL_CLI_CFG"; fi
    echo "   caelestia-cli-git: the CLI now follows the dots' $tb branch ($CAEL_CLI_CFG)"
  fi
  if [[ -d $CAEL_DOTS/.git && $(git -C "$CAEL_DOTS" branch --show-current) != "$tb" ]]; then
    if [[ -n $(git -C "$CAEL_DOTS" status --porcelain --untracked-files=no) ]]; then
      git -C "$CAEL_DOTS" stash push -q -m "archpost: before switching to $tb" && echo "   local changes in the dots stashed (git -C $CAEL_DOTS stash list)"
    fi
    git -C "$CAEL_DOTS" fetch -q origin "$tb" && git -C "$CAEL_DOTS" switch -q "$tb" && git -C "$CAEL_DOTS" merge -q --ff-only "origin/$tb" 2>/dev/null
    echo "   dots on the $tb branch"
  fi
  # the old setup linked ~/.config/hypr to the dots; the new CLI copies files there. Copy the tracked files that are
  # missing (it overwrites nothing): the first "caelestia update" after the migration copied none (Dec 2026)
  [[ -L $H ]] && { rm "$H"; echo "   ~/.config/hypr was a link to the dots: now real files"; }
  while IFS= read -r f; do
    dest=$HOME/.config/$f
    [[ -e $dest ]] && continue
    mkdir -p "${dest%/*}"; cp "$CAEL_DOTS/$f" "$dest"; n=$((n + 1))
  done < <(git -C "$CAEL_DOTS" ls-files hypr)
  (( n )) && echo "   copied $n missing Hyprland config files from the dots"
  [[ -f $H/hyprland.lua ]] || { echo "~/.config/hypr/hyprland.lua is missing after the copy: not reloading Hyprland."; exit 1; }
  [[ -n ${WAYLAND_DISPLAY:-} ]] && hyprctl reload >/dev/null 2>&1 || true
  if [[ $(cael_branch) != "$tb" ]] && cael_has_branch_opt; then
    echo "   Run  caelestia update --branch $tb  once yourself: the CLI moves to that branch and records it in"
    echo "   ~/.config/caelestia/dots.json, then shows a review screen (choose Update)."
  else
    echo "   Run  caelestia update  once yourself: it migrates its state and shows a review screen (choose Update)."
  fi
}
probe_caelestia() {
  local H=$HOME/.config/hypr T=$HOME/.local/state/caelestia/dots/hypr
  [[ -n $(cael_cli_pkg) ]] || { st caelestia missing "caelestia-cli is not installed"; return; }
  if cael_git; then
    if [[ $(cael_branch) != "$(cael_target_branch)" ]]; then st caelestia partial "caelestia update follows the dots branch '$(cael_branch)', the git CLI needs '$(cael_target_branch)'"
    elif [[ -L $H ]]; then st caelestia partial "~/.config/hypr is still a link to the dots: the git CLI copies real files there"
    elif [[ ! -f $H/hyprland.lua ]]; then st caelestia partial "~/.config/hypr/hyprland.lua is missing: Hyprland would start without its config"
    elif [[ -n $(cael_old_start) ]]; then st caelestia partial "the shell does not start at login: old 'caelestia shell -d' in ~/.config/hypr"
    else st caelestia ok "git channel: caelestia-cli-git with the $(cael_target_branch) dots, ~/.config/hypr managed by caelestia update"; fi
    return
  fi
  if [[ -L $H && $(readlink -f "$H") == "$(readlink -f "$T")" && -n $(cael_old_start) ]]; then
    st caelestia partial "the shell does not start at login: the dots call 'caelestia shell -d', which this CLI no longer has"
  elif [[ -L $H && $(readlink -f "$H") == "$(readlink -f "$T")" ]]; then st caelestia ok "installed, ~/.config/hypr links to the Caelestia dots"
  elif [[ -e $H || -L $H ]]; then
    st caelestia conflict "~/.config/hypr is not the Caelestia link (your own config?)"
    PCONF[caelestia]=$'replace|Back it up (~/.config/hypr.bak.<time>) and link the Caelestia config\nkeep|Keep it, skip this step'
  else st caelestia partial "caelestia-cli installed, config not linked"; fi
}

# Which Caelestia shell is installed, and is the plugins build at least as new? The plugins build (an AUR fork)
# replaces the shell, but it can lag behind: e.g. caelestia-shell-git 2.6.0 while the plugins build is still on
# 2.5.0. Swapping then would be a downgrade, so a newer shell is kept until the plugins build catches up.
shell_pkg() { pacman -Qq 2>/dev/null | grep -xE 'caelestia-shell(-git|-plugins-git)?' | head -n1 || true; }
pkg_base() { sed -nE 's/^([0-9]+:)?([0-9]+\.[0-9]+(\.[0-9]+)?).*/\2/p' <<<"$1"; }   # 1:2.6.0.r31.g5eed782-1 -> 2.6.0
PLUGINS_BASE=unset PLUGINS_FORK_HAS=""
aur_field() { yay -Si "$1" 2>/dev/null | sed -n "s/^$2 *: *//p" | head -n1; }   # sed: values hold colons (1:2.6, https://)
plugins_base() {   # base version of the plugins build in the AUR (asked once per run); empty if unknown
  [[ $PLUGINS_BASE == unset ]] && PLUGINS_BASE=$(pkg_base "$(aur_field caelestia-shell-plugins-git Version)")
  echo "$PLUGINS_BASE"
}
plugins_fork_has() {   # plugins_fork_has 2.6.0: the plugins build's fork already contains upstream's release v2.6.0
  # A -git package's AUR version comes from the fork's last own tag (it can say 2.5.0 after the fork merged 2.6.0),
  # so look at the code: is upstream's tag an ancestor of the fork's HEAD? Fetches history only, no files.
  [[ " $PLUGINS_FORK_HAS " == *" $1:yes "* ]] && return 0
  [[ " $PLUGINS_FORK_HAS " == *" $1:no "* ]] && return 1
  local url d r=no
  url=$(aur_field caelestia-shell-plugins-git URL)
  if [[ $url == https://* ]] && command -v git >/dev/null && d=$(mktemp -d); then
    if timeout 180 git clone -q --filter=blob:none --no-checkout "$url" "$d/fork" 2>/dev/null \
       && timeout 90 git -C "$d/fork" fetch -q --filter=blob:none https://github.com/caelestia-dots/shell tag "v$1" 2>/dev/null \
       && git -C "$d/fork" merge-base --is-ancestor "v$1" HEAD 2>/dev/null; then r=yes; fi
    rm -rf -- "$d"
  fi
  PLUGINS_FORK_HAS+=" $1:$r"
  [[ $r == yes ]]
}
shell_base() { pkg_base "$(pacman -Q "$1" 2>/dev/null | awk '{print $2}')"; }
# The plugins build kept crashing at startup: the step put the old shell back and noted the AUR version here,
# so it is not tried again until the AUR has a newer plugins build.
PLUGINS_CRASHED=$HOME/.local/state/archpost/plugins-crashed
plugins_crashed() { [[ -s $PLUGINS_CRASHED && $(<"$PLUGINS_CRASHED") == "$(aur_field caelestia-shell-plugins-git Version)" ]]; }
plugins_usable() {   # 0 = installing the plugins build is no downgrade (no shell, or the plugins build is as new)
  local sh v pv; sh=$(shell_pkg)
  [[ -z $sh || $sh == caelestia-shell-plugins-git ]] && return 0
  plugins_crashed && return 1
  v=$(shell_base "$sh"); pv=$(plugins_base)
  [[ -z $v || -z $pv ]] && return 0                        # unknown: as before
  [[ $(printf '%s\n%s\n' "$v" "$pv" | sort -V | head -n1) == "$v" ]] && return 0
  plugins_fork_has "$v"                                    # its tag is older, but its code may already include $v
}
probe_plugins() {
  local sh sch=""; sh=$(shell_pkg)
  command -v caelestia >/dev/null && sch=$(caelestia scheme get -n 2>/dev/null)
  if [[ -z $sh ]]; then st plugins missing "no Caelestia shell installed"
  elif [[ $sh != caelestia-shell-plugins-git ]] && plugins_crashed; then
    st plugins ok "$sh kept: the plugins build $(<"$PLUGINS_CRASHED") crashed at startup; tried again when a newer one is out"
  elif [[ $sh != caelestia-shell-plugins-git ]] && ! plugins_usable; then
    if [[ -n $sch && $sch != dynamic ]]; then st plugins partial "$sh $(shell_base "$sh") kept (plugins build $(plugins_base) does not include it yet), colour scheme is '$sch'"
    else st plugins ok "$sh $(shell_base "$sh") kept: the plugins build ($(plugins_base)) does not include it yet; plugins return when it does"; fi
  elif [[ $sh != caelestia-shell-plugins-git ]]; then
    st plugins conflict "$sh is installed; the plugins build ($(plugins_base)) replaces it"
    PCONF[plugins]="replace|Remove $sh, install caelestia-shell-plugins-git, reload the shell
keep|Keep $sh (no plugins), skip this step"
  elif [[ -n $sch && $sch != dynamic ]]; then st plugins partial "plugins build installed, colour scheme is '$sch' (not dynamic)"
  else st plugins ok "plugins build installed, no other shell"; fi
}

# ── touchscreen: the kernel (hid-multitouch, i2c-hid) and libinput already make taps and scrolling work in Hyprland.
# This step adds: touch mapped to the built-in panel (with an external monitor attached, touches would otherwise land
# spread over all screens), automatic rotation on 2-in-1s with an accelerometer (iio-sensor-proxy + iio-hyprland),
# and caelestia-touch-setup (below, embedded): the wvkbd on-screen keyboard that opens by itself in text fields and
# on the lock screen, hyprgrass gestures (edge swipes for launcher / dashboard / sidebar / keyboard, 3-finger move,
# 4-finger workspaces, 3-finger tap copy/paste bar, 5-finger tap all panels), tap-to-focus, a persistent bar and a
# launcher that stays open while typing. It is kept as ~/.local/bin/caelestia-touch-setup: run it again after
# Hyprland or Caelestia updates (hyprgrass must be rebuilt), "--undo" removes it, see its header for options.
has_touch()  { udevadm info --export-db 2>/dev/null | grep -q '^E: ID_INPUT_TOUCHSCREEN=1'; }
has_accel()  { grep -qsi accel /sys/bus/iio/devices/iio:device*/name; }
touch_panel() { ls /sys/class/drm 2>/dev/null | grep -oE '(eDP|LVDS|DSI)-[0-9]+' | head -n1 || true; }
TOUCH_OSK=$HOME/.local/bin/osk-toggle
TOUCH_SETUP=$HOME/.local/bin/caelestia-touch-setup
write_touch_setup() {   # the touch setup script (adapted: unattended mode, git CLI restart, keybind loader last)
  mkdir -p "${TOUCH_SETUP%/*}"
  cat > "$TOUCH_SETUP" <<'CTS_EOF'
#!/usr/bin/env bash
# Touch setup for Caelestia + Hyprland (0.55 or newer, Lua config) on Arch.
#
#   bash caelestia-touch-setup.sh              install, or refresh after an update
#   bash caelestia-touch-setup.sh --undo       remove the configuration again
#
# Install options:
#   --float       keyboard floats over windows instead of shrinking them
#   --hold-move   move windows by holding 3 fingers and then dragging
#                 (use this if the plain 3-finger swipe does not move windows)
#   --force       install even if similar settings already exist elsewhere
#                 in hypr-user.lua
#
# Run it as your normal user, in a terminal inside Hyprland.
set -euo pipefail

FLOAT=0 HOLD=0 FORCE=0 UNDO=0
# CAELESTIA_TOUCH_YES=1 (archpost.sh): no questions from pacman, yay / paru and hyprpm
YES=()
if [ "${CAELESTIA_TOUCH_YES:-0}" = 1 ]; then YES=(--noconfirm); fi
for arg in "$@"; do
  case "$arg" in
    --float) FLOAT=1 ;;
    --hold-move) HOLD=1 ;;
    --force) FORCE=1 ;;
    --undo) UNDO=1 ;;
    *) sed -n '2,15p' "$0"; exit 2 ;;
  esac
done

CONFIG="${XDG_CONFIG_HOME:-$HOME/.config}"
STATE="${XDG_STATE_HOME:-$HOME/.local/state}/caelestia-touch"
USER_LUA="$CONFIG/caelestia/hypr-user.lua"
SHELL_JSON="$CONFIG/caelestia/shell.json"
SYS_SHELL="${CAELESTIA_SHELL_DIR:-/etc/xdg/quickshell/caelestia}"
MY_SHELL="$CONFIG/quickshell/caelestia"
MARK="$MY_SHELL/.made-by-touch-setup"
BEGIN="-- >>> caelestia-touch >>>"
END="-- <<< caelestia-touch <<<"

WARNINGS=()
step() { printf '\n==> %s\n' "$*"; }
warn() { printf 'WARNING: %s\n' "$*" >&2; WARNINGS+=("$*"); }
die()  { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

# hypr-user.lua without the part this script manages
outside_block() {
  [ -f "$USER_LUA" ] || return 0
  awk -v b="$BEGIN" -v e="$END" '$0==b{s=1;next} $0==e{s=0;next} !s' "$USER_LUA"
}

check_block() {
  [ -f "$USER_LUA" ] || return 0
  local b e
  b=$(grep -cxF -e "$BEGIN" "$USER_LUA" || true)
  e=$(grep -cxF -e "$END" "$USER_LUA" || true)
  [ "$b" = "$e" ] || die "The caelestia-touch markers in $USER_LUA are damaged. Fix or remove them by hand first."
}

backup() {
  [ -f "$1" ] || return 0
  mkdir -p "$STATE/backups"
  cp -L "$1" "$STATE/backups/$(basename "$1").$(date +%Y%m%d-%H%M%S)"
}

restart_shell() {
  [ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ] || return 0
  if caelestia shell restart -d >/dev/null 2>&1; then return 0; fi     # caelestia-cli-git
  caelestia shell -k >/dev/null 2>&1 || true
  sleep 1
  caelestia shell -d >/dev/null 2>&1 || warn "Could not restart the Caelestia shell. Log out and back in."
}

reload_hyprland() {
  [ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ] || return 0
  hyprctl reload >/dev/null || true
  sleep 1
  local errors
  errors=$(hyprctl configerrors 2>/dev/null || true)
  if [ -n "${errors//[[:space:]]/}" ] && ! grep -qi 'no errors' <<<"$errors"; then
    printf '%s\n' "$errors" >&2
    warn "Hyprland reported the config errors shown above. To go back, run this script with --undo."
  fi
}

[ "$(id -u)" -ne 0 ] || die "Run this as your normal user, not with sudo."
check_block

# ---------------------------------------------------------------- undo
if [ "$UNDO" = 1 ]; then
  step "Removing the touch configuration"
  if [ -f "$USER_LUA" ]; then
    backup "$USER_LUA"
    rest=$(outside_block)
    printf '%s\n' "$rest" > "$USER_LUA"
  fi
  if [ -f "$STATE/shell-before.json" ] && [ -f "$SHELL_JSON" ]; then
    backup "$SHELL_JSON"
    if new=$(jq --slurpfile p "$STATE/shell-before.json" '
        (if $p[0].persistent == null then del(.bar.persistent)
         else .bar.persistent = $p[0].persistent end)
        | (if $p[0].hover == null then del(.dashboard.showOnHover)
           else .dashboard.showOnHover = $p[0].hover end)' "$SHELL_JSON"); then
      printf '%s\n' "$new" > "$SHELL_JSON"
      rm "$STATE/shell-before.json"
    else
      warn "Could not restore $SHELL_JSON. Backups are in $STATE/backups."
    fi
  fi
  if [ -f "$MARK" ]; then rm -rf "$MY_SHELL"; fi
  rm -rf "$CONFIG/quickshell/touchclip" "$HOME/.local/bin/touchclip-action"
  pkill -x wvkbd-mobintl 2>/dev/null || true
  hyprpm disable hyprgrass || true
  reload_hyprland
  restart_shell
  step "Done. Log out and back in."
  echo "Installed packages were kept. Backups are in $STATE/backups."
  exit 0
fi

# ---------------------------------------------------------------- checks
step "Checking your system"
command -v pacman >/dev/null || die "This script is for Arch-based systems."
command -v caelestia >/dev/null || die "The caelestia command was not found. Install Caelestia first."
command -v qs >/dev/null || die "Quickshell (qs) was not found. Install Caelestia first."
command -v hyprpm >/dev/null || die "hyprpm was not found. It comes with Hyprland."
if [ -z "${HYPRLAND_INSTANCE_SIGNATURE:-}" ]; then
  die "Run this in a terminal inside Hyprland."
fi
version=$(hyprctl version | grep -oE '[0-9]+\.[0-9]+(\.[0-9]+)?' | head -n1 || true)
if [ -z "$version" ]; then
  warn "Could not read the Hyprland version. 0.55 or newer is needed."
elif [ "$(printf '%s\n' 0.55 "$version" | sort -V | head -n1)" != 0.55 ]; then
  die "Hyprland $version is too old. Update to 0.55 or newer first."
fi
[ -f "$CONFIG/hypr/hyprland.lua" ] || die "No Lua config at $CONFIG/hypr/hyprland.lua. Run 'caelestia update' first."

old=$(outside_block | grep -nE '^[^-]*(hyprgrass|wvkbd|touchclip)' || true)
if [ -n "$old" ] && [ "$FORCE" = 0 ]; then
  printf '%s\n' "$old" >&2
  die "These lines in $USER_LUA would run twice. Remove the earlier touch snippets, then run this again (or use --force)."
fi

# ---------------------------------------------------------------- packages
step "Installing packages"
sudo pacman -S --needed "${YES[@]}" wl-clipboard wtype jq glm meson ninja cmake cpio pkgconf gcc git
if ! command -v wvkbd-mobintl >/dev/null; then
  if pacman -Si wvkbd >/dev/null 2>&1; then sudo pacman -S --needed "${YES[@]}" wvkbd
  elif command -v paru >/dev/null; then paru -S --needed "${YES[@]}" wvkbd
  elif command -v yay >/dev/null; then yay -S --needed "${YES[@]}" wvkbd
  else die "Install paru or yay first (wvkbd comes from the AUR)."
  fi
fi

# Use only the keyboard options that the installed version knows
help=$(wvkbd-mobintl --help 2>&1 || true)
has() { [ -z "$help" ] || grep -qe "$1" <<<"$help"; }
kbd="wvkbd-mobintl --hidden"
if has --auto; then kbd+=" --auto"
else warn "Your wvkbd has no --auto option, so the keyboard will not open by itself. Update wvkbd, then run this again."
fi
if has --wayland-layer; then kbd+=" --wayland-layer overlay"; fi
if [ "$FLOAT" = 1 ]; then kbd+=" --non-exclusive"; fi
kbd+=" -H 320 -L 260"

if pgrep -x 'fcitx5|ibus-daemon' >/dev/null; then
  warn "fcitx5 or ibus is running. It can stop the keyboard from opening by itself. Disable it if you do not need it."
fi

# ---------------------------------------------------------------- gestures plugin
step "Installing the gesture plugin (hyprgrass)"
echo "hyprpm may ask for your password, and whether you trust the plugin."
plugin_ok=1
hyprpm update || plugin_ok=0
if [ "$plugin_ok" = 1 ] && ! hyprpm list 2>/dev/null | grep -qi hyprgrass; then
  if [ ${#YES[@]} -gt 0 ]; then yes | hyprpm add https://github.com/horriblename/hyprgrass || plugin_ok=0
  else hyprpm add https://github.com/horriblename/hyprgrass || plugin_ok=0; fi
fi
if [ "$plugin_ok" = 1 ]; then hyprpm enable hyprgrass || plugin_ok=0; fi
if [ "$plugin_ok" = 1 ]; then
  hyprpm reload -n || true
else
  warn "hyprgrass was not installed, so gestures will not work yet. It may not support Hyprland $version. Run this again after the next update."
fi

# ---------------------------------------------------------------- copy/paste bar
step "Installing the copy/paste bar"
bin="$HOME/.local/bin"
conf="$CONFIG/quickshell/touchclip"
mkdir -p "$bin" "$conf"

cat > "$bin/touchclip-action" <<'EOF'
#!/usr/bin/env bash
# usage: touchclip-action cut|copy|paste|all|history
class=$(hyprctl activewindow -j 2>/dev/null | jq -r '.class // ""')

terminal=0
case "${class,,}" in
  foot*|*kitty*|*alacritty*|*ghostty*|*wezterm*|*konsole*|*gnome-terminal*) terminal=1 ;;
esac

ctrl() { wtype -M ctrl -k "$1" -m ctrl; }

# Copies the highlighted text directly, so Ctrl+C is never sent to a terminal.
copy_selection() {
  local text
  text=$(wl-paste --primary --no-newline 2>/dev/null) || return 1
  [ -n "$text" ] && printf '%s' "$text" | wl-copy
}

case "${1:-}" in
  copy)
    if ((terminal)); then copy_selection; else ctrl c; fi ;;
  cut)
    if ((terminal)); then copy_selection; else ctrl x; fi ;;
  paste)
    if ((terminal)); then
      wtype -M ctrl -M shift -k v -m shift -m ctrl
    else
      ctrl v
    fi ;;
  all)
    if ((!terminal)); then ctrl a; fi ;;
  history)
    exec caelestia clipboard ;;
  *)
    echo "usage: touchclip-action cut|copy|paste|all|history" >&2; exit 2 ;;
esac
EOF
chmod +x "$bin/touchclip-action"

cat > "$conf/shell.qml" <<'EOF'
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland

ShellRoot {
    id: root

    property bool open: false
    property bool ready: false
    readonly property string action: Quickshell.env("HOME") + "/.local/bin/touchclip-action"

    function show() {
        open = true;
        hideTimer.restart();
    }

    function press(name) {
        Quickshell.execDetached([action, name]);
        // "Select all" keeps the bar open so you can copy next
        if (name === "all")
            hideTimer.restart();
        else
            open = false;
    }

    IpcHandler {
        target: "clip"

        function show(): void { root.show(); }
        function hide(): void { root.open = false; }
        function toggle(): void { root.open ? root.open = false : root.show(); }
    }

    // Ignore the selection that already exists at startup
    Timer { interval: 1500; running: true; onTriggered: root.ready = true }
    Timer { id: hideTimer; interval: 6000; onTriggered: root.open = false }
    // Wait until the selection stops changing
    Timer { id: settle; interval: 350; onTriggered: root.show() }

    // Prints the selection size (never its text) each time it changes
    Process {
        running: true
        command: ["wl-paste", "--primary", "--watch", "wc", "-c"]
        stdout: SplitParser {
            onRead: data => {
                if (!root.ready)
                    return;
                if (parseInt(data) > 0)
                    settle.restart();
                else
                    settle.stop();
            }
        }
    }

    PanelWindow {
        visible: root.open
        anchors.top: true
        margins.top: 24
        implicitWidth: row.implicitWidth + 16
        implicitHeight: 64
        color: "transparent"
        exclusionMode: ExclusionMode.Ignore

        WlrLayershell.namespace: "touchclip"
        WlrLayershell.layer: WlrLayer.Overlay
        // Never take focus from the app being edited
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

        Rectangle {
            anchors.fill: parent
            radius: 32
            color: "#2b2930"

            Row {
                id: row
                anchors.centerIn: parent

                Repeater {
                    model: [
                        { label: "Cut", name: "cut" },
                        { label: "Copy", name: "copy" },
                        { label: "Paste", name: "paste" },
                        { label: "Select all", name: "all" },
                        { label: "History", name: "history" }
                    ]

                    Rectangle {
                        id: button
                        required property var modelData
                        width: label.implicitWidth + 36
                        height: 48
                        radius: 24
                        color: area.pressed ? "#4f378b" : "transparent"

                        Text {
                            id: label
                            anchors.centerIn: parent
                            text: button.modelData.label
                            color: "#e6e0e9"
                            font.pixelSize: 17
                        }

                        MouseArea {
                            id: area
                            anchors.fill: parent
                            onClicked: root.press(button.modelData.name)
                        }
                    }
                }
            }
        }
    }
}
EOF


# ---------------------------------------------------------------- hypr-user.lua
step "Writing the Hyprland settings"
mkdir -p "$(dirname "$USER_LUA")"
backup "$USER_LUA"
rest=$(outside_block)

if [ "$HOLD" = 1 ]; then
  move=$(cat <<'EOF'
  -- hold 3 fingers, then drag: move window
  hl.plugin.hyprgrass.bind {
    pattern = { kind = "longpress", fingers = 3 },
    action = hl.dsp.window.drag(),
    mouse = true,
  }
EOF
)
else
  move=$(cat <<'EOF'
  -- 3-finger swipe: move window
  hl.plugin.hyprgrass.gesture {
    pattern = { kind = "swipe", fingers = 3, direction = "swipe" },
    action = "move",
  }
EOF
)
fi

# archpost.sh's keybind-menu loader must stay last: split "rest" before its block (and its comment lines)
tail_part=""
n=$(printf '%s\n' "$rest" | grep -n 'keybind-menu' | head -n1 | cut -d: -f1 || true)
if [ -n "$n" ]; then
  while [ "$n" -gt 1 ] && printf '%s\n' "$rest" | sed -n "$((n - 1))p" | grep -q '^--'; do n=$((n - 1)); done
  tail_part=$(printf '%s\n' "$rest" | tail -n +"$n")
  rest=$(printf '%s\n' "$rest" | head -n $((n - 1)))
fi
{
  if [ -n "$rest" ]; then printf '%s\n\n' "$rest"; fi
  cat <<EOF
$BEGIN
-- Managed by caelestia-touch-setup.sh. Edits in here are replaced on the next run.
hl.env("MOZ_USE_XINPUT2", "1")

hl.on("hyprland.start", function()
  hl.exec_cmd("hyprpm reload -n")
  hl.exec_cmd("$kbd")
  hl.exec_cmd("qs -c touchclip")
end)

-- focus changes on tap, not on cursor position
hl.config({ input = { follow_mouse = 2 } })

-- keyboard usable on the lock screen
hl.layer_rule({ match = { namespace = "wvkbd" }, above_lock = 2 })

if hl.plugin.hyprgrass then
  hl.config({ plugin = { hyprgrass = { sensitivity = 4.0, edge_margin = 30 } } })

  local function edge(from, to, cmd)
    hl.plugin.hyprgrass.bind {
      pattern = { kind = "edge", origin = from, direction = to },
      action = hl.dsp.exec_cmd(cmd),
    }
  end
  local drawer = "caelestia shell drawers toggle "

  edge("d", "u", drawer .. "launcher")
  edge("u", "d", drawer .. "dashboard")
  edge("r", "l", drawer .. "sidebar")
  edge("l", "r", "pkill -RTMIN -x wvkbd-mobintl") -- keyboard

$move

  -- 3-finger tap: copy/paste bar
  hl.plugin.hyprgrass.bind {
    pattern = { kind = "tap", fingers = 3 },
    action = hl.dsp.exec_cmd("qs -c touchclip ipc call clip toggle"),
  }

  -- 4-finger swipe: next/previous workspace
  hl.plugin.hyprgrass.gesture {
    pattern = { kind = "swipe", fingers = 4, direction = "horizontal" },
    action = "workspace",
  }

  -- 5-finger tap: all Caelestia panels
  hl.plugin.hyprgrass.bind {
    pattern = { kind = "tap", fingers = 5 },
    action = hl.dsp.global("caelestia:showall"),
  }
end
$END
EOF
  if [ -n "$tail_part" ]; then printf '\n%s\n' "$tail_part"; fi
} > "$USER_LUA.new"
# cat keeps a symlinked hypr-user.lua intact
cat "$USER_LUA.new" > "$USER_LUA"
rm "$USER_LUA.new"

# ---------------------------------------------------------------- shell.json
step "Writing the Caelestia settings"
[ -s "$SHELL_JSON" ] || echo '{}' > "$SHELL_JSON"
if new=$(jq '.bar.persistent = true | .dashboard.showOnHover = false' "$SHELL_JSON"); then
  backup "$SHELL_JSON"
  mkdir -p "$STATE"
  if [ ! -f "$STATE/shell-before.json" ]; then
    jq '{persistent: .bar.persistent, hover: .dashboard.showOnHover}' "$SHELL_JSON" > "$STATE/shell-before.json"
  fi
  printf '%s\n' "$new" > "$SHELL_JSON"
else
  warn "$SHELL_JSON is not plain JSON, so it was left alone. Set bar.persistent to true and dashboard.showOnHover to false yourself."
fi

# ---------------------------------------------------------------- launcher patch
step "Patching the launcher so that typing does not close it"
qml=modules/drawers/ContentWindow.qml
grab='(s\.launcher && conf\.launcher\.enabled) || '
if [ -d "$MY_SHELL" ] && [ ! -f "$MARK" ]; then
  # Your own copy of the shell: change just the one line
  if grep -q "$grab" "$MY_SHELL/$qml" 2>/dev/null; then
    backup "$MY_SHELL/$qml"
    sed -i "s/$grab//" "$MY_SHELL/$qml"
  else
    warn "You already have a shell copy in $MY_SHELL. It is either patched already or a different version, so it was left alone."
  fi
elif grep -q "$grab" "$SYS_SHELL/$qml" 2>/dev/null; then
  if [ -d "$MY_SHELL" ]; then
    rm -rf "$STATE/previous-shell"
    mkdir -p "$STATE"
    mv "$MY_SHELL" "$STATE/previous-shell"
  fi
  mkdir -p "$(dirname "$MY_SHELL")"
  cp -r "$SYS_SHELL" "$MY_SHELL"
  touch "$MARK"
  sed -i "s/$grab//" "$MY_SHELL/$qml"
else
  # An outdated copy would hide the updated shell, so drop it
  if [ -f "$MARK" ]; then rm -rf "$MY_SHELL"; fi
  warn "This Caelestia version differs from the one the launcher patch was written for, so it was skipped. The launcher may close while you type."
fi

# ---------------------------------------------------------------- finish
step "Reloading"
reload_hyprland
restart_shell

if [ "${#WARNINGS[@]}" -gt 0 ]; then
  printf '\nFinished with %d warning(s):\n' "${#WARNINGS[@]}"
  printf '  - %s\n' "${WARNINGS[@]}"
else
  printf '\nFinished without warnings.\n'
fi
cat <<'EOF'

Now log out and back in.
Before you put the physical keyboard away, lock the screen once and check
that you can type your password with the on-screen keyboard.
EOF
CTS_EOF
  chmod +x "$TOUCH_SETUP"
}
probe_touch() {
  local f=$HOME/.config/caelestia/hypr-user.lua; local -a m=()
  has_touch || { st touch ok "not needed (no touchscreen found)"; return; }
  command -v wvkbd-mobintl >/dev/null || m+=(wvkbd)
  grep -qsF -- '-- >>> caelestia-touch >>>' "$f" || m+=("caelestia-touch-setup (keyboard, gestures)")
  grep -qs 'archpost: touchscreen panel' "$f" || m+=("panel mapping")
  [[ -x $TOUCH_OSK && -f $APPS_DIR/archpost-osk.desktop ]] || m+=("keyboard launcher entry")
  if has_accel; then inst iio-sensor-proxy || m+=(iio-sensor-proxy); command -v iio-hyprland >/dev/null || m+=(iio-hyprland); fi
  if ((${#m[@]} >= 3)); then st touch missing "touchscreen found, not set up (${m[*]})"
  elif ((${#m[@]})); then st touch partial "missing: ${m[*]}"
  else st touch ok "touch on $(touch_panel), on-screen keyboard, gestures$(has_accel && echo ", auto-rotation")"; fi
}
step_touch() {
  local f=$HOME/.config/caelestia/hypr-user.lua p; p=$(touch_panel)
  has_touch || { echo "No touchscreen found: nothing to do."; exit 0; }
  echo "Touchscreen found$( [[ -n $p ]] && echo " (built-in panel $p)")."
  [[ -f $f ]] || { echo "   $f not found: run the caelestia step first."; exit 1; }
  if has_accel; then
    echo "Accelerometer found: automatic rotation (iio-sensor-proxy + iio-hyprland)."
    sudo pacman -S --needed --noconfirm iio-sensor-proxy
    command -v iio-hyprland >/dev/null || yay -S "${YNEED[@]}" "${YAY_OPTS[@]}" iio-hyprland-git \
      || echo "   warning: iio-hyprland could not be built: no automatic rotation (the rest works)."
  fi
  # an older archpost block started wvkbd itself: caelestia-touch-setup does that now (and refuses to run twice)
  if grep -q '^-- ── archpost: touchscreen ─' "$f"; then
    awk '/^-- ── archpost: touchscreen ─/{s=1} s && /^end\)$/{s=0; next} !s' "$f" > "$f.new" && cat "$f.new" > "$f" && rm -f "$f.new"
    echo "   removed the older archpost touch block"
  fi
  { echo "-- ── archpost: touchscreen panel ─────────────────────────────────────"
    if [[ -n $p ]]; then
      echo "-- touches go to the built-in panel, not to all monitors"
      echo "hl.config({ input = { touchdevice = { enabled = true, output = \"$p\" } } })"
    fi
    if has_accel && [[ -n $p ]]; then
      echo "hl.on(\"hyprland.start\", function()"
      echo "    hl.exec_cmd(\"iio-hyprland $p\")               -- rotates the panel and its touch input"
      echo "end)"
    fi
  } | hypr_user_add 'archpost: touchscreen panel' || echo "   warning: hypr-user.lua does not parse after the panel lines: check $f"
  # on-screen keyboard by hand too: launcher entry "On-screen keyboard" / osk-toggle (wvkbd: SIGRTMIN toggles)
  mkdir -p "${TOUCH_OSK%/*}" "$APPS_DIR"
  cat > "$TOUCH_OSK" <<'OSK'
#!/bin/sh
# osk-toggle: show / hide the on-screen keyboard (wvkbd), start it when it is not running
pkill -RTMIN -x wvkbd-mobintl 2>/dev/null || exec wvkbd-mobintl -H 320 -L 260
OSK
  chmod +x "$TOUCH_OSK"
  cat > "$APPS_DIR/archpost-osk.desktop" <<DESK
[Desktop Entry]
Type=Application
Name=On-screen keyboard
Comment=Show or hide the touch keyboard (wvkbd)
Exec=$TOUCH_OSK
Icon=input-keyboard
Categories=Utility;Accessibility;
DESK
  write_touch_setup
  if [[ -z ${HYPRLAND_INSTANCE_SIGNATURE:-} ]]; then
    echo "   Not inside Hyprland: run  caelestia-touch-setup  in a terminal there (keyboard, gestures)."; exit 0
  fi
  echo "Running caelestia-touch-setup (wvkbd, hyprgrass gestures, copy/paste bar, Caelestia settings) ..."
  CAELESTIA_TOUCH_YES=1 bash "$TOUCH_SETUP" || { echo "   caelestia-touch-setup failed: see above; run it again by hand later."; exit 1; }
  echo "Log out and back in once. Before you put the keyboard away, lock the screen and type the password on the on-screen keyboard."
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

vram_mb() {   # total dedicated graphics memory in MB (AMD: sysfs, NVIDIA: nvidia-smi); 0 = none or unknown
  local f t=0 v
  for f in /sys/class/drm/card*/device/mem_info_vram_total; do
    [[ -r $f ]] || continue; v=$(( $(<"$f") / 1048576 )); (( v >= 1024 )) && t=$(( t + v ))   # skip tiny APU carve-outs
  done
  if command -v nvidia-smi >/dev/null; then
    v=$(nvidia-smi --query-gpu=memory.total --format=csv,noheader,nounits 2>/dev/null | awk '{s+=$1} END{print s+0}')
    t=$(( t + ${v:-0} ))
  fi
  echo "$t"
}
# Models that fit the GPU: the newest Qwen generation that fits, plus a coding model. Sizes are the Q4 downloads on
# ollama.com (Dec 2026); a model needs its size plus 2-4 GB for the context. Qwen4 (35B MoE, ~37 GB) needs 40 GB+.
# Without a usable GPU (older cards on nouveau, Intel graphics) the models run on the CPU, sized by the RAM.
auto_models() {
  local v=$(( ($(vram_mb) + 512) / 1024 )) r=$(( (RAM_MB + 512) / 1024 )) c
  c=$(gpu_class 2>/dev/null || true)
  [[ $c == nvidia_nouveau || $c == intel ]] && [[ -z $(hybrid_nvidia) ]] && v=0
  if   (( v >= 40 )); then echo "qwen4"
  elif (( v >= 24 )); then echo "qwen3.8:27b qwen3-coder:30b"
  elif (( v >= 20 )); then echo "qwen3.8:27b qwen2.5-coder:14b"
  elif (( v >= 12 )); then echo "qwen3.5:9b qwen2.5-coder:14b"
  elif (( v >= 10 )); then echo "qwen3.5:9b qwen2.5-coder:7b"
  elif (( v >= 6 ));  then echo "qwen3:8b qwen2.5-coder:7b"
  elif (( v >= 4 ));  then echo "qwen3:4b qwen2.5-coder:3b"
  elif (( r >= 16 )); then echo "qwen3:8b"      # CPU only from here on
  elif (( r >= 8 ));  then echo "qwen3:4b"
  elif (( r >= 4 ));  then echo "qwen3:1.7b"
  fi                                             # under 4 GB RAM: no model
}
# K2-Horizon-3.7B (IFM): small model for agentic work, coding and terminal tasks with long context, tool calling in
# Ollama. Added to the default models. Its weights are 5.06B stored parameters, so: q8_0 = 5.4 GB, q4_K_M = 3.5 GB.
# Ollama's default context (4096 below 24 GB VRAM) is far too small for it, so a copy with a larger context is made
# ("k2-horizon-long"), sized so weights + context still fit: 32K needs about 3 GB more.
k2_tag() {   # the K2-Horizon download that fits this machine; nothing if none does
  local v=$(( ($(vram_mb) + 512) / 1024 )) r=$(( (RAM_MB + 512) / 1024 )) c
  c=$(gpu_class 2>/dev/null || true)
  [[ $c == nvidia_nouveau || $c == intel ]] && [[ -z $(hybrid_nvidia) ]] && v=0
  if   (( v >= 10 )); then echo "ifm/k2-horizon:3.7b"          # q8_0, 5.4 GB + 32K context
  elif (( v >= 6 ));  then echo "ifm/k2-horizon:3.7b-q4_K_M"   # 3.5 GB + 16-32K context
  elif (( v < 4 && r >= 8 )); then echo "ifm/k2-horizon:3.7b-q4_K_M"   # CPU: slower, but works
  fi
}
k2_ctx() {   # context for k2-horizon-long
  local v=$(( ($(vram_mb) + 512) / 1024 )) r=$(( (RAM_MB + 512) / 1024 ))
  local c; c=$(gpu_class 2>/dev/null || true)
  [[ $c == nvidia_nouveau || $c == intel ]] && [[ -z $(hybrid_nvidia) ]] && v=0
  if (( v >= 8 )); then echo 32768            # on the GPU the context sits in VRAM next to the weights
  elif (( v >= 4 )); then echo 16384          # 6-7 GB: 3.5 GB weights + ~1.5 GB context
  elif (( r >= 16 )); then echo 32768         # CPU: the context sits in RAM
  else echo 16384; fi
}
K2_NAME=k2-horizon-long
ollama_at_least() {   # ollama_at_least 0.40.4: the installed Ollama is that version or newer
  local have; have=$(ollama --version 2>/dev/null | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | tail -n1)
  [[ -n $have ]] && [[ $(printf '%s\n%s\n' "$1" "$have" | sort -V | head -n1) == "$1" ]]
}
models() {
  if [[ $MODELS == auto ]]; then auto_models; k2_tag; else echo "$MODELS"; fi
}

probe_ollama() {
  command -v ollama >/dev/null || { st ollama missing "ollama is not installed"; return; }
  local have m; local -a miss=()
  have=$(timeout 8 ollama list 2>/dev/null | awk 'NR>1{print $1}')
  if [[ -z $have ]]; then st ollama partial "no models listed (service not running, or none pulled)"; return; fi
  for m in $(models); do grep -qxF "$m" <<<"$have" || grep -qxF "$m:latest" <<<"$have" || miss+=("$m"); done
  [[ -n $(k2_tag) && $MODELS == auto ]] && ! grep -qx "$K2_NAME:latest" <<<"$have" && miss+=("$K2_NAME")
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

hypr_user_add() {   # hypr_user_add MARKER < block: once; before the keybind-menu loader line if there is one
  local f=$HOME/.config/caelestia/hypr-user.lua blk n
  [[ -f $f ]] || return 1
  grep -qF -- "$1" "$f" && return 0
  blk=$(mktemp); cat > "$blk"
  n=$(grep -n 'keybind-menu' "$f" | head -n1 | cut -d: -f1)
  if [[ -n $n ]]; then
    # start of the loader's own block: back up over its comment lines
    while (( n > 1 )) && sed -n "$((n - 1))p" "$f" | grep -q '^--'; do n=$((n - 1)); done
    { head -n $((n - 1)) "$f"; cat "$blk"; echo; tail -n +"$n" "$f"; } > "$f.new" && mv "$f.new" "$f"
  else
    { echo; cat "$blk"; } >> "$f"
  fi
  rm -f "$blk"
  if command -v luac >/dev/null; then luac -p "$f"; fi
}

hdr_outputs() {   # connected monitors whose EDID announces HDR10 (CTA-861 HDR static metadata block with PQ / ST 2084)
  local d
  for d in "${DRM_SYSFS:-/sys/class/drm}"/card*-*; do
    [[ -r $d/status && $(<"$d/status") == connected && -r $d/edid ]] || continue
    python3 - "$d/edid" <<'PY' && echo "${d##*/card[0-9]-}"
import sys
e = open(sys.argv[1], 'rb').read()
for b in range(1, len(e) // 128):
    x = e[b * 128:(b + 1) * 128]
    if len(x) < 4 or x[0] != 0x02:            # CTA-861 extension blocks only
        continue
    end, i = x[2], 4
    while 4 <= i < end and i < 127:
        tag, ln = x[i] >> 5, x[i] & 0x1f
        if tag == 7 and ln >= 2 and x[i + 1] == 0x06 and x[i + 2] & 0x04:   # extended tag 6, EOTF bit 2 = PQ
            sys.exit(0)
        i += 1 + ln
sys.exit(1)
PY
  done
}
hdr_line_state() {   # hdr_line_state FILE OUTPUT -> none | ten | single (one-line hl.monitor without 10-bit) | other
  local f=$1 o=$2 l
  l=$(grep -v '^[[:space:]]*--' "$f" 2>/dev/null | grep "output = \"$o\"" || true)
  if [[ -z $l ]]; then echo none
  elif grep -q 'bitdepth = 10' <<<"$l"; then echo ten
  elif grep -q 'hl\.monitor(' <<<"$l" && grep -q '})' <<<"$l"; then echo single
  else echo other; fi        # spread over several lines: left to you
}
mpv_conf_ok() { grep -qs '^vo=gpu-next' "$HOME/.config/mpv/mpv.conf"; }
probe_mpv() {
  inst mpv || { st mpv missing "not installed"; return; }
  mpv_conf_ok || { st mpv partial "installed, mpv.conf without the gpu-next / HDR settings"; return; }
  grep -qs '^video/mp4=mpv.desktop' "${XDG_CONFIG_HOME:-$HOME/.config}/mimeapps.list" \
    || { st mpv partial "installed, not the default video player"; return; }
  local o miss=""
  for o in $(hdr_outputs 2>/dev/null); do
    case $(hdr_line_state "$HOME/.config/caelestia/hypr-user.lua" "$o") in none|single) miss+=" $o" ;; esac
  done
  if [[ -n $miss ]]; then st mpv partial "HDR monitor without 10-bit output:$miss"; else st mpv ok "installed, gpu-next / HDR settings, HDR monitors 10-bit"; fi
}

CARBONYL_IMAGE=fathyb/carbonyl
probe_carbonyl() {
  [[ -x $HOME/.local/bin/carbonyl ]] || { st carbonyl missing "not installed (no carbonyl command)"; return; }
  if docker image inspect "$CARBONYL_IMAGE" &>/dev/null; then st carbonyl ok "carbonyl command, Docker image present"
  elif docker info &>/dev/null; then st carbonyl partial "carbonyl command, Docker image not pulled"
  else st carbonyl ok "carbonyl command present (Docker image not checked: no access to Docker right now)"; fi
}

# ── launcher entries: the Caelestia app menu only lists programs that have a .desktop file ──
# Several tools installed here are plain commands, terminal programs or web pages. This adds an entry for each
# one that is installed, unless some .desktop file already starts it (packages such as Signed, FlightDeck, LSW,
# Hype, Mousepad and mpv bring their own). Terminal programs open in a terminal window through archpost-term.
APPS_DIR=$HOME/.local/share/applications
# id|name|comment|icon|terminal 0/1|command (first word = the program checked for)
MENU_ITEMS='carbonyl|Carbonyl|Chromium web browser in the terminal|web-browser|1|carbonyl
opencode|opencode|AI help for this system, in the terminal|utilities-terminal|1|opencode
ollama-chat|Ollama chat|Chat with a local AI model in the terminal|utilities-terminal|1|ollama-chat
open-webui|Open WebUI|Local AI chat in the browser (Ollama)|applications-internet|0|open-webui
portainer|Portainer|Manage Docker containers in the browser|applications-internet|0|portainer
llm-web-chat|LLM web chat|The web chat from ~/llm (chat_web.py)|applications-internet|1|llm-web-chat
trex|TRex: text from screen|Select an area: its text goes to the clipboard (OCR)|edit-copy|0|trex
trex-qr|TRex: QR code|Select a QR code: its text is copied, links open|edit-find|0|trex --qr --open-urls
mc|Midnight Commander|File manager in the terminal|system-file-manager|1|mc
keybind-menu|Keybind menu|Search all Hyprland shortcuts (SUPER + ALT + K)|input-keyboard|0|keybind-menu
tailremote|TailRemote|Remote desktop hub: QR code, link, status|preferences-desktop-remote-desktop|0|tailremote
gliff-connect|gliff|Remote desktop over SSH: asks for user@host|preferences-desktop-remote-desktop|1|gliff-connect'
menu_has_entry() {   # menu_has_entry PROGRAM: some .desktop file (not ours) already starts it
  local d
  for d in /usr/share/applications /usr/local/share/applications "$APPS_DIR" /var/lib/flatpak/exports/share/applications; do
    [[ -d $d ]] || continue
    grep -lsE "^Exec=([^ ]*/)?$1( |$)" "$d"/*.desktop 2>/dev/null | grep -qv '/archpost-' && return 0
  done
  return 1
}
has_cmd() {   # has_cmd PROGRAM: on PATH, or in ~/.local/bin (not on PATH yet while this script runs)
  command -v "$1" >/dev/null || [[ -x $HOME/.local/bin/$1 ]]
}
menu_target_ok() {   # menu_target_ok ID PROGRAM: what the entry starts is really there
  case $1 in
    open-webui) docker ps -a --format '{{.Names}}' 2>/dev/null | grep -qx open-webui \
                  || sudo -n docker ps -a --format '{{.Names}}' 2>/dev/null | grep -qx open-webui ;;
    portainer)  docker ps -a --format '{{.Names}}' 2>/dev/null | grep -qx portainer \
                  || sudo -n docker ps -a --format '{{.Names}}' 2>/dev/null | grep -qx portainer ;;
    llm-web-chat) [[ -f $HOME/llm/chat_web.py ]] ;;
    ollama-chat)  has_cmd ollama ;;
    gliff-connect) has_cmd gliff ;;
    opencode)   has_cmd opencode || [[ -x $HOME/.opencode/bin/opencode ]] ;;
    *) has_cmd "$2" ;;
  esac
}
MENU_DECLINED=${XDG_STATE_HOME:-$HOME/.local/state}/archpost/menus-declined   # entries you unticked (one id per line)
MENU_SEL=""          # entries chosen in the menu question (empty = all missing ones)
menu_declined() { grep -qsx "$1" "$MENU_DECLINED"; }
menu_missing() {   # ids of entries that could be added and are not there (ALL=1: declined ones too)
  local id name com icon term cmd prog
  while IFS='|' read -r id name com icon term cmd; do
    [[ -n $id ]] || continue; prog=${cmd%% *}
    [[ ${ALL:-0} == 1 ]] || ! menu_declined "$id" || continue
    menu_target_ok "$id" "$prog" || continue
    [[ -f $APPS_DIR/archpost-$id.desktop ]] && continue
    menu_has_entry "$prog" && continue
    echo "$id"
  done <<<"$MENU_ITEMS"
}
probe_menus() {
  local m; m=$(menu_missing | tr '\n' ' ')
  if [[ -n $m ]]; then st menus partial "no launcher entry yet: $m"; else st menus ok "launcher entries present (or declined by you)"; fi
}

# ── screen lock commands (fish): Caelestia's lock screen from any terminal, also over SSH (ssh gamer pclock).
# An SSH session has no WAYLAND_DISPLAY, so it is set to the desktop's display: wayland-1, the usual one under
# Hyprland. Saved with "alias -s", i.e. as function files in ~/.config/fish/functions (fish loads them on use).
# They call the shell's lock IPC through quickshell directly (qs -c caelestia ipc call lock ...): that is what
# "caelestia shell lock ..." passes on, and it keeps working when the caelestia CLI changes.
PC_ALIASES='pcstatus|qs -c caelestia ipc call lock isLocked
pcunlock|qs -c caelestia ipc call lock unlock
pclock|qs -c caelestia ipc call lock lock'
probe_pcaliases() {
  command -v fish >/dev/null || { st pcaliases ok "fish is not installed (the commands are fish aliases)"; return; }
  local n c miss=""
  while IFS='|' read -r n c; do
    grep -qsF "$c" "$HOME/.config/fish/functions/$n.fish" || miss+=" $n"
  done <<<"$PC_ALIASES"
  if [[ -n $miss ]]; then st pcaliases missing "missing:$miss"; else st pcaliases ok "pcstatus, pclock, pcunlock present"; fi
}

probe_waydroid() {
  inst waydroid || { st waydroid missing "not installed"; return; }
  if [[ ! -f /var/lib/waydroid/images/system.img ]]; then st waydroid partial "installed, Android images not downloaded (waydroid init)"
  elif ! systemctl is-enabled --quiet waydroid-container 2>/dev/null; then st waydroid partial "installed, waydroid-container service not enabled"
  elif [[ ! -x $HOME/.local/bin/waydroid-launch || ! -x $HOME/.local/bin/waydroid-stop || ! -f $HOME/.local/share/applications/waydroid-stop.desktop ]]; then
    st waydroid partial "installed, the menu entries (Waydroid / Waydroid stop) are missing"
  else st waydroid ok "installed, Android images present, container service enabled"; fi
}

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
  if tailscale ip -4 &>/dev/null && ! ts_operator_ok; then st tailscale partial "logged in, operator not set (TailRemote needs it)"
  elif tailscale ip -4 &>/dev/null; then st tailscale ok "logged in ($(tailscale ip -4 2>/dev/null | head -n1))"
  else st tailscale partial "enabled, not logged in (tailscale up)"; fi
}

# ── Dory 2.0 (NVIDIA Nemotron-Labs Dory2.0-4B): a small local model that Ollama cannot load yet. Built from a
# llama.cpp branch with Dory support (llama.cpp PR 32766), pinned to the commit that was tested (RX 6900 XT, ROCm,
# Dec 2026). Runs as a user service that is NOT started at login (it shares the graphics memory with Ollama):
# the launcher entry "Dory 2" starts it and opens the chat, "Dory stop" frees the memory again.
# Drop this step once a normal llama.cpp / Ollama release supports Dory 2.0.
DORY_REPO=https://github.com/shan18/llama.cpp.git
DORY_BRANCH=nemotron-academia
DORY_COMMIT=c7a2009584dce855eb7dece379010e89f1ceb521
DORY_DIR=$HOME/llama.cpp-dory
DORY_HF=netprojects/Nemotron-Labs-Dory2.0-4B-GGUF
DORY_PORT=8081
DORY_UNIT=$HOME/.config/systemd/user/dory.service
amd_gfx_target() {   # gfx code of the first ROCm-capable AMD GPU, e.g. gfx1030 (6900 XT); empty if none
  local f v t
  if [[ -x /opt/rocm/bin/rocminfo ]]; then
    t=$(/opt/rocm/bin/rocminfo 2>/dev/null | grep -oE '\bgfx[0-9a-f]{3,4}\b' | grep -v '^gfx000$' | head -n1 || true)
    [[ -n $t ]] && { echo "$t"; return; }
  fi
  for f in /sys/class/kfd/kfd/topology/nodes/*/properties; do   # gfx_target_version 100300 -> gfx1030, 90010 -> gfx90a
    [[ -r $f ]] || continue
    v=$(awk '$1=="gfx_target_version"{print $2}' "$f"); (( ${v:-0} >= 90000 )) || continue
    printf 'gfx%d%x%x\n' $(( v / 10000 )) $(( v / 100 % 100 )) $(( v % 100 )); return
  done
}
dory_backend() {   # rocm:gfxNNNN | cuda | cpu
  local c t; c=$(gpu_class 2>/dev/null || true)
  if [[ $c == radeon ]] && t=$(amd_gfx_target) && [[ -n $t ]]; then echo "rocm:$t"
  elif [[ $c == nvidia && -x /opt/cuda/bin/nvcc ]]; then echo cuda
  else echo cpu; fi
}
dory_opts() {   # model file and context by memory: Q8_0 (4.4 GB) needs ~8 GB VRAM with a 32K context
  local b=$1 v=$(( ($(vram_mb) + 512) / 1024 )) r=$(( (RAM_MB + 512) / 1024 ))
  if [[ $b != cpu ]]; then
    if   (( v >= 10 )); then echo "Q8_0 32768"
    elif (( v >= 8 ));  then echo "Q8_0 16384"
    elif (( v >= 6 ));  then echo "Q4_K_M 16384"
    else                     echo "Q4_K_M 8192"; fi
  elif (( r >= 16 )); then echo "Q4_K_M 16384"
  else                     echo "Q4_K_M 8192"; fi
}
dory_bin() { [[ $1 == cpu ]] && echo "$DORY_DIR/build-cpu/bin/llama-server" || echo "$DORY_DIR/build/bin/llama-server"; }
probe_dory() {
  local b; b=$(dory_backend)
  if [[ ! -x $(dory_bin "$b") ]]; then st dory missing "not installed (would build for: ${b/rocm:/ROCm }; Ollama cannot run Dory 2.0 yet)"
  elif [[ $(cat "$DORY_DIR/.archpost-build" 2>/dev/null) != "$DORY_COMMIT $b" ]]; then st dory partial "built, but not the tested commit or for another GPU backend: rebuild"
  elif [[ ! -f $DORY_UNIT || ! -x $HOME/.local/bin/dory-chat ]]; then st dory partial "built, service or launcher entry missing"
  else st dory ok "llama.cpp with Dory support (${b/rocm:/ROCm }), service dory (port $DORY_PORT)"; fi
}
# ── Qwen4-35B-A3B Unbound: an unofficial edit of Qwen 4 with most refusals removed (nokeepai on Hugging Face).
# Runs with Arch's own llama.cpp (Vulkan backend), on demand like Dory: user service qwen4u, port 8082 (Dory has
# 8081), launcher entries "Qwen 4 Unbound" / "Qwen stop", and the command  qwen  for a run in the terminal.
# Big: 32 GB download (IQ4_XS), most of the GPU and a lot of RAM while it runs. Tested on an RX 6900 XT (16 GB).
QWENU_REPO=nokeepai/Qwen4-35B-A3B-Unbound-GGUF
QWENU_DIR=$HOME/models/unbound
QWENU_PORT=8082
QWENU_UNIT=$HOME/.config/systemd/user/qwen4u.service
QWENU_MCP=$HOME/.config/qwen4u/mcp.json        # MCP tool servers llama-server starts (web search)
qwenu_plan() {   # "QUANT|CPU-OFFLOAD FLAGS|CONTEXT" for this PC, or "no REASON"; starting points from the guide
  # (RAM limits a little under 16/24/32 GB: MemTotal of a 32 GB PC is about 31 GB)
  local v=$(( ($(vram_mb) + 512) / 1024 )) r=$(( (RAM_MB + 512) / 1024 ))
  if   (( v >= 24 )); then (( r >= 15 )) && echo "IQ4_XS||65536"                      || echo "no needs 16 GB RAM (this PC: $r GB)"
  elif (( v >= 15 )); then (( r >= 30 )) && echo "IQ4_XS|--n-cpu-moe 20|65536"          || echo "no needs 32 GB RAM with a 16 GB card (this PC: $r GB)"
  elif (( v >= 12 )); then (( r >= 22 )) && echo "IQ3_XXS|--n-cpu-moe 28|32768"         || echo "no needs 24 GB RAM with a 12 GB card (this PC: $r GB)"
  elif (( v >= 8 ));  then (( r >= 30 )) && echo "IQ3_XXS|--cpu-moe|32768"              || echo "no needs 32 GB RAM with an 8 GB card (this PC: $r GB)"
  else echo "no needs a graphics card with 8 GB or more (this PC: ${v} GB)"; fi
}
qwenu_aur_llama() { pacman -Qq 2>/dev/null | grep -E '^llama\.cpp' || true; }   # AUR builds clash with Arch's llama-cpp
qwenu_model() { ls "$QWENU_DIR/$1"/*.gguf 2>/dev/null | sort | head -n1 || true; }   # the first file (-00001-of-) of a split model
probe_qwen4u() {
  local p q aur; p=$(qwenu_plan); q=${p%%[| ]*}; aur=$(qwenu_aur_llama | tr '\n' ' ')
  if [[ -n $aur ]]; then
    st qwen4u conflict "AUR llama.cpp package installed ($aur): it clashes with Arch's llama-cpp"
    PCONF[qwen4u]=$'replace|Remove the AUR llama.cpp package and install Arch\'s llama-cpp + ggml-vulkan\nkeep|Keep it, skip this step'
  elif [[ $q == no ]]; then st qwen4u ok "not suitable for this PC: ${p#no }"
  elif [[ ! -s $QWENU_DIR/.archpost-verified ]]; then st qwen4u missing "not installed (would download $q, about 25-32 GB)"
  elif [[ ! -f $QWENU_UNIT || ! -x $HOME/.local/bin/qwen-chat ]] || ! inst llama-cpp; then st qwen4u partial "model downloaded, llama.cpp, service or launcher entry missing"
  elif ! grep -q -- '--mcp-servers-config' "$QWENU_UNIT" && llama-server --help 2>/dev/null | grep -q -- '--mcp-servers-config'; then
    st qwen4u partial "installed, web search not set up yet (run the step again)"
  else st qwen4u ok "$(<"$QWENU_DIR/.archpost-verified") verified, service qwen4u (port $QWENU_PORT)$(grep -q -- '--mcp-servers-config' "$QWENU_UNIT" && echo ", web search")"; fi
}
# ── rEFInd: options for starting Arch's kernel directly. rEFInd (installed here or by another OS) finds
# /boot/vmlinuz-linux on the btrfs root and offers it, but without root=UUID / rootflags=subvol=@ the kernel hangs.
# /boot/refind_linux.conf gives it GRUB's exact options and initrd files (from /boot/grub/grub.cfg).
refind_present() { efibootmgr 2>/dev/null | grep -qi refind; }
grub_cfg_opts() {   # grub_cfg_opts kernel|initrd: the first Arch entry's options from grub.cfg, in rEFInd form
  sudo cat /boot/grub/grub.cfg 2>/dev/null | awk -v w="$1" '
    w == "kernel" && $1 == "linux"  { for (i = 3; i <= NF; i++) printf "%s%s", (i > 3 ? " " : ""), $i; print ""; exit }
    w == "initrd" && $1 == "initrd" { for (i = 2; i <= NF; i++) { p = $i; sub(/^\//, "", p); gsub(/\//, "\\", p)
                                        printf "%sinitrd=%s", (i > 2 ? " " : ""), p }; print ""; exit }'
}
probe_refind() {
  if ! refind_present; then st refind ok "no rEFInd on this PC (not needed)"
  elif [[ -s /boot/refind_linux.conf ]]; then st refind ok "rEFInd found, /boot/refind_linux.conf present"
  else st refind missing "rEFInd found but no /boot/refind_linux.conf: starting Arch's kernel from rEFInd hangs"; fi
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

state_tag() { case $1 in ok) echo "installed" ;; missing) echo "not installed" ;; partial) echo "incomplete" ;; outdated) echo "update available" ;; conflict) echo "CONFLICT" ;; esac; }
part_name() { [[ $(phase_of "$1") == 1 ]] && echo "Desktop" || echo "Extras"; }   # phase 1 / phase 2, in words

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
  printf '%-30s %-8s %-17s %s\n' "Step" "Part" "Status" "Details"
  for id in "${SEL_ORDER[@]}"; do
    case ${PST[$id]} in ok) c=$C_G ;; conflict) c=$C_R ;; *) c=$C_Y ;; esac
    printf '%-30.30s %-8s %s%-17s%s %s\n' "${TITLE[$id]}" "$(part_name "$id")" "$c" "$(state_tag "${PST[$id]}")" "$C_0" "${PINFO[$id]}"
  done
  echo "Part: Desktop = installed first (a usable desktop), Extras = installed after it."
  echo
}

# dialog menu for one conflict: sets RES[id] (replace|keep) and returns 1 when the step must not run
resolve_conflict() {   # 0 = decided (STEP / ACTION / RES set), 1 = Back
  local id=$1 line k l c; local -a opts=()
  while IFS='|' read -r k l; do [[ -n $k ]] && opts+=("$k" "$l"); done <<<"${PCONF[$id]}"
  c=$(ui_menu "Conflict: ${TITLE[$id]%%:*}" "${PINFO[$id]}\n\nWhat should happen?" "Back" "keep" "${opts[@]}") || return 1
  RES[$id]=$c
  if [[ $c == keep && $SOFTKEEP != *" $id "* ]]; then KEPT+=("KEEP  $id (conflict: ${PINFO[$id]}; kept as it is)"); STEP[$id]=off; return 0; fi
  ACTION[$id]=install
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
  # step list -> one menu per conflict; Back on a conflict returns to the step list, Back on the list = quit
  local stage=1 back; local -A SAVED=()
  for id in "${SEL_ORDER[@]}"; do SAVED[$id]=${STEP[$id]}; done
  while (( ! YES )); do
    if (( stage == 1 )); then
      for id in "${SEL_ORDER[@]}"; do STEP[$id]=${SAVED[$id]}; done
      KEPT=(); ACTION=(); RES=(); args=()
      for id in "${SEL_ORDER[@]}"; do
        local st_w det; st_w=$(state_tag "${PST[$id]}"); det=${PINFO[$id]//|/-}
        [[ $det == "$st_w" || $det == "not installed" && $st_w == "not installed" ]] && det=""
        args+=("$id" "${TITLE[$id]//|/-}|$(part_name "$id")|$st_w|$det" "${STEP[$id]}")
      done
      size_prep_steps "${SEL_ORDER[@]}"
      out=$(UI_SIZEFN=step_size UI_SUMFN=steps_sum UI_COLS="Step|Part|Status|Details" ui_check "Existing system: what should run?" \
          "Ticked steps run. Part: Desktop = installed first (a usable desktop), Extras = installed after it.\nStatus: installed (tick it to update or reinstall), not installed / incomplete (ticked: will be installed), update available, CONFLICT (you decide next)." "Quit" "${args[@]}") \
        || { ui_yesno "Quit" "Quit without changing anything?" "Quit" "Back" defaultno && exit 0; continue; }
      for id in "${SEL_ORDER[@]}"; do STEP[$id]=off; done
      while read -r k; do [[ -n $k ]] && STEP[$k]=on; done <<<"$out"
      for id in "${SEL_ORDER[@]}"; do SAVED[$id]=${STEP[$id]}; done   # Back from a conflict shows these ticks again
      stage=2
    fi
    back=0
    for id in "${SEL_ORDER[@]}"; do
      [[ ${STEP[$id]} == on && ${PST[$id]} == conflict ]] || continue
      resolve_conflict "$id" || { back=1; break; }
    done
    (( back )) && { stage=1; continue; }
    break
  done
  for id in "${SEL_ORDER[@]}"; do
    s=${PST[$id]}
    if [[ ${STEP[$id]} != on ]]; then
      if [[ $s == ok && ${PINFO[$id]} =~ not\ (suitable|needed) ]]; then KEPT+=("N/A   $id (${PINFO[$id]})")
      elif [[ $s == ok ]]; then KEPT+=("KEEP  $id (already there: ${PINFO[$id]})"); fi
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
        fi ;;                       # without --yes the conflict menus above decided (ACTION or STEP off)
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
    else pick "Services to enable and start now (nothing is pre-selected)" "$data" SVC "Skip" || STEP[services]=off
    fi
  fi
  # ~/.config/caelestia/hypr-user.lua holds your layouts, monitors and the hooks of other steps (keybind-menu loader,
  # blueman, FlightDeck's dofile): an existing file is only replaced when you say so
  WRITE_HYPR=0
  if [[ ${STEP[caelestia]} == on ]]; then
    if [[ ! -e $HOME/.config/caelestia/hypr-user.lua ]]; then WRITE_HYPR=1
    elif (( ! YES )); then
      out=$(ui_menu "hypr-user.lua" "~/.config/caelestia/hypr-user.lua already exists.\n\nReplacing it drops the lines other steps added (keybind-menu loader, blueman applet, FlightDeck)." "Keep" "keep" \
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
  declare -p STEP ACTION RES GSEL SVC MODELS GPU_VENDOR GPU_LEGACY GPU_CLASS WRITE_HYPR BG MENU_SEL 2>/dev/null > "$PLAN_FILE" || true
}
load_plan() { source "$PLAN_FILE"; }
USE_PLAN=0
if [[ $PHASE == 2 && -f $PLAN_FILE ]]; then load_plan; USE_PLAN=1; echo "Phase 2: using the decisions saved by phase 1."; fi
# where phase 2 runs: this terminal (default) or the background. Asked once, 10 s, no answer = this terminal.
if [[ $PHASE == both && -z $BG ]] && (( ! BACKGROUND )); then
  BG=0
  if (( ! YES )); then
    ui_yesno "Extras" "First the Desktop part: drivers, Caelestia, browser, office, Tailscale, TailRemote.\nThen the Extras: everything else (long downloads and builds).\n\nWhere should the Extras run?\n  This terminal: right after the Desktop part, you see everything (default; chosen in 10 seconds).\n  Background: you keep working; a notification comes when they are done." \
      "This terminal" "Background" "" 10
    [[ $? == 1 ]] && BG=1
  fi
  echo "Phase 2 will run $( (( BG )) && echo "in the background" || echo "in this terminal, right after phase 1")."
fi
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
  # a wizard: Back returns to the previous question (Back on the first one = quit)
  stage=1 dir=1
  while (( stage <= 5 )); do
    case $stage in
      1) if (( ! EXISTING )); then
           size_prep_steps "${ORDER[@]}"
           UI_SIZEFN=step_size UI_SUMFN=steps_sum pick "Post-install steps (the Desktop part runs first, then the Extras)" "$STEP_LIST" STEP "Quit" \
             || { ui_yesno "Quit" "Quit the post-install?" "Quit" "Back" defaultno && exit 0; continue; }
         fi ;;
      2) if [[ ${STEP[gpu]} == on || ${STEP[ollamapkg]} == on ]]; then
           choose_gpu || { stage=1; dir=-1; continue; }
           (( GPU_SKIP )) && { STEP[gpu]=off; STEP[ollamapkg]=off; }
         elif (( dir < 0 )); then stage=1; continue; fi ;;
      3) if [[ ${STEP[services]} == on && ! -f $CHOICES ]]; then   # with the choices file archinstall decided
           pick "Services to enable and start now" "$SVC_LIST" SVC || { stage=2; dir=-1; continue; }
         elif (( dir < 0 )); then stage=2; continue; fi ;;
      4) if [[ ${STEP[caelestia]} == on ]] && (( ! EXISTING )); then
           c=$(ui_menu "hypr-user.lua" "Write ~/.config/caelestia/hypr-user.lua (your keyboard layouts, monitors, workspaces)?\nAn existing file is backed up." "Back" "yes" \
                 yes "Yes, write it" no "No, leave it") || { stage=3; dir=-1; continue; }
           WRITE_HYPR=0; [[ $c == yes ]] && WRITE_HYPR=1
         elif (( dir < 0 )); then stage=3; continue; fi ;;
      5) if [[ ${STEP[ollama]} == on ]]; then
           MODELS=$(ui_input "Ollama models" "Models to pull (space-separated tags), or  auto  = chosen by your graphics memory\n(auto here: $(auto_models | tr '\n' ' '))" "$MODELS") \
             || { stage=4; dir=-1; continue; }
         elif (( dir < 0 )); then stage=4; continue; fi ;;
    esac
    stage=$((stage + 1)); dir=1
  done
fi
# launcher entries: you choose which ones (all missing ones ticked); unticked ones are remembered as declined
if [[ ${STEP[menus]:-off} == on ]] && (( ! YES && ! USE_PLAN )); then
  mapfile -t _miss < <(ALL=1 menu_missing)
  if ((${#_miss[@]})); then
    _args=()
    for _id in "${_miss[@]}"; do
      IFS='|' read -r _ _n _c _ <<<"$(grep "^$_id|" <<<"$MENU_ITEMS")"
      _args+=("$_id" "$_n: $_c" "$(menu_declined "$_id" && echo off || echo on)")
    done
    if _out=$(ui_check "Launcher entries" "These installed tools have no entry in the app launcher yet. Tick the ones you want there.\nUnticked ones are remembered: they no longer mark this step incomplete. Tick \"Launcher entries\" in the step list to see them here again." "Skip" "${_args[@]}"); then
      MENU_SEL=$(tr '\n' ' ' <<<"$_out")
      mkdir -p "${MENU_DECLINED%/*}"
      for _id in "${_miss[@]}"; do
        if [[ " $MENU_SEL " == *" $_id "* ]]; then sed -i "/^$_id\$/d" "$MENU_DECLINED" 2>/dev/null || true
        else menu_declined "$_id" || echo "$_id" >> "$MENU_DECLINED"; fi
      done
      [[ -n ${MENU_SEL// /} ]] || STEP[menus]=off
    else
      STEP[menus]=off                 # Skip: nothing this time, asked again next run
    fi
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
  if [[ ${GPU_CLASS:-} == nvidia || ${GPU_CLASS:-} == nvidia_legacy ]] || [[ -n ${GSEL[nvidia-prime]:-} && ${GSEL[nvidia-prime]} == on ]]; then
    printf 'options nvidia_drm modeset=1 fbdev=1\n' | sudo tee /etc/modprobe.d/nvidia.conf >/dev/null
    echo "NVIDIA: reboot before using the driver (the Hyprland session needs it loaded)."
    [[ -n ${GSEL[nvidia-prime]:-} ]] && echo "Second GPU: start an app on it with  prime-run APP"
  fi
  [[ ${GPU_CLASS:-} == nvidia_nouveau ]] && echo "Older NVIDIA card: nouveau (Mesa) drives it; there is no NVIDIA driver for it on current kernels."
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

step_deferred() {
  # what archinstall left for after the first login (its "defer" option): VMs, Docker, gaming, big GUI tools
  local -a pk=(); local p u g
  mapfile -t pk < <(deferred_pkgs)
  ((${#pk[@]})) || { echo "Nothing was deferred by archinstall."; return 0; }
  yay -S "${YNEED[@]}" "${YAY_OPTS[@]}" "${pk[@]}"
  # the services you chose for them in archinstall could not be enabled then (not installed yet)
  for u in $(sed -n 's/^svc=//p' "$CHOICES"); do
    case $u in docker|libvirtd) systemctl cat "$u" &>/dev/null && svc_run enable "$u" ;; esac
  done
  # and the groups that came with them
  for g in docker libvirt; do getent group "$g" >/dev/null && sudo usermod -aG "$g" "$USER"; done
  echo "Deferred packages installed. Group changes (docker, libvirt) take effect at your next login."
}

step_essentials() {
  # what a desktop needs on day one: web browser, office suite, desktop notifications; less: the pager git,
  # man and systemctl use to show long output (without it "git log" fails with "cannot run less")
  local p
  ensure_qt_backend
  sudo pacman -S --needed --noconfirm firefox $OFFICE_PKGS $EARLY_APPS libnotify xdg-utils less
  for p in firefox $OFFICE_PKGS $EARLY_APPS less; do inst "$p" || { echo "$p was not installed."; exit 1; }; done
}

step_tailremote() {
  # TailRemote (LewisOrton/tailremote): remote desktop in any browser (phone included) over Tailscale. Runs right after
  # the tailscale step: see the helpers above probe_tailremote for what "tailscale serve" needs.
  local pkg aur; pkg=$(tr_pkg || true)
  if [[ -z $pkg ]]; then
    aur=$(tr_aur_pkg) || { echo "No TailRemote package found in the AUR (tried: $TR_AUR_NAMES)."; exit 1; }
    yay -S "${YNEED[@]}" "${YAY_OPTS[@]}" "$aur"
  elif [[ $pkg != "(no package"* ]] && ! yay -Si "$pkg" &>/dev/null && aur=$(tr_aur_pkg); then
    # the installed package left the AUR (tailremote was renamed tailremote-bin): it would never update again
    echo "$pkg is no longer in the AUR: replacing it with $aur (settings and the service stay)."
    sudo pacman -Rdd --noconfirm "$pkg"
    yay -S "${YAY_OPTS[@]}" "$aur"
  elif [[ $pkg != "(no package"* ]] && { [[ ${ACTION[tailremote]:-install} == update ]] || [[ -n $(tr_update_info) ]]; }; then
    echo "Updating $pkg ($(tr_update_info))"; yay -S "${YAY_OPTS[@]}" "$pkg"
    systemctl --user try-restart "$TR_UNIT" 2>/dev/null || true
  else echo "TailRemote is installed ($pkg)."; fi
  tr_installed || { echo "tailremote was not installed."; exit 1; }
  # the host service: a systemd USER unit, so it needs your session (systemctl --user)
  if ! systemctl --user show-environment &>/dev/null; then
    echo "No systemd user session here: log in to Hyprland and run  $SELF_CMD  again, it enables $TR_UNIT then."
    exit 75
  fi
  systemctl --user daemon-reload
  systemctl --user cat $TR_UNIT &>/dev/null || { echo "$TR_UNIT does not exist: the tailremote package did not install it."; exit 1; }
  # screen capture needs the Wayland session in the user manager's environment (normally there already under Hyprland)
  if ! systemctl --user show-environment | grep -q '^WAYLAND_DISPLAY='; then
    echo "   importing WAYLAND_DISPLAY / HYPRLAND_INSTANCE_SIGNATURE into the systemd user environment"
    dbus-update-activation-environment --systemd WAYLAND_DISPLAY XDG_CURRENT_DESKTOP HYPRLAND_INSTANCE_SIGNATURE PATH 2>/dev/null \
      || systemctl --user import-environment WAYLAND_DISPLAY XDG_CURRENT_DESKTOP HYPRLAND_INSTANCE_SIGNATURE PATH 2>/dev/null || true
  fi
  timeout 60 systemctl --user enable $TR_UNIT
  # ufw (only when it is active): let the tailnet in
  if systemctl is-active --quiet ufw 2>/dev/null; then sudo ufw allow in on tailscale0 >/dev/null || echo "   warning: ufw rule for tailscale0 failed"; fi

  if ! ts_logged_in; then
    echo "Tailscale is not logged in yet: TailRemote is installed; it is connected at the end, when you log in."
    exit 76
  fi
  tailremote_link 180
}

tailremote_link() {   # tailremote_link HTTPS_WAIT_S: operator, HTTPS certificates, Serve on :7443 (run in a subshell: it exits)
  local me=${USER:-$(id -un)} dom i tries=$(( ${1:-180} / 10 ))
  ts_operator_ok || { echo "   Tailscale operator -> $me (the host runs as you and calls tailscale serve)"; sudo tailscale set --operator="$me"; }
  dom=$(ts_cert_domain)
  if [[ -z $dom ]]; then
    echo "HTTPS certificates are OFF for your tailnet, so TailRemote cannot publish https://<host>.ts.net:7443."
    echo "  Open  $TS_ADMIN_DNS  (any browser, phone too): enable MagicDNS, then 'Enable HTTPS' under HTTPS Certificates."
    echo "  Waiting up to $(( tries / 6 )) minutes ..."
    [[ -n ${WAYLAND_DISPLAY:-} ]] && command -v xdg-open >/dev/null && { setsid xdg-open "$TS_ADMIN_DNS" &>/dev/null & }
    notify "TailRemote: enable HTTPS in Tailscale" "$TS_ADMIN_DNS : MagicDNS on, then Enable HTTPS" critical
    notify_waiting "Tailscale admin console, DNS page: Enable HTTPS (for TailRemote)" 60
    for i in $(seq 1 "$tries"); do sleep 10; dom=$(ts_cert_domain); [[ -n $dom ]] && break; done
    notify_done
    [[ -n $dom ]] || { echo "HTTPS certificates are still off: you are asked again at the end (or run  $SELF_CMD  again)."; exit 76; }
    echo "   HTTPS certificates are on: $dom"
  fi

  # (re)start the host so it sets up Serve now that everything is in place, then check it
  if ! timeout 60 systemctl --user restart $TR_UNIT; then
    echo "$TR_UNIT did not start. Journal:"; journalctl --user -u $TR_UNIT -n 20 --no-pager 2>&1 | sed 's/^/     /' || true
    exit 1
  fi
  for i in {1..20}; do sleep 2; tr_serve_ok && [[ -z $(tr_net_error) ]] && break; done
  if ! tr_serve_ok || [[ -n $(tr_net_error) ]]; then
    echo "TailRemote is running but Tailscale Serve is not set up. tailremote status:"
    tailremote status 2>&1 | sed 's/^/     /' || true
    echo "   journal of $TR_UNIT:"; journalctl --user -u $TR_UNIT -n 20 --no-pager 2>&1 | sed 's/^/     /' || true
    echo "   test by hand:  tailscale serve --bg --https=7443 http://127.0.0.1:7442   (prints the real error), then"
    echo "                  tailscale serve reset; systemctl --user restart $TR_UNIT"
    exit 1
  fi
  tailremote status 2>/dev/null | grep -E '^(Status|GPU/Enc|Env|Subsystems):' | sed 's/^/   /' || true
  echo "TailRemote ready: https://$dom:7443"
  echo "   phone: Tailscale app on the same tailnet, then open that link (or scan the QR code: run  tailremote)."
  echo "   do not run 'tailremote up' while the service runs (port 7442 is taken: 'Failed to start HTTP server')."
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
  local C=${GPU_CLASS:-}; [[ -n $C ]] || C=$(gpu_class 2>/dev/null || true)
  case $C in radeon_legacy) V=vulkan ;; nvidia_nouveau) V=cpu ;; esac
  [[ $(hybrid_nvidia) == open ]] && V=nvidia
  echo "GPU family: ${V:-unknown} (${C:-?})"
  id ollama &>/dev/null || { echo "No ollama user: run the graphics step first (it installs the Ollama backend)."; exit 1; }
  [[ $V == radeon ]] && ollama_backend_fix
  # the service runs as user "ollama", NOT as you: it needs render+video for /dev/dri (and /dev/kfd on AMD)
  sudo usermod -aG render,video ollama
  sudo mkdir -p /etc/systemd/system/ollama.service.d
  local conf='[Service]\nSupplementaryGroups=render video\n'
  if [[ $V == intel || $V == vulkan ]]; then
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
    cpu)
      echo "This GPU has no compute driver (older NVIDIA on nouveau): Ollama runs on the CPU." ;;
    intel|vulkan)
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
pending = None    # (word, buffer position, time): a "@pick:" answer waits until the menu has finished drawing

def pick(word, text):
    """The keys that choose WORD in the menu printed in TEXT: its number, arrow keys in a list, or the word."""
    m = re.search(r'(\d+)\s*[\)\].:-]?\s*' + re.escape(word) + r'(?![\w-])', text, re.I)
    if m:
        return m.group(1) + "\r"
    if re.search(r'enter a number', text, re.I):
        return "\r"                      # the word is not among the numbers: the default
    lines = [l for l in text.splitlines() if l.strip()]
    opts = [i for i, l in enumerate(lines) if re.search(r'\b(yay|paru|' + re.escape(word) + r')\b', l, re.I)]
    sel = [i for i in opts if re.match(r'\s*([>❯›»●◉*]|\(\*\)|\[x\])', lines[i], re.I)]
    tgt = [i for i in opts if re.search(r'\b' + re.escape(word) + r'\b', lines[i], re.I)]
    if sel and tgt and len(opts) > 1:
        d = opts.index(tgt[-1]) - opts.index(sel[-1])
        return ("\x1b[B" if d > 0 else "\x1b[A") * abs(d) + "\r"
    return word + "\r"

try:
    while True:
        r, _, _ = select.select([fd] + ([0] if watch_stdin else []), [], [], 0.5 if pending else 5)
        if not r and pending and time.time() - pending[2] >= 0.5:
            keys = pick(pending[0], buf[pending[1]:])
            os.write(fd, keys.encode())
            buf = ""
            pending = None
            continue
        if not r and pending:
            continue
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
            if pending:
                pending = (pending[0], pending[1], time.time())
                continue
            while True:
                best = None
                for rx, ans in rules:
                    m = rx.search(buf)
                    if m and (best is None or m.start() < best[0].start()):
                        best = (m, ans)
                if not best:
                    break
                if best[1].startswith("@raw:"):       # keys as they are, no Enter
                    time.sleep(0.5)                     # let the pager start
                    os.write(fd, best[1][5:].encode())
                    buf = buf[best[0].end():]
                    continue
                if best[1].startswith("@pick:"):
                    pending = (best[1][6:], best[0].start(), time.time())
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

paru_noreview() {   # paru (caelestia's AUR helper) would stop at "Proceed to review?" and open every PKGBUILD in less
  local f=$HOME/.config/paru/paru.conf
  mkdir -p "${f%/*}"
  [[ -s $f ]] || printf '[options]\n' > "$f"
  grep -q '^\s*SkipReview' "$f" && return 0
  if grep -q '^\[options\]' "$f"; then sed -i '/^\[options\]/a SkipReview' "$f"; else printf '\n[options]\nSkipReview\n' >> "$f"; fi
  echo "   paru: PKGBUILD review switched off (SkipReview in $f)"
}
step_caelestia() {
  [[ -n ${WAYLAND_DISPLAY:-} ]] || { echo "Run this from a terminal inside the Hyprland session."; exit 1; }
  paru_noreview
  # keep caelestia-cli-git when it is installed (installing the stable one would replace it)
  [[ -n $(cael_cli_pkg) ]] || yay -S "${YNEED[@]}" "${YAY_OPTS[@]}" caelestia-cli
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

  (( ${SYS_UPDATED:-0} )) || sudo pacman -Syu --noconfirm   # keep Qt/quickshell in sync before AUR builds
  caelestia_install_auto

  local H=$HOME/.config/hypr T=$HOME/.local/state/caelestia/dots/hypr
  [[ -d $T ]] || { echo "Missing $T (did caelestia install finish?)"; exit 1; }
  if cael_git; then
    cael_git_setup
  else
    if [[ ( -e $H || -L $H ) && $(readlink -f "$H") != "$(readlink -f "$T")" ]]; then
      mv "$H" "$H.bak.$(date +%s)"
    fi
    [[ -L $H ]] || ln -s "$T" "$H"
    echo "~/.config/hypr -> $T"
  fi
  cael_fix_start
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
  local list; list=$(models)
  echo "Graphics memory: $(( $(vram_mb) / 1024 )) GB, RAM: $(( RAM_MB / 1024 )) GB -> models: ${list:-none (too little memory)}"
  for m in $list; do
    if [[ $m == ifm/k2-horizon* ]] && ! ollama_at_least 0.40.4; then
      echo "   skipping $m: it needs Ollama 0.40.4 or newer (installed: $(ollama --version 2>/dev/null | tail -n1))"; continue
    fi
    ollama pull "$m"; [[ -n $first ]] || first=$m
    if [[ $m == ifm/k2-horizon* ]]; then
      # a copy with a usable context window, and listed in opencode (selectable there with /models)
      printf 'FROM %s\nPARAMETER num_ctx %s\n' "$m" "$(k2_ctx)" > "$RUNDIR/k2.Modelfile"
      ollama create "$K2_NAME" -f "$RUNDIR/k2.Modelfile" && echo "   $K2_NAME: $m with a $(k2_ctx)-token context"
      opencode_add_model "$K2_NAME" "K2-Horizon 3.7B (local, long context)" || true
    fi
  done
  if [[ -n $first ]]; then
    echo "--- loading $first to check GPU use (PROCESSOR column should say GPU)"
    ollama run "$first" "Reply with OK" >/dev/null || true
    ollama ps
    echo "The models were chosen to fit the graphics memory, so they should show 100% GPU (CPU on cards without a compute driver)."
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
  # reload the shell so it picks up the running service
  caelestia_restart || echo "   the shell was not reloaded (outside the Hyprland session, or it kept crashing at startup): run qs -c caelestia kill; qs -c caelestia -n -d"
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
        new = fn(old)
        if not new:                       # nothing left (e.g. no removed apps): no empty "mime=;" line
            if idx is not None:
                del s[1][idx]
            return
        line = mime + '=' + fmt(new)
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
        '[' + n + ']\n' + '\n'.join(l for l in ls if l.strip()) for n, ls in secs
        if any(l.strip() for l in ls)) + '\n'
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
  echo "$n theme folders installed in ~/.config/omarchy/themes (100 themes, 5 variants each)"
}

step_tailscale() {
  # Needs a web browser: "tailscale up" prints a login URL that you open in Firefox (or any browser)
  sudo pacman -S --needed --noconfirm tailscale
  sudo systemctl enable tailscaled   # at every boot, whatever happens below
  # The kernel may have been replaced earlier in this run (pacman -Syu in the caelestia step). The running kernel then
  # has no modules on disk, "tun" cannot load and tailscaled dies at once (start-limit-hit). Only a reboot helps.
  if ! sudo modprobe tun 2>/dev/null && [[ ! -e /dev/net/tun ]]; then
    echo "The tun module cannot be loaded: the running kernel ($(uname -r)) was replaced by an update."
    echo "tailscaled is enabled. Reboot, then run  $SELF_CMD  again: it continues here with the login (tailscale up)."
    exit 75
  fi
  sudo systemctl reset-failed tailscaled 2>/dev/null || true
  sudo systemctl start tailscaled
  local i
  for i in {1..20}; do [[ -S /var/run/tailscale/tailscaled.sock ]] && break; sleep 0.5; done
  if tailscale ip -4 &>/dev/null; then
    echo "Tailscale is already logged in: $(tailscale ip -4 | head -n1)"
  elif ! ts_login 180; then
    echo "Tailscale is NOT logged in yet. The other steps go on; the login is asked again at the end."
    exit 76
  fi
  tailscale ip -4 &>/dev/null || { echo "Tailscale is not logged in."; exit 1; }
  # an earlier login (or one made by hand) may lack --operator: TailRemote's host needs it for "tailscale serve"
  ts_operator_ok || sudo tailscale set --operator="${USER:-$(id -un)}"
  [[ -n $(ts_cert_domain) ]] || echo "   note: HTTPS certificates are off ($TS_ADMIN_DNS); the tailremote step needs them on."
  # TailRemote already installed (earlier run): restart its host so it retries Serve with the new login
  if tr_installed && systemctl --user is-active --quiet $TR_UNIT 2>/dev/null; then
    systemctl --user restart $TR_UNIT || true
  fi
  echo "Tailscale up: $(tailscale ip -4 | head -n1)"
}

step_mpv() {
  local conf=$HOME/.config/mpv/mpv.conf o api=vulkan ctx=waylandvk
  sudo pacman -S --needed --noconfirm mpv vulkan-tools
  # gpu-api=vulkan needs a real Vulkan GPU: older cards (nouveau before Kepler, GMA, pre-GCN Radeon) only have
  # OpenGL, and the software Vulkan (lavapipe) would play badly. Those get OpenGL so videos still play.
  if ! vulkaninfo --summary 2>/dev/null | grep -Eq 'deviceType *= *PHYSICAL_DEVICE_TYPE_(DISCRETE|INTEGRATED)_GPU'; then
    api=opengl ctx=wayland
    echo "   no hardware Vulkan on this GPU: mpv uses OpenGL (gpu-api=opengl, gpu-context=wayland)"
  fi
  mkdir -p "${conf%/*}"; touch "$conf"
  # set these keys, keep everything else in the file (a key that is already there is replaced, not duplicated)
  local kv k
  for kv in "vo=gpu-next" "gpu-api=$api" "gpu-context=$ctx" "hwdec=auto-safe" \
            "target-colorspace-hint=yes" "target-colorspace-hint-mode=source"; do
    k=${kv%%=*}
    if grep -q "^$k=" "$conf"; then sed -i "s|^$k=.*|$kv|" "$conf"; else echo "$kv" >> "$conf"; fi
  done
  echo "mpv.conf:"; sed 's/^/   /' "$conf"
  # mpv opens videos from cosmic-files and Thunar (and xdg-open): every video type mpv declares in its desktop
  # file is pinned to mpv.desktop in all mimeapps lists those file managers read (see mimeapps_pin)
  local de=/usr/share/applications/mpv.desktop m n=0
  [[ -f $de ]] || { echo "mpv.desktop not found: no file associations."; exit 1; }
  for m in $(sed -n 's/^MimeType=//p' "$de" | tr ';' '\n' | grep '^video/'); do
    mimeapps_pin "$m" mpv.desktop "" >/dev/null; n=$((n + 1))
  done
  update-desktop-database "${XDG_DATA_HOME:-$HOME/.local/share}/applications" 2>/dev/null || true
  echo "mpv is the default for $n video types (cosmic-files, Thunar, xdg-open)"
  [[ $(xdg-mime query default video/mp4 2>/dev/null) == mpv.desktop ]] || echo "   warning: xdg-mime still reports $(xdg-mime query default video/mp4 2>/dev/null) for video/mp4"
  # HDR monitors: 10-bit output in Hyprland (only those whose EDID says HDR10)
  local f=$HOME/.config/caelestia/hypr-user.lua hdr
  hdr=$(hdr_outputs || true)
  if [[ -z $hdr ]]; then echo "No connected monitor announces HDR: monitor settings unchanged."; return 0; fi
  [[ -f $f ]] || { echo "HDR monitors: $hdr, but there is no Caelestia hypr-user.lua to put the setting in."; return 0; }
  for o in $hdr; do
    case $(hdr_line_state "$f" "$o") in
      ten)   echo "   $o: already 10-bit"; continue ;;
      single)
        # your own one-line hl.monitor for it: add bitdepth = 10 (or change the value), keep everything else
        [[ -f $f.before-hdr ]] || cp "$f" "$f.before-hdr"
        sed -i -E "/^[[:space:]]*--/! { /output = \"$o\"/ {
          /bitdepth *= *[0-9]+/ s/bitdepth *= *[0-9]+/bitdepth = 10/
          /bitdepth/! s/[[:space:]]*\}[[:space:]]*\)/, bitdepth = 10 })/
        } }" "$f"
        echo "   $o: bitdepth = 10 added to your own hl.monitor line (backup: ${f##*/}.before-hdr)"
        continue ;;
      other)
        echo "   $o is HDR: its hl.monitor is spread over several lines; add  bitdepth = 10  there yourself (not changed)"
        continue ;;
    esac
    hypr_user_add "-- hdr: $o" <<LUA
-- hdr: $o announces HDR10: 10-bit output
hl.monitor({ output = "$o", mode = "preferred", position = "auto", scale = 1, bitdepth = 10 })
LUA
    echo "   $o: HDR monitor, 10-bit output added to hypr-user.lua"
  done
  command -v hyprctl >/dev/null && [[ -n ${HYPRLAND_INSTANCE_SIGNATURE:-} ]] && hyprctl reload >/dev/null 2>&1 || true
}

step_menus() {
  local id name com icon term cmd prog n=0 b=$HOME/.local/bin
  mkdir -p "$APPS_DIR" "$b"
  # archpost-term CMD...: a terminal window for a terminal program; on an error the window stays open to read it
  cat > "$b/archpost-term" <<'TERM'
#!/bin/bash
# archpost-term CMD...: run a terminal program in a new terminal window (used by launcher entries)
set -u
run=(bash -c '"$@"; rc=$?; if (( rc )); then echo; read -rp "Exit code $rc. Press Enter to close. " _; fi' archpost-term "$@")
for t in kitty foot ghostty alacritty wezterm konsole xterm; do command -v "$t" >/dev/null && break; t=""; done
case $t in
  kitty|foot) exec "$t" "${run[@]}" ;;
  wezterm)    exec wezterm start -- "${run[@]}" ;;
  "")         notify-send "archpost-term" "No terminal found (kitty, foot, alacritty ...)"; exit 1 ;;
  *)          exec "$t" -e "${run[@]}" ;;
esac
TERM
  # small helpers behind some entries
  cat > "$b/ollama-chat" <<'OC'
#!/bin/bash
# ollama-chat: chat in the terminal with the best local model there is (K2-Horizon, else the first one listed)
m=$(ollama list 2>/dev/null | awk 'NR>1{print $1}' | grep -m1 '^k2-horizon-long' || true)
[[ -n $m ]] || m=$(ollama list 2>/dev/null | awk 'NR>1 && $1 !~ /^opencode-helper/{print $1; exit}')
[[ -n $m ]] || { echo "No Ollama model is installed (archpost.sh: the ollama step)."; exit 1; }
echo "Model: $m   (/bye quits)"; exec ollama run "$m"
OC
  printf '#!/bin/bash\n# open-webui: Open WebUI (Docker) in the browser\nexec xdg-open http://localhost:8080\n' > "$b/open-webui"
  printf '#!/bin/bash\n# portainer: Portainer (Docker) in the browser\nexec xdg-open https://localhost:9443\n' > "$b/portainer"
  printf '#!/bin/bash\n# llm-web-chat: the web chat from ~/llm\ncd "$HOME/llm" && exec python chat_web.py "$@"\n' > "$b/llm-web-chat"
  cat > "$b/gliff-connect" <<'GC'
#!/bin/bash
# gliff-connect: asks for user@host, then starts gliff (remote Hyprland desktop over SSH)
h=$(zenity --entry --title="gliff" --text="Connect to (user@host):" 2>/dev/null) || exit 0
[[ -n $h ]] && exec gliff "$h"
GC
  chmod +x "$b/archpost-term" "$b/ollama-chat" "$b/open-webui" "$b/portainer" "$b/llm-web-chat" "$b/gliff-connect"
  # an opencode installed by its own script lives in ~/.opencode/bin
  if [[ -x $HOME/.opencode/bin/opencode ]] && ! has_cmd opencode; then ln -sf "$HOME/.opencode/bin/opencode" "$b/opencode"; fi
  while IFS='|' read -r id name com icon term cmd; do
    [[ -n $id ]] || continue; prog=${cmd%% *}
    menu_target_ok "$id" "$prog" || continue
    # only the entries chosen in the question (an existing entry of ours is kept up to date)
    if [[ ! -f $APPS_DIR/archpost-$id.desktop ]]; then
      if [[ -n $MENU_SEL ]]; then [[ " $MENU_SEL " == *" $id "* ]] || continue
      else menu_declined "$id" && continue; fi
    fi
    if [[ ! -f $APPS_DIR/archpost-$id.desktop ]] && menu_has_entry "$prog"; then echo "   $name: has its own entry"; continue; fi
    local ex=$b/$cmd; [[ -x $b/$prog ]] || ex=$cmd
    (( term )) && ex="$b/archpost-term $ex"
    local body f=$APPS_DIR/archpost-$id.desktop
    body=$(printf '[Desktop Entry]\nType=Application\nName=%s\nComment=%s\nExec=%s\nIcon=%s\nTerminal=false\nCategories=Utility;' \
      "$name" "$com" "$ex" "$icon")
    [[ -f $f && $(<"$f") == "$body" ]] && continue          # unchanged: nothing to do
    printf '%s\n' "$body" > "$f"
    echo "   $name: launcher entry added"; n=$((n + 1))
  done <<<"$MENU_ITEMS"
  update-desktop-database "$APPS_DIR" 2>/dev/null || true
  # Caelestia reads the entries when the shell starts: reload it so they show up now
  (( n )) && { caelestia_restart || true; }
  echo "$n launcher entries added (type their name in the Caelestia launcher)."
}

step_carbonyl() {
  # Carbonyl (github.com/fathyb/carbonyl): Chromium rendered in the terminal, video and audio included. Run from its
  # Docker image, so no Chromium libraries on the host. The command  carbonyl URL  wraps the docker run.
  command -v docker >/dev/null || { echo "Docker is not installed (archinstall's virtualisation packages / the deferred step)."; exit 1; }
  systemctl is-active --quiet docker || sudo systemctl enable --now docker
  sudo docker pull "$CARBONYL_IMAGE"
  mkdir -p "$HOME/.local/bin"
  cat > "$HOME/.local/bin/carbonyl" <<'CB'
#!/bin/bash
# carbonyl [URL]: Chromium in the terminal (Docker image fathyb/carbonyl). Ctrl+C quits.
# Without docker group rights yet (they come with the next login), it falls back to sudo.
d=(docker); docker info >/dev/null 2>&1 || d=(sudo docker)
exec "${d[@]}" run --rm -ti fathyb/carbonyl "${@:-https://duckduckgo.com}"
CB
  chmod +x "$HOME/.local/bin/carbonyl"
  echo "Carbonyl ready: run  carbonyl https://youtube.com  in a terminal (a bigger terminal window = a sharper picture)."
}

step_pcaliases() {
  local n c
  command -v fish >/dev/null || { echo "fish is not installed: skipped (these are fish aliases)."; return 0; }
  command -v qs >/dev/null || echo "   note: quickshell (qs) is missing; the aliases work once the Caelestia shell is installed"
  while IFS='|' read -r n c; do
    fish -c "alias -s $n 'env WAYLAND_DISPLAY=wayland-1 $c'" >/dev/null
    echo "   $n -> env WAYLAND_DISPLAY=wayland-1 $c"
  done <<<"$PC_ALIASES"
  echo "Screen lock commands ready: pcstatus (locked? true/false), pclock, pcunlock; over SSH:  ssh ${HOSTNAME:-$(uname -n)} pclock"   # no hostname(1): it is in inetutils, not installed by default
}

step_waydroid() {
  # Waydroid: Android in a Hyprland window. Hyprland is the Wayland compositor, so no Weston (and no
  # WAYLAND_DISPLAY=waydroid-0 trick from X11 guides).
  # 1. the kernel needs binder (Arch kernels: the Rust driver, CONFIG_ANDROID_BINDER_IPC_RUST)
  if ! grep -q binder /proc/filesystems; then
    echo "This kernel has no binder driver, which Waydroid needs. Fix: install linux-zen + linux-zen-headers and"
    echo "boot it, or binder_linux-dkms (AUR) with your kernel's -headers package; then run  $SELF_CMD  again."
    exit 1
  fi
  # an upgraded kernel without a reboot: its modules are gone, nftables cannot load (Waydroid's network fails)
  [[ -d /usr/lib/modules/$(uname -r) ]] || { echo "The kernel was updated: reboot, then run  $SELF_CMD  again."; exit 75; }
  # 2. packages: dnsmasq + nftables for its network, pyclip for the shared clipboard, kernel-modules-hook so a
  #    later kernel update without a reboot does not break it again
  yay -S "${YNEED[@]}" "${YAY_OPTS[@]}" waydroid dnsmasq nftables python-pyclip kernel-modules-hook
  if systemctl cat linux-modules-cleanup.service &>/dev/null; then sudo systemctl enable linux-modules-cleanup.service || true; fi
  # nftables modules at every boot (Waydroid's network script needs them)
  printf 'nf_tables\nnft_chain_nat\nnft_masq\nnf_nat\nnft_ct\n' | sudo tee /etc/modules-load.d/waydroid.conf >/dev/null
  sudo modprobe -a nf_tables nft_chain_nat nft_masq nf_nat nft_ct 2>/dev/null || true
  # Waydroid starts its own dnsmasq: a system-wide one on port 53/67 would block it
  if systemctl is-active --quiet dnsmasq; then
    echo "   note: the dnsmasq service is running; if Android gets no network:  sudo systemctl disable --now dnsmasq"
  fi
  # ufw (only when active): DNS + DHCP for the container, and forwarding
  if systemctl is-active --quiet ufw 2>/dev/null; then
    sudo ufw allow 53 >/dev/null; sudo ufw allow 67 >/dev/null; sudo ufw default allow FORWARD >/dev/null
  fi
  # Docker sets the iptables FORWARD policy to DROP when it starts, which silently drops Android's traffic on the
  # waydroid0 bridge. Accept that bridge in Docker's DOCKER-USER chain (meant for exactly this), every time the
  # container service starts (after Docker, so the chain exists). Without Docker the lines do nothing.
  if command -v dockerd >/dev/null || systemctl cat docker.service &>/dev/null; then
    sudo mkdir -p /etc/systemd/system/waydroid-container.service.d
    sudo tee /etc/systemd/system/waydroid-container.service.d/docker-forward.conf >/dev/null <<'DROPIN'
# archpost: let Android's network through Docker's FORWARD drop policy
[Unit]
After=docker.service

[Service]
ExecStartPost=-/bin/sh -c 'for d in -i -o; do iptables -C DOCKER-USER $d waydroid0 -j ACCEPT 2>/dev/null || iptables -I DOCKER-USER $d waydroid0 -j ACCEPT; done'
DROPIN
    sudo systemctl daemon-reload
    echo "   Docker found: Android's bridge (waydroid0) is accepted in Docker's DOCKER-USER chain"
  fi
  # 3. the container service (the package does not start it on Arch)
  sudo systemctl enable --now waydroid-container
  # 4. Android with Google apps (about 1 GB); skipped when the images are already there
  if [[ ! -f /var/lib/waydroid/images/system.img ]]; then
    echo "Downloading Android (system + vendor images with Google apps, about 1 GB) ..."
    sudo waydroid init -s GAPPS -f
  else
    echo "Android images already present (sudo waydroid init -s GAPPS -f  downloads them again)."
  fi
  # 5. Hyprland: Android opens as a centred floating window (before the keybind-menu loader line)
  hypr_user_add "-- waydroid window" <<'LUA' || echo "   (no Caelestia hypr-user.lua: the window rule was not added)"
-- waydroid window: Android floats, centred, 1280x800
hl.window_rule({
    name = "waydroid",
    match = { class = "^(Waydroid)$" },
    float = true,
    size = { 1280, 800 },
    center = true,
})
LUA
  # 6. one click from the Caelestia app menu: a launcher that starts the session in the background, waits until
  #    Android is ready, then opens the window (no terminals). It replaces the package's "Waydroid" menu entry.
  mkdir -p "$HOME/.local/bin" "$HOME/.local/share/applications"
  cat > "$HOME/.local/bin/waydroid-launch" <<'WL'
#!/bin/bash
# waydroid-launch [PACKAGE]: start Android from the app menu. Starts the session in the background if needed,
# waits until Android is ready, then opens the full UI (or one app: waydroid-launch com.android.settings).
set -u
log=${XDG_RUNTIME_DIR:-/tmp}/waydroid-session.log
note() { command -v notify-send >/dev/null && notify-send -a Waydroid -i waydroid "Waydroid" "$1"; return 0; }
session_up() { waydroid status 2>/dev/null | grep -Eq 'Session:[[:space:]]*RUNNING'; }
if ! systemctl is-active --quiet waydroid-container; then
  note "The Waydroid service is not running. In a terminal: sudo systemctl enable --now waydroid-container"
  exit 1
fi
if ! session_up; then
  note "Starting Android, the window opens in a moment ..."
  : > "$log"
  setsid -f waydroid session start >>"$log" 2>&1 </dev/null
  for _ in $(seq 1 90); do
    grep -q 'is ready' "$log" 2>/dev/null && break
    grep -qiE 'error|failed' "$log" 2>/dev/null && { note "Android did not start: see $log"; exit 1; }
    sleep 1
  done
fi
if [[ -n ${1:-} ]]; then exec waydroid app launch "$1"; else exec waydroid show-full-ui; fi
WL
  chmod +x "$HOME/.local/bin/waydroid-launch"
  # same file name as the package's entry, so the menu shows one "Waydroid" that uses the launcher
  local de=Waydroid.desktop; [[ -f /usr/share/applications/waydroid.desktop ]] && de=waydroid.desktop
  cat > "$HOME/.local/share/applications/$de" <<DESK
[Desktop Entry]
Type=Application
Name=Waydroid
GenericName=Android
Comment=Android apps in a window
Exec=$HOME/.local/bin/waydroid-launch
Icon=waydroid
Categories=X-WayDroid-App;System;Emulator;
Keywords=android;apps;play store;
DESK
  # "Waydroid stop": stops Android from the menu (frees its memory). Named so that typing "waydroid" in the menu
  # search lists it right after the start entry, and typing "stop" does not hit it by accident.
  cat > "$HOME/.local/bin/waydroid-stop" <<'WS'
#!/bin/bash
# waydroid-stop: stop the Android session (the container service keeps running, so the next start is quick)
note() { command -v notify-send >/dev/null && notify-send -a Waydroid -i waydroid "Waydroid" "$1"; return 0; }
if ! waydroid status 2>/dev/null | grep -Eq 'Session:[[:space:]]*RUNNING'; then note "Android is not running."; exit 0; fi
if waydroid session stop >/dev/null 2>&1; then note "Android stopped, its memory is free again."
else note "Android did not stop. In a terminal: waydroid session stop"; exit 1; fi
WS
  chmod +x "$HOME/.local/bin/waydroid-stop"
  rm -f "$HOME/.local/share/applications/waydroid-android-stop.desktop"    # the earlier "Android stop" entry
  cat > "$HOME/.local/share/applications/waydroid-stop.desktop" <<DESK
[Desktop Entry]
Type=Application
Name=Waydroid stop
Comment=Stop Android (Waydroid) and free its memory
Exec=$HOME/.local/bin/waydroid-stop
Icon=waydroid
Categories=System;
Keywords=waydroid;android;
DESK
  update-desktop-database "$HOME/.local/share/applications" 2>/dev/null || true
  sudo systemctl restart waydroid-container
  echo "Waydroid ready. Caelestia app menu: \"Waydroid\" starts Android, \"Waydroid stop\" stops it (waydroid-launch / waydroid-stop)."
  echo "   The first start shows the Android setup screens."
  echo "   Play Store says 'not Play Protect certified': see the Waydroid section of the README."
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

step_refind() {
  refind_present || { echo "No rEFInd boot entry on this PC: nothing to do."; exit 0; }
  local o i; o=$(grub_cfg_opts kernel); i=$(grub_cfg_opts initrd)
  [[ $o == *root=* ]] || { echo "No kernel options found in /boot/grub/grub.cfg (run: sudo grub-mkconfig -o /boot/grub/grub.cfg)."; exit 1; }
  [[ -f /boot/refind_linux.conf ]] && sudo cp /boot/refind_linux.conf "/boot/refind_linux.conf.bak.$(date +%s)"
  printf '"Arch Linux"            "%s %s"\n"Arch Linux (fallback)" "%s %s"\n' "$o" "$i" "$o" "${i/initramfs-linux.img/initramfs-linux-fallback.img}" \
    | sudo tee /boot/refind_linux.conf >/dev/null
  echo "/boot/refind_linux.conf written: $o $i"
  echo "rEFInd's entry for Arch's kernel now boots like GRUB does."
}

# ── on-demand local models (llama.cpp user services: dory, qwen4u). Each one gets "NAME" / "NAME stop" launcher
# entries; starting one first frees the graphics memory: the other model services stop, Ollama unloads its models.
LOCAL_MODEL_UNITS="dory qwen4u"
model_launchers() {   # model_launchers ID UNIT PORT "Name" "Comment" "first-start note"
  local id=$1 unit=$2 port=$3 name=$4 com=$5 note=$6
  mkdir -p "$HOME/.local/bin" "$APPS_DIR"
  cat > "$HOME/.local/bin/$id-chat" <<CHAT
#!/bin/bash
# $id-chat: free the graphics memory, start the $unit service (if needed), open its chat page. Stop: $id-stop
url=http://127.0.0.1:$port
for u in $LOCAL_MODEL_UNITS; do [[ \$u == $unit ]] || systemctl --user stop "\$u" 2>/dev/null; done
command -v ollama >/dev/null && ollama ps 2>/dev/null | awk 'NR>1 {print \$1}' | xargs -r -n1 ollama stop 2>/dev/null
systemctl --user start $unit
for i in \$(seq 900); do
  curl -sf "\$url/health" >/dev/null && exec xdg-open "\$url"
  (( i == 3 )) && notify-send -a "$name" "$name" "Starting... ($note)" 2>/dev/null
  systemctl --user is-failed --quiet $unit && { notify-send -u critical -a "$name" "$name failed to start" "journalctl --user -u $unit" 2>/dev/null; exit 1; }
  sleep 2
done
notify-send -u critical -a "$name" "$name is not ready after 30 minutes" "journalctl --user -u $unit" 2>/dev/null; exit 1
CHAT
  cat > "$HOME/.local/bin/$id-stop" <<STOP
#!/bin/bash
# $id-stop: stop the $unit service and free its graphics memory
systemctl --user stop $unit && notify-send -a "$name" "$name stopped" "Graphics memory is free again" 2>/dev/null
STOP
  chmod +x "$HOME/.local/bin/$id-chat" "$HOME/.local/bin/$id-stop"
  printf '[Desktop Entry]\nType=Application\nName=%s\nComment=%s\nExec=%s\nIcon=applications-internet\nTerminal=false\nCategories=Utility;\n' \
    "$name" "$com" "$HOME/.local/bin/$id-chat" > "$APPS_DIR/archpost-$id.desktop"
  printf '[Desktop Entry]\nType=Application\nName=%s stop\nComment=Stop %s and free its graphics memory\nExec=%s\nIcon=process-stop\nTerminal=false\nCategories=Utility;\n' \
    "${name%% *}" "$name" "$HOME/.local/bin/$id-stop" > "$APPS_DIR/archpost-$id-stop.desktop"
}
model_first_start() {   # model_first_start UNIT PORT "Name" MINUTES 'question' REGEX: start once, test, stop again
  local unit=$1 port=$2 name=$3 max=$(( $4 * 12 )) q=$5 want=$6 i up=0 was=0 ans u
  if ss -ltnH "sport = :$port" 2>/dev/null | grep -q . && ! systemctl --user is-active --quiet "$unit"; then
    echo "Port $port is used by another program: $name is installed but not tested."
    echo "   Free the port (ss -ltnp | grep :$port) or change --port in ~/.config/systemd/user/$unit.service."
    exit 1
  fi
  systemctl --user is-active --quiet "$unit" && was=1
  for u in $LOCAL_MODEL_UNITS; do [[ $u == "$unit" ]] || systemctl --user stop "$u" 2>/dev/null || true; done
  if command -v ollama >/dev/null; then ollama ps 2>/dev/null | awk 'NR>1 {print $1}' | xargs -r -n1 ollama stop 2>/dev/null || true; fi
  systemctl --user restart "$unit"
  echo "   starting $name ..."
  for (( i = 1; i <= max; i++ )); do
    curl -sf "http://127.0.0.1:$port/health" >/dev/null && { up=1; break; }
    systemctl --user is-failed --quiet "$unit" && break
    (( i % 12 == 0 )) && echo "   still starting ($(( i / 12 )) min)"
    sleep 5
  done
  if (( ! up )); then
    echo "$name did not start. Its log:"; journalctl --user -u "$unit" -n 25 --no-pager 2>&1 | sed 's/^/   /' || true
    systemctl --user stop "$unit" || true; exit 1
  fi
  ans=$(curl -sf "http://127.0.0.1:$port/v1/chat/completions" -H 'Content-Type: application/json' \
        -d "{\"max_tokens\":300,\"messages\":[{\"role\":\"user\",\"content\":\"$q\"}]}" 2>/dev/null || true)
  if grep -qE "\"content\":\"[^\"]*$want" <<<"$ans"; then echo "   test question answered correctly"
  else echo "   warning: unexpected test answer: ${ans:0:200}"; fi
  (( was )) || systemctl --user stop "$unit"
}

step_dory() {
  local b t q ctx bin jobs dir ngl=""
  b=$(dory_backend); read -r q ctx <<<"$(dory_opts "$b")"; bin=$(dory_bin "$b")
  echo "Dory 2.0: building llama.cpp for ${b/rocm:/ROCm }, model $q, context $ctx"
  [[ $b == cpu ]] && echo "   (no ROCm-capable AMD GPU or CUDA found: CPU build. Slower, but it works.)"
  # packages: only the missing ones (no -y: the system was updated at the start, a partial upgrade is never done here)
  local -a need=(base-devel git cmake openssl curl)
  [[ $b == rocm:* ]] && need+=(rocminfo hip-runtime-amd rocblas hipblas rocsolver)
  local miss; miss=$(pacman -T "${need[@]}" 2>/dev/null || true)
  [[ -n $miss ]] && sudo pacman -S --needed --noconfirm $miss
  [[ $b == rocm:* ]] && { t=$(amd_gfx_target); b="rocm:$t"; }      # rocminfo may only now be installed
  # source: the pinned commit of the branch with Dory support
  if [[ -e $DORY_DIR && ! -d $DORY_DIR/.git ]]; then
    echo "   $DORY_DIR exists but is not a git checkout: moved to $DORY_DIR.bak.$(date +%s)"; mv "$DORY_DIR" "$DORY_DIR.bak.$(date +%s)"
  fi
  if [[ ! -d $DORY_DIR/.git ]]; then git clone --branch "$DORY_BRANCH" "$DORY_REPO" "$DORY_DIR"
  elif [[ $(git -C "$DORY_DIR" rev-parse HEAD) != "$DORY_COMMIT" ]]; then git -C "$DORY_DIR" fetch origin "$DORY_BRANCH"; fi
  git -C "$DORY_DIR" -c advice.detachedHead=false checkout --detach "$DORY_COMMIT"
  # build (skipped when the same commit is already built for the same backend)
  if [[ -x $bin && $(cat "$DORY_DIR/.archpost-build" 2>/dev/null) == "$DORY_COMMIT $b" ]]; then
    echo "   already built: $bin"
  else
    jobs=$(( RAM_MB / 1536 )); (( jobs < 1 )) && jobs=1; (( jobs > $(nproc) )) && jobs=$(nproc)
    dir=${bin%/bin/llama-server}
    rm -rf "$dir"                               # a build from another ROCm version or backend breaks on reuse
    case $b in
      rocm:*) HIPCXX=/opt/rocm/lib/llvm/bin/clang HIP_PATH=/opt/rocm cmake -S "$DORY_DIR" -B "$dir" -DGGML_HIP=ON -DGPU_TARGETS="${b#rocm:}" -DCMAKE_BUILD_TYPE=Release ;;
      cuda)   PATH=/opt/cuda/bin:$PATH cmake -S "$DORY_DIR" -B "$dir" -DGGML_CUDA=ON -DCMAKE_BUILD_TYPE=Release ;;
      *)      cmake -S "$DORY_DIR" -B "$dir" -DCMAKE_BUILD_TYPE=Release ;;
    esac
    echo "   building with $jobs jobs (about 5 minutes on an 8-core CPU; 'loop not unrolled' warnings are harmless)"
    cmake --build "$dir" --target llama-server --parallel "$jobs"
    [[ -x $bin ]] || { echo "llama-server was not built."; exit 1; }
    echo "$DORY_COMMIT $b" > "$DORY_DIR/.archpost-build"
  fi
  "$bin" --list-devices 2>&1 | sed 's/^/   /' || true
  [[ $b == cpu ]] || ngl="-ngl 999"
  # user service: started on demand only (not at login), so it never takes graphics memory from Ollama unasked
  mkdir -p "${DORY_UNIT%/*}" "$HOME/.local/bin" "$APPS_DIR"
  cat > "$DORY_UNIT" <<UNIT
[Unit]
Description=Dory 2.0 local model (llama.cpp, port $DORY_PORT)

[Service]
WorkingDirectory=$DORY_DIR
ExecStart=$bin -hf $DORY_HF:$q --host 127.0.0.1 --port $DORY_PORT --alias dory2 --jinja --reasoning off -fa on $ngl -c $ctx -np 1 -b 512 -ub 512 --no-context-shift --temp 1.0 --top-p 0.95 --top-k 0 --min-p 0 --override-kv dory2.num_loops=int:2
Restart=on-failure
RestartSec=5
TimeoutStartSec=infinity
UNIT
  systemctl --user daemon-reload
  model_launchers dory dory "$DORY_PORT" "Dory 2" "Local Dory 2.0 AI model in the browser (llama.cpp)" "the first start downloads the model, a few GB"
  # first start: downloads the model (a few GB), then one test question; stopped again afterwards
  echo "   the first start downloads $DORY_HF:$q (about 3-5 GB, up to 30 minutes)"
  model_first_start dory "$DORY_PORT" "Dory 2" 30 'A train covers 180 km in 2.5 hours. What is its average speed?' '72'
  echo "Dory 2 ready: launcher entry \"Dory 2\" (or dory-chat) starts it and opens http://localhost:$DORY_PORT; \"Dory stop\" (dory-stop) frees the graphics memory."
}

step_qwen4u() {
  local p q off ctx free model aur n
  p=$(qwenu_plan); IFS='|' read -r q off ctx <<<"$p"; q=${q%% *}
  if [[ $q == no ]]; then echo "Uncensored Qwen 4 skipped: it ${p#no }."; exit 0; fi
  echo "Uncensored Qwen 4 (Qwen4-35B-A3B Unbound): model $q, ${off:-everything on the GPU}, context $ctx, port $QWENU_PORT"
  free=$(df --output=avail -BG "$HOME" | tail -n1 | tr -dc 0-9)
  if [[ ! -s $QWENU_DIR/.archpost-verified ]] && (( free < 50 )); then
    echo "Only $free GB free in your home: the model needs about 32 GB, aim for 50 GB free."; exit 1
  fi
  aur=$(qwenu_aur_llama)
  if [[ -n $aur ]]; then
    [[ ${RES[qwen4u]:-} == replace ]] || { echo "AUR llama.cpp package installed ($aur): skipped (it clashes with Arch's llama-cpp)."; exit 0; }
    echo "Removing the AUR package: $aur"; sudo pacman -Rdd --noconfirm $aur
  fi
  # Arch's own llama.cpp with the Vulkan backend (works on AMD, NVIDIA and Intel); hf = the Hugging Face downloader
  local miss; miss=$(pacman -T llama-cpp ggml-vulkan python-huggingface-hub 2>/dev/null || true)
  [[ -n $miss ]] && sudo pacman -S --needed --noconfirm $miss
  llama-server --list-devices 2>&1 | sed 's/^/   /' || true
  llama-server --list-devices 2>&1 | grep -q '^ *Vulkan0' || echo "   warning: no Vulkan GPU found by llama.cpp: it will be very slow (reboot if Mesa or the kernel was just updated)"
  # download (resumes: an interrupted run continues), then the checksums in a separate download: named together
  # with --include, the model files would be skipped
  mkdir -p "$QWENU_DIR"
  if [[ $(cat "$QWENU_DIR/.archpost-verified" 2>/dev/null) != "$q" ]]; then
    for n in 1 2; do
      echo "   downloading $q from $QWENU_REPO (about 25-32 GB; the HF_TOKEN warning can be ignored)"
      for _ in 1 2 3; do hf download "$QWENU_REPO" --include "$q/*.gguf" --local-dir "$QWENU_DIR" && break; sleep 10; done
      hf download "$QWENU_REPO" SHA256SUMS.txt --local-dir "$QWENU_DIR"
      grep -q "$q/" "$QWENU_DIR/SHA256SUMS.txt" || { echo "SHA256SUMS.txt lists no $q files: check $QWENU_REPO"; exit 1; }
      echo "   checking the files (sha256)"
      local bad; bad=$(cd "$QWENU_DIR" && grep "$q/" SHA256SUMS.txt | sha256sum -c 2>/dev/null | awk -F': ' '$2 != "OK" {print $1}' || true)
      [[ -z $bad ]] && { echo "$q" > "$QWENU_DIR/.archpost-verified"; break; }
      echo "   damaged: $bad"
      (( n == 2 )) && { echo "The files are still damaged after a second download."; exit 1; }
      (cd "$QWENU_DIR" && rm -f -- $bad)
    done
  else
    echo "   $q already downloaded and verified"
  fi
  model=$(qwenu_model "$q"); [[ -n $model ]] || { echo "No $q model file in $QWENU_DIR/$q."; exit 1; }
  # web search: llama-server loads MCP servers itself (--mcp-servers-config, Cursor format), so Llama Chat offers
  # them with no setup in the page. DuckDuckGo search + page fetching (nickclyde/duckduckgo-mcp-server, run by uvx,
  # no API key). Not llama.cpp's own --tools: those are file and shell tools, not web search.
  local mcp=""
  if llama-server --help 2>/dev/null | grep -q -- '--mcp-servers-config'; then
    inst uv || sudo pacman -S --needed --noconfirm uv
    mkdir -p "${QWENU_MCP%/*}"
    printf '{\n  "mcpServers": {\n    "ddg-search": { "command": "uvx", "args": ["duckduckgo-mcp-server"] }\n  }\n}\n' > "$QWENU_MCP"
    echo "   web search: DuckDuckGo tool server ($QWENU_MCP); fetching it once with uvx"
    timeout 180 uvx duckduckgo-mcp-server --help </dev/null >/dev/null 2>&1 || echo "   warning: uvx could not fetch duckduckgo-mcp-server now (it retries when the model starts)"
    mcp="--mcp-servers-config $QWENU_MCP"
  else
    echo "   web search skipped: this llama.cpp has no --mcp-servers-config (update the system, then run this step again)"
  fi
  local args="-m $model --jinja -ngl 99 -ot per_layer_token_embd=CPU $off -fa on -c $ctx -ctk q8_0 -ctv q8_0 --parallel 1 --temp 0.7 --top-p 0.95 --top-k 20 --repeat-penalty 1.0 --reasoning off --host 127.0.0.1 --port $QWENU_PORT"
  mkdir -p "${QWENU_UNIT%/*}" "$HOME/.local/bin"
  cat > "$QWENU_UNIT" <<UNIT
[Unit]
Description=Uncensored Qwen 4 (Qwen4-35B-A3B Unbound, llama.cpp, port $QWENU_PORT)

[Service]
ExecStart=/usr/bin/llama-server $args${mcp:+ $mcp}
Restart=on-failure
RestartSec=5
TimeoutStartSec=15min
UNIT
  systemctl --user daemon-reload
  # qwen: the same model in this terminal (Ctrl+C stops it); extra options go at the end: qwen --reasoning on
  cat > "$HOME/.local/bin/qwen" <<QW
#!/bin/bash
# qwen [llama-server options]: uncensored Qwen 4 in this terminal, chat at http://127.0.0.1:$QWENU_PORT (Ctrl+C stops it)
systemctl --user stop qwen4u 2>/dev/null
exec /usr/bin/llama-server $args "\$@"
QW
  chmod +x "$HOME/.local/bin/qwen"
  # qwen_internet: the same plus the web search tool (the launcher entry / service always has it)
  rm -f "$HOME/.local/bin/qwen_internet"
  if [[ -n $mcp ]]; then
    printf '#!/bin/bash\n# qwen_internet [options]: qwen with web search (DuckDuckGo tool server, %s)\nexec "$HOME/.local/bin/qwen" %s "$@"\n' "$QWENU_MCP" "$mcp" > "$HOME/.local/bin/qwen_internet"
    chmod +x "$HOME/.local/bin/qwen_internet"
  fi
  model_launchers qwen qwen4u "$QWENU_PORT" "Qwen 4 Unbound" "Uncensored local Qwen 4 in the browser (llama.cpp)" "loading about 30 GB takes a minute or two"
  model_first_start qwen4u "$QWENU_PORT" "Qwen 4 Unbound" 15 'What is 17 + 25? Reply with the number only.' '42'
  echo "Uncensored Qwen 4 ready: launcher entry \"Qwen 4 Unbound\" (or qwen-chat) starts it and opens http://127.0.0.1:$QWENU_PORT;"
  echo "   \"Qwen stop\" (qwen-stop) frees the memory; qwen runs it in a terminal without internet, qwen_internet with web search"
  echo "   (options go at the end: qwen --reasoning on, qwen --n-cpu-moe 18 ...)."
  [[ -n $mcp ]] && echo "   Web search: ask something current in the chat; the model calls the DuckDuckGo tool (more tools: $QWENU_MCP)."
  echo "   It is less likely to warn about danger: double-check anything about medicine, law, chemicals or electricity."
}

plugins_rollback() {   # plugins_rollback caelestia-shell-git: plugins build out, the previous shell back in
  local old=$1 pkg
  mkdir -p "${PLUGINS_CRASHED%/*}"; aur_field caelestia-shell-plugins-git Version > "$PLUGINS_CRASHED"
  sudo pacman -Rdd --noconfirm caelestia-shell-plugins-git
  # the package yay built before is usually still in its cache: no rebuild needed
  pkg=$(ls -t "$HOME/.cache/yay/$old/$old"-[0-9]*.pkg.tar* 2>/dev/null | grep -v -- '-debug-' | head -n1 || true)
  if [[ -n $pkg ]]; then sudo pacman -U --noconfirm "$pkg"
  elif pacman -Si "$old" &>/dev/null; then sudo pacman -S --noconfirm "$old"
  else yay -S "${YAY_OPTS[@]}" "$old"; fi
  caelestia_restart || true
  echo "$old is back. The plugins build is tried again when the AUR has a newer one (now: rm $PLUGINS_CRASHED)."
}
step_plugins() {
  # Runs in the same session right after "caelestia install" (no logout needed).
  command -v caelestia >/dev/null || { echo "caelestia is not installed: run the caelestia step first."; exit 1; }
  sudo snapper -c root create -d "before caelestia plugins" 2>/dev/null || true
  local sh; sh=$(shell_pkg)
  if [[ -n $sh && $sh != caelestia-shell-plugins-git ]] && plugins_crashed; then
    echo "$sh kept: the plugins build $(<"$PLUGINS_CRASHED") crashed at startup last time. Tried again when the AUR has a newer one"
    echo "   (to force a retry now: rm $PLUGINS_CRASHED)"
    exit 0
  elif [[ -n $sh && $sh != caelestia-shell-plugins-git ]] && ! plugins_usable; then
    echo "$sh $(shell_base "$sh") is newer than the plugins build ($(plugins_base)): kept, no plugins for now."
    echo "   (installing the plugins build would be a downgrade; this step installs it once it has caught up)"
  elif [[ $sh == caelestia-shell-plugins-git ]] && [[ ${ACTION[plugins]:-install} != update ]]; then
    echo "caelestia-shell-plugins-git is already installed and no other shell is: nothing to install."
  else
    # caelestia-shell-plugins-git conflicts with caelestia-shell. A --noconfirm build would answer the
    # "remove caelestia-shell?" prompt with No, so remove it first (-Rdd: ignore dependents such as the meta package).
    if inst caelestia-shell-debug; then sudo pacman -Rdd --noconfirm caelestia-shell-debug; fi
    local o old=""; for o in caelestia-shell caelestia-shell-git; do inst "$o" && { old=$o; sudo pacman -Rdd --noconfirm "$o"; }; done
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
    echo "Log in to Hyprland and run  $SELF_CMD  again: it continues here (shell reload and colour scheme)."
    exit 75
  fi
  # load the new shell right away: stop the old one, then start the new one detached
  if ! caelestia_restart; then
    if [[ -n ${old:-} ]]; then
      echo "The plugins build crashed at every start (3 tries): putting $old back so you keep a working shell."
      plugins_rollback "$old"
      exit 0   # end state: a working shell without plugins (the probe reports it as kept)
    fi
    echo "warning: the shell did not stay up after 3 starts (see: qs log -c caelestia)"
  fi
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
  printf '\n%sopencode: it uses the local helper model (ollama/%s, works offline) when it is ready; /connect switches to a\ncloud provider (better answers). Suggested message:%s\n' "$C_Y" "$AI_HELPER_NAME" "$C_0"
  echo "  The Arch post-install step \"$CUR\" failed. Read the output, find the cause and fix it."
  ( cd "$HOME" && opencode ) || true
}

term_run() {   # term_run TITLE COMMAND...: run a command in a new terminal window and wait until it is closed
  local t
  for t in kitty foot alacritty; do command -v "$t" >/dev/null && break; t=""; done
  [[ -n $t ]] || return 1
  case $t in
    kitty) kitty --title "$1" "${@:2}" ;;
    foot)  foot --title "$1" "${@:2}" ;;
    *)     alacritty --title "$1" -e "${@:2}" ;;
  esac
}
fail_menu_gui() {   # the failure menu as a window (works for a background phase 2 too); same return codes
  local c rc log=$LOGDIR/${CUR_ID:-step}.log
  local UI_TIMEOUT=$FAIL_WAIT        # only for this menu (dynamic scope)
  while true; do
    c=$(ui_menu "Step failed" "Step failed: $CUR\n\nLog: $log$( [[ -n $FAIL_WAIT ]] && echo "\nNo answer in $(( FAIL_WAIT / 60 )) min = skip this step")" "Abort" "retry" \
        retry    "Retry the step" \
        log      "Show the log" \
        shell    "Open a shell (terminal window) to fix it" \
        opencode "opencode: AI help in a terminal window" \
        skip     "Skip this step"); rc=$?
    (( rc == 5 )) && { echo " (no answer: skipping this step)"; return 1; }
    if (( rc )); then   # Abort button or Esc: make sure
      ui_yesno "Abort" "Stop the post-install here?\nFinished steps stay done; run  $SELF_CMD  again to continue later." "Stop" "Back" defaultno && return 2
      continue
    fi
    case $c in
      retry) return 0 ;;
      skip)  return 1 ;;
      log)   ui_text "Log: $CUR" "$log" ;;
      shell) term_run "archpost fix" bash -c 'cd ~; echo "Fix the problem, then close this window (or type exit)."; exec bash -i' || fix_shell ;;
      opencode) term_run "archpost opencode" bash -c 'export PATH="$HOME/.opencode/bin:$PATH"; cd ~; echo "Ask: the post-install step failed, read the log and fix it."; opencode' || fix_opencode ;;
    esac
  done
}
fail_menu() {  # 0 retry, 1 skip, 2 abort
  local c rc
  printf '\n%s!!! STEP FAILED: %s%s\n' "$C_R" "$CUR" "$C_0"
  if (( UI_GUI )); then notify "archpost: $CUR failed" "Decide in the window that opened" critical; fail_menu_gui; return; fi
  notify_waiting "Step failed: $CUR. Decide in the terminal${FAIL_WAIT:+ (no answer in $(( FAIL_WAIT >= 60 ? FAIL_WAIT / 60 : FAIL_WAIT )) $( (( FAIL_WAIT >= 60 )) && echo min || echo s) = skip)}$( ((BACKGROUND)) && printf '; %s --attach' "$SELF_CMD")" "$((BACKGROUND ? 0 : 5))"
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
    n=$((n + 1)); CUR=${TITLE[$id]}; CUR_ID=$id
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
      if ((rc == 76)); then
        STEP_RES[$id]=PENDING
        RESULT+=("PENDING $id: waits for you (Tailscale login / HTTPS certificates): finished at the end of this run")
        printf '%s↻ %s: waits for you, finished at the end of this run%s\n' "$C_Y" "$CUR" "$C_0"; break
      fi
      if ((rc == 75)); then
        STEP_RES[$id]=PENDING
        RESULT+=("PENDING $id (reboot or Hyprland session needed, then run  $SELF_CMD  again)")
        printf '%s↻ %s: pending (reboot or Hyprland session needed first)%s\n' "$C_Y" "$CUR" "$C_0"; break
      fi
      if (( BACKGROUND )) && [[ ! -t 0 ]] && (( ! UI_GUI )); then
        # no terminal, so no menu: note it, tell you, go on with the next step
        STEP_RES[$id]=FAILED; RESULT+=("FAIL  $id (see $P2_LOG)"); printf '%s✘ failed: %s%s\n' "$C_R" "$CUR" "$C_0"
        notify "archpost: $CUR failed" "Details: $P2_LOG   Retry later: $SELF_CMD" critical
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
  # the kept steps of this phase only (phase 1 used to list phase 2's too, and phase 2 then showed none)
  if (( ! BACKGROUND )); then
    local k kid
    for k in "${KEPT[@]}"; do
      read -r _ kid _ <<<"$k"
      [[ " ${RUN_ORDER[*]} " == *" $kid "* ]] && printf '%s\n' "$k"
    done
  fi
  echo
  echo "Skipped, failed and pending steps are retried by running this script again."
  [[ -d /usr/lib/modules/$(uname -r) ]] || echo "The kernel was updated during this run: reboot soon (modules of the running kernel are gone)."
}

start_phase2() {   # 0 = started in the background, 1 = nothing to do, 2 = cannot run in the background
  local id n2=0 me=${USER:-$(id -un)}
  local -a cmd=(bash "$SELF" --phase 2 --background --plan "$PLAN_FILE") pre=(nice -n 10 ionice -c3)
  for id in "${ORDER2[@]}"; do [[ ${STEP[$id]} == on ]] && n2=$((n2 + 1)); done
  (( n2 )) || return 1
  # A detached process has no terminal, so it cannot ask for the sudo password: sudo must work without one BEFORE phase 2
  # leaves this terminal. "sudo -n -k" ignores the password cached here, so it only succeeds when a NOPASSWD rule is really
  # in effect (the installer's temporary rule, or ours). Ours is called zz-... because sudoers files are read in name
  # order and the LAST matching rule wins: a later "%wheel ALL=(ALL) ALL" (Omarchy and friends) would ask again.
  if ! sudo -n -k true 2>/dev/null; then
    if ! sudo -n true 2>/dev/null; then
      notify_waiting "the sudo password is asked in the terminal (for phase 2)" 5
      sudo -v || { notify_done; echo "No sudo password: phase 2 runs here, in this terminal."; return 2; }
      notify_done
    fi
    if printf '%s ALL=(ALL) NOPASSWD: ALL\n' "$me" | sudo tee "$P2_SUDO" >/dev/null \
       && sudo chmod 440 "$P2_SUDO" && sudo visudo -cf "$P2_SUDO" >/dev/null && sudo -n -k true 2>/dev/null; then
      # safety net: whatever happens to phase 2, the rule is gone after 8 hours
      sudo systemd-run --on-active=8h --unit="archpost-sudo-cleanup-$$" rm -f "$P2_SUDO" /etc/sudoers.d/99-archpost-phase2 >/dev/null 2>&1 || true
    else
      sudo rm -f "$P2_SUDO"
      echo "Passwordless sudo for a background run does not take effect (another sudoers rule overrides it):"
      echo "phase 2 runs here, in this terminal."; return 2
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
    notify "archpost: phase 2 finished" "$ok done, $fail failed, $pend pending. Report: $SELF_CMD --report" critical
  else
    notify "archpost: everything is installed" "Phase 2 finished: $ok step(s) done."
  fi
  P2_DONE=1
  if [[ -t 0 && -n ${STY:-} ]] && screen -ls 2>/dev/null | grep -q 'archpost-phase2.*Attached'; then
    read -r -t 300 -p "Phase 2 is finished. Press Enter to close this window. " _ || true
  fi
}

# ── local AI helper for opencode: Ollama + a small model with tool calling, so the failure menu's opencode entry
# works offline and without an account. qwen3:1.7b (about 1.4 GB) instead of a DeepSeek-R1 distill: opencode works
# through tool calls, which the R1 distills do not support in Ollama. Started first thing, pulled in the background.
AI_HELPER_MODEL=qwen3:1.7b AI_HELPER_NAME=opencode-helper
ai_helper_wanted() {
  if [[ -f $CHOICES ]]; then chose opt aihelper; else (( RAM_MB >= 3072 )); fi
}
opencode_add_model() {   # opencode_add_model NAME LABEL: one more local Ollama model in opencode's list (not the default)
  python3 - "$HOME/.config/opencode/opencode.json" "$1" "$2" <<'PY'
import json, os, sys
path, name, label = sys.argv[1:4]
os.makedirs(os.path.dirname(path), exist_ok=True)
try:
    cfg = json.load(open(path))
except Exception:
    cfg = {}
cfg.setdefault("$schema", "https://opencode.ai/config.json")
prov = cfg.setdefault("provider", {}).setdefault("ollama", {})
prov.setdefault("npm", "@ai-sdk/openai-compatible")
prov.setdefault("name", "Ollama (local)")
prov.setdefault("options", {}).setdefault("baseURL", "http://localhost:11434/v1")
prov.setdefault("models", {})[name] = {"name": label, "tools": True}
json.dump(cfg, open(path, "w"), indent=2)
PY
}
opencode_local_config() {   # adds the local model to ~/.config/opencode/opencode.json (keeps everything else)
  python3 - "$HOME/.config/opencode/opencode.json" "$AI_HELPER_NAME" <<'PY'
import json, os, sys
path, name = sys.argv[1], sys.argv[2]
os.makedirs(os.path.dirname(path), exist_ok=True)
try:
    cfg = json.load(open(path))
except Exception:
    cfg = {}
cfg.setdefault("$schema", "https://opencode.ai/config.json")
prov = cfg.setdefault("provider", {}).setdefault("ollama", {})
prov.setdefault("npm", "@ai-sdk/openai-compatible")
prov.setdefault("name", "Ollama (local)")
prov.setdefault("options", {}).setdefault("baseURL", "http://localhost:11434/v1")
prov.setdefault("models", {})[name] = {"name": "Local helper (qwen3 1.7B, offline)", "tools": True}
cfg.setdefault("model", "ollama/" + name)        # default only when you have not chosen one yourself
json.dump(cfg, open(path, "w"), indent=2)
PY
}
ai_helper_start() {
  ai_helper_wanted || return 0
  command -v ollama >/dev/null || sudo pacman -S --needed --noconfirm ollama >/dev/null 2>&1 || { echo "AI helper: could not install ollama."; return 0; }
  sudo systemctl enable --now ollama >/dev/null 2>&1 || true
  opencode_local_config || true
  # a bigger context than Ollama's default: opencode's instructions and tools alone take several thousand tokens
  local ctx=8192; (( RAM_MB >= 8192 )) && ctx=16384
  if ollama list 2>/dev/null | awk '{print $1}' | grep -qx "$AI_HELPER_NAME:latest"; then return 0; fi
  echo "AI helper: downloading $AI_HELPER_MODEL in the background for opencode (log: $RUNDIR/aihelper.log)."
  ( for _ in $(seq 1 30); do curl -fs http://127.0.0.1:11434 >/dev/null && break; sleep 2; done
    nice -n 10 ollama pull "$AI_HELPER_MODEL" \
      && printf 'FROM %s\nPARAMETER num_ctx %s\n' "$AI_HELPER_MODEL" "$ctx" > "$RUNDIR/helper.Modelfile" \
      && ollama create "$AI_HELPER_NAME" -f "$RUNDIR/helper.Modelfile" \
      && echo "AI helper ready: opencode uses ollama/$AI_HELPER_NAME ($(date '+%T'))"
  ) >>"$RUNDIR/aihelper.log" 2>&1 &
}

# ── speed ──
ensure_build_speed() {   # same settings archinstall writes: parallel AUR builds (limited by RAM), no LTO, no compression
  local f=/etc/makepkg.conf.d/zz-archinstall-speed.conf
  sudo sed -i -E 's/^#ParallelDownloads.*/ParallelDownloads = 10/' /etc/pacman.conf
  [[ -f $f ]] && return 0
  sudo mkdir -p /etc/makepkg.conf.d
  sudo tee "$f" >/dev/null <<'MK'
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
  echo "AUR builds: $(bash -c "source $f; echo \$MAKEFLAGS") (makepkg.conf.d)"
}

# Repo packages of the coming steps are downloaded in the background (curl, straight into pacman's cache) while the
# CPU-bound steps run (Caelestia builds), phase 1 first, then phase 2. pacman then finds them in its cache.
# Only complete files are moved into the cache; anything missing is simply downloaded by pacman itself.
prefetch_names() {
  local k
  _pf_on() { [[ ${STEP[$1]:-off} == on ]]; }
  if _pf_on gpu; then for k in "${!GSEL[@]}"; do [[ ${GSEL[$k]} == on && ! $k =~ ^(ollama|rocm) ]] && echo "$k"; done; fi
  _pf_on snapper    && echo snapper
  _pf_on keybinds   && printf '%s\n' lua wofi wtype
  _pf_on bluetooth  && printf '%s\n' bluez bluez-utils blueman
  _pf_on essentials && printf '%s\n' firefox $OFFICE_PKGS $EARLY_APPS libnotify xdg-utils
  _pf_on tailscale  && echo tailscale
  _pf_on deferred   && deferred_pkgs
  _pf_on mousepad   && echo mousepad
  if _pf_on ollamapkg; then for k in "${!GSEL[@]}"; do [[ ${GSEL[$k]} == on && $k =~ ^(ollama|rocm) ]] && echo "$k"; done; fi
  return 0
}
start_prefetch() {
  local repo want urls
  repo=$(pacman -Slq 2>/dev/null | sort -u) || return 0
  want=$(prefetch_names | awk '!seen[$0]++' | grep -Fxf <(printf '%s\n' "$repo") || true)
  [[ -n $want ]] || return 0
  urls=$(pacman -Sp --needed --print-format '%l' $want 2>/dev/null) || return 0     # with dependencies, in order
  [[ -n $urls ]] || return 0
  cat > "$RUNDIR/prefetch.sh" <<'SH'
c=/var/cache/pacman/pkg; t=$c/.archpost-prefetch; mkdir -p "$t"
get() { local u=$1 f=${1##*/}; [[ -e $c/$f ]] && return 0
        curl -fsL --retry 2 --connect-timeout 10 -o "$t/$f" "$u" && mv -f "$t/$f" "$c/$f" || rm -f "$t/$f"; }
export -f get; export c t
xargs -r -P 4 -n 1 bash -c 'get "$1"' _
rmdir "$t" 2>/dev/null; echo "prefetch done $(date '+%T')"
SH
  echo "Downloading $(wc -l <<<"$urls") packages for the coming steps in the background (log: $RUNDIR/prefetch.log)."
  sudo -n nice -n 10 bash "$RUNDIR/prefetch.sh" <<<"$urls" >>"$RUNDIR/prefetch.log" 2>&1 &
}

# Full system update (official repos) before any step installs or builds something: installing new packages on an
# out-of-date system is a partial upgrade, and AUR builds against old Qt/libraries break after the next update.
# Once per run, and skipped when one finished in the last 2 hours (phase 2 right after phase 1). AUR packages are not
# updated here (yay -Syu can start long builds and ask questions): the steps update what they need.
SYSUPD_STAMP=$HOME/.local/state/archpost/last-sysupdate
system_update() {
  (( ${NO_SYSUPDATE:-0} )) && { echo "System update skipped (--no-sysupdate)."; return 0; }
  if [[ -f $SYSUPD_STAMP ]] && (( $(date +%s) - $(stat -c %Y "$SYSUPD_STAMP") < 7200 )); then
    SYS_UPDATED=1; export SYS_UPDATED; return 0
  fi
  net_ok || { echo "No internet connection: system update skipped."; return 0; }
  printf '\n%s── System update (pacman -Syu) before the steps ──%s\n' "$C_B" "$C_0"
  local kbefore; kbefore=$(pacman -Q linux 2>/dev/null | awk '{print $2}')
  if sudo pacman -Syu --noconfirm 2>&1 | tee -a "$LOGDIR/sysupdate.log"; [[ ${PIPESTATUS[0]} == 0 ]]; then
    mkdir -p "${SYSUPD_STAMP%/*}"; touch "$SYSUPD_STAMP"; SYS_UPDATED=1; export SYS_UPDATED
    [[ -n $kbefore && $(pacman -Q linux 2>/dev/null | awk '{print $2}') != "$kbefore" ]] && \
      echo "${C_Y}The kernel was updated: reboot after this run.${C_0}"
  else
    echo "${C_Y}warning: the system update failed (log: $LOGDIR/sysupdate.log). The steps run anyway; run  sudo pacman -Syu  yourself to see why.${C_0}"
  fi
  return 0
}

# Caelestia dots update after the system update: "caelestia update" fetches the dots branch the CLI follows
# (cli.json, "main" if unset), installs new packages, copies changed config files and restarts the shell. It shows an
# interactive review screen, so it only runs in a foreground run and only when the dots branch has new commits;
# a background run just says so. A non-interactive option is used when the installed CLI has one.
caelestia_dots_update() {
  (( ${NO_SYSUPDATE:-0} )) && return 0
  command -v caelestia >/dev/null && [[ -d $CAEL_DOTS/.git ]] || return 0
  caelestia update -h >/dev/null 2>&1 || return 0
  local br behind yes=""
  br=$(cael_branch)
  local move=()
  if ! git -C "$CAEL_DOTS" ls-remote --exit-code --heads origin "$br" >/dev/null 2>&1; then
    if cael_has_branch_opt; then
      echo "caelestia update followed the dots branch '$br', which no longer exists on GitHub: moving to '$(cael_target_branch)'."
      br=$(cael_target_branch); move=(--branch "$br")
    else
      echo "${C_Y}caelestia update follows the dots branch '$br', which no longer exists on GitHub: run the caelestia step.${C_0}"
      return 0
    fi
  fi
  git -C "$CAEL_DOTS" fetch -q origin "$br" 2>/dev/null || return 0
  behind=$(git -C "$CAEL_DOTS" rev-list --count "HEAD..origin/$br" 2>/dev/null || echo 0)
  (( behind > 0 || ${#move[@]} )) || return 0
  if (( BACKGROUND )); then
    echo "Caelestia dots: $behind new commit(s) on $br. Run  caelestia update  yourself (it shows a review screen)."
    return 0
  fi
  printf '\n%s── Caelestia update: %s new commit(s) on the %s branch ──%s\n' "$C_B" "$behind" "$br" "$C_0"
  yes=$(caelestia update -h 2>&1 | grep -oE -- '--(yes|noconfirm|no-confirm)\b' | head -n1 || true)
  if [[ -n $yes ]]; then caelestia update "${move[@]}" "$yes" 2>&1 | tee -a "$LOGDIR/caelestia-update.log" || true
  else
    echo "It shows a review screen: check the changes, then choose Update (q aborts)."
    caelestia update "${move[@]}" || echo "${C_Y}caelestia update did not finish; run it again yourself later.${C_0}"
  fi
  return 0
}

case $PHASE in 1|both) RUN_ORDER=("${ORDER1[@]}"); PH_LABEL="Phase 1 · " ;; 2) RUN_ORDER=("${ORDER2[@]}"); PH_LABEL="Phase 2 · " ;; esac
[[ $PHASE == 1 ]] && PH_LABEL="Phase 1 · "
ensure_qt_backend || true      # decided once, so no build ever asks which Qt multimedia backend to use
[[ $PHASE == 2 ]] && new_logdir 2 || new_logdir 1
ensure_build_speed || true
if [[ $PHASE == 2 ]]; then space_report "${ORDER2[@]}" || true; else space_report "${ORDER[@]}" || true; fi
system_update || true
caelestia_dots_update || true
(( BACKGROUND )) || ai_helper_start || true
(( BACKGROUND )) || start_prefetch || true
run_steps
print_summary
print_report

if (( BACKGROUND )); then
  finish_background; ts_reminder
elif [[ $PHASE == both ]] && (( ! ABORT )); then
  p2=1
  if (( BG )); then start_phase2; p2=$?; else p2=2; fi
  case $p2 in
    1) echo; echo "Phase 2: nothing to install either."; finish_remote_setup; ts_reminder ;;
    0) echo
       echo "${C_G}Phase 1 is done: the desktop is ready to use.${C_0}"
       echo "Phase 2 (long downloads and builds) continues in the background. A notification tells you when it is done"
       echo "or when it needs you (a step failed and waits for your decision)."
       echo "  watch it live:  $SELF_CMD --attach      (screen: detach with Ctrl-A, then D; it keeps running)"
       echo "  progress:       $SELF_CMD --status       log:  tail -f $P2_LOG"
       notify "Phase 1 is done" "The desktop is ready. Phase 2 runs in the background: $SELF_CMD --attach to watch it."
       finish_remote_setup; ts_reminder ;;     # while phase 2 runs: the Tailscale login / HTTPS, if still open
    2) echo; echo "${C_G}Phase 1 is done: the desktop is ready to use. Phase 2 starts now, in this terminal.${C_0}"
       notify "Phase 1 is done" "The desktop is ready. Phase 2 runs in the terminal."
       RUN_ORDER=("${ORDER2[@]}"); RESULT=(); PH_LABEL="Phase 2 · "; ABORT=0; new_logdir 2
       run_steps; print_summary; print_report
       finish_remote_setup; ts_reminder ;;
  esac
else
  ts_reminder
fi
