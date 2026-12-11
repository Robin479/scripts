: # no-op, keeps the shellcheck directive below line-scoped
# shellcheck disable=SC2154 # args is bashly's global associative array
id="${args[challenge_id]:-}"
json="${args[--json]:-}"

# No id: the unfinished challenge ending soonest, else the latest ended one.
if [[ -z "$id" ]]; then
  id="$(gr::default_challenge_id "$(date +%Y-%m-%d)")" || {
    echo "error: no challenges yet. Run 'goodreads challenges create' to add one." >&2
    exit 1
  }
fi

file="$(gr::require_challenge_file "$id")" || exit 1

if [[ -n "$json" ]]; then
  cat "$file"
  exit 0
fi

today="$(date +%Y-%m-%d)"

# Cached publish dates of the linked posts (default start of their windows).
published='{}'
while IFS= read -r bid; do
  [[ -z "$bid" ]] && continue
  published="$(jq -c --arg b "$bid" --arg d "$(gr::blog_published "$bid")" '.[$b] = (if $d == "" then null else $d end)' <<< "$published")"
done < <(jq -r '(.blogs // [])[].blog_id' "$file")

# Prepends jq defs from lib/goodreads_challenges.sh to the program. A list's
# window is shown only where it differs from the challenge's.
result="$(jq --arg today "$today" --argjson published "$published" "$GR_CHALLENGE_STATUS_JQ_DEF$GR_CHALLENGE_LINK_WINDOW_JQ_DEF"'
  {start, end: .end} as $c
  | def window($p): link_window($c; $p) | if . == $c then "" else "window \(.start) to \(.end)" end;
  {
    meta: [
      (.title // "(untitled)"),
      "\(.start) to \(.end) (\(challenge_status($today)))"
    ],
    blogs: [(.blogs // [])[] | [
      .blog_id,
      (.name // "(unnamed)"),
      ("https://www.goodreads.com/blog/show/" + .blog_id),
      window($published[.blog_id])
    ] | @tsv],
    collections: [(.collections // [])[] | [
      .collection_id,
      (.name // "(unnamed)"),
      window(null)
    ] | @tsv],
    badges: [(.count_badges // [])[] | [
      (.count | tostring),
      (.name // "(unnamed)")
    ] | @tsv]
  }
' "$file")"

jq -r '.meta[]' <<< "$result"

blogs_count="$(jq -r '.blogs | length' <<< "$result")"
if [[ "$blogs_count" -gt 0 ]]; then
  echo
  echo "Blogs ($blogs_count):"
  jq -r '.blogs[]' <<< "$result" | column -t -s $'\t' -R 1 | sed 's/^/  /'
fi

collections_count="$(jq -r '.collections | length' <<< "$result")"
if [[ "$collections_count" -gt 0 ]]; then
  echo
  echo "Collections ($collections_count):"
  # Book counts include referenced collections, recursively.
  jq -r '.collections[]' <<< "$result" \
    | while IFS=$'\t' read -r cid cname cwindow; do
        cfile="$(gr::collection_file "$cid")"
        curl_=""
        if [[ -f "$cfile" ]]; then
          cbooks="$(GR_COLLECTION_QUIET=1 gr::collection_book_ids "$cid" | wc -l) books"
          curl_="$(jq -r '.url // empty' "$cfile")"
        else
          cbooks="(missing)"
        fi
        # Like the blogs table's url column; empty when the collection has none.
        printf '%s\t%s\t%s\t%s\t%s\n' "$cid" "$cname" "$cbooks" "$curl_" "$cwindow"
      done \
    | column -t -s $'\t' | sed 's/^/  /'
fi

badges_count="$(jq -r '.badges | length' <<< "$result")"
if [[ "$badges_count" -gt 0 ]]; then
  echo
  echo "Badges ($badges_count):"
  jq -r '.badges[]' <<< "$result" | column -t -s $'\t' -R 1 | sed 's/^/  /'
fi
