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
# Resumable: finished steps are remembered in ~/.local/state/archpost.done.
# Caelestia: "caelestia install" runs first, then the plugin step in the same session
# (caelestia-shell is replaced by caelestia-shell-plugins-git and the new shell is loaded at once).
# ──────────────────────────────────────────────────────────────────────────────
set -u
AUTO=1; [[ ${1:-} == --ask ]] && AUTO=0
chmod +x "$0" 2>/dev/null || true
[[ $EUID -ne 0 ]] || { echo "Run as your normal user, not root."; exit 1; }
STATE=$HOME/.local/state/archpost.done
mkdir -p "${STATE%/*}"; touch "$STATE"

sudo -v || exit 1
( while true; do sudo -n true; sleep 50; kill -0 "$$" 2>/dev/null || exit; done ) &
sudo pacman -S --needed --noconfirm dialog lua >/dev/null
command -v yay >/dev/null || { echo "yay not found (install it first)."; exit 1; }

# ══════════════════════════ EDIT YOUR DEFAULTS HERE ══════════════════════════
# ollama/ollama-rocm 0.40.17-1 on Arch were mismatched (ROCm backend needs libggml-base.so.1) -> CPU fallback.
# If the backend is broken, this version is installed from the Arch archive and pinned in IgnorePkg.
OLLAMA_PIN="0.40.14-1"
LLM_FILES=(chat_web.py index.html)   # files of sharicov/web_chat_ollama copied to ~/llm (add more names here)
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


WRITE_HYPR=0
if (( AUTO )); then
  echo "Unattended mode (run with --ask for menus)."
  if [[ ${STEP[gpu]} == on ]] && ! auto_gpu; then
    echo "No NVIDIA/AMD/Intel GPU detected (virtual GPU?): graphics step skipped."; STEP[gpu]=off
  fi
  [[ ${STEP[caelestia]} == on ]] && WRITE_HYPR=1
else
  pick "Post-install steps (done steps are off by default)" "$STEP_LIST" STEP || exit 0
  if [[ ${STEP[gpu]} == on ]]; then choose_gpu || STEP[gpu]=off; fi
  if [[ ${STEP[services]} == on ]]; then pick "Services to enable and start now" "$SVC_LIST" SVC || exit 0; fi
  if [[ ${STEP[caelestia]} == on ]]; then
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

step_services() {
  local u f
  for u in "${!SVC[@]}"; do
    [[ ${SVC[$u]} == on ]] || continue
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
  if [[ $GPU_LEGACY == 1 ]]; then
    # prebuilt CUDA 12 Ollama conflicts with the repo packages: remove those first (models in /var/lib/ollama stay)
    old=$(pacman -Qq | grep -E '^ollama(-cuda|-rocm|-vulkan)?$' || true)
    [[ -z $old ]] || sudo pacman -Rdd --noconfirm $old
  fi
  yay -S --needed "${YAY_OPTS[@]}" "${pk[@]}"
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
  yay -S --needed "${YAY_OPTS[@]}" snapper snap-pac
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

step_caelestia() {
  [[ -n ${WAYLAND_DISPLAY:-} ]] || { echo "Run this from a terminal inside the Hyprland session."; exit 1; }
  yay -S --needed "${YAY_OPTS[@]}" caelestia-cli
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
hl.monitor({
    output = "HDMI-A-1",
    mode = "3840x2160@60",
    position = "0x0",
    scale = 1
})

-- LG Ultrawide to the right, aligned at the bottom
hl.monitor({
    output = "DP-1",
    mode = "2560x1080@75",
    position = "3840x1080",
    scale = 1
})

-- ── Workspaces (rules incl. per-monitor borders and gaps) ─────────
hl.workspace_rule({
    workspace = "1",
    monitor = "HDMI-A-1",
    border_size = 2,
    gaps_in = 2,
    gaps_out = 5
})

hl.workspace_rule({
    workspace = "2",
    monitor = "DP-1",
    border_size = 1,
    gaps_in = 1,
    gaps_out = 3
})

-- ── XWayland Primary Display Fix ──────────────────────────────────
-- Forces games running under XWayland to open on the 4K Hisense
hl.on("hyprland.start", function()
    hl.exec_cmd("xrandr --output HDMI-A-1 --primary")
end)

-- ── Middle Mouse copy paste ───────────────────────────────────────
hl.config({
    misc = {
        middle_click_paste = true
    }
})

-- Resize borders
hl.config({
    general = {
        resize_on_border = true,
        extend_border_grab_area = 15,
    },
})
EOF
    luac -p "$f"
    echo "hypr-user.lua syntax OK"
  fi

  sudo pacman -Syu --noconfirm   # keep Qt/quickshell in sync before AUR builds
  # unattended: answer any question of the installer with "y" (the group never fails the pipeline)
  { yes y 2>/dev/null || true; } | caelestia install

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

step_playwright() { playwright install firefox; }

step_opencode() {
  if command -v opencode >/dev/null || [[ -x $HOME/.opencode/bin/opencode ]]; then
    echo "opencode is already installed."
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
  # load the new shell right away: stop the old one, then start the new one detached
  caelestia shell -k || true
  caelestia shell -d
}

# ─────────────────────────────── run ──────────────────────────────────────────
C_B=$'\e[1;36m' C_R=$'\e[1;31m' C_G=$'\e[1;32m' C_Y=$'\e[1;33m' C_0=$'\e[0m'
ORDER=(gpu services ollamagpu snapper caelestia plugins containers ollama llm playwright opencode)
declare -A TITLE=(
  [gpu]="Graphics drivers + Ollama backend"      [services]="Starting and enabling services"
  [ollamagpu]="Ollama GPU access + diagnostics"  [snapper]="Btrfs snapshots (snapper + snap-pac)"
  [caelestia]="Caelestia CLI + desktop shell"    [containers]="Docker containers (Portainer, Open WebUI)"
  [ollama]="Pulling Ollama models"               [playwright]="Playwright browser"
  [llm]="web_chat_ollama scripts -> ~/llm"
  [opencode]="opencode AI CLI"                   [plugins]="Caelestia shell plugins")

fix_shell() {
  printf '\n%sShell: fix the problem, then type  exit  to return to this menu.%s\n' "$C_Y" "$C_0"
  PS1='(archpost fix) \w $ ' bash --noprofile --norc -i || true
}

fix_opencode() {
  export PATH="$HOME/.opencode/bin:$PATH"
  command -v opencode >/dev/null || ( set -e; step_opencode ) || true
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
    ( set -eEuo pipefail; "step_$id" ); rc=$?
    if ((rc == 0)); then echo "$id" >> "$STATE"; RESULT+=("OK    $id"); printf '%s✔ done: %s%s\n' "$C_G" "$CUR" "$C_0"; break; fi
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
echo
echo "Skipped or failed steps are retried by running this script again."
