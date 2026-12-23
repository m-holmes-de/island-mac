echo "⌘Space opens the portal in AeroSpace's monocle mode (Hyper+M) too"

CFG="$HOME/.config/aerospace/aerospace.toml"
[[ -f "$CFG" ]] || exit 0
grep -qxF '[mode.monocle.binding]' "$CFG" || exit 0

# Is cmd-space already bound inside the monocle section?
bound=$(awk '
  /^\[/ { in_mono = ($0 == "[mode.monocle.binding]") }
  in_mono && /^cmd-space[[:space:]]*=/ { print "yes" }' "$CFG")
[[ -n "$bound" ]] && exit 0

LINE="cmd-space = 'exec-and-forget \"\$HOME/.local/share/island-mac/bin/island-portal\"'"
tmp=$(mktemp)
awk -v line="$LINE" '
  { print }
  $0 == "[mode.monocle.binding]" && !done { print line; done = 1 }
' "$CFG" > "$tmp" && mv "$tmp" "$CFG"
echo "  Bound ⌘Space in monocle mode"

command -v aerospace >/dev/null 2>&1 && aerospace reload-config || true
