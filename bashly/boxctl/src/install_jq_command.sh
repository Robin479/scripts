: # keeps the shellcheck directive below scoped to one line, not file-wide (see CLAUDE.md)
# shellcheck disable=SC2154 # args is bashly's global associative array
update="${args[--update]:-}"
version="${args[--version]:-}"
# shellcheck disable=SC2034 # false positive: read in the [[ ]] test further down
explicit_version="$version"

# --update is shorthand for --version=latest; bashly.yml declares the two
# as conflicting, so they never arrive here together.
[[ -n "$update" ]] && version="latest"

boxctl::install_jq_check
boxctl::install_jq_installed_version
boxctl::install_jq_available_version "$version"

if [[ -z "$version" && -n "$INSTALLED_VERSION" ]]; then
  echo "jq ${INSTALLED_VERSION} is already installed at ${BOXCTL_JQ_BIN}."
  if [[ "$INSTALLED_VERSION" != "$AVAILABLE_VERSION" ]]; then
    echo "Version ${AVAILABLE_VERSION} is available -- pass --update (-u) or --version=${AVAILABLE_VERSION} to install it."
  fi
  exit 0
fi

# An explicit --version pin always (re)installs, even if that version is
# already there (repair) -- see CLAUDE.md.
if [[ -z "$explicit_version" && "$INSTALLED_VERSION" == "$AVAILABLE_VERSION" ]]; then
  echo "jq ${AVAILABLE_VERSION} is already installed at ${BOXCTL_JQ_BIN}."
  exit 0
fi

boxctl::install_jq_install
echo "jq ${AVAILABLE_VERSION} installed successfully at ${BOXCTL_JQ_BIN}."
