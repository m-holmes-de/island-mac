echo "Build island-picker (Chrome tab picker with favicons, grouped by window)"

ISLAND_PATH="${ISLAND_PATH:-$HOME/.local/share/island-mac}"
[[ -x "$ISLAND_PATH/bin/island-picker-build" ]] || exit 0

# Idempotent and never fatal: skips when the binary is newer than its source or
# when swiftc is missing (island-chrome-tabs then keeps using `choose`).
"$ISLAND_PATH/bin/island-picker-build" || true
