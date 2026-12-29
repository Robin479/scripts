readonly BOXCTL_JQ_RELEASES_URL="https://github.com/jqlang/jq/releases"
readonly BOXCTL_JQ_SIG_URL="https://raw.githubusercontent.com/jqlang/jq/master/sig"
readonly BOXCTL_JQ_BIN="/usr/local/bin/jq"

boxctl::install_jq_check() {
  local cmd
  for cmd in curl sha256sum; do
    command -v "${cmd}" >/dev/null 2>&1 || {
      echo "error: '${cmd}' is required but not installed." >&2
      exit 1
    }
  done
}

# Sets INSTALLED_VERSION (empty if there is no working jq at BOXCTL_JQ_BIN).
# Deliberately ignores any other jq on $PATH (distro package, snap, ...):
# only the copy at BOXCTL_JQ_BIN is managed here.
boxctl::install_jq_installed_version() {
  INSTALLED_VERSION=""
  if [[ -x "${BOXCTL_JQ_BIN}" ]]; then
    # "jq-<version>", but jq 1.3 prints "jq version 1.3" to stderr, and
    # 1.5rc1 appends "-dirty".
    local output
    output="$("${BOXCTL_JQ_BIN}" --version 2>&1 || true)"
    if [[ "${output}" =~ ^jq(-|" version ")([0-9][0-9A-Za-z.]*) ]]; then
      # shellcheck disable=SC2034 # read by install_jq_command.sh, the caller of this function
      INSTALLED_VERSION="${BASH_REMATCH[2]}"
    fi
  fi
}

# $1: exact version to install, or empty/"latest" for the latest release.
# Sets AVAILABLE_VERSION, DOWNLOAD_URL, FILENAME and CHECKSUM.
boxctl::install_jq_available_version() {
  local version_filter="$1"
  [[ "${version_filter}" == "latest" ]] && version_filter=""
  if [[ -n "${version_filter}" && ! "${version_filter}" =~ ^[0-9][0-9A-Za-z.]*$ ]]; then
    echo "error: invalid jq version '${version_filter}' (expected e.g. '1.8.1')." >&2
    exit 1
  fi

  local kernel machine arch
  kernel="$(uname -s)"
  machine="$(uname -m)"
  if [[ "${kernel}" != "Linux" ]]; then
    echo "error: unsupported operating system '${kernel}' (only Linux is supported)." >&2
    exit 1
  fi
  case "${machine}" in
    x86_64) arch="amd64" ;;
    i?86) arch="i386" ;;
    aarch64 | arm64) arch="arm64" ;;
    armv7* | armv8l) arch="armhf" ;;
    armv5* | armv6*) arch="armel" ;;
    ppc64le) arch="ppc64el" ;;
    riscv64 | s390x) arch="${machine}" ;;
    *)
      echo "error: no known jq binary for machine type '${machine}'." >&2
      exit 1
      ;;
  esac

  # Binary names to look for, in order: the current scheme (1.7 and later),
  # then those of older releases, which only came for x86.
  local names=("jq-linux-${arch}")
  case "${arch}" in
    amd64) names+=(jq-linux64 jq-linux-x86_64 jq-linux-x86_64-static) ;;
    i386) names+=(jq-linux32 jq-linux-x86) ;;
  esac

  if [[ -n "${version_filter}" ]]; then
    echo "Looking up jq release ${version_filter} for ${arch}..."
    AVAILABLE_VERSION="${version_filter}"
  else
    echo "Looking up latest jq release for ${arch}..."

    # releases/latest redirects to releases/tag/jq-<version>. Reading the
    # version off that needs neither a JSON parser (jq isn't here yet) nor
    # the rate-limited GitHub API.
    local release_url
    release_url="$(curl -fsSLI -o /dev/null -w '%{url_effective}' "${BOXCTL_JQ_RELEASES_URL}/latest")" || {
      echo "error: could not look up the latest release at ${BOXCTL_JQ_RELEASES_URL}/latest" >&2
      exit 1
    }
    if [[ "${release_url}" =~ /tag/jq-([0-9][0-9A-Za-z.]*)$ ]]; then
      AVAILABLE_VERSION="${BASH_REMATCH[1]}"
    else
      echo "error: unexpected release URL '${release_url}' (expected '.../tag/jq-<version>')." >&2
      exit 1
    fi
  fi

  local base_url="${BOXCTL_JQ_RELEASES_URL}/download/jq-${AVAILABLE_VERSION}"
  # Releases before 1.7 have no sha256sum.txt among their assets; the jq
  # repo itself keeps their checksums instead.
  local checksums
  checksums="$(curl -fsSL "${base_url}/sha256sum.txt" 2>/dev/null)" ||
    checksums="$(curl -fsSL "${BOXCTL_JQ_SIG_URL}/v${AVAILABLE_VERSION}/sha256sum.txt")" || {
    echo "error: could not find checksums for jq ${AVAILABLE_VERSION}; does that release exist?" >&2
    echo "Available releases: ${BOXCTL_JQ_RELEASES_URL}" >&2
    exit 1
  }

  # The checksum file doubles as the list of binaries the release offers.
  local name
  for name in "${names[@]}"; do
    if [[ $'\n'"${checksums}"$'\n' =~ $'\n'([0-9a-f]{64})[[:space:]]+"${name}"$'\n' ]]; then
      CHECKSUM="${BASH_REMATCH[1]}"
      FILENAME="${name}"
      DOWNLOAD_URL="${base_url}/${FILENAME}"
      return
    fi
  done
  echo "error: jq ${AVAILABLE_VERSION} has no Linux binary for ${arch}." >&2
  exit 1
}

boxctl::install_jq_install() {
  echo "Downloading ${DOWNLOAD_URL}..."

  local tmp_dir
  tmp_dir="$(mktemp -d)"
  # shellcheck disable=SC2064 # expand now: the local is out of scope by the time the EXIT trap runs
  trap "rm -rf ${tmp_dir@Q}" EXIT

  local download_path="${tmp_dir}/${FILENAME}"
  curl -fL --progress-bar -o "${download_path}" "${DOWNLOAD_URL}"

  sha256sum --quiet -c - <<<"${CHECKSUM}  ${download_path}" || {
    echo "error: checksum verification of ${DOWNLOAD_URL} failed; not installing it." >&2
    exit 1
  }

  boxctl::run_as_root install -D -T -o root -g root -m 755 "${download_path}" "${BOXCTL_JQ_BIN}" || {
    echo "error: failed to install '${BOXCTL_JQ_BIN}'." >&2
    exit 1
  }
}
