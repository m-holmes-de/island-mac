echo "Portal: give each saved tab group a stable area id (for the Link hub)"

DIR="$HOME/.config/island-mac/tab-groups"
[[ -d "$DIR" ]] || exit 0

# A group's id was its file name, which changes with every rename. Written into
# the file once, it stays. Idempotent: a group that has the line is left alone.
added=0
for file in "$DIR"/*.tabs; do
  [[ -s "$file" ]] || continue
  grep -q '^# area: ' "$file" && continue
  tmp=$(mktemp)
  awk -v area="$(basename "$file" .tabs)" '
    FNR == 1 && !/^#/ { print "# area: " area }
    { print }
    FNR == 1 && /^#/ { print "# area: " area }' "$file" > "$tmp"
  cat "$tmp" > "$file"  # keeps the file's own permissions
  rm -f "$tmp"
  added=$((added + 1))
done
echo "  $added group(s) updated"
