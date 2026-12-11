: # no-op
collection_dir="$(gr::collection_dir)"

files=()
for file in "$collection_dir"/*.json; do
  [[ -e "$file" ]] && files+=("$file")
done

if [[ "${#files[@]}" -eq 0 ]]; then
  echo "No collections yet. Run 'goodreads collections create <id>' to add one."
  exit 0
fi

lines="$(cat "${files[@]}" | jq -s -r '
  sort_by(.collection_id)
  | .[] | [
      .collection_id,
      (.title // "(untitled)"),
      ((.books // []) | length | tostring),
      ((.collections // []) | length | tostring),
      ((.books // []) | map(.added) | min // "-"),
      ((.books // []) | map(.added) | max // "-")
    ] | @tsv
')"

{
  printf 'id\ttitle\tbooks\tcollections\ttotal\tfirst added\tlast added\n'
  # total: books including referenced collections, recursively, each once.
  while IFS=$'\t' read -r cid ctitle cbooks crefs cfirst clast; do
    ctotal="$cbooks"
    if [[ "$crefs" -gt 0 ]]; then
      ctotal="$(GR_COLLECTION_QUIET=1 gr::collection_book_ids "$cid" | wc -l)"
    fi
    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$cid" "$ctitle" "$cbooks" "$crefs" "$ctotal" "$cfirst" "$clast"
  done <<< "$lines"
} | column -t -s $'\t' -R 3,4,5
