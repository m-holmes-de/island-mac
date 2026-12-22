echo "⌘Space opens island-portal (apps, tabs, saved groups); Spotlight moves to Option+Space"

# Spotlight's shortcut is symbolic hotkey 64: character 32 (space), key code 49,
# modifiers 524288 = Option (1048576 = Command). Idempotent: rewrites the same value.
defaults write com.apple.symbolichotkeys AppleSymbolicHotKeys -dict-add 64 \
  "<dict><key>enabled</key><true/><key>value</key><dict><key>parameters</key><array><integer>32</integer><integer>49</integer><integer>524288</integer></array><key>type</key><string>standard</string></dict></dict>"
# Apply without logging out.
/System/Library/PrivateFrameworks/SystemAdministration.framework/Resources/activateSettings -u 2>/dev/null || true

CFG="$HOME/.config/aerospace/aerospace.toml"
[[ -f "$CFG" ]] || exit 0
LINE="cmd-space = 'exec-and-forget \"\$HOME/.local/share/island-mac/bin/island-portal\"'"

HEADER="# --- Portal (⌘Space; Spotlight is on Option+Space) ---"
DESC="# Apps, every open Chrome tab by category or workspace, and saved tab groups."
has_cmd=$(grep -cE '^cmd-space[[:space:]]*=' "$CFG" || true)

# Option+Space now belongs to Spotlight: the old portal block (only ours) becomes
# the ⌘Space one in place — or just goes when ⌘Space is already bound.
if grep -qE '^alt-space[[:space:]]*=.*island-chrome-tabs' "$CFG"; then
  tmp=$(mktemp)
  awk -v line="$LINE" -v header="$HEADER" -v desc="$DESC" -v has_cmd="$has_cmd" '
    /^# --- Chrome tab (picker|portal) \(Option\+Space\) ---$/ { next }
    /^# (Native popup listing every open Chrome tab|Every open Chrome tab by category)/ { next }
    /^alt-space[[:space:]]*=.*island-chrome-tabs/ {
      if (has_cmd == 0) { print header; print desc; print line }
      next
    }
    { print }' "$CFG" > "$tmp" && mv "$tmp" "$CFG"
  echo "  Moved the portal from Option+Space to ⌘Space"
fi

if ! grep -qE '^cmd-space[[:space:]]*=' "$CFG"; then
  tmp=$(mktemp)
  awk -v line="$LINE" -v header="$HEADER" -v desc="$DESC" '
    { print }
    $0 == "[mode.main.binding]" && !done { print ""; print header; print desc; print line; done = 1 }
  ' "$CFG" > "$tmp" && mv "$tmp" "$CFG"
  echo "  Bound ⌘Space to island-portal"
elif ! grep -q 'island-portal' "$CFG"; then
  echo "  ⌘Space is already bound to something else in $CFG — left as it is"
fi

# The picker gained app search: rebuild it (only when its source is newer).
ISLAND_PATH="${ISLAND_PATH:-$HOME/.local/share/island-mac}"
[[ -x "$ISLAND_PATH/bin/island-picker-build" ]] && "$ISLAND_PATH/bin/island-picker-build" || true

command -v aerospace >/dev/null 2>&1 && aerospace reload-config || true
