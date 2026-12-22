echo "AeroSpace: Option+Space opens the Chrome tab picker (island-chrome-tabs)"

CFG="$HOME/.config/aerospace/aerospace.toml"
[[ -f "$CFG" ]] || exit 0

# Idempotent: skip once the picker is bound, and never steal an existing alt-space.
# (Skipped when the portal is already bound under its newer name, island-portal.)
if ! grep -qE 'island-chrome-tabs|island-portal' "$CFG" && ! grep -qE '^alt-space[[:space:]]*=' "$CFG"; then
  tmp=$(mktemp)
  awk '
    { print }
    $0 == "[mode.main.binding]" && !done {
      print ""
      print "# --- Chrome tab picker (Option+Space) ---"
      print "# Native popup listing every open Chrome tab; type to filter, Enter to jump."
      print "alt-space = '\''exec-and-forget \"$HOME/.local/share/island-mac/bin/island-chrome-tabs\"'\''"
      done = 1
    }
  ' "$CFG" > "$tmp" && mv "$tmp" "$CFG"
  echo "  Bound alt-space to island-chrome-tabs"
fi

# Apply immediately if AeroSpace is running.
command -v aerospace >/dev/null 2>&1 && aerospace reload-config || true
