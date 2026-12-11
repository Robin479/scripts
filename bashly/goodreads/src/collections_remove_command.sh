: # no-op, keeps the shellcheck directive below line-scoped
# shellcheck disable=SC2154 # args is bashly's global associative array
all="${args[--all]:-}"
collection_ids="${args[collection_id]:-}"

if [[ -n "$all" && -n "$collection_ids" ]]; then
  echo "error: --all and specific collection ids are mutually exclusive" >&2
  exit 1
fi

if [[ -z "$all" && -z "$collection_ids" ]]; then
  echo "error: give one or more collection ids, or --all" >&2
  exit 1
fi

remove_one() {
  local id="$1"
  local file
  file="$(gr::collection_file "$id")"
  if [[ ! -f "$file" ]]; then
    echo "$id -> not found" >&2
    return 1
  fi
  rm -f "$file"
  echo "$id -> removed"
  # Referrers keep a dangling reference (skipped with a warning when resolved).
  local referrers
  referrers="$(gr::collection_referrers "$id" | paste -sd, - | sed 's/,/, /g')"
  [[ -n "$referrers" ]] && echo "warning: $id is still referenced by $referrers" >&2
  return 0
}

if [[ -n "$all" ]]; then
  collection_dir="$(gr::collection_dir)"
  ids=()
  for file in "$collection_dir"/*.json; do
    [[ -e "$file" ]] && ids+=("$(basename "$file" .json)")
  done
  if [[ "${#ids[@]}" -eq 0 ]]; then
    echo "No collections to remove."
    exit 0
  fi
  collection_ids="${ids[*]}"
fi

ok=0
fail=0
# shellcheck disable=SC2086 # intentional word-splitting of the id list
for id in $collection_ids; do
  if remove_one "$id"; then
    ok=$((ok + 1))
  else
    fail=$((fail + 1))
  fi
done

if [[ "$fail" -gt 0 ]]; then
  echo "Removed $ok collection(s), $fail not found."
  exit 1
fi
echo "Removed $ok collection(s)."
