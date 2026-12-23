# The portal (⌘Space) has its own repo: github.com/m-holmes-de/portal. Install or
# update it into ~/.local/share/portal. Non-fatal by design (always exits 0): without
# it ⌘Space does nothing, everything else works.
PORTAL_PATH="${PORTAL_PATH:-$HOME/.local/share/portal}"
PORTAL_REPO="${PORTAL_REPO:-git@github.com:m-holmes-de/portal.git}"

if [[ ! -f "$PORTAL_PATH/install.sh" ]]; then
  if [[ -d "$PORTAL_PATH" && -n "$(ls -A "$PORTAL_PATH" 2>/dev/null)" ]]; then
    echo "  $PORTAL_PATH exists but is not a portal install — skipping the portal"
    exit 0
  fi
  echo "  Cloning the portal…"
  git clone -q "$PORTAL_REPO" "$PORTAL_PATH" || { echo "  Couldn't clone $PORTAL_REPO — skipping the portal"; exit 0; }
elif [[ -d "$PORTAL_PATH/.git" ]]; then
  git -C "$PORTAL_PATH" pull -q --ff-only || echo "  Couldn't update the portal — keeping the installed version"
fi
# (A portal synced from a working copy, ~/Projects/portal/install.sh, has no .git here:
# it is updated by running that install.sh again.)

bash "$PORTAL_PATH/install.sh" || echo "  The portal's install.sh failed — see above"
exit 0
