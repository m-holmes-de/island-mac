# Compile island-mac's own native helpers. Non-fatal by design (always exits 0):
# island-picker-build skips when up to date or when there is no Swift compiler,
# and island-chrome-tabs falls back to `choose` without the binary.
island-picker-build || true
exit 0
