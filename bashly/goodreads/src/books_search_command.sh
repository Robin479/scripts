: # no-op, keeps the shellcheck directive below line-scoped
# shellcheck disable=SC2154 # args is bashly's global associative array
json="${args[--json]:-}"

# bashly joins repeated values %q-escaped; eval re-splits them.
words=()
eval "words=(${args[query]})"
query="${words[*]}"
if [[ -z "${query//[[:space:]]/}" ]]; then
  echo "error: the search query is empty" >&2
  exit 1
fi

result="$(gr::search_books "$query")" || {
  echo "error: could not search for: $query" >&2
  exit 1
}

if [[ -n "$json" ]]; then
  jq . <<< "$result"
  exit 0
fi

count="$(jq 'length' <<< "$result")"
if [[ "$count" -eq 0 ]]; then
  echo "No books found for: $query"
  exit 0
fi

{
  printf 'id\tauthor\ttitle\tpages\trating\tratings\turl\n'
  jq -r "$GR_TITLE_JQ_DEFS"'
    def trunc(n): if (length > n) then (.[0:(n - 1)] + "…") else . end;
    .[] | [
      .book_id,
      (.author // "?" | trunc(30)),
      (.title // "(no title)" | strip_tagline | trunc(60)),
      (.pages // "?" | tostring),
      (.rating // "?" | tostring),
      (.ratings // "?" | tostring),
      ("https://goodreads.com/book/show/" + .book_id)
    ] | @tsv
  ' <<< "$result"
} | column -t -s $'\t' -R 1,4,6

if [[ "$count" -ge "$GR_SEARCH_MAX_RESULTS" ]]; then
  echo
  echo "Goodreads returns at most $GR_SEARCH_MAX_RESULTS matches -- if yours is missing, add the author or search by ISBN."
fi
