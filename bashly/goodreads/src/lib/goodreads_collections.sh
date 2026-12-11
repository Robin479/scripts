# Collections: named, locally curated lists of books (e.g. "read", "prefs").
# Schema: {collection_id, title, url, books: [{book_id, added, pref?}],
# collections: [<collection_id>...]}, books kept sorted by numeric book_id,
# collections (references to other collections) sorted and unique. url and
# collections are optional (absent in older files = null / []).

gr::collection_dir() {
  echo "$(gr::data_dir)/collections"
}

gr::collection_file() {
  echo "$(gr::collection_dir)/$1.json"
}

# Prints collection $1's file path, or errors (return 1) if it doesn't exist.
gr::require_collection_file() {
  local id="$1"
  local file
  file="$(gr::collection_file "$id")"
  if [[ ! -f "$file" ]]; then
    echo "error: no collection $id" >&2
    return 1
  fi
  echo "$file"
}

# Normalizes a book reference to its numeric id: a bare id, '<id>-<slug>',
# '<id>.<Slug>', or a .../book/show/<id>... URL. Returns 1 if none found.
gr::parse_book_ref() {
  local ref="$1"
  ref="${ref##*/book/show/}"
  if [[ "$ref" =~ ^([0-9]+)([-._].*)?$ ]]; then
    echo "${BASH_REMATCH[1]}"
  else
    return 1
  fi
}

# Splits $1 on commas/whitespace and prints each book ref's id, one per line.
# Errors (return 1) on the first unparseable ref.
gr::parse_book_refs() {
  local refs ref id
  read -r -a refs <<< "${1//,/ }"
  for ref in "${refs[@]}"; do
    if ! id="$(gr::parse_book_ref "$ref")"; then
      echo "error: not a book id or goodreads book URL: $ref" >&2
      return 1
    fi
    echo "$id"
  done
}

# True if $1 is a valid preference value: a decimal number in [-1, 1].
gr::valid_pref() {
  local p="$1"
  [[ "$p" =~ ^[-+]?([0-9]+\.?[0-9]*|\.[0-9]+)$ ]] || return 1
  jq -en --argjson p "${p#+}" '$p >= -1 and $p <= 1' > /dev/null 2>&1
}

gr::create_collection() {
  local id="$1" title="$2"
  mkdir -p "$(gr::collection_dir)"
  jq -n -S \
    --arg id "$id" \
    --arg title "$title" \
    '{collection_id: $id, title: ($title | if . == "" then null else . end), url: null, books: [], collections: []}' \
    > "$(gr::collection_file "$id")"
}

# Sets field $2 (title or url) of collection $1 to $3; "" stores null.
gr::update_collection_field() {
  local id="$1" field="$2" value="$3"
  local file
  file="$(gr::require_collection_file "$id")" || return 1

  local tmp_file
  tmp_file="$(mktemp)"
  trap 'rm -f "$tmp_file"; trap - RETURN' RETURN

  jq -S --arg field "$field" --arg value "$value" '.[$field] = ($value | if . == "" then null else . end)' "$file" > "$tmp_file" || return 1
  mv "$tmp_file" "$file"
}

# Adds a reference to collection $2 (kept sorted/unique). Prints "added" or
# "already referenced" (nothing written then). Doesn't check that $2 exists
# or whether this closes a cycle -- callers validate/report that.
gr::add_collection_ref() {
  local id="$1" ref="$2"
  local file
  file="$(gr::require_collection_file "$id")" || return 1

  if jq -e --arg r "$ref" '(.collections // []) | index($r)' "$file" > /dev/null; then
    echo "already referenced"
    return 0
  fi

  local tmp_file
  tmp_file="$(mktemp)"
  trap 'rm -f "$tmp_file"; trap - RETURN' RETURN

  jq -S --arg r "$ref" '.collections = ((.collections // []) + [$r] | unique)' "$file" > "$tmp_file" || return 1
  mv "$tmp_file" "$file"
  echo "added"
}

# Returns 1 (nothing written) if $2 isn't referenced by collection $1.
gr::remove_collection_ref() {
  local id="$1" ref="$2"
  local file
  file="$(gr::require_collection_file "$id")" || return 1

  if ! jq -e --arg r "$ref" '(.collections // []) | index($r)' "$file" > /dev/null; then
    return 1
  fi

  local tmp_file
  tmp_file="$(mktemp)"
  trap 'rm -f "$tmp_file"; trap - RETURN' RETURN

  jq -S --arg r "$ref" '.collections = ((.collections // []) - [$r])' "$file" > "$tmp_file" || return 1
  mv "$tmp_file" "$file"
}

gr::clear_collection_refs() {
  local id="$1"
  local file
  file="$(gr::require_collection_file "$id")" || return 1

  local tmp_file
  tmp_file="$(mktemp)"
  trap 'rm -f "$tmp_file"; trap - RETURN' RETURN

  jq -S '.collections = []' "$file" > "$tmp_file" || return 1
  mv "$tmp_file" "$file"
}

# Prints the ids of the given collections and of every collection they
# reference, recursively, one per line, each once (breadth-first, roots
# first). A visited set makes reference cycles (including self-references)
# harmless. A reference to a missing collection is skipped with a warning
# (unless $GR_COLLECTION_QUIET is set); a missing root is skipped too, so
# callers should validate roots (gr::require_collection_file) first.
gr::collection_closure() {
  local -A seen=()
  local -a queue=("$@")
  local id file ref
  local i=0
  while (( i < ${#queue[@]} )); do
    id="${queue[i]}"
    i=$((i + 1))
    [[ -n "${seen[$id]:-}" ]] && continue
    seen[$id]=1
    file="$(gr::collection_file "$id")"
    [[ -f "$file" ]] || continue
    echo "$id"
    while IFS= read -r ref; do
      [[ -z "$ref" ]] && continue
      if [[ ! -f "$(gr::collection_file "$ref")" ]]; then
        [[ -n "${GR_COLLECTION_QUIET:-}" ]] || echo "warning: collection $id references missing collection $ref -- skipped" >&2
        continue
      fi
      queue+=("$ref")
    done < <(jq -r '(.collections // [])[]' "$file")
  done
}

# Prints the de-duplicated book ids (numeric order) of the given collections
# and every collection they reference, recursively (see
# gr::collection_closure).
gr::collection_book_ids() {
  local -a ids files=()
  mapfile -t ids < <(gr::collection_closure "$@")
  local id
  for id in "${ids[@]}"; do
    files+=("$(gr::collection_file "$id")")
  done
  [[ "${#files[@]}" -eq 0 ]] && return 0
  jq -r '(.books // [])[].book_id' "${files[@]}" | sort -n -u
}

# True if collection $1 can reach itself through its references.
gr::collection_in_cycle() {
  local id="$1" ref
  local -a refs
  mapfile -t refs < <(jq -r '(.collections // [])[]' "$(gr::collection_file "$id")")
  [[ "${#refs[@]}" -eq 0 ]] && return 1
  while IFS= read -r ref; do
    [[ "$ref" == "$id" ]] && return 0
  done < <(GR_COLLECTION_QUIET=1 gr::collection_closure "${refs[@]}")
  return 1
}

# Prints "<kind> <id>" for each collection (kind "collection") and challenge
# (kind "challenge") that directly references collection $1.
gr::collection_referrers() {
  local target="$1" file
  for file in "$(gr::collection_dir)"/*.json; do
    [[ -e "$file" ]] || continue
    jq -r --arg t "$target" 'select((.collections // []) | index($t)) | "collection \(.collection_id)"' "$file"
  done
  for file in "$(gr::challenge_dir)"/*.json; do
    [[ -e "$file" ]] || continue
    jq -r --arg t "$target" 'select(any((.collections // [])[]; .collection_id == $t)) | "challenge \(.challenge_id)"' "$file"
  done
}

gr::update_collection_title() {
  gr::update_collection_field "$1" title "$2"
}

# Upserts book $2. $3 = added date (YYYY-MM-DD), $4 = pref; for each, ""
# keeps an existing entry's value (a new entry gets today / no pref), and
# "-" (pref only) removes it. Prints "added" or "updated".
gr::add_collection_book() {
  local id="$1" book_id="$2" added="${3:-}" pref="${4:-}"
  local file
  file="$(gr::require_collection_file "$id")" || return 1

  local tmp_file
  tmp_file="$(mktemp)"
  trap 'rm -f "$tmp_file"; trap - RETURN' RETURN

  local outcome=added
  if jq -e --arg b "$book_id" 'any(.books[]?; .book_id == $b)' "$file" > /dev/null; then
    outcome=updated
  fi

  jq -S \
    --arg b "$book_id" \
    --arg added "$added" \
    --arg today "$(date +%Y-%m-%d)" \
    --arg pref "$pref" \
    '
      def apply:
        (if $added != "" then .added = $added else . end)
        | (if $pref == "-" then del(.pref)
           elif $pref != "" then .pref = ($pref | ltrimstr("+") | tonumber)
           else . end);
      if any(.books[]?; .book_id == $b) then
        .books |= map(if .book_id == $b then apply else . end)
      else
        .books += [{book_id: $b, added: $today} | apply]
      end
      | .books |= sort_by(.book_id | tonumber)
    ' "$file" > "$tmp_file" || return 1

  mv "$tmp_file" "$file"
  echo "$outcome"
}

# Returns 1 (nothing written) if the book isn't in the collection.
gr::remove_collection_book() {
  local id="$1" book_id="$2"
  local file
  file="$(gr::require_collection_file "$id")" || return 1

  if ! jq -e --arg b "$book_id" 'any(.books[]?; .book_id == $b)' "$file" > /dev/null; then
    return 1
  fi

  local tmp_file
  tmp_file="$(mktemp)"
  trap 'rm -f "$tmp_file"; trap - RETURN' RETURN

  jq -S --arg b "$book_id" '.books |= map(select(.book_id != $b))' "$file" > "$tmp_file" || return 1
  mv "$tmp_file" "$file"
}

gr::clear_collection_books() {
  local id="$1"
  local file
  file="$(gr::require_collection_file "$id")" || return 1

  local tmp_file
  tmp_file="$(mktemp)"
  trap 'rm -f "$tmp_file"; trap - RETURN' RETURN

  jq -S '.books = []' "$file" > "$tmp_file" || return 1
  mv "$tmp_file" "$file"
}

# Splits $1 on commas/whitespace and prints each collection id, one per
# line. With $2 = "existing", errors (return 1) on the first id that isn't
# an existing collection.
gr::parse_collection_refs() {
  local refs ref
  read -r -a refs <<< "${1//,/ }"
  for ref in "${refs[@]}"; do
    if [[ "$ref" == */* ]]; then
      echo "error: collection ids must not contain '/': $ref" >&2
      return 1
    fi
    if [[ "${2:-}" == existing && ! -f "$(gr::collection_file "$ref")" ]]; then
      echo "error: no collection $ref" >&2
      return 1
    fi
    echo "$ref"
  done
}

# Prints a note if collection $1 is now part of a reference cycle (allowed,
# resolution is cycle-safe, but probably unintended).
gr::note_collection_cycle() {
  if gr::collection_in_cycle "$1"; then
    echo "note: collection $1 is part of a reference cycle (harmless, its books are resolved once)" >&2
  fi
}
