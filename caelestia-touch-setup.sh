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
