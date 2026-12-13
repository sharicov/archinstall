#!/usr/bin/env bash
# ──────────────────────────────────────────────────────────────────────────────
# Arch Linux TUI installer (btrfs + zstd + subvolumes, GRUB/UEFI)
# Run from the Arch live ISO:
#   bash <(curl -fsSL https://raw.githubusercontent.com/sharicov/archinstall/main/archinstall.sh)
# Short form (is.gd/sharicov points at the raw URL above):
#   bash <(curl -sL https://is.gd/sharicov)
# Log: /tmp/archinstall.log
# ──────────────────────────────────────────────────────────────────────────────
set -u
LOG=/tmp/archinstall.log

[[ $EUID -eq 0 ]]          || { echo "Run as root (live ISO default)."; exit 1; }
[[ -d /sys/firmware/efi ]] || { echo "UEFI boot required (set the VM to OVMF)."; exit 1; }
ping -c1 -W3 archlinux.org &>/dev/null || { echo "No network. Fix it first (iwctl / dhcpcd)."; exit 1; }
for t in dialog:dialog ntfsresize:ntfs-3g parted:parted sgdisk:gptfdisk; do
  command -v "${t%%:*}" >/dev/null || pacman -Sy --noconfirm "${t##*:}"
done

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
BASE_PKGS="base linux linux-firmware btrfs-progs grub efibootmgr grub-btrfs inotify-tools pacman-contrib networkmanager iwd wpa_supplicant iw wireless_tools wireless-regdb dialog vim nano sudo git base-devel openssh os-prober ntfs-3g"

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
docker|Docker daemon|on
libvirtd|libvirt daemon|on
ollama|Ollama server|on'

OPT_LIST='multilib|Enable [multilib] repo|on
yay|Install yay (needed for AUR packages)|on
removable|GRUB --removable (safe for VM/OVMF; turn off on real multi-boot PCs)|on
osprober|Detect other OSes (Windows etc.) in the GRUB menu|on
sleepmask|Mask sleep/suspend/hibernate targets|on
fishshell|Use fish as default shell (if fish selected)|on
greetcfg|Write greetd config (tuigreet + Hyprland)|on
groups|Add user to render,video,docker,libvirt|on
ollamachown|Ollama: chown data dir + GPU access (render,video)|on
opencode|Download opencode in the live environment (AI help during install)|on
autoreboot|Reboot automatically when finished (15 s countdown)|on'
# ═════════════════════════════════════════════════════════════════════════════

declare -A PSEL SSEL OSEL
init_sel() { local -n S=$2; local k d s; while IFS='|' read -r k d s; do [[ -n $k ]] && S[$k]=$s; done <<<"$1"; }
for c in "${PKG_CATS[@]}"; do init_sel "${CAT_PKGS[$c]}" PSEL; done
init_sel "$SVC_LIST" SSEL
init_sel "$OPT_LIST" OSEL

GiB=1073741824; MiB=1048576
LIVE_DISK=""
_src=$(findmnt -no SOURCE /run/archiso/bootmnt 2>/dev/null || true)
[[ -n $_src ]] && LIVE_DISK=/dev/$(lsblk -no PKNAME "$_src" 2>/dev/null | head -1)
MODE="" ARCH_GIB=0 SHRINK_PART="" SHRINK_GIB=0 SHRINK_START_B=0
DISK="" HOST_NAME="archvm" TZ_NAME="UTC" LOCALE="en_US.UTF-8"
USERNAME="" USERPASS="" ROOTPASS="" PASS_OK=0
EFI_PART="" ROOT_PART="" SHRINK_ORIG="" LBL="" startB=0 P1="" P2="" SHRINK_START_B=0
CH="arch-chroot /mnt"

# ─────────────────────────────── TUI helpers ──────────────────────────────────
dlg() { dialog "$@" 2>&1 >/dev/tty; }

pick() {  # pick "Title" "data" ARRAYNAME
  local title=$1 data=$2; local -n S=$3
  local -a args=(); local k d s out
  while IFS='|' read -r k d s; do [[ -n $k ]] && args+=("$k" "$d" "${S[$k]}"); done <<<"$data"
  out=$(dlg --separate-output --title "$title" --checklist "SPACE = toggle   ENTER = confirm   ESC = back" 22 76 14 "${args[@]}") || return 0
  while IFS='|' read -r k d s; do [[ -n $k ]] && S[$k]=off; done <<<"$data"
  while read -r k; do [[ -n $k ]] && S[$k]=on; done <<<"$out"
}

count_on() { local -n S=$1; local n=0 v; for v in "${S[@]}"; do [[ $v == on ]] && ((n++)); done; echo $n; }

ask_pass() {  # sets REPLY_PASS
  local a b
  while true; do
    a=$(dlg --insecure --title "Password" --passwordbox "$1" 9 60) || return 1
    b=$(dlg --insecure --title "Password" --passwordbox "Repeat password" 9 60) || return 1
    if [[ -n $a && $a == "$b" ]]; then REPLY_PASS=$a; return 0; fi
    dialog --msgbox "Passwords are empty or do not match." 6 42 >/dev/tty
  done
}

msg() { dialog --msgbox "$1" 11 70 >/dev/tty; }
gib() { awk -v b="$1" 'BEGIN{printf "%.1f", b/1073741824}'; }
align_up() { echo $(( ($1 + MiB - 1) / MiB * MiB )); }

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
    v=$(dlg --title "Arch Linux size" --inputbox "Size of the Arch Linux (btrfs root) partition in GiB: 16 to $1.\nA 1 GiB EFI (FAT32) partition is added.\nWhatever remains stays free." 11 66 "$2") || return 1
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
  name=$(dlg --title "Shrink which partition?" --cancel-label "Back" \
    --menu "The freed space will sit right after this partition.\nSupported: NTFS, ext2/3/4, btrfs.\n(Shrinking several partitions would scatter the free space, and Arch needs one contiguous block.)" 20 76 8 "${items[@]}") || return 1
  min=$(shrink_min "$name") || { msg "Cannot shrink $name: unsupported filesystem or it is not clean.\nFor Windows: shut down completely (no hibernation / Fast Startup), run chkdsk, then retry."; return 1; }
  psize=$(blockdev --getsize64 "$name")
  max=$(( (psize - min - 512 * MiB) / GiB - 2 ))
  (( max >= 16 )) || { msg "$name can only free about $(( max + 2 )) GiB; Arch needs at least 18 GiB (16 + 1 EFI + 1 spare)."; return 1; }
  sz=$(ask_size "$max" "$max") || return 1
  dialog --defaultno --title "Confirm shrink plan" --yesno "$name will be shrunk by $((sz + 2)) GiB at install time\n(filesystem first, then partition). Nothing is changed until you start the installation.\n\nBack up important data first.\n\nUse this plan?" 12 70 >/dev/tty || return 1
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
  efi=$(dlg --title "1/2  EFI partition to reuse" --cancel-label "Back" \
    --menu "Pick the EFI System Partition. Its CONTENT will be erased and re-formatted (FAT32)." 20 78 8 "${PITEMS[@]}") || return 1
  part_items "$d" "$efi"
  root=$(dlg --title "2/2  Root partition to reuse" --cancel-label "Back" \
    --menu "Pick the partition that holds the old system. Its CONTENT will be erased and re-formatted (btrfs)." 20 78 8 "${PITEMS[@]}") || return 1
  esz=$(blockdev --getsize64 "$efi"); rsz=$(blockdev --getsize64 "$root")
  (( esz >= 100 * MiB )) || { msg "$efi is only $(( esz / MiB )) MiB; an EFI partition needs at least 100 MiB."; return 1; }
  (( rsz >= 16 * GiB )) || { msg "$root is only $(gib "$rsz") GiB; need at least 16 GiB."; return 1; }
  dialog --colors --defaultno --title "\Z1WARNING: DATA LOSS\Zn" --yesno "The content of these two partitions will be PERMANENTLY ERASED when you start the installation:\n\n$(lsblk -no NAME,SIZE,FSTYPE,LABEL "$efi" "$root")\n\nOther partitions are not touched.\nIf this EFI partition is shared with another OS (e.g. Windows), its boot files are erased too.\n\nUse these partitions?" 18 74 >/dev/tty || return 1
  DISK=$d MODE=parts EFI_PART=$efi ROOT_PART=$root ARCH_GIB=$(( rsz / GiB )) SHRINK_PART="" SHRINK_GIB=0
}

pick_wipe() {  # disk
  local d=$1 dsize max size
  dialog --colors --defaultno --title "\Z1WARNING: DATA LOSS\Zn" --yesno "\Z1\ZbALL DATA ON $d WILL BE PERMANENTLY ERASED\Zn when you start the installation.\n\n$(lsblk -no NAME,SIZE,FSTYPE,LABEL "$d" | head -12)\n\nChoose this option?" 20 72 >/dev/tty || return 1
  dsize=$(blockdev --getsize64 "$d")
  max=$(( dsize / GiB - 2 ))
  (( max >= 16 )) || { msg "$d is too small (need at least 18 GiB)."; return 1; }
  size=$(ask_size "$max" "$max") || return 1
  DISK=$d MODE=wipe ARCH_GIB=$size SHRINK_PART="" SHRINK_GIB=0
}

choose_mode() {  # disk
  local d=$1 reg largest m
  reg=$(largest_free "$d"); largest=${reg##* }
  m=$(dlg --no-collapse --title "Install target: $d" --cancel-label "Back" --menu "$(lsblk -o NAME,SIZE,FSTYPE,LABEL "$d")

Largest free block: $( [[ -n $reg ]] && echo "$(gib "$largest") GiB" || echo none )

Nothing is changed until you start the installation." 28 84 4 \
    free   "1. Use free space (existing partitions untouched)" \
    shrink "2. Shrink one partition to make room" \
    parts  "3. Wipe partitions: reuse an existing EFI + root (e.g. old Linux)" \
    wipe   "4. ERASE the whole disk") || return 0
  case $m in
    free)   pick_free "$d"   || true ;;
    shrink) pick_shrink "$d" || true ;;
    parts)  pick_parts "$d"  || true ;;
    wipe)   pick_wipe "$d"   || true ;;
  esac
}

choose_disk() {
  local -a items=(); local n s m pt fr
  while read -r n s m; do
    [[ -n $LIVE_DISK && $n == "$LIVE_DISK" ]] && continue
    pt=$(lsblk -dno PTTYPE "$n"); fr=$(largest_free "$n" | awk '{print $3}')
    items+=("$n" "$s  ${m:-disk}  [${pt:-no table}]  free: $( [[ -n $fr ]] && echo "$(gib "$fr") GiB" || echo none )")
  done < <(lsblk -dpno NAME,SIZE,MODEL -e7,11)
  (( ${#items[@]} )) || { msg "No installable disks found."; return 0; }
  local d
  d=$(dlg --title "Select disk" --cancel-label "Back" --menu "Disk, size, model, partition table, largest free block.\n(The live USB is hidden.)" 20 92 8 "${items[@]}") || return 0
  choose_mode "$d"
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
  local out; local -a f
  out=$(dlg --title "System" --form "Edit values, TAB/arrows to move, ENTER on OK" 12 66 3 \
    "Hostname:" 1 1 "$HOST_NAME" 1 14 32 0 \
    "Timezone:" 2 1 "$TZ_NAME"   2 14 32 0 \
    "Locale:"   3 1 "$LOCALE"    3 14 32 0) || return 0
  mapfile -t f <<<"$out"
  [[ ${f[0]} =~ ^[a-zA-Z0-9-]+$ ]]       && HOST_NAME=${f[0]} || dialog --msgbox "Invalid hostname, kept old." 6 40 >/dev/tty
  [[ -e /usr/share/zoneinfo/${f[1]} ]]   && TZ_NAME=${f[1]}   || dialog --msgbox "Unknown timezone (use Region/City), kept old." 6 50 >/dev/tty
  grep -q "^#\?${f[2]} UTF-8" /etc/locale.gen && LOCALE=${f[2]} || dialog --msgbox "Unknown locale, kept old." 6 40 >/dev/tty
}

edit_user() {
  local u
  u=$(dlg --title "User" --inputbox "Username (lowercase):" 8 50 "$USERNAME") || return 0
  [[ $u =~ ^[a-z_][a-z0-9_-]{0,31}$ ]] || { dialog --msgbox "Invalid username." 6 30 >/dev/tty; return 0; }
  ask_pass "Password for $u" || return 0; USERPASS=$REPLY_PASS
  if dialog --yesno "Use the same password for root?" 6 44 >/dev/tty; then ROOTPASS=$USERPASS
  else ask_pass "Root password" || return 0; ROOTPASS=$REPLY_PASS; fi
  USERNAME=$u; PASS_OK=1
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
    sel=$(dlg --title "Packages" --default-item "$sel" --cancel-label "Back" --menu "Pick a category:" 20 64 12 "${items[@]}") || return 0
    pick "${CAT_TITLE[$sel]}" "${CAT_PKGS[$sel]}" PSEL
  done
}

main_menu() {
  local sel=disk
  while true; do
    sel=$(dlg --title "Arch Linux Installer" --default-item "$sel" --cancel-label "Quit" \
      --menu "Go through each entry, then choose Install." 20 100 8 \
      disk "1. Disk/space : $(disk_plan)" \
      sys  "2. System     : $HOST_NAME | $TZ_NAME | $LOCALE" \
      user "3. User       : ${USERNAME:-<not set>}" \
      pkgs "4. Packages   : $(count_on PSEL) selected" \
      svcs "5. Services   : $(count_on SSEL) to enable" \
      opts "6. Options    : $(count_on OSEL) active" \
      go   ">> Review and INSTALL") || { dialog --yesno "Quit the installer?" 6 30 >/dev/tty && exit 0; continue; }
    case $sel in
      disk) choose_disk ;;
      sys)  edit_system ;;
      user) edit_user ;;
      pkgs) menu_packages ;;
      svcs) pick "Services to enable at boot" "$SVC_LIST" SSEL ;;
      opts) pick "Options" "$OPT_LIST" OSEL ;;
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
  [[ -n $USERNAME && $PASS_OK == 1 ]] || { msg "Set a username and password first."; return 1; }
  if [[ ${PSEL[caelestia-cli]:-off} == on && ${OSEL[yay]} != on ]]; then
    OSEL[yay]=on; msg "caelestia-cli is an AUR package, so the yay option was switched on."
  fi
  dialog --title "Summary" --yesno "Target:   $(disk_plan)
Host:     $HOST_NAME   TZ: $TZ_NAME   Locale: $LOCALE
User:     $USERNAME
Packages: $(count_on PSEL)   Services: $(count_on SSEL)   Options: $(count_on OSEL)

$(parts_line)
Subvolumes: @ @home @log @snapshots @pkg @docker @ollama @libvirt

Continue?" 17 70 >/dev/tty || return 1
  case $MODE in
    parts)
      dialog --colors --defaultno --title "\Z1WARNING: DATA LOSS\Zn" --yesno "\Z1\ZbThe content of $EFI_PART and $ROOT_PART will be PERMANENTLY ERASED.\Zn

Other partitions on $DISK are not touched. Arch Linux is installed into these two partitions.

Erase them and install?" 14 72 >/dev/tty ;;
    wipe)
      dialog --colors --defaultno --title "\Z1WARNING: DATA LOSS\Zn" --yesno "\Z1\ZbALL DATA ON $DISK WILL BE PERMANENTLY ERASED.\Zn

$(lsblk -no NAME,SIZE,FSTYPE,LABEL "$DISK" | head -12)

Erase the disk and install Arch Linux?" 20 72 >/dev/tty ;;
    shrink)
      dialog --colors --defaultno --title "\Z3WARNING: RESIZING A PARTITION\Zn" --yesno "$SHRINK_PART will be shrunk by $SHRINK_GIB GiB (filesystem, then partition table), then Arch is installed in the freed space.

Resizing can destroy data if it is interrupted. Make sure you have a backup.

Proceed?" 14 72 >/dev/tty ;;
    free)
      dialog --defaultno --title "Partition table change" --yesno "Two new partitions will be added to the free space on $DISK. Existing partitions are not modified.

Proceed?" 10 72 >/dev/tty ;;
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
  mount --mkdir "$P1" /mnt/boot/efi
}

# archpost.sh: from POST_URL, or from a local copy (next to this script, $PWD, /root, /tmp)
fetch_post() {
  local f src="${BASH_SOURCE[0]%/*}"
  [[ -s /tmp/archpost.sh ]] && { echo "Using /tmp/archpost.sh"; return 0; }
  if [[ -n $POST_URL && $POST_URL != *YOUR_USER* ]]; then
    curl -fsSL --retry 3 "$POST_URL" -o /tmp/archpost.sh && [[ -s /tmp/archpost.sh ]] && { echo "Downloaded archpost.sh from $POST_URL"; return 0; }
    echo "Download from $POST_URL failed."
  else
    echo "POST_URL is not set (still the YOUR_USER placeholder); looking for a local copy."
  fi
  for f in "$src/archpost.sh" "$PWD/archpost.sh" /root/archpost.sh; do
    [[ -s $f ]] && { cp "$f" /tmp/archpost.sh; echo "Using local copy $f"; return 0; }
  done
  echo "archpost.sh NOT FOUND. Fix: set POST_URL at the top of this script, or put the file at /tmp/archpost.sh"
  echo "(use the shell entry of the failure menu, e.g. scp it over), then choose retry."
  return 1
}

# ───────────────────────────────── stages ─────────────────────────────────────
st_live() {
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
  umount /mnt
  mount_target
  chattr +C /mnt/var/lib/libvirt
}

st_base() {
  mount_target
  echo "pacstrap: base system + $BASE_PKGS"
  pacstrap -K /mnt $BASE_PKGS
  genfstab -U /mnt > /mnt/etc/fstab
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
  fi
  # no *-debug split packages: they pin exact versions and block later AUR package swaps
  sed -i -E '/^OPTIONS=/ s/(^|[ (])!?debug/\1!debug/' /mnt/etc/makepkg.conf
  $CH pacman -Syu --noconfirm

  # temporary passwordless sudo for the unattended AUR builds and the unattended first-login post-install;
  # archpost.sh removes it when it finishes (or is cancelled)
  echo "$USERNAME ALL=(ALL) NOPASSWD: ALL" > /mnt/etc/sudoers.d/99-installer-tmp
  chmod 440 /mnt/etc/sudoers.d/99-installer-tmp
}

st_boot() {
  local rem=""
  mount_target
  [[ ${OSEL[removable]} == on ]] && rem="--removable"
  $CH grub-install --target=x86_64-efi --efi-directory=/boot/efi --bootloader-id=Arch $rem
  if [[ ${OSEL[osprober]} == on ]]; then
    if grep -q '^#\?GRUB_DISABLE_OS_PROBER' /mnt/etc/default/grub; then
      sed -i 's/^#\?GRUB_DISABLE_OS_PROBER=.*/GRUB_DISABLE_OS_PROBER=false/' /mnt/etc/default/grub
    else
      echo 'GRUB_DISABLE_OS_PROBER=false' >> /mnt/etc/default/grub
    fi
  fi
  $CH grub-mkconfig -o /boot/grub/grub.cfg
}

st_aur() {
  mount_target
  if [[ ${OSEL[yay]} != on ]]; then echo "yay disabled in Options: skipped."; return 0; fi
  if $CH command -v yay >/dev/null 2>&1; then echo "yay is already installed."; return 0; fi
  $CH runuser -l "$USERNAME" -c 'cd ~ && rm -rf yay-bin && git clone https://aur.archlinux.org/yay-bin.git && cd yay-bin && makepkg -si --noconfirm && cd .. && rm -rf yay-bin'
}

st_packages() {
  local k; local -a pk=()
  mount_target
  for k in "${!PSEL[@]}"; do [[ ${PSEL[$k]} == on ]] && pk+=("$k"); done

  # Audio stack first, with pipewire-jack named explicitly. Otherwise a package such as qemu-full pulls in
  # jack2 (the default provider under --noconfirm), which conflicts with pipewire-jack and aborts the
  # whole transaction with "conflicting dependencies".
  if [[ ${PSEL[pipewire-jack]:-off} == on ]]; then
    echo "Audio stack (pipewire-jack before everything else)"
    $CH pacman -S --needed --noconfirm pipewire pipewire-pulse pipewire-jack wireplumber
  fi

  if (( ${#pk[@]} )); then
    echo "Installing ${#pk[@]} packages (unattended)"
    if [[ ${OSEL[yay]} == on ]]; then
      $CH runuser -l "$USERNAME" -c "yay -S --needed --noconfirm --answerdiff None --answerclean None --answeredit None --answerupgrade None --removemake ${pk[*]}"
    else
      $CH pacman -S --needed --noconfirm "${pk[@]}"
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

st_services() {
  local u unit f d
  mount_target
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
    cat > "$home/.config/fish/conf.d/archpost-autostart.fish" <<'HOOK'
# archpost-autostart: first terminal in the desktop session starts the post-install (marker removed when done)
if status is-interactive; and set -q WAYLAND_DISPLAY; and test -e ~/.local/state/archpost.pending; and test -f ~/archpost.sh
    bash ~/archpost.sh --firstrun
end
HOOK
    # hand the choices over: archpost.sh enables the chosen services and pre-selects its steps from this file
    {
      for k in "${!SSEL[@]}"; do [[ ${SSEL[$k]} == on ]] && echo "svc=$k"; done
      for k in "${!PSEL[@]}"; do [[ ${PSEL[$k]} == on ]] && echo "pkg=$k"; done
      for k in "${!OSEL[@]}"; do [[ ${OSEL[$k]} == on ]] && echo "opt=$k"; done
    } | sort > "$home/.local/state/archinstall.choices"
    $CH chown -R "$USERNAME:$USERNAME" "/home/$USERNAME/.local" "/home/$USERNAME/.config" "/home/$USERNAME/.bashrc"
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

# ───────────────────────────────── main ───────────────────────────────────────
main_menu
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
