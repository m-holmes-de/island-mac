echo "claude: install the /hub-sync command (portal groups <-> Link hub)"

ISLAND_PATH="${ISLAND_PATH:-$HOME/.local/share/island-mac}"
SRC="$ISLAND_PATH/claude/commands/hub-sync.md"
DEST="$HOME/.claude/commands"

[[ -f "$SRC" ]] || exit 0
mkdir -p "$DEST"
# cp -n: a command you have since edited by hand is never overwritten.
if [[ -f "$DEST/hub-sync.md" ]]; then
  echo "  Command already present"
else
  cp -n "$SRC" "$DEST/"
  echo "  Installed — type /hub-sync in Claude Code"
fi
