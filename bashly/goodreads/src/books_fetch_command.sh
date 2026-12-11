: # no-op, keeps the shellcheck directive below line-scoped
# shellcheck disable=SC2154 # args is bashly's global associative array
all="${args[--all]:-}"
update_flag="${args[--update]:-}"
book_ids="${args[book_id]:-}"
blog_ids="${args[--blog]:-}"
challenge_ids=()
collection_ids=()
# bashly joins repeated values %q-escaped; eval re-splits them.
[[ -n "${args[--challenge]:-}" ]] && eval "challenge_ids=(${args[--challenge]})"
[[ -n "${args[--collection]:-}" ]] && eval "collection_ids=(${args[--collection]})"
# Plain if: $(...) would break gr::fetch_quiet's tty check, `&&` trips set -e.
quiet=""
if gr::fetch_quiet "${args[--batch]:-}"; then
  quiet=1
fi

# Resolve curl before gr::run_fetch's per-item subshells (memoization wouldn't survive them).
gr::offline || gr::init_curl_cmd || exit 1

if [[ -n "$all" && ( -n "$book_ids" || -n "$blog_ids" || "${#challenge_ids[@]}" -gt 0 || "${#collection_ids[@]}" -gt 0 ) ]]; then
  echo "error: --all and specific book ids (directly, via --blog, --collection, or --challenge) are mutually exclusive" >&2
  exit 1
fi

# Nothing to fetch given: the default challenge, as 'challenges get' picks it.
if [[ -z "$all" && -z "$book_ids" && -z "$blog_ids" && "${#challenge_ids[@]}" -eq 0 && "${#collection_ids[@]}" -eq 0 ]]; then
  default_id="$(gr::default_challenge_id "$(date +%Y-%m-%d)")" || {
    echo "error: no challenges yet. Give one or more book ids, --blog <blog_id>, --collection <collection_id>, or --all, or run 'goodreads challenges create'." >&2
    exit 1
  }
  challenge_ids=("$default_id")
fi

if [[ "${#challenge_ids[@]}" -gt 0 ]]; then
  for challenge_id in "${challenge_ids[@]}"; do
    challenge_file="$(gr::require_challenge_file "$challenge_id")" || exit 1
    challenge_blog_ids="$(jq -r '.blogs[]?.blog_id' "$challenge_file")"
    mapfile -t challenge_collection_ids < <(jq -r '(.collections // [])[].collection_id' "$challenge_file")
    if [[ -z "$challenge_blog_ids" && "${#challenge_collection_ids[@]}" -eq 0 ]]; then
      echo "note: challenge $challenge_id has no linked blog posts or collections" >&2
    fi
    blog_ids="${blog_ids} ${challenge_blog_ids}"
    collection_ids+=("${challenge_collection_ids[@]}")
  done
  # Dedup: a post may come via --blog and/or several --challenge.
  blog_ids="$(tr -s ' ' '\n' <<< "$blog_ids" | grep -v '^$' | sort -n -u | tr '\n' ' ')"
fi

if [[ -n "$blog_ids" ]]; then
  # shellcheck disable=SC2086 # intentional word-splitting of the id list
  for blog_id in $blog_ids; do
    blog_json="$(gr::blog_json "$blog_id")" || {
      echo "error: could not fetch blog post $blog_id" >&2
      exit 1
    }
    blog_book_ids="$(jq -r '[.book_sections[]?.books[]?.book_id] | .[]' <<< "$blog_json")"
    if [[ -z "$blog_book_ids" ]]; then
      echo "note: blog post $blog_id has no books to extract" >&2
    fi
    book_ids="${book_ids} ${blog_book_ids}"
  done

  # Dedup: books repeat across posts and may overlap explicit ids.
  book_ids="$(tr -s ' ' '\n' <<< "$book_ids" | grep -v '^$' | sort -n -u | tr '\n' ' ')"
fi

if [[ "${#collection_ids[@]}" -gt 0 ]]; then
  for collection_id in "${collection_ids[@]}"; do
    gr::require_collection_file "$collection_id" > /dev/null || exit 1
  done
  # Resolves references recursively; each book once.
  collection_book_ids="$(gr::collection_book_ids "${collection_ids[@]}")"
  [[ -z "$collection_book_ids" ]] && echo "note: the given collection(s) contain no books" >&2
  # shellcheck disable=SC2086 # intentional word-splitting of the id lists
  book_ids="$(printf '%s\n' $book_ids $collection_book_ids | grep -v '^$' | sort -n -u | tr '\n' ' ')"
fi

if [[ -n "$all" ]]; then
  book_dir="$(gr::book_dir)"
  ids=()
  for file in "$book_dir"/*.json; do
    [[ -e "$file" ]] && ids+=("$(basename "$file" .json)")
  done
  if [[ "${#ids[@]}" -eq 0 ]]; then
    echo "No cached books yet."
    exit 0
  fi
  book_ids="${ids[*]}"
fi

if [[ -n "$update_flag" ]]; then
  force_policy="force"
elif [[ -n "$all" ]]; then
  force_policy="ttl"
else
  force_policy=""
fi

# gr::run_fetch callback: outcome on stdout, return 0/1/2 = ok/failed/skipped.
# $2 (force): "" skip if cached; "ttl" let gr::book_json's TTL decide;
# "force" always refetch.
fetch_one() {
  local id="$1" force="$2" quiet="$3"
  local book_file was_cached=0 was_fresh=1

  book_file="$(gr::book_file "$id")"
  [[ -f "$book_file" ]] || was_cached=1

  if [[ "$force" == "" && "$was_cached" -eq 0 ]]; then
    echo "$id -> already cached"
    return 2
  fi

  # stderr is deliberately not captured, so wait/retry warnings show live.
  if [[ "$force" == "ttl" ]]; then
    gr::book_fresh "$id" && was_fresh=0
    if gr::book_json "$id" > /dev/null; then
      if [[ "$was_fresh" -eq 0 ]]; then
        echo "$id -> already cached (fresh)"
        return 2
      fi
      echo "$id -> refreshed"
      return 0
    fi
  else
    local force_arg=()
    [[ "$force" == "force" ]] && force_arg=(--force)
    if gr::book_json "$id" "${force_arg[@]}" > /dev/null; then
      if [[ "$was_cached" -eq 0 ]]; then
        echo "$id -> refreshed"
      else
        echo "$id -> fetched"
      fi
      return 0
    fi
  fi

  gr::status_line_clear "$quiet"
  echo "$id -> failed" >&2
  return 1
}

# shellcheck disable=SC2086 # intentional word-splitting of the id list
gr::run_fetch "$quiet" fetch_one "$force_policy" $book_ids
echo "Fetched/refreshed $GR_FETCH_OK book(s), $GR_FETCH_SKIPPED already cached, $GR_FETCH_FAIL failed${GR_FETCH_ABORTED:+, $GR_FETCH_ABORTED not attempted}."
[[ -z "$GR_FETCH_ABORTED" ]] || exit 1
