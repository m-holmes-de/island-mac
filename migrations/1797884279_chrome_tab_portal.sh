echo "Chrome tab portal: categories, workspaces and saved tab groups (Option+Space)"

ISLAND_PATH="${ISLAND_PATH:-$HOME/.local/share/island-mac}"

# Default category rules — never overwrites the user's own file.
if [[ -f "$ISLAND_PATH/config/island-mac/tab-categories.conf" ]]; then
  mkdir -p "$HOME/.config/island-mac"
  cp -n "$ISLAND_PATH/config/island-mac/tab-categories.conf" "$HOME/.config/island-mac/" 2>/dev/null || true
fi

# The portal needs the new picker (views, footer, saved groups). Rebuilds only
# when the source is newer than the binary; never fatal.
[[ -x "$ISLAND_PATH/bin/island-picker-build" ]] && "$ISLAND_PATH/bin/island-picker-build" || true
