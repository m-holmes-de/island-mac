echo "AeroSpace: Hyper+M just toggles fullscreen — the monocle mode is gone"

CFG="$HOME/.config/aerospace/aerospace.toml"
[[ -f "$CFG" ]] || exit 0
grep -qE '\[mode\.monocle\.binding\]|mode monocle' "$CFG" || exit 0

LINE="cmd-ctrl-alt-m = 'fullscreen'                            # M = Maximize (toggle: fill the screen / back to tiling)"
tmp=$(mktemp)
awk -v line="$LINE" '
  /^cmd-ctrl-alt-m[[:space:]]*=.*mode monocle/ { print line; next }
  # The monocle comment block, then the [mode.monocle.binding] section up to the next blank line.
  /^# --- Monocle/ { skip = 1; next }
  skip == 1 && /^#/ { next }
  skip == 1 { skip = 0 }
  $0 == "[mode.monocle.binding]" { skip = 2; next }
  skip == 2 && /^\[/ { skip = 0 }
  skip == 2 { if ($0 ~ /^[[:space:]]*$/) skip = 0; next }
  { print }
' "$CFG" > "$tmp" && mv "$tmp" "$CFG"
echo "  Hyper+M now toggles fullscreen; removed [mode.monocle.binding]"

# Leave monocle mode first if we are in it, then load the new config.
if command -v aerospace >/dev/null 2>&1; then
  aerospace mode main 2>/dev/null || true
  aerospace reload-config || true
fi
