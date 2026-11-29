#!/usr/bin/env bash
# ──────────────────────────────────────────────────────────────────────────────
# Arch Linux TUI installer (btrfs + zstd + subvolumes, GRUB/UEFI)
# Run from the Arch live ISO:
#   bash <(curl -fsSL https://raw.githubusercontent.com/YOUR_USER/YOUR_REPO/main/archinstall.sh)
# Short form (make an is.gd link with alias "archx" pointing at the raw URL above):
#   bash <(curl -sL is.gd/archx)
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
POST_URL="https://raw.githubusercontent.com/YOUR_USER/YOUR_REPO/main/archpost.sh"

# Arch's ollama/ollama-rocm 0.40.17-1 were mismatched (backend needs libggml-base.so.1, ollama ships .so.0),
# so ROCm silently fell back to CPU. If that is detected after install, these versions are installed from
# the Arch Linux Archive and pinned in IgnorePkg. Unpin when a fixed build lands.
OLLAMA_PIN="0.40.14-1"

# GPU-specific packages (Vulkan driver, amdgpu_top, Ollama backend, NVIDIA drivers...) are installed by
# archpost.sh after the first boot, where you choose NVIDIA / Radeon / Intel or automatic detection.

# Always installed by pacstrap (not selectable):
BASE_PKGS="base linux linux-firmware btrfs-progs grub efibootmgr grub-btrfs inotify-tools pacman-contrib networkmanager vim nano sudo git base-devel openssh os-prober ntfs-3g"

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
caelestia-cli|Caelestia CLI (AUR)|off'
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
ollamachown|Ollama: chown data dir + GPU access (render,video)|on'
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

Nothing is changed until you start the installation." 26 80 3 \
    free   "Use free space (existing partitions untouched)" \
    shrink "Shrink one partition to make room" \
    wipe   "ERASE the whole disk") || return 0
  case $m in
    free)   pick_free "$d"   || true ;;
    shrink) pick_shrink "$d" || true ;;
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

review() {
  [[ -n $DISK && -n $MODE ]]          || { msg "Choose a disk and an install mode first (entry 1)."; return 1; }
  [[ -n $USERNAME && $PASS_OK == 1 ]] || { msg "Set a username and password first."; return 1; }
  dialog --title "Summary" --yesno "Target:   $(disk_plan)
Host:     $HOST_NAME   TZ: $TZ_NAME   Locale: $LOCALE
User:     $USERNAME
Packages: $(count_on PSEL)   Services: $(count_on SSEL)   Options: $(count_on OSEL)

New partitions: 1 GiB EFI (FAT32) + ${ARCH_GIB} GiB btrfs (zstd:1)
Subvolumes: @ @home @log @snapshots @pkg @docker @ollama @libvirt

Continue?" 17 70 >/dev/tty || return 1
  case $MODE in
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
do_shrink() {
  local part=$SHRINK_PART fs size newsize fssize newsec start SS
  SS=$(blockdev --getss "$DISK")
  fs=$(lsblk -no FSTYPE "$part"); size=$(blockdev --getsize64 "$part")
  newsize=$(( (size - SHRINK_GIB * GiB) / MiB * MiB ))
  fssize=$(( newsize - MiB ))
  echo "==> Shrinking $part ($fs): $((size / MiB)) MiB -> $((newsize / MiB)) MiB"
  umount "$part" 2>/dev/null || true
  sfdisk --dump "$DISK" > /tmp/partition-table-before.dump
  echo "(partition table backup: /tmp/partition-table-before.dump)"
  case $fs in
    ntfs)
      echo y | ntfsresize --force --no-action --no-progress-bar --size "$fssize" "$part"
      echo y | ntfsresize --force --no-progress-bar --size "$fssize" "$part" ;;
    ext2|ext3|ext4)
      e2fsck -f -y "$part" || [[ $? -le 1 ]]
      resize2fs "$part" "$((fssize / 1024))K" ;;
    btrfs)
      mkdir -p /tmp/rs; mount "$part" /tmp/rs
      btrfs filesystem resize "$fssize" /tmp/rs
      umount /tmp/rs ;;
    *) echo "Unsupported filesystem: $fs"; return 1 ;;
  esac
  newsec=$(( newsize / SS ))
  start=$(awk -v p="$part" '$1==p { match($0,/start= *[0-9]+/); s=substr($0,RSTART,RLENGTH); gsub(/[^0-9]/,"",s); print s }' /tmp/partition-table-before.dump)
  [[ -n $start ]] || { echo "Could not read partition start."; return 1; }
  awk -v p="$part" -v n="$newsec" '$1==p { sub(/size= *[0-9]+/, "size=" n) } { print }' /tmp/partition-table-before.dump > /tmp/partition-table-new.dump
  sfdisk --no-reread "$DISK" < /tmp/partition-table-new.dump
  partprobe "$DISK"; udevadm settle; sleep 1
  SHRINK_START_B=$(align_up $(( (start + newsec) * SS )))
}

run_install() {
  set -eE
  trap 'echo; echo "!!! FAILED at line $LINENO. See $LOG"; exit 1' ERR
  exec > >(tee -a "$LOG") 2>&1
  clear

  local k P1="" P2=""
  local O="noatime,compress=zstd:1,space_cache=v2"
  local CH="arch-chroot /mnt"

  local SS LBL startB rsize reg pt
  SS=$(blockdev --getss "$DISK"); LBL="arch$(date +%s)"
  pt=$(lsblk -dno PTTYPE "$DISK")
  umount -R /mnt 2>/dev/null || true
  swapoff -a 2>/dev/null || true

  case $MODE in
    wipe)
      echo "==> Erasing $DISK"
      wipefs -af "$DISK"; sgdisk -Z "$DISK"; sgdisk -o "$DISK"
      startB=$MiB ;;
    free)
      echo "==> Using free space on $DISK"
      reg=$(largest_free "$DISK"); [[ -n $reg ]] || { echo "No free space found."; exit 1; }
      read -r startB _ rsize <<<"$reg"; startB=$(align_up "$startB")
      (( rsize >= (ARCH_GIB + 1) * GiB + 2 * MiB )) || { echo "Free block is too small now."; exit 1; }
      [[ -n $pt ]] || sgdisk -o "$DISK" ;;
    shrink)
      do_shrink
      startB=$SHRINK_START_B ;;
  esac

  echo "==> Creating partitions at byte $startB"
  local s1=$(( startB / SS )) per=$(( GiB / SS ))
  sgdisk -n "0:${s1}:+1G"                      -t 0:ef00 -c "0:${LBL}-efi"  "$DISK"
  sgdisk -n "0:$((s1 + per)):+${ARCH_GIB}G"    -t 0:8300 -c "0:${LBL}-root" "$DISK"
  partprobe "$DISK"; udevadm settle; sleep 1
  P1=$(lsblk -lnpo NAME,PARTLABEL "$DISK" | awk -v l="${LBL}-efi"  '$2==l{print $1}')
  P2=$(lsblk -lnpo NAME,PARTLABEL "$DISK" | awk -v l="${LBL}-root" '$2==l{print $1}')
  [[ -b $P1 && -b $P2 ]] || { echo "New partitions not found."; exit 1; }
  echo "EFI: $P1   root: $P2"

  echo "==> Filesystems and subvolumes"
  mkfs.fat -F32 "$P1"
  mkfs.btrfs -f -L arch "$P2"
  mount "$P2" /mnt
  for s in @ @home @log @snapshots @pkg @docker @ollama @libvirt; do btrfs subvolume create /mnt/$s; done
  umount /mnt
  mount -o "$O,subvol=@" "$P2" /mnt
  for m in home:@home var/log:@log .snapshots:@snapshots var/cache/pacman/pkg:@pkg \
           var/lib/docker:@docker var/lib/ollama:@ollama var/lib/libvirt:@libvirt; do
    mount --mkdir -o "$O,subvol=${m#*:}" "$P2" "/mnt/${m%%:*}"
  done
  chattr +C /mnt/var/lib/libvirt
  mount --mkdir "$P1" /mnt/boot/efi

  echo "==> pacstrap"
  pacstrap -K /mnt $BASE_PKGS
  genfstab -U /mnt >> /mnt/etc/fstab

  echo "==> System config"
  $CH ln -sf "/usr/share/zoneinfo/$TZ_NAME" /etc/localtime
  $CH hwclock --systohc
  sed -i "s/^#\(${LOCALE} UTF-8\)/\1/" /mnt/etc/locale.gen
  $CH locale-gen
  echo "LANG=$LOCALE" > /mnt/etc/locale.conf
  echo "$HOST_NAME"   > /mnt/etc/hostname

  $CH useradd -mG wheel -s /bin/bash "$USERNAME"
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

  echo "==> GRUB"
  local rem=""; [[ ${OSEL[removable]} == on ]] && rem="--removable"
  $CH grub-install --target=x86_64-efi --efi-directory=/boot/efi --bootloader-id=Arch $rem
  if [[ ${OSEL[osprober]} == on ]]; then
    grep -q '^#\?GRUB_DISABLE_OS_PROBER' /mnt/etc/default/grub \
      && sed -i 's/^#\?GRUB_DISABLE_OS_PROBER=.*/GRUB_DISABLE_OS_PROBER=false/' /mnt/etc/default/grub \
      || echo 'GRUB_DISABLE_OS_PROBER=false' >> /mnt/etc/default/grub
  fi
  $CH grub-mkconfig -o /boot/grub/grub.cfg

  # temporary passwordless sudo for AUR builds
  echo "$USERNAME ALL=(ALL) NOPASSWD: ALL" > /mnt/etc/sudoers.d/99-installer-tmp
  chmod 440 /mnt/etc/sudoers.d/99-installer-tmp

  local -a pk=()
  for k in "${!PSEL[@]}"; do [[ ${PSEL[$k]} == on ]] && pk+=("$k"); done

  if [[ ${OSEL[yay]} == on ]]; then
    echo "==> yay"
    $CH runuser -l "$USERNAME" -c 'cd ~ && rm -rf yay-bin && git clone https://aur.archlinux.org/yay-bin.git && cd yay-bin && makepkg -si --noconfirm && cd .. && rm -rf yay-bin'
  fi

  # Audio stack first, with pipewire-jack named explicitly. Otherwise a package such as qemu-full pulls in
  # jack2 (the default provider under --noconfirm), which conflicts with pipewire-jack and aborts the
  # whole transaction with "conflicting dependencies".
  if [[ ${PSEL[pipewire-jack]:-off} == on ]]; then
    echo "==> Audio stack (pipewire-jack before everything else)"
    $CH pacman -S --needed --noconfirm pipewire pipewire-pulse pipewire-jack wireplumber
  fi

  if ((${#pk[@]})); then
    echo "==> Installing ${#pk[@]} packages"
    if [[ ${OSEL[yay]} == on ]]; then
      $CH runuser -l "$USERNAME" -c "yay -S --needed --noconfirm --answerdiff None --answerclean None ${pk[*]}"
    else
      $CH pacman -S --needed --noconfirm "${pk[@]}"
    fi
  fi

  if [[ ${PSEL[ollama-rocm]:-off} == on ]]; then
    echo "==> Checking ollama-rocm backend"
    if $CH bash -c 'for f in /usr/lib/ollama/rocm_*/libggml-hip.so; do ldd "$f" 2>&1 | grep -q "not found" && exit 1; done; exit 0'; then
      echo "ollama-rocm backend loads fine."
    else
      echo "ollama-rocm backend is broken (missing libggml-base) -> installing $OLLAMA_PIN from the Arch archive"
      A=https://archive.archlinux.org/packages/o
      if $CH pacman -U --noconfirm "$A/ollama/ollama-$OLLAMA_PIN-x86_64.pkg.tar.zst" "$A/ollama-rocm/ollama-rocm-$OLLAMA_PIN-x86_64.pkg.tar.zst"; then
        if grep -q '^IgnorePkg' /mnt/etc/pacman.conf; then
          sed -i -E '/^IgnorePkg/ s/$/ ollama ollama-rocm/' /mnt/etc/pacman.conf
        else
          sed -i '/^\[options\]/a IgnorePkg = ollama ollama-rocm' /mnt/etc/pacman.conf
        fi
      else
        echo "WARNING: could not install the pinned version; Ollama will run on CPU until this is fixed."
      fi
    fi
  fi

  echo "==> Post-config"
  if [[ ${OSEL[greetcfg]} == on && ${PSEL[greetd]:-off} == on ]]; then
    local cmd="start-hyprland"; [[ -x /mnt/usr/bin/start-hyprland ]] || cmd="Hyprland"
    cat > /mnt/etc/greetd/config.toml <<EOF
[terminal]
vt = 1

[default_session]
command = "tuigreet --remember --cmd $cmd"
user = "greeter"
EOF
  fi
  if [[ ${OSEL[groups]} == on ]]; then
    local g
    for g in render video docker libvirt; do
      getent group "$g" >/dev/null 2>&1 || grep -q "^$g:" /mnt/etc/group && $CH usermod -aG "$g" "$USERNAME"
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

  echo "==> Enabling services"
  local u
  for u in "${!SSEL[@]}"; do
    [[ ${SSEL[$u]} == on ]] || continue
    local unit=$u; [[ $u == *.* ]] || unit="$u.service"
    if [[ -e /mnt/usr/lib/systemd/system/$unit || -e /mnt/etc/systemd/system/$unit ]]; then
      $CH systemctl enable "$unit"
    else
      echo "   skip $unit (not installed)"
    fi
  done

  rm -f /mnt/etc/sudoers.d/99-installer-tmp
  if [[ -n $POST_URL ]] && curl -fsSL "$POST_URL" -o "/mnt/home/$USERNAME/archpost.sh"; then
    $CH chown "$USERNAME:$USERNAME" "/home/$USERNAME/archpost.sh"
    $CH chmod +x "/home/$USERNAME/archpost.sh"
    echo "Part 2 saved to ~/archpost.sh"
  fi
  cp "$LOG" /mnt/home/"$USERNAME"/archinstall.log 2>/dev/null || true
  sync
  umount -R /mnt
  echo; echo "==> DONE"
}

# ───────────────────────────────── main ───────────────────────────────────────
main_menu
( run_install )
rc=$?
if ((rc == 0)); then
  dialog --msgbox "Installation finished.

Detach the ISO, then reboot.
Services are enabled and will start on first boot.
After logging into Hyprland, run: bash ~/archpost.sh
(GPU drivers + Ollama backend, Caelestia, snapper, containers)." 12 62 >/dev/tty
  dialog --yesno "Reboot now?" 6 24 >/dev/tty && reboot
else
  echo "Install failed (exit $rc). Log: $LOG"
fi
