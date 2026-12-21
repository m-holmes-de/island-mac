echo "Make F9 a plain F9 (no fn) on Apple keyboards + LaunchAgent that keeps it applied"

ISLAND_PATH="${ISLAND_PATH:-$HOME/.local/share/island-mac}"
[[ -x "$ISLAND_PATH/bin/island-keymap" ]] || exit 0

# Idempotent: merges one hidutil entry (other tools' remaps are kept) and
# (re)loads the LaunchAgent only when its plist changed.
"$ISLAND_PATH/bin/island-keymap" install
