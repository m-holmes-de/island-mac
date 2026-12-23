echo "Portal: it has its own repo now — point ⌘Space at ~/.local/share/portal"
CONF="$HOME/.config/aerospace/aerospace.toml"
OLD='.local/share/island-mac/bin/island-portal'
NEW='.local/share/portal/bin/island-portal'

# Install it first when the installer hasn't (island-migrate on its own).
ISLAND_PATH="${ISLAND_PATH:-$HOME/.local/share/island-mac}"
if [[ ! -x "$HOME/$NEW" && -f "$ISLAND_PATH/install/post-install/portal.sh" ]]; then
  bash "$ISLAND_PATH/install/post-install/portal.sh"
fi
[[ -x "$HOME/$NEW" ]] || echo "  The portal isn't installed — ⌘Space does nothing until it is (see the island-mac README)"

[[ -f "$CONF" ]] || exit 0
if grep -q "$OLD\|island-mac/bin/island-chrome-tabs" "$CONF"; then
  sed -i '' -e "s|$OLD|$NEW|g" -e "s|\.local/share/island-mac/bin/island-chrome-tabs|$NEW|g" "$CONF"
  echo "  ⌘Space now runs $NEW"
  command -v aerospace >/dev/null 2>&1 && aerospace reload-config >/dev/null 2>&1 || true
else
  echo "  Nothing to change"
fi
# The old picker build (the portal builds its own under ~/.local/state/portal).
rm -f "$HOME/.local/state/island-mac/bin/island-picker"
exit 0
