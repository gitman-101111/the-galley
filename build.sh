#!/bin/bash
set -eo pipefail # Quit on error and pipe failures
# Note: -u removed for compatibility, but we should validate critical vars
trap 'echo -e "${RED}Error on line $LINENO: Command failed with exit code $?${NC}" >&2' ERR

export WORKDIR=${OS:-}
export BUILD_NUMBER=$(date +%Y%m%d)${BUILD_SUFFIX:-X}
TARGET_RELEASE=$(echo ${GOOGLE_BUILD_ID:-} | tr '[:upper:]' '[:lower:]'| cut -d. -f1)  # Used internally, not exported
export RED='\033[0;31m'
export GREEN='\033[0;33m'
export BLUE='\033[0;36m'
export YELLOW='\033[1;33m'
export NC='\033[0m'

# Helper function for timestamped logging
log_step() {
    echo -e "${BLUE}[$(date '+%H:%M:%S')] $*${NC}"
}

# Helper function for error messages
error() {
    echo -e "${RED}ERROR: $*${NC}" >&2
}

# Helper function for warnings
warning() {
    echo -e "${YELLOW}WARNING: $*${NC}"
}

# Helper function for success messages
success() {
    echo -e "${GREEN}$*${NC}"
}

# Helper function for notifications
notify() {
    local message="$1"
    if [[ "${DRY_RUN:-false}" == "true" ]]; then
        return 0
    fi
    if [[ -n "$APPRISE_URLS" ]]; then
        apprise -t "The Galley" -b "$message" || true
    fi
}

# Cleanup function for build failures
cleanup_on_failure() {
    local target="$1"
    warning "Cleaning up after failed build for $target"
}

echo -e "${NC}
           ===                                ===
            ===                              ===
              ===                            ==
                ==       ============       ==
               ============================
              ==============================
           ====================================
         ========================================
        ============================================
       ==============================================
      =========    ======================    =========
     ==========    ======================    ==========
    ============  ========================  ============
   ======================================================
  ========================================================
  ========================================================
  ========================================================

                           WELCOME
\n\n"

# ============================================================================
# SECTION 1: INITIALIZATION & VALIDATION
# ============================================================================

# Validate required environment variables
log_step "Validating environment..."
missing_vars=()
for var in OS TGT TAG VERSION; do
    if [[ -z "${!var:-}" ]]; then
        missing_vars+=("$var")
    fi
done

if [[ ${#missing_vars[@]} -gt 0 ]]; then
    echo -e "${RED}ERROR: Missing required variables: ${missing_vars[*]}${NC}"
    echo -e "${YELLOW}Please set the following variables:${NC}"
    echo -e "${YELLOW}  OS: Operating system identifier${NC}"
    echo -e "${YELLOW}  TGT: Build target(s), comma-separated${NC}"
    echo -e "${YELLOW}  TAG: Git tag or branch to build${NC}"
    echo -e "${YELLOW}  VERSION: Android version number${NC}"
    exit 1
fi


# Set default values for optional variables
export USR=${USR:-$(whoami)}
export GRP=${GRP:-$(id -gn)}
export CN=${CN:-"GrapheneOS"}
export APPRISE_URLS=${APPRISE_URLS:-""}
export DOCKER_MODE=${DOCKER_MODE:-false}
export SECURITY_PREVIEW=${SECURITY_PREVIEW:-false}
export DRY_RUN=${DRY_RUN:-false}

# TGT already validated above, just process it
IFS=', ' read -r -a targets <<< "$(echo "$TGT" | tr '[:upper:]' '[:lower:]')"
success "Targets: ${targets[*]}"

# Kernel device mappings
declare -A kernel_targets=(
    ["tangorpro"]="tangorpro"
    ["lynx"]="lynx"
    ["cheetah"]="cheetah"
    ["panther"]="panther"
    ["bluejay"]="bluejay"
    ["oriole"]="oriole"
    ["raven"]="raven"
    ["barbet"]="barbet"
    ["coral"]="coral"
    ["flame"]="coral"
    ["sunfish"]="sunfish"
    ["bramble"]="redbull"
    ["redfin"]="redbull"
    ["caiman"]="caimito"
    ["tokay"]="caimito"
    ["komodo"]="ripcurrent"
    ["comet"]="ripcurrent"
)

# Kernel manifest mappings
declare -A kernel_manifest=(
    ["tangorpro"]="6"
    ["lynx"]="6"
    ["cheetah"]="6"
    ["panther"]="6"
    ["bluejay"]="6a"
    ["oriole"]="6a"
    ["raven"]="6a"
    ["barbet"]="5a"
    ["coral"]="coral"
    ["sunfish"]="sunfish"
    ["redbull"]="redbull"
    ["caimito"]="caimito"
    ["ripcurrent"]="ripcurrent"
)

# Magisk preinit device mappings
declare -A preinit_devices=(
    ["tangorpro"]="persist"
    ["lynx"]="persist"
    ["cheetah"]="persist"
    ["panther"]="persist"
    ["bluejay"]="persist"
    ["oriole"]="persist"
    ["raven"]="persist"
    ["barbet"]="sda10"
    ["coral"]="sda5"
    ["flame"]="sda5"
    ["sunfish"]="sda5"
    ["bramble"]="sda10"
    ["redfin"]="sda10"
    ["tokay"]="sda10"
    ["caiman"]="sda10"
    ["komodo"]="sda10"
    ["comet"]="sda10"
)

# sha256 of the official GrapheneOS verified boot key for each device, from
# https://grapheneos.org/install/cli#verified-boot-key-hash
# Official OTAs are only used for the security preview merge if they are signed with it.
declare -A official_avb_key_sha256=(
    ["stallion"]="d8f879d10419eddc9fcda6280718be763f6bf12299e1f72df3ea8ad8a8eb7f80"
    ["rango"]="55a2d44103e56d5ec65496399c417987ba77730e6488fc60ba058d09fc3caee3"
    ["mustang"]="141d7fc32af7958a416f2661b37cf6f27bfb376fb5ce616aeaa27a82c7a04f74"
    ["blazer"]="4e8ee8f717754052198ca6d2d3aaa232e2461b4293c0d6f297e519cc778de093"
    ["frankel"]="3f7415ea26f5df5b14ea6d153256071a7a1af9ce7b0970b7311cc463c7ea02c7"
    ["tegu"]="0508de44ee00bfb49ece32c418af1896391abde0f05b64f41bc9a2dfb589445b"
    ["comet"]="af4d2c6e62be0fec54f0271b9776ff061dd8392d9f51cf6ab1551d346679e24c"
    ["komodo"]="55d3c2323db91bb91f20d38d015e85112d038f6b6b5738fe352c1a80dba57023"
    ["caiman"]="f729cab861da1b83fdfab402fc9480758f2ae78ee0b61c1f2137dd1ab7076e86"
    ["tokay"]="9e6a8f3e0d761a780179f93acd5721ba1ab7c8c537c7761073c0a754b0e932de"
    ["akita"]="096b8bd6d44527a24ac1564b308839f67e78202185cbff9cfdcb10e63250bc5e"
    ["husky"]="896db2d09d84e1d6bb747002b8a114950b946e5825772a9d48ba7eb01d118c1c"
    ["shiba"]="cd7479653aa88208f9f03034810ef9b7b0af8a9d41e2000e458ac403a2acb233"
    ["felix"]="ee0c9dfef6f55a878538b0dbf7e78e3bc3f1a13c8c44839b095fe26dd5fe2842"
    ["tangorpro"]="94df136e6c6aa08dc26580af46f36419b5f9baf46039db076f5295b91aaff230"
    ["lynx"]="508d75dea10c5cbc3e7632260fc0b59f6055a8a49dd84e693b6d8899edbb01e4"
    ["cheetah"]="bc1c0dd95664604382bb888412026422742eb333071ea0b2d19036217d49182f"
    ["panther"]="3efe5392be3ac38afb894d13de639e521675e62571a8a9b3ef9fc8c44fd17fa1"
    ["bluejay"]="08c860350a9600692d10c8512f7b8e80707757468e8fbfeea2a870c0a83d6031"
    ["raven"]="439b76524d94c40652ce1bf0d8243773c634d2f99ba3160d8d02aa5e29ff925c"
    ["oriole"]="f0a890375d1405e62ebfd87e8d3f475f948ef031bbf9ddd516d5f600a23677e8"
)

# Parse command line options
OPTSTRING="fuckershpn"
while getopts ${OPTSTRING} opt; do
  case ${opt} in
    f)
      KERNEL=true
      STEP_SELECTED=true
      ;;
    u)
      AAPT2=true
      STEP_SELECTED=true
      ;;
    c)
      CUSTOMIZE=true
      STEP_SELECTED=true
      ;;
    k)
      KEYS=true
      STEP_SELECTED=true
      ;;
    e)
      EXTRACT=true
      STEP_SELECTED=true
      ;;
    r)
      ROM=true
      STEP_SELECTED=true
      ;;
    s)
      SYNC=true
      STEP_SELECTED=true
      ;;
    p)
      SECURITY_PREVIEW=true
      ;;
    n)
      DRY_RUN=true
      ;;
    h)
      HELP="
        -h: This help message :-)
        [Nothing]: If no arguments are passed, all steps run (default when run in a docker container)!
        -s: Default: False; Sync the repo with the tag passed
        -u: Default: False; Build aapt2 if not using a prebuilt verison
        -e: Default: False; Extract vendor files from the latest Google OTA/Factory images
        -c: Default: False; Whether or not to apply patches to customize your build
        -k: Default: False; Generate/move keys from "/build_mods/keys/'$target'"
        -r: Default: False; Build the rom!
        -p: Default: False; Merge the GrapheneOS security preview release paired with TAG into the rom (same as SECURITY_PREVIEW=true)
        -n: Default: False; Dry run, show what the selected steps would do and report on the security preview merge without changing anything (same as DRY_RUN=true)
      "
      echo "$HELP"
      exit 1
      ;;
    ?)
      echo "Invalid option: -${OPTARG}."
      exit 1
      ;;
  esac
done

# -p and -n only change how steps run, so on their own they still mean "all steps"
if [[ "$STEP_SELECTED" != true ]]; then
  echo "No args detected, assuming defaults (Docker mode - running all steps)"
  # echo $HELP
  DOCKER_MODE=true  # Flag for strict error handling
  SYNC=true      # Sync repo first
  AAPT2=true     # Build aapt2 (needed for vendor extraction)
  CUSTOMIZE=true # Apply customizations
  KEYS=true      # Generate signing keys
  EXTRACT=true   # Extract vendor files
  ROM=true       # Build the ROM
  KERNEL=false   # Don't build kernel by default
  ROOT_TYPE="${ROOT_TYPE:-magisk}"
fi

# TAG can name a GrapheneOS release channel (stable, beta or alpha) instead of a tag or
# branch. It is then resolved on every run to the release the official update server is
# offering on that channel, so scheduled builds follow new releases by themselves.
RELEASE_CHANNEL=stable
if [[ "$TAG" =~ ^(stable|beta|alpha)$ ]]; then
  RELEASE_CHANNEL="$TAG"
  log_step "Resolving the current $RELEASE_CHANNEL release"
  resolved_tag=""
  for target in "${targets[@]}"; do
    # Channel metadata is "BUILD TIMESTAMP DEVICE CHANNEL"
    read -r channel_build _ channel_device channel_name \
      <<< "$(curl -fsS --retry 5 --retry-delay 10 "https://releases.grapheneos.org/$target-$RELEASE_CHANNEL" 2>/dev/null || true)"
    if [[ ! "$channel_build" =~ ^[0-9]{10}$ || "$channel_device" != "$target" || "$channel_name" != "$RELEASE_CHANNEL" ]]; then
      error "Could not read the $RELEASE_CHANNEL release for $target from releases.grapheneos.org"
      notify "Could not resolve the $RELEASE_CHANNEL release for $target, build stopped"
      exit 1
    fi
    echo "  $target: $channel_build"
    if [[ -n "$resolved_tag" && "$channel_build" != "$resolved_tag" ]]; then
      warning "Targets are on different releases, building the newest one for all of them"
    fi
    if [[ -z "$resolved_tag" || "$channel_build" -gt "$resolved_tag" ]]; then
      resolved_tag="$channel_build"
    fi
  done
  success "TAG=$TAG resolved to $resolved_tag"
  export TAG="$resolved_tag"
fi

# https://github.com/cawilliamson/rooted-graphene
function repo_sync_until_success() {
  local max_attempts=5
  local attempt=0

  while [ $attempt -lt $max_attempts ]; do
    attempt=$((attempt + 1))
    echo -e "${BLUE}Sync attempt $attempt of $max_attempts${NC}"

    # Try to sync with reduced parallel jobs to avoid rate limiting
    # if repo sync -c -j4 --fail-fast --no-clone-bundle --no-tags --force-sync; then
    if repo sync -c -j4 --force-sync; then
      echo -e "${GREEN}Repo sync successful!${NC}"
      return 0
    fi

    if [ $attempt -lt $max_attempts ]; then
      echo -e "${YELLOW}Sync failed, waiting 60 seconds before retry...${NC}"
      sleep 60
    fi
  done

  echo -e "${RED}Repo sync failed after $max_attempts attempts${NC}"
  notify "Repo sync failed after $max_attempts attempts"
  return 1
}

# Build the system hosts file from the blocklists in HOSTS_SOURCES (space separated URLs). A
# list can be in hosts format ("0.0.0.0 example.com") or uBlock Origin syntax, from which only
# whole-site blocks carry over ("||example.com^", alone or with $doc, $important, $all or a
# reason). The first list is required: in Docker mode the build stops without it, otherwise the
# source tree's hosts file is left alone. The others are optional and a failed one is skipped
# with a warning. Every blocked name is written once as 0.0.0.0.
# The default is StevenBlack's unified list.
HOSTS_SOURCES_DEFAULT="https://raw.githubusercontent.com/StevenBlack/hosts/master/hosts"

function build_hosts_file() {
  local dest=system/core/rootdir/etc/hosts tmp url n=0 i ok attempt failed=()
  local -a sources
  read -r -a sources <<< "${HOSTS_SOURCES:-$HOSTS_SOURCES_DEFAULT}"
  echo -e "${BLUE}Building hosts file from ${#sources[@]} blocklist(s)${NC}"
  tmp=$(mktemp -d)
  for url in "${sources[@]}"; do
    n=$((n + 1))
    ok=false
    for attempt in 1 2 3; do
      if curl --retry 3 --retry-delay 5 -fsSL "$url" -o "$tmp/$n.txt" && [[ -s "$tmp/$n.txt" ]]; then
        ok=true
        break
      fi
      echo -e "${YELLOW}Download attempt $attempt of $url failed, retrying...${NC}"
      sleep 5
    done
    if [[ "$ok" == true ]]; then
      continue
    fi
    rm -f "$tmp/$n.txt"
    if (( n == 1 )); then
      rm -rf "$tmp"
      if [[ "$DOCKER_MODE" == "true" ]]; then
        error "Failed to download the primary hosts list $url after 3 attempts"
        return 1
      fi
      warning "Failed to download the primary hosts list $url after 3 attempts, keeping the existing hosts file"
      return 0
    fi
    failed+=("$url")
  done

  # Keep the stock localhost entries, then one 0.0.0.0 line per blocked name in first-seen order.
  {
    printf '127.0.0.1       localhost\n::1             ip6-localhost\n\n'
    printf '# Generated by the-galley from:\n'
    printf '#   %s\n' "${sources[@]}"
    printf '\n'
    for ((i = 1; i <= ${#sources[@]}; i++)); do
      [[ -f "$tmp/$i.txt" ]] && cat "$tmp/$i.txt"
    done | tr -d '\r' | awk '
      function add(h) {
        h = tolower(h)
        if (h ~ /^(localhost|localhost\.localdomain|local|broadcasthost|0\.0\.0\.0|ip6-.*)$/) return
        if (h !~ /^[a-z0-9_-]+(\.[a-z0-9_-]+)*\.[a-z][a-z0-9-]*$/) return
        if (!(h in seen)) { seen[h] = 1; print "0.0.0.0 " h }
      }
      # uBlock Origin syntax: only rules that block a whole site everywhere
      /^\|\|[A-Za-z0-9_.-]+\^?(\$((doc|document|important|all|popup|reason="[^"]*"),?)+)?$/ {
        h = substr($0, 3); sub(/[\^$].*/, "", h); add(h); next
      }
      { sub(/#.*/, "") }
      $1 != "0.0.0.0" && $1 != "127.0.0.1" { next }
      { for (f = 2; f <= NF; f++) add($f) }'
  } > "$tmp/hosts"
  mv -f "$tmp/hosts" "$dest"
  rm -rf "$tmp"
  success "Hosts file written with $(grep -c '^0\.0\.0\.0 ' "$dest") blocked names"
  if (( ${#failed[@]} )); then
    warning "Skipped hosts lists that failed to download: ${failed[*]}"
    notify "Hosts lists skipped this build: ${failed[*]}"
  fi
}

# Function to download AVBRoot, or update it when a newer release is out.
# avbroot only supports the Magisk versions it knows about, so it has to keep up with Magisk.
AVBROOT_CHECKED=false
function download_avbroot() {
  local dir=/build_mods/avbroot
  local bin=$dir/avbroot
  local installed="" latest="" tmp

  [[ "$AVBROOT_CHECKED" == "true" && -x "$bin" ]] && return 0
  mkdir -p "$dir"
  [[ -x "$bin" ]] && installed=$("$bin" --version 2>/dev/null | awk '{print $2}') || installed=""

  latest=$(curl --retry 3 --retry-delay 5 -s https://api.github.com/repos/chenxiaolong/avbroot/releases/latest | jq -r '.tag_name // empty' 2>/dev/null | sed 's/^v//') || latest=""
  if [[ -z "$latest" ]]; then
    if [[ -n "$installed" ]]; then
      warning "Could not check for avbroot updates, using installed avbroot $installed"
      AVBROOT_CHECKED=true
      return 0
    fi
    error "Could not determine the latest avbroot release"
    return 1
  fi

  if [[ "$installed" == "$latest" ]]; then
    success "avbroot $installed is up to date"
    AVBROOT_CHECKED=true
    return 0
  fi

  echo -e "${BLUE}Grabbing avbroot $latest (installed: ${installed:-none})${NC}"
  for attempt in 1 2 3; do
    # Stage in the same directory so the final mv is atomic and a failed download never clobbers a working binary
    tmp=$(mktemp -d "$dir/.update.XXXXXX")
    if wget -q --tries=3 --timeout=30 "https://github.com/chenxiaolong/avbroot/releases/download/v${latest}/avbroot-${latest}-x86_64-unknown-linux-gnu.zip" -O "$tmp/avbroot.zip" \
       && unzip -o -q "$tmp/avbroot.zip" -d "$tmp/x" \
       && chmod +x "$tmp/x/avbroot" \
       && "$tmp/x/avbroot" --version > /dev/null 2>&1; then
      mv -f "$tmp/x/avbroot" "$bin"
      rm -rf "$tmp"
      success "avbroot updated to $latest"
      [[ -n "$installed" ]] && notify "avbroot updated from $installed to $latest"
      AVBROOT_CHECKED=true
      return 0
    fi
    rm -rf "$tmp"
    echo -e "${YELLOW}Download attempt $attempt failed, retrying...${NC}"
    sleep 10
  done

  if [[ -n "$installed" ]]; then
    warning "Failed to update avbroot to $latest, continuing with $installed"
    notify "Failed to update avbroot to $latest, continuing with $installed (rooting may fail with newer Magisk)"
    AVBROOT_CHECKED=true
    return 0
  fi
  error "Failed to download avbroot after 3 attempts"
  return 1
}

# Version of a Magisk APK, e.g. "31.1 (31100)". Empty if it can't be read.
function magisk_apk_version() {
  local f name code
  f=$(unzip -p "$1" assets/util_functions.sh 2>/dev/null) || return 0
  name=$(sed -n "s/^MAGISK_VER=['\"]\{0,1\}\([^'\"]*\).*/\1/p" <<< "$f" | head -n1)
  code=$(sed -n "s/^MAGISK_VER_CODE=['\"]\{0,1\}\([0-9]*\).*/\1/p" <<< "$f" | head -n1)
  [[ -n "$code" ]] && echo "${name:-?} ($code)"
  return 0
}

# Download the latest stable Magisk release APK to the given path
function download_magisk() {
  local dest="$1" url tmp="$1.download"
  for attempt in 1 2 3; do
    url=$(curl --retry 3 --retry-delay 5 -s https://api.github.com/repos/topjohnwu/Magisk/releases/latest | jq -r '.assets[]? | select(.name | test("^Magisk-v[0-9.]+\\.apk$")) | .browser_download_url' 2>/dev/null | head -n1) || url=""
    if [[ -n "$url" ]] && wget -q --tries=3 --timeout=30 "$url" -O "$tmp" && [[ -n "$(magisk_apk_version "$tmp")" ]]; then
      mv -f "$tmp" "$dest"
      success "Downloaded Magisk $(magisk_apk_version "$dest")"
      return 0
    fi
    rm -f "$tmp"
    echo -e "${YELLOW}Magisk download attempt $attempt failed, retrying...${NC}"
    sleep 10
  done
  return 1
}

# Check that a patched OTA really carries the given Magisk: the ramdisk's /init must be that APK's
# magiskinit, the Magisk config must be there, and every overlay.d file the APK's own boot_patch.sh
# adds must be present. Prints the reason and returns non-zero if not.
function magisk_verify_ota() {
  local ota="$1" apk="$2" dir part="" f
  dir=$(mktemp -d)
  for f in init_boot boot; do
    if /build_mods/avbroot/avbroot ota extract --input "$ota" --directory "$dir" --partition "$f" > /dev/null 2>&1 && [[ -s "$dir/$f.img" ]]; then
      part=$f
      break
    fi
  done
  if [[ -z "$part" ]]; then
    echo "could not extract init_boot or boot from the patched OTA"
    rm -rf "$dir"; return 1
  fi
  mkdir -p "$dir/unpacked"
  if ! (cd "$dir/unpacked" && /build_mods/avbroot/avbroot boot unpack -q -i "../$part.img" > /dev/null 2>&1 \
        && /build_mods/avbroot/avbroot cpio unpack -q -i ramdisk.img.0 --output-tree tree > /dev/null 2>&1); then
    echo "could not unpack the $part ramdisk"
    rm -rf "$dir"; return 1
  fi
  local tree="$dir/unpacked/tree"
  if [[ ! -f "$tree/.backup/.magisk" ]]; then
    echo "$part ramdisk has no Magisk config"
    rm -rf "$dir"; return 1
  fi
  if ! unzip -p "$apk" lib/arm64-v8a/libmagiskinit.so | cmp -s - "$tree/init"; then
    echo "$part ramdisk /init is not this Magisk's magiskinit"
    rm -rf "$dir"; return 1
  fi
  for f in $(unzip -p "$apk" assets/boot_patch.sh 2>/dev/null | grep -oE '"add [0-7]+ overlay\.d/[^ ]+' | awk '{print $3}'); do
    if [[ ! -f "$tree/$f" ]]; then
      echo "$part ramdisk is missing $f"
      rm -rf "$dir"; return 1
    fi
  done
  rm -rf "$dir"
  return 0
}

# Patch an OTA with the latest Magisk via avbroot. Magisk version warnings are ignored on purpose:
# avbroot often lags Magisk releases it can patch fine. Instead the result is inspected afterwards.
# Sets ROOT_RESULT to a description of what happened. Returns non-zero if the OTA is not rooted.
function magisk_patch_ota() {
  local target="$1" preinit="$2" input="$3" output="$4"
  local apk="/build_mods/avbroot/Magisk.apk" log avbver magiskver unsupported reason
  avbver=$(/build_mods/avbroot/avbroot --version 2>/dev/null | awk '{print $2}') || avbver=""
  magiskver=$(magisk_apk_version "$apk")
  ROOT_RESULT=""

  if [[ -z "$magiskver" ]]; then
    ROOT_RESULT="no usable Magisk APK"
    return 1
  fi

  log=$(mktemp)
  rm -f "$output"
  # Use CERTPASS for both AVB and OTA operations
  PASSPHRASE_AVB="$CERTPASS" PASSPHRASE_OTA="$CERTPASS" \
  /build_mods/avbroot/avbroot patch --input "$input" --output "$output" \
    --privkey-avb /src/$WORKDIR/keys/$target/avb.key --privkey-ota /src/$WORKDIR/keys/$target/ota.key \
    --pass-avb-env-var PASSPHRASE_AVB --pass-ota-env-var PASSPHRASE_OTA \
    --cert-ota /src/$WORKDIR/keys/$target/ota.crt \
    --magisk "$apk" --magisk-preinit-device "$preinit" --ignore-magisk-warnings 2>&1 | tee "$log"
  if [[ "${PIPESTATUS[0]}" -ne 0 ]]; then
    ROOT_RESULT="avbroot $avbver failed to patch with Magisk $magiskver: $(grep -E 'ERROR' "$log" | tail -n1 | sed 's/^[[:space:]]*[0-9.]*s[[:space:]]*//')"
    rm -f "$log" "$output"
    return 1
  fi
  # e.g. "Unsupported Magisk version 31100 (supported: [25102..25207, 25211..30300])"
  unsupported=$(grep -oE 'supported: \[[^]]*\]' "$log" | head -n1) || unsupported=""
  rm -f "$log"

  log_step "Verifying Magisk in the patched OTA for $target"
  if ! reason=$(magisk_verify_ota "$output" "$apk"); then
    ROOT_RESULT="patched OTA failed verification with Magisk $magiskver: $reason"
    rm -f "$output"
    return 1
  fi

  ROOT_RESULT="Magisk $magiskver, verified"
  [[ -n "$unsupported" ]] && ROOT_RESULT+=" (newer than avbroot $avbver officially $unsupported)"
  return 0
}

# Function to check build environment
function check_build_environment() {
  if [[ ! -f "/src/$WORKDIR/build/envsetup.sh" ]]; then
    error "Build environment not found."
    if [[ "$SYNC" != "true" ]]; then
      echo -e "${RED}Please run with -s flag to sync first, or run without arguments for full build${NC}"
      notify "Build environment not found - sync required"
      exit 1
    else
      echo -e "${RED}SYNC should have run but build directory is missing. Check sync logs.${NC}"
      notify "Build environment missing after sync - check logs"
      exit 1
    fi
  fi
}

# True when the source tree was last synced for a different VERSION
function synced_version_changed() {
  local last
  last=$(cat "/src/$WORKDIR/.last_built_version" 2>/dev/null) || return 1
  [[ "$last" != "$VERSION" ]]
}

# Function to apply patches
function apply_patch() {
  local patch_name="$1"
  local target_dir="$2"
  local patch_file="$3"

  echo -e "${BLUE}Applying $patch_name patch${NC}"
  if git apply --directory="$target_dir" --unsafe-paths "$patch_file"; then
    echo -e "${GREEN}$patch_name patch applied successfully${NC}"
    return 0
  else
    echo -e "${RED}$patch_name patch failed${NC}"
    notify "$patch_name patch failed!"
    exit 1
  fi
}

# ============================================================================
# SECURITY PREVIEW MERGE
# ============================================================================
# GrapheneOS security preview releases (build number = release tag + 1) carry
# Android Security Bulletin patches that are still under embargo, so they only
# exist as binaries. A preview is the regular release it is paired with plus
# those patches and nothing else, which makes the files that differ between
# the two official OTAs exactly the patched ones. Those files are copied over
# the same paths in our unsigned target_files; everything else stays built
# from source and the result is signed with our own keys as usual.
#
# TAG has to be the release tag the preview is paired with (or a release channel,
# which resolves to one), otherwise official and local files would not line up.
# The kernel, dtbo, pvmfw and firmware are never taken from the preview.

# Official OTAs are kept here; GrapheneOS removes old releases from its server
SP_CACHE_DIR="/src/$WORKDIR/releases/official"
declare -A sp_status
declare -A root_status

# Where each unpacked official partition or ramdisk lives in target_files
SP_TF_MAP='s#^\./system/system/#SYSTEM/#; s#^\./system/#ROOT/#; s#^\./system_ext/#SYSTEM_EXT/#; s#^\./product/#PRODUCT/#; s#^\./vendor/#VENDOR/#; s#^\./system_dlkm/#SYSTEM_DLKM/#; s#^\./vendor_dlkm/#VENDOR_DLKM/#; s#^\./boot/#BOOT/RAMDISK/#; s#^\./init_boot/#INIT_BOOT/RAMDISK/#; s#^\./vendor_boot/#VENDOR_BOOT/RAMDISK/#; s#^\./vendor_kernel_boot/#VENDOR_KERNEL_BOOT/RAMDISK/#'

# Read one key from the metadata of an OTA zip
function sp_ota_metadata() {
  unzip -p "$1" META-INF/com/android/metadata 2>/dev/null | sed -n "s/[[:space:]]*$//; s/^$2=//p"
}

# Download a file from the GrapheneOS release server into the cache
function sp_download() {
  local file="$1" code
  if [[ -f "$SP_CACHE_DIR/$file" ]]; then
    echo -e "${GREEN}$file already downloaded${NC}"
    return 0
  fi
  code=$(curl -s -o /dev/null -I -w '%{http_code}' --retry 3 --retry-delay 5 "https://releases.grapheneos.org/$file")
  if [[ "$code" != "200" ]]; then
    warning "$file is not available from releases.grapheneos.org (HTTP $code)"
    return 1
  fi
  echo -e "${BLUE}Downloading $file${NC}"
  if ! curl -fsSL --retry 5 --retry-delay 10 -C - -o "$SP_CACHE_DIR/$file.part" "https://releases.grapheneos.org/$file"; then
    warning "Download of $file failed"
    return 1
  fi
  mv "$SP_CACHE_DIR/$file.part" "$SP_CACHE_DIR/$file"
}

# Write the public key a vbmeta image is signed with to $2 and print its sha256
function sp_avb_key_sha256() {
  local img="$1" out="$2" auth offset size
  [[ "$(head -c 4 "$img")" == "AVB0" ]] || return 1
  # Big-endian u64 header fields; the key offset is relative to the auxiliary block
  auth=$((16#$(od -An -tx1 -j12 -N8 "$img" | tr -d ' \n')))
  offset=$((16#$(od -An -tx1 -j64 -N8 "$img" | tr -d ' \n')))
  size=$((16#$(od -An -tx1 -j72 -N8 "$img" | tr -d ' \n')))
  dd if="$img" of="$out" bs=1 skip=$((256 + auth + offset)) count="$size" status=none || return 1
  sha256sum "$out" | cut -d' ' -f1
}

# Check that an OTA zip is a genuine GrapheneOS release for $target: vbmeta must be
# signed with the official verified boot key and every partition must match vbmeta
function sp_verify_official() {
  local zip="$1" target="$2" dir="$SP_WORK/verify" hash
  rm -rf "$dir"
  mkdir -p "$dir" || return 1
  if ! /build_mods/avbroot/avbroot ota extract --input "$zip" --directory "$dir" --partition vbmeta > "$dir/avbroot.log" 2>&1; then
    tail -n 5 "$dir/avbroot.log"
    return 1
  fi
  hash=$(sp_avb_key_sha256 "$dir/vbmeta.img" "$dir/avb_pkmd.bin")
  if [[ -z "$hash" || "$hash" != "${official_avb_key_sha256[$target]}" ]]; then
    error "$(basename "$zip") is not signed with the official GrapheneOS key for $target"
    return 1
  fi
  if ! /build_mods/avbroot/avbroot ota verify --input "$zip" --public-key-avb "$dir/avb_pkmd.bin" > "$dir/avbroot.log" 2>&1; then
    tail -n 5 "$dir/avbroot.log"
    return 1
  fi
}

# Unpack the OS partitions and ramdisks of an OTA zip into $2/tree and hash every file
function sp_extract_trees() {
  local zip="$1" dest="$2" part debugfs
  debugfs=$(command -v debugfs || echo "/src/$WORKDIR/out/host/linux-x86/bin/debugfs_static")
  mkdir -p "$dest/img" "$dest/tree" || return 1
  /build_mods/avbroot/avbroot ota extract --input "$zip" --directory "$dest/img" --all > /dev/null 2>&1 || return 1

  for part in system system_ext product vendor system_dlkm vendor_dlkm; do
    [[ -f "$dest/img/$part.img" ]] || continue
    # ext4 superblock magic
    if [[ "$(od -An -tx1 -j1080 -N2 "$dest/img/$part.img" | tr -d ' \n')" != "53ef" ]]; then
      warning "$part.img is not an ext4 image"
      return 1
    fi
    mkdir -p "$dest/tree/$part"
    # rdump complains about every chown when it isn't root; only the content matters here
    "$debugfs" -R "rdump / $dest/tree/$part" "$dest/img/$part.img" > /dev/null 2>&1
  done

  for part in boot init_boot vendor_boot vendor_kernel_boot; do
    [[ -f "$dest/img/$part.img" ]] || continue
    mkdir -p "$dest/img/$part.d"
    (cd "$dest/img/$part.d" && /build_mods/avbroot/avbroot boot unpack -q -i "../$part.img") > /dev/null 2>&1 || return 1
    [[ -f "$dest/img/$part.d/ramdisk.img.0" ]] || continue
    # Any further ramdisks are vendor ramdisk fragments, which have their own place in target_files
    if [[ -e "$dest/img/$part.d/ramdisk.img.1" ]]; then
      warning "$part.img has more than one ramdisk"
      return 1
    fi
    mkdir -p "$dest/tree/$part"
    (cd "$dest/img/$part.d" && /build_mods/avbroot/avbroot cpio unpack -q -i ramdisk.img.0 --output-tree "$dest/tree/$part") > /dev/null 2>&1 || return 1
  done

  for part in system system_ext product vendor vendor_boot; do
    if [[ -z "$(ls -A "$dest/tree/$part" 2>/dev/null)" ]]; then
      warning "Could not unpack $part from $(basename "$zip")"
      return 1
    fi
  done

  sha256sum < "$dest/img/boot.d/kernel.img" > "$dest/kernel.sha256" || return 1
  rm -rf "$dest/img"
  (cd "$dest/tree" && find . -type f -print0 | sort -z | xargs -0 -r sha256sum) > "$dest/files.sha256" || return 1
  (cd "$dest/tree" && find . -type l -printf '%p -> %l\n' | sort) > "$dest/symlinks.txt"
}

# Digest of an APK's content that doesn't depend on who signed it
function sp_apk_digest() {
  unzip -lv "$1" 2>/dev/null \
    | awk 'length($7) == 8 && $7 ~ /^[0-9a-f]+$/ && $8 !~ /^META-INF\/[^\/]*\.(MF|SF|RSA|DSA|EC)$/ { print $7, $8 }' \
    | sort | sha256sum | cut -d' ' -f1
}

# The merge only makes sense if target_files was built from the release the preview is based on
function sp_check_base() {
  local tf="$1" fingerprint="$2" official_id ours_id synced_tag
  synced_tag=$(cat "/src/$WORKDIR/.last_built_tag" 2>/dev/null)
  if [[ "$synced_tag" != "$TAG" ]]; then
    warning "The source tree was last synced to '$synced_tag', not $TAG"
    return 1
  fi
  official_id=$(echo "$fingerprint" | cut -d/ -f4)
  ours_id=$(unzip -p "$tf" SYSTEM/build.prop 2>/dev/null | sed -n 's/^ro\.build\.id=//p')
  if [[ -z "$ours_id" || "$ours_id" != "$official_id" ]]; then
    warning "$(basename "$tf") is build ${ours_id:-unknown} but the official release is $official_id"
    return 1
  fi
}

# Print the first column of a list file, at most $2 entries (0 for all of them)
function sp_print_list() {
  awk -F'\t' -v max="$2" '
    max == 0 || NR <= max { print "  " $1 }
    END { if (max > 0 && NR > max) print "  ... and " NR - max " more, see the full report" }
  ' "$1"
}

# Print the merge report; uses the variables of sp_merge, which is the only caller.
# $1 limits how many entries of each file list are printed (0 for all of them).
function sp_report() {
  local max="$1" list
  echo "Security preview merge report for $target ($(date -u '+%Y-%m-%d %H:%M UTC'))"
  echo "  base release:      $base ($fp_base)"
  echo "  security preview:  $preview"
  if [[ -n "$tf" ]]; then
    echo "  target_files:      $tf"
    echo "  built from base:   $([[ "$base_ok" == true ]] && echo yes || echo "NO - comparison is only indicative")"
  else
    echo "  target_files:      none found, official releases compared with each other only"
  fi
  echo
  echo "Files that differ between the two official releases: $(wc -l < "$SP_WORK/diff.tsv")"
  echo "  taken from the preview:                 $(wc -l < "$SP_WORK/take.tsv")"
  if [[ -n "$tf" ]]; then
    echo "    ours matched the official base:       $clean"
    echo "    ours differed from the official base: $diverged"
    echo "    not compared (APEX):                  $uncompared"
  fi
  echo "  ours kept, build metadata:              $(wc -l < "$SP_WORK/noise.tsv")"
  echo "  ours kept, Updater:                     $(wc -l < "$SP_WORK/kept.tsv")"
  echo "  not in our build, removed apps:         $(wc -l < "$SP_WORK/absent_app.tsv")"
  echo "  not in our build, unexpected:           $(wc -l < "$SP_WORK/absent_other.tsv")"
  echo "  tied to signing keys, blocks the merge: $(wc -l < "$SP_WORK/protected.tsv")"
  echo "  kernel modules, never merged:           $(wc -l < "$SP_WORK/kernel.tsv")"
  echo "  kernel image differs:                   $([[ "$kernel_changed" == true ]] && echo "YES, not merged" || echo no)"
  for list in diverged absent_other protected kernel kept; do
    [[ -s "$SP_WORK/$list.tsv" ]] || continue
    echo
    case "$list" in
      diverged) echo "Ours differed from the official base (our changes to these files are replaced by the preview version):" ;;
      absent_other) echo "In the official releases but not in our build:" ;;
      protected) echo "Tied to signing keys:" ;;
      kernel) echo "Kernel modules that differ (not merged):" ;;
      kept) echo "Changed in the preview but kept from our build:" ;;
    esac
    sp_print_list "$SP_WORK/$list.tsv" "$max"
  done
  if [[ -s "$SP_WORK/prop-changes.txt" ]]; then
    echo
    echo "Property changes in the preview that are NOT merged:"
    sp_print_list "$SP_WORK/prop-changes.txt" "$max"
  fi
  if [[ "$max" -eq 0 ]]; then
    echo
    echo "Taken from the preview:"
    sp_print_list "$SP_WORK/take.tsv" 0
  fi
}

# Returns 0 when the preview was merged (or, in a dry run, fully analysed), 1 when it was
# not and target_files is untouched, 2 when it failed after target_files was rewritten
function sp_merge() {
  local target="$1" tf="$2"
  local base="$TAG" preview latest file fp_base fp_preview base_ok=true kernel_changed=false
  local kind opath tfpath list
  local clean=0 diverged=0 uncompared=0
  local report prop_noise_re noise_re protected_re kernel_re keep_re

  if [[ ! "$TAG" =~ ^[0-9]{10}$ ]]; then
    warning "SECURITY_PREVIEW needs TAG to be a release tag or a release channel like stable, not '$TAG'"
    return 1
  fi
  if [[ -z "${official_avb_key_sha256[$target]:-}" ]]; then
    warning "No official verified boot key hash is known for $target"
    return 1
  fi
  preview=$((10#$base + 1))
  report="$SP_CACHE_DIR/$target-security-preview-$preview.txt"

  latest=$(curl -fsS --retry 3 "https://releases.grapheneos.org/$target-$RELEASE_CHANNEL-security-preview" 2>/dev/null | cut -d' ' -f1)
  if [[ -n "$latest" && "$latest" != "$preview" ]]; then
    warning "The current $RELEASE_CHANNEL security preview for $target is $latest, not $preview (TAG=$RELEASE_CHANNEL follows releases automatically)"
    notify "The current security preview for $target is $latest, TAG $base does not match it"
  fi

  download_avbroot || return 1
  chmod -R u+w "$SP_WORK" 2>/dev/null
  rm -rf "$SP_WORK"
  mkdir -p "$SP_WORK" || return 1

  # Preview first, there is no point fetching the base if this release has no preview
  for file in "$target-ota_update-$preview.zip" "$target-ota_update-$base.zip"; do
    sp_download "$file" || return 1
    echo -e "${BLUE}Verifying $file${NC}"
    if ! sp_verify_official "$SP_CACHE_DIR/$file" "$target"; then
      mv -f "$SP_CACHE_DIR/$file" "$SP_CACHE_DIR/$file.rejected"
      warning "$file failed verification (kept as $file.rejected)"
      return 1
    fi
  done

  # A preview has the same fingerprint as its base apart from the build number
  fp_base=$(sp_ota_metadata "$SP_CACHE_DIR/$target-ota_update-$base.zip" post-build)
  fp_preview=$(sp_ota_metadata "$SP_CACHE_DIR/$target-ota_update-$preview.zip" post-build)
  if [[ -z "$fp_base" || "${fp_base/$base/}" != "${fp_preview/$preview/}" ]]; then
    warning "$preview does not look like the security preview of $base ($fp_base vs $fp_preview)"
    return 1
  fi

  if [[ -n "$tf" ]] && ! sp_check_base "$tf" "$fp_base"; then
    if [[ "$DRY_RUN" != "true" ]]; then
      return 1
    fi
    base_ok=false
    warning "Dry run: carrying on, but the comparison with $(basename "$tf") is only indicative"
  fi

  echo -e "${BLUE}Unpacking official $base and $preview${NC}"
  sp_extract_trees "$SP_CACHE_DIR/$target-ota_update-$base.zip" "$SP_WORK/base" || return 1
  sp_extract_trees "$SP_CACHE_DIR/$target-ota_update-$preview.zip" "$SP_WORK/preview" || return 1

  # sha256sum lines are a 64 character hash, two spaces, then the path
  awk '
    FNR == NR { hash[substr($0, 67)] = substr($0, 1, 64); next }
    {
      name = substr($0, 67)
      if (!(name in hash)) print "added\t" name
      else if (hash[name] != substr($0, 1, 64)) print "changed\t" name
      delete hash[name]
    }
    END { for (name in hash) print "removed\t" name }
  ' "$SP_WORK/base/files.sha256" "$SP_WORK/preview/files.sha256" > "$SP_WORK/diff.tsv"

  # New or removed files would also need filesystem_config entries, which isn't handled
  if grep -qv '^changed' "$SP_WORK/diff.tsv" || ! cmp -s "$SP_WORK/base/symlinks.txt" "$SP_WORK/preview/symlinks.txt"; then
    warning "$preview adds or removes files compared to $base, which the merge can't handle:"
    grep -v '^changed' "$SP_WORK/diff.tsv" | head -n 20
    diff "$SP_WORK/base/symlinks.txt" "$SP_WORK/preview/symlinks.txt" | head -n 20
    return 1
  fi
  cmp -s "$SP_WORK/base/kernel.sha256" "$SP_WORK/preview/kernel.sha256" || kernel_changed=true

  # Rebuilt for every release whatever the source, ours are the right ones to keep
  noise_re='(^|/)build\.prop$|^VENDOR_BOOT/RAMDISK/prop\.default$|/etc/security/fsverity/BuildManifest[^/]*$'
  # Tied to signing keys; signing only knows how to rewrite the ones from our own build
  protected_re='/etc/selinux/[^/]*mac_permissions\.xml$|/etc/security/otacerts\.zip$|/etc/security/apex/|/etc/security/avb/|/etc/security/fsverity/[^/]*\.der$|/etc/update_engine/|(^|/)adb_keys$'
  # Kernel modules only work with the kernel they were built for
  kernel_re='^(SYSTEM_DLKM|VENDOR_DLKM|VENDOR_KERNEL_BOOT)/'
  # The official Updater points at the official update server. Its compiled code is
  # still taken, that depends on the dex in the APK and not on the config.
  keep_re='/Updater/Updater\.apk$'

  for list in noise protected kernel absent_app absent_other kept take diverged; do
    : > "$SP_WORK/$list.tsv"
  done
  if [[ -n "$tf" ]]; then
    unzip -Z1 "$tf" > "$SP_WORK/ours.lst" || return 1
  fi
  while IFS=$'\t' read -r kind opath; do
    tfpath=$(echo "$opath" | sed -E "$SP_TF_MAP")
    if [[ "$tfpath" =~ $noise_re ]]; then
      list=noise
    elif [[ "$tfpath" =~ $protected_re ]]; then
      list=protected
    elif [[ "$tfpath" =~ $kernel_re ]]; then
      list=kernel
    elif [[ -n "$tf" ]] && ! grep -Fxq -- "$tfpath" "$SP_WORK/ours.lst"; then
      # Apps dropped by our patches are expected to be missing, anything else is not
      if [[ "$tfpath" =~ /(app|priv-app)/ ]]; then list=absent_app; else list=absent_other; fi
    elif [[ "$tfpath" =~ $keep_re ]]; then
      list=kept
    else
      list=take
    fi
    printf '%s\t%s\n' "$tfpath" "$opath" >> "$SP_WORK/$list.tsv"
  done < "$SP_WORK/diff.tsv"

  # The prop files always differ by build number, date and uuid. Any other difference
  # is a real change that is being left behind by keeping our own.
  prop_noise_re='^ro\.([a-z_]+\.)?build\.(date|date\.utc|uuid)='
  : > "$SP_WORK/prop-changes.txt"
  while IFS=$'\t' read -r tfpath opath; do
    [[ "$tfpath" =~ (build\.prop|prop\.default)$ ]] || continue
    diff <(sed "s/$base/N/g" "$SP_WORK/base/tree/$opath" | grep -vE "$prop_noise_re") \
         <(sed "s/$preview/N/g" "$SP_WORK/preview/tree/$opath" | grep -vE "$prop_noise_re") \
      | grep '^[<>]' | sed "s|^|$tfpath: |" >> "$SP_WORK/prop-changes.txt"
  done < "$SP_WORK/noise.tsv"

  # See how our build of each file compares to the official base. Anything that differs
  # is either one of our own changes or a build that doesn't reproduce; either way the
  # preview version replaces it, so it is worth listing.
  if [[ -n "$tf" && -s "$SP_WORK/take.tsv" ]]; then
    if cut -f1 "$SP_WORK/take.tsv" | grep -q '[][*?\\]'; then
      warning "Changed file names contain characters unzip would treat as patterns"
      return 1
    fi
    mkdir -p "$SP_WORK/ours"
    cut -f1 "$SP_WORK/take.tsv" | xargs -d '\n' unzip -q -o "$tf" -d "$SP_WORK/ours"
    while IFS=$'\t' read -r tfpath opath; do
      if [[ ! -f "$SP_WORK/ours/$tfpath" ]]; then
        warning "Could not read $tfpath from $(basename "$tf")"
        return 1
      fi
      case "$tfpath" in
        *.apex|*.capex)
          # Signed inside and out, so there is no cheap way to compare the content
          uncompared=$((uncompared + 1))
          ;;
        *.apk)
          if [[ "$(sp_apk_digest "$SP_WORK/ours/$tfpath")" == "$(sp_apk_digest "$SP_WORK/base/tree/$opath")" ]]; then
            clean=$((clean + 1))
          else
            diverged=$((diverged + 1))
            echo "$tfpath" >> "$SP_WORK/diverged.tsv"
          fi
          ;;
        *)
          if cmp -s "$SP_WORK/ours/$tfpath" "$SP_WORK/base/tree/$opath"; then
            clean=$((clean + 1))
          else
            diverged=$((diverged + 1))
            echo "$tfpath" >> "$SP_WORK/diverged.tsv"
          fi
          ;;
      esac
    done < "$SP_WORK/take.tsv"
  fi

  sp_report 0 > "$report"
  # The console gets the same report with the long lists cut short
  sp_report 20
  echo "Full report: $report"

  if [[ -s "$SP_WORK/protected.tsv" ]]; then
    warning "$preview changes files that are tied to signing keys, not merging"
    return 1
  fi
  if [[ "$base_ok" == true && -s "$SP_WORK/absent_other.tsv" ]]; then
    warning "The official releases have changed files our build doesn't have, not merging"
    return 1
  fi
  if [[ ! -s "$SP_WORK/take.tsv" ]]; then
    warning "Nothing to merge from $preview"
    return 1
  fi
  # A handful of differences are our own patches. If a large share of our build differs
  # from the official base it isn't reproducing the official build, and compiled code
  # from the preview can't be assumed to match the rest of the system.
  if [[ "$base_ok" == true && $((diverged * 4)) -gt $((clean + diverged)) ]]; then
    warning "$diverged of $((clean + diverged)) compared files differ from the official $base, not merging"
    return 1
  fi
  if [[ "$kernel_changed" == true || -s "$SP_WORK/kernel.tsv" || -s "$SP_WORK/prop-changes.txt" ]]; then
    warning "$preview has kernel or property changes that are not merged (see report)"
  fi

  SP_RESULT="$preview ($(wc -l < "$SP_WORK/take.tsv") files)"
  if [[ "$DRY_RUN" == "true" ]]; then
    return 0
  fi

  echo -e "${BLUE}Updating $(basename "$tf") with $SP_RESULT${NC}"
  while IFS=$'\t' read -r tfpath opath; do
    mkdir -p "$SP_WORK/stage/$(dirname "$tfpath")" || return 1
    cp -l "$SP_WORK/preview/tree/$opath" "$SP_WORK/stage/$tfpath" || return 1
  done < "$SP_WORK/take.tsv"
  # zip writes a new archive and swaps it in at the end, so a failure here leaves the old one
  if ! (cd "$SP_WORK/stage" && zip -q -r -D -X "$tf" .); then
    warning "Could not update $(basename "$tf")"
    return 1
  fi
  # Read every replaced file back out to be sure target_files has what the preview has
  mkdir -p "$SP_WORK/readback"
  cut -f1 "$SP_WORK/take.tsv" | xargs -d '\n' unzip -q -o "$tf" -d "$SP_WORK/readback"
  while IFS=$'\t' read -r tfpath opath; do
    if ! cmp -s "$SP_WORK/readback/$tfpath" "$SP_WORK/stage/$tfpath"; then
      warning "$tfpath in $(basename "$tf") does not match the preview after the update"
      return 2
    fi
  done < "$SP_WORK/take.tsv"
  cp -f "$report" "$(dirname "$tf")/" || true
}

function security_preview_merge() {
  local rc=0
  SP_RESULT=""
  SP_WORK="$SP_CACHE_DIR/work-$1"
  mkdir -p "$SP_CACHE_DIR" || return 1
  sp_merge "$@" || rc=$?
  # debugfs recreates read-only directories as they are in the images
  chmod -R u+w "$SP_WORK" 2>/dev/null
  rm -rf "$SP_WORK"
  return $rc
}

# ============================================================================
# DRY RUN
# ============================================================================
# Says what the selected steps would do and stops before anything is synced,
# patched, built, signed or published. With SECURITY_PREVIEW the official OTAs
# are still downloaded and compared against the most recent target_files, since
# that report is the point of a dry run.
if [[ "$DRY_RUN" == "true" ]]; then
  log_step "DRY RUN: nothing will be synced, patched, built, signed or published"
  echo "  OS=$OS TAG=$TAG VERSION=$VERSION BUILD_NUMBER=$BUILD_NUMBER SECURITY_PREVIEW=$SECURITY_PREVIEW"

  if [[ "$SYNC" == true ]]; then
    last_tag=$(cat "/src/$WORKDIR/.last_built_tag" 2>/dev/null || true)
    if [[ "${CLEAN_SYNC:-false}" == "true" ]] || synced_version_changed; then
      warning "Would wipe /src/$WORKDIR and do a clean sync of $TAG (last synced: ${last_tag:-nothing})"
    else
      echo "Would sync $TAG in place (last synced: ${last_tag:-nothing})"
    fi
    if git ls-remote --exit-code https://github.com/GrapheneOS/platform_manifest.git "refs/tags/$TAG" "refs/heads/$TAG" > /dev/null 2>&1; then
      success "$TAG exists in GrapheneOS/platform_manifest"
    else
      warning "$TAG was not found in GrapheneOS/platform_manifest"
    fi
  fi
  [[ "$AAPT2" == true ]] && echo "Would build aapt2"
  [[ "$EXTRACT" == true ]] && echo "Would extract vendor files for: ${targets[*]}"
  if [[ "$CUSTOMIZE" == true ]]; then
    read -r -a hosts_sources <<< "${HOSTS_SOURCES:-$HOSTS_SOURCES_DEFAULT}"
    echo "Would build the hosts file from: ${hosts_sources[*]}"
    echo "Would replace the boot animation, notification sound and Updater config, and apply:"
    for patch_file in /build_mods/patches/$VERSION/*.patch; do
      [[ -f "$patch_file" ]] && echo "  $patch_file"
    done
  fi
  if [[ "$KEYS" == true ]]; then
    for target in "${targets[@]}"; do
      if [[ -e "/build_mods/keys/$target" || -e "/src/$WORKDIR/keys/$target" ]]; then
        echo "Would use the existing keys for $target"
      else
        warning "Would generate NEW keys for $target"
      fi
    done
  fi
  [[ "$KERNEL" == true ]] && echo "Would build kernels for: ${targets[*]}"

  if [[ "$ROM" == true ]]; then
    for target in "${targets[@]}"; do
      echo "Would build, sign and publish $target as $BUILD_NUMBER${ROOT_TYPE:+ (root: $ROOT_TYPE)}"
      if [[ "$SECURITY_PREVIEW" == "true" ]]; then
        log_step "Security preview dry run for $target"
        # Today's target_files doesn't exist yet, so compare against the newest one there is
        latest_tf=$(ls -1 /src/$WORKDIR/releases/*/$target-target_files.zip 2>/dev/null | sort | tail -n 1 || true)
        if security_preview_merge "$target" "$latest_tf"; then
          success "Security preview $SP_RESULT checks out for $target, a real run merges it into the target_files it builds"
        else
          warning "Security preview could NOT be merged for $target, a real run would continue without it"
        fi
      fi
    done
  fi
  exit 0
fi

# Set git opts
git config --global user.email "user@domain.com"
git config --global user.name "user"
git config --global color.ui true

# Setup our dirs
if [[ ! -e /src/$WORKDIR ]]; then
    echo -e "${YELLOW}/src/$WORKDIR/ not found, creating ${NC}"
    sudo mkdir -p /src/$WORKDIR
fi
sudo chown $USR:$GRP /src/$WORKDIR
cd /src/$WORKDIR

# Set perms on build_mods (keys and other artifacts are written here during builds)
echo -e "${GREEN}Setting permissions...${NC}"
sudo chown -R $USR:$GRP /build_mods

# ============================================================================
# SECTION 2: SOURCE MANAGEMENT (SYNC & EXTRACT)
# ============================================================================

# Branch type will be determined when repo init is needed
if [[ "$SYNC" == true ]]; then
  log_step "Starting repository sync"
  cd /src/$WORKDIR

  # A new tag or branch of the same Android version syncs in place, like a moving branch
  # always has. Only a change of VERSION since the last sync forces a clean one.
  LAST_TAG_FILE="/src/$WORKDIR/.last_built_tag"
  LAST_VERSION_FILE="/src/$WORKDIR/.last_built_version"
  if [[ -f "$LAST_TAG_FILE" && "$(cat "$LAST_TAG_FILE")" != "$TAG" ]]; then
    echo -e "${BLUE}TAG changed ($(cat "$LAST_TAG_FILE") → $TAG), syncing in place${NC}"
  fi
  if synced_version_changed; then
    warning "VERSION changed ($(cat "$LAST_VERSION_FILE") → $VERSION) — forcing CLEAN_SYNC"
    notify "VERSION changed from $(cat "$LAST_VERSION_FILE") to $VERSION — triggering clean sync"
    CLEAN_SYNC=true
  fi

  # Option to start completely fresh if CLEAN_SYNC is set
  if [[ "${CLEAN_SYNC:-false}" == "true" ]]; then
    echo -e "${YELLOW}CLEAN_SYNC requested - removing entire work directory${NC}"
    cd /src
    rm -rf "$WORKDIR/.repo"
    find "$WORKDIR" -maxdepth 1 -type d ! -name "$WORKDIR" ! -name "keys" ! -name "releases" -exec rm -rf {} + 2>/dev/null || true
    find "$WORKDIR" -maxdepth 1 -type f -delete 2>/dev/null || true
    echo -e "${GREEN}Work directory cleaned${NC}"
  else
    # Undo patches before sync if repo exists
    echo -e "${BLUE}Undoing patches prior to sync${NC}"
    if [[ -d "/src/$WORKDIR/.repo/repo" ]]; then
      cd /src/$WORKDIR/.repo/repo && git reset --hard && git clean -ffdx || true
    fi
    cd /src/$WORKDIR
    if [[ -d ".repo" ]] && command -v repo &> /dev/null; then
      if ! repo forall -vc "git reset --hard"; then
        warning "repo reset failed — source tree may be dirty, patches could apply twice"
        notify "Warning: repo reset failed before sync — consider setting CLEAN_SYNC=true"
      fi
      repo forall -vc "git clean -ffdx" || true
    fi
  fi

  cd /src/$WORKDIR
  # Figure out what we're doing
  if [[ "$TAG" =~ ^[0-9]{10}$ ]]; then
      echo -e "${GREEN}Release branch tag detected! ${NC}"
      # A bare name is looked up as a branch, tags have to be spelled out
      repo init -u https://github.com/GrapheneOS/platform_manifest.git -b refs/tags/$TAG

      # Verify
      curl https://grapheneos.org/allowed_signers > /tmp/grapheneos_allowed_signers
      cd .repo/manifests || exit 1
      git config gpg.ssh.allowedSignersFile /tmp/grapheneos_allowed_signers
      git verify-tag $(git describe)
      cd /src/$WORKDIR || exit 1
  else
      echo -e "${GREEN}Dev branch tag detected! ${NC}"
      repo init -u https://github.com/GrapheneOS/platform_manifest.git -b $TAG
  fi

  # Sync it!
  echo -e "${BLUE}Syncing repo... ${NC}"
  repo_sync_until_success
  echo "$TAG" > "$LAST_TAG_FILE"
  echo "$VERSION" > "$LAST_VERSION_FILE"
  notify "Repo sync completed!"
fi

# Auto-detect TARGET_RELEASE from synced source; falls back to GOOGLE_BUILD_ID env var
if [[ -f "/src/$WORKDIR/build/core/build_id.mk" ]]; then
  _auto_release=$(grep '^BUILD_ID=' "/src/$WORKDIR/build/core/build_id.mk" | cut -d= -f2 | tr '[:upper:]' '[:lower:]')
  if [[ -n "$_auto_release" ]]; then
    TARGET_RELEASE="$_auto_release"
    log_step "TARGET_RELEASE auto-detected: $TARGET_RELEASE"
  fi
fi

# Install adevtool dependencies if needed (after sync, before extract)
if [[ "$EXTRACT" == true ]] || [[ "$AAPT2" == true ]]; then
  if [[ -d "/src/$WORKDIR/vendor/adevtool" ]]; then
    log_step "Installing adevtool dependencies"
    cd /src/$WORKDIR
    echo -e "${GREEN}Installing adevtool dependencies${NC}"
    export COREPACK_ENABLE_DOWNLOAD_PROMPT=0 && yarn install --cwd /src/$WORKDIR/vendor/adevtool/
  else
    if [[ "$SYNC" != "true" ]]; then
      echo -e "${YELLOW}adevtool directory not found. Run with -s flag to sync first${NC}"
    fi
  fi
fi

# Build AAPT2 before vendor extraction (needed for arsclib)
if [[ "$AAPT2" == true ]]; then
  log_step "Building aapt2"

  # Check if build directory exists before sourcing
  check_build_environment

  cd /src/$WORKDIR
  source /src/$WORKDIR/build/envsetup.sh
  echo -e "${GREEN}Compiling aapt2 ${NC}"
  lunch sdk_phone64_x86_64-cur-user
  if ! m arsclib 2>&1; then
      echo -e "${RED}aapt2 compile failed!${NC}"
      notify "aapt2 build failed!"
      exit 1
  else
      echo -e "${GREEN}aapt2 compiled successfully! ${NC}"
      notify "aapt2 build completed successfully!"
  fi
fi

# Extract vendor files (needs source code from sync, adevtool installed, and arsclib built)
if [[ "$EXTRACT" == true ]]; then
  log_step "Extracting vendor files"
  cd /src/$WORKDIR

  # Check if adevtool is available
  if [[ ! -d "vendor/adevtool" ]]; then
    error "adevtool not found. Please run with -s flag to sync first"
    notify "Vendor extraction failed - adevtool not found"
    exit 1
  fi

  for target in "${targets[@]}"
  do
    # Extract vendor files
    echo -e "${GREEN}Downloading and extracting vendor files for $target ${NC}"
    cd /src/$WORKDIR
    if ! vendor/adevtool/bin/run generate-all -d $target; then
        echo -e "${RED}Failed to extract vendor files for $target${NC}"
        notify "Vendor extraction failed for $target"
        exit 1
    fi
    # adevtool marks unpacked firmware dirs read-only; restore write bit so they can be cleaned up on re-runs
    sudo chmod -R u+w /src/$WORKDIR/vendor/adevtool/dl/unpacked/ 2>/dev/null || true
  done
  notify "Vendor files extracted for all targets"
fi

# ============================================================================
# SECTION 3: CUSTOMIZATION & KEYS
# ============================================================================

if [[ "$CUSTOMIZE" == true ]]; then
  ## PRE-BUILD MODS (ALL TARGETS) ##
  log_step "Applying customizations"
  notify "Applying pre-build mods"
  cd /src/$WORKDIR

  # Custom hosts for some OOTB adblocking
  build_hosts_file || exit 1

  # Copy over additional prebuilts
  # export gmscore=$(echo -e "$(curl https://api.github.com/repos/microg/GmsCore/releases/latest -s | jq .name -r)")
  # apksigner sign --key /build_mods/fs-verity/key.pk8 --cert /build_mods/fs-verity/cert.pem GmsCore.apk
  # echo -e "${BLUE}Injecting GmsCore ${NC}"
  # cp -r /build_mods/external/GmsCore /src/$WORKDIR/external/
  # md5sum /src/$WORKDIR/external/GmsCore/GmsCore.apk

  # Copy custom boot animation
  echo -e "${BLUE}Replacing bootanimation ${NC}"
  if [[ -f /build_mods/bootanimation.zip ]]; then
    cp /build_mods/bootanimation.zip frameworks/base/data/
  else
    echo -e "${YELLOW}Warning: bootanimation.zip not found${NC}"
  fi

  # Copy custom notification sound (and set perms)
  echo -e "${BLUE}Copying custom notification sounds and setting permissions ${NC}"
  if [[ -f /build_mods/fasten_seatbelt.ogg ]]; then
    cp /build_mods/fasten_seatbelt.ogg frameworks/base/data/sounds/notifications/
    chmod 644 frameworks/base/data/sounds/notifications/fasten_seatbelt.ogg
  else
    echo -e "${YELLOW}Warning: fasten_seatbelt.ogg not found${NC}"
  fi
  # Apply patches
  #
  # frameworks-base:
  #   config.xml          - dark mode default, battery saver trigger (35%), min brightness, default
  #                         notification/ring volumes (0), NTP servers, animation scale (0.5x)
  #   config_device_idle.xml - deep doze tuning for minimal idle drain:
  #                         quick_doze_delay 60s→10s (deep doze within 10s of screen off)
  #                         idle_pending 5min→2min, max_idle_pending 10min→4min (shorter maintenance windows)
  #                         idle_to 1hr→6hr, max_idle 6hr→8hr (6hr first window, grows to 8hr)
  #                         min_time_to_alarm 1hr→2hr (defer more alarms during idle)
  #   AllAudio.mk         - include fasten_seatbelt.ogg notification sound
  #   DevelopmentSettingsEnabler.java - dev options enabled by default
  #   defaults.xml        - animation scales (50%), UI sounds off, vibrate on ring
  #
  # build/make:
  #   base_product.mk     - drop GOS bootanimation_zip; it installs /product/media/bootanimation{,-dark}.zip,
  #                         which bootanimation checks before our /system/media/bootanimation.zip
  #   handheld_product.mk - remove bundled GOS apps (Auditor, Calendar, Camera, etc.)
  #   handheld_system.mk  - custom notification sound + ringtone defaults, bootanimation
  #
  # packages/apps/Updater:
  #   Settings.java, BootReceiver.java, settings.xml - security preview opt-in disabled (no boot
  #                         prompt, toggle hidden, channel never switches to *-security-preview,
  #                         which our update server doesn't have)
  # Patches are named {dir-path}.patch where hyphens map to path separators.
  # e.g. frameworks-base.patch → frameworks/base
  for patch_file in /build_mods/patches/$VERSION/*.patch; do
    [[ -f "$patch_file" ]] || continue
    dir_path="$(basename "$patch_file" .patch)"
    target_dir="${dir_path//-//}"
    apply_patch "$target_dir" "/src/$WORKDIR/$target_dir" "$patch_file"
  done

  # Setup updates
  cat << EOF > packages/apps/Updater/res/values/config.xml
<?xml version="1.0" encoding="utf-8"?>
<resources>
<string name="url" translatable="false">$UPDATE_URL</string>
<string name="channel_default" translatable="false">stable</string>
<string name="network_type_default" translatable="false">1</string>
<string name="battery_not_low_default" translatable="false">true</string>
<string name="requires_charging_default" translatable="false">false</string>
<string name="idle_reboot_default" translatable="false">false</string>
</resources>
EOF

  notify "Pre-build mods applied!"
fi

if [[ "$KEYS" == true ]]; then
  log_step "Managing signing keys"
  cd /src/$WORKDIR

  for target in "${targets[@]}"
  do
      if [[ -e /build_mods/keys/$target ]]; then
          echo -e "${BLUE}Syncing keys for $target from build_mods ${NC}"
          mkdir -p /src/$WORKDIR/keys/$target
          cp -Rn /build_mods/keys/$target/. /src/$WORKDIR/keys/$target/
      fi
      # Generate keys & sign & encrypt
      if [[ -e /src/$WORKDIR/keys/$target ]]; then
        if [[ $(ls /src/$WORKDIR/keys/$target/*.pk8 2>/dev/null | wc -l) -ge 10 ]]; then
            echo -e "${GREEN}Keys for $target exist ${NC}"
        fi
        if [[ -e /src/$WORKDIR/keys/$target/avb.pem ]]; then
            echo -e "${GREEN}AVB key exists for $target ${NC}"
        else
            if [[ -z "$CERTPASS" ]]; then
                openssl genrsa 4096 | openssl pkcs8 -topk8 -scrypt -out /src/$WORKDIR/keys/$target/avb.pem -passout pass:""
            else
                openssl genrsa 4096 | openssl pkcs8 -topk8 -scrypt -out /src/$WORKDIR/keys/$target/avb.pem -passout pass:"$CERTPASS"
            fi
        fi
        if [[ -e /src/$WORKDIR/keys/$target/avb_pkmd.bin ]]; then
            echo -e "${GREEN}Public key exists for $target ${NC}"
        else
            if [[ -z "$CERTPASS" ]]; then
            /src/$WORKDIR/external/avb/avbtool.py extract_public_key --key /src/$WORKDIR/keys/$target/avb.pem --output /src/$WORKDIR/keys/$target/avb_pkmd.bin
            else
            /src/$WORKDIR/external/avb/avbtool.py extract_public_key --key /src/$WORKDIR/keys/$target/avb.pem --output /src/$WORKDIR/keys/$target/avb_pkmd.bin --passphrase_file <(echo -n "$CERTPASS")
            fi
        fi
      else
        echo -e "${BLUE}Generating $target keys ${NC}"
        mkdir -p /src/$WORKDIR/keys/$target
        cd /src/$WORKDIR/keys/$target
        /src/$WORKDIR/development/tools/make_key releasekey "/CN=$CN/"
        /src/$WORKDIR/development/tools/make_key platform "/CN=$CN/"
        /src/$WORKDIR/development/tools/make_key shared "/CN=$CN/"
        /src/$WORKDIR/development/tools/make_key media "/CN=$CN/"
        /src/$WORKDIR/development/tools/make_key networkstack "/CN=$CN/"
        /src/$WORKDIR/development/tools/make_key bluetooth "/CN=$CN/"
        /src/$WORKDIR/development/tools/make_key sdk_sandbox "/CN=$CN/"
        /src/$WORKDIR/development/tools/make_key gmscompat_lib "/CN=$CN/"
        /src/$WORKDIR/development/tools/make_key nfc "/CN=$CN/"
        /src/$WORKDIR/development/tools/make_key verity "/CN=$CN/"
        cd /src/$WORKDIR
        openssl genrsa 4096 | openssl pkcs8 -topk8 -scrypt -out /src/$WORKDIR/keys/$target/avb.pem
        /src/$WORKDIR/external/avb/avbtool.py extract_public_key --key /src/$WORKDIR/keys/$target/avb.pem --output /src/$WORKDIR/keys/$target/avb_pkmd.bin
        cd /src/$WORKDIR/keys/$target
        # Encrypt and re-sign the keys
        if [[ -z "$CERTPASS" ]]; then
          echo -e "${RED}Your keys are NOT encrypted! Set CERTPASS to encrypt! ${NC}"
        else
          echo -e "${GREEN}Encrypting your keys... ${NC}"
          /src/$WORKDIR/script/encrypt-keys /src/$WORKDIR/keys/$target
        fi
        cp -R /src/$WORKDIR/keys/$target /build_mods/keys/
      fi
      if [[ "$ROOT_TYPE" == "magisk" ]]; then
          # Download AVBRoot if needed
          download_avbroot
          # cp /src/$WORKDIR/keys/$target/avb_python.key /src/$WORKDIR/keys/$target/ota_python.key
          cp /src/$WORKDIR/keys/$target/avb.pem /src/$WORKDIR/keys/$target/avb.key
          cp /src/$WORKDIR/keys/$target/avb.key /src/$WORKDIR/keys/$target/ota.key
          /build_mods/avbroot/avbroot key extract-avb -k /src/$WORKDIR/keys/$target/avb.key --output /src/$WORKDIR/keys/$target/avb_pkmd.bin
          if [[ -z "$CERTPASS" ]]; then
              openssl req -new -x509 -sha256 -key /src/$WORKDIR/keys/$target/ota.key -out /src/$WORKDIR/keys/$target/ota.crt -days 10000 -subj /CN=$CN/
          else
              openssl req -new -x509 -sha256 -key /src/$WORKDIR/keys/$target/ota.key -out /src/$WORKDIR/keys/$target/ota.crt -days 10000 -subj /CN=$CN/ -passin pass:"$CERTPASS"
          fi
          cp /src/$WORKDIR/keys/$target/avb.key /build_mods/keys/$target/
      fi
  done

  ## ADD FS-VERITY KEYS ##
  # Ensure destination directory exists
  mkdir -p /src/$WORKDIR/build/make/target/product/security/

  if [[ -e /build_mods/fs-verity/fsverity_cert.0.der ]]; then
      echo -e "${BLUE}fs-verity keys exist, not recreating ${NC}"
      cp /build_mods/fs-verity/fsverity_cert.0.der /src/$WORKDIR/build/make/target/product/security/
  else
      mkdir -p /build_mods/fs-verity
      cd /build_mods/fs-verity || exit 1
      # Create PKCS#8 key (can be password-protected)
      openssl genpkey -algorithm rsa -pkeyopt rsa_keygen_bits:4096 -out fsverity.key
      # PKCS#8 is used by the Android fsverity library
      openssl pkcs8 -topk8 -in fsverity.key -out fsverity_private_key.0.pk8 -nocrypt
      # Create the certificate (DER format for Android)
      openssl req -new -x509 -sha256 -key fsverity_private_key.0.pk8 -out fsverity_cert.0.der -days 10000 -outform DER -subj "/CN=$CN/"
      cp /build_mods/fs-verity/fsverity_cert.0.der /src/$WORKDIR/build/make/target/product/security/
      # Convert for use with the host-side "fsverity" tool (optional)
      # openssl x509 -in fsverity_cert.0.der -inform DER -out cert.pem -outform PEM
      # openssl rsa -in fsverity.key -out key.pem
  fi

  notify "Keys managed successfully"
fi

# ============================================================================
# SECTION 4: BUILD TOOLS PREPARATION
# ============================================================================

# Download Magisk and AVBRoot if needed for ROM build
if [[ "$ROOT_TYPE" == "magisk" ]]; then
    log_step "Downloading root tools"

    # Download AVBRoot (will be used in KEYS and/or ROM sections)
    download_avbroot

    # Magisk
    echo -e "${BLUE}Grabbing latest Magisk release${NC}"
    if ! download_magisk /build_mods/avbroot/Magisk.apk; then
        if [[ -s /build_mods/avbroot/Magisk.apk ]]; then
            warning "Could not download the latest Magisk, using the existing Magisk.apk"
        else
            warning "Could not download Magisk, builds will not be rooted"
            notify "Could not download Magisk, builds will NOT be rooted"
        fi
    fi
fi

# ============================================================================
# SECTION 5: BUILD (KERNEL & ROM)
# ============================================================================

# Build Kernel
if [ "$KERNEL" == true ]; then
  log_step "Building kernel"
  if [[ -e /src/kernel ]]; then
    echo -e "${YELLOW}Cleaning /src/kernel/*${NC}"
    rm -rf /src/kernel/*
  fi
  for target in "${targets[@]}"
  do
    KTGT="${kernel_targets[$target]}"
    if [[ -z "$KTGT" ]]; then
      warning "No kernel configuration for $target, skipping kernel build"
      continue
    fi

    MTGT="${kernel_manifest[$KTGT]}"
    if [ "$KTGT" == "caimito" ]; then
      BRANCH="$VERSION-$KTGT"
    else
      BRANCH="$VERSION"
    fi
    if [[ ! -e /src/kernel/$KTGT ]]; then
      mkdir -p /src/kernel/$KTGT
    fi
    cd /src/kernel/$KTGT
    repo init -u https://github.com/GrapheneOS/kernel_manifest-$MTGT.git -b $BRANCH
    repo_sync_until_success
    LTO=thin BUILD_CONFIG=aosp/build.config.$KTGT build/build.sh -j$(nproc)
    # Copy it over
    if [[ "$KTGT" == "barbet" ]]; then
      cd /src/$WORKDIR
      cp -f /src/kernel/$KTGT/out/$BRANCH/$MTGT/dist/boot.img /src/$WORKDIR/device/google/barbet-kernel/ || { error "Failed to copy kernel for barbet"; exit 1; }
      cp -f /src/kernel/$KTGT/out/$BRANCH/$MTGT/dist/vendor_boot.img /src/$WORKDIR/device/google/barbet-kernel/
      cp -f /src/kernel/$KTGT/out/$BRANCH/$MTGT/dist/vendor_dlkm.img /src/$WORKDIR/device/google/barbet-kernel/
      cp -f /src/kernel/$KTGT/out/$BRANCH/$MTGT/dist/dtbo.img /src/$WORKDIR/device/google/barbet-kernel/
    elif [[ "$KTGT" == "coral" ]]; then
      cd /src/$WORKDIR
      cp -f /src/kernel/$KTGT/out/$BRANCH/$MTGT/dist/boot.img /src/$WORKDIR/device/google/coral-kernel/ || { error "Failed to copy kernel for coral"; exit 1; }
      cp -f /src/kernel/$KTGT/out/$BRANCH/$MTGT/dist/dtbo-coral.img /src/$WORKDIR/device/google/coral-kernel/dtbo.img
      cp -f /src/kernel/$KTGT/out/$BRANCH/$MTGT/dist/vendor_boot.img /src/$WORKDIR/device/google/coral-kernel/
      cp -f /src/kernel/$KTGT/out/$BRANCH/$MTGT/dist/vendor_dlkm.img /src/$WORKDIR/device/google/coral-kernel/
    elif [[ "$KTGT" == "sunfish" ]]; then
      cd /src/$WORKDIR
      cp -f /src/kernel/$KTGT/out/$BRANCH/$MTGT/dist/boot.img /src/$WORKDIR/device/google/sunfish-kernel/ || { error "Failed to copy kernel for sunfish"; exit 1; }
      cp -f /src/kernel/$KTGT/out/$BRANCH/$MTGT/dist/dtbo.img /src/$WORKDIR/device/google/sunfish-kernel/
      cp -f /src/kernel/$KTGT/out/$BRANCH/$MTGT/dist/vendor_boot.img /src/$WORKDIR/device/google/sunfish-kernel/
      cp -f /src/kernel/$KTGT/out/$BRANCH/$MTGT/dist/vendor_dlkm.img /src/$WORKDIR/device/google/sunfish-kernel/
    else
      cd /src/$WORKDIR
    fi
    cd /src/$WORKDIR
  done
  notify "Kernel build completed"
fi

# Build ROM
if [ "$ROM" == true ]; then
  log_step "Building ROM"

  # Check disk space before building
  available_space=$(df /src | awk 'NR==2 {print int($4/1048576)}')
  recommended_space=200  # GB recommended for build

  if [ "$available_space" -lt "$recommended_space" ]; then
    warning "Low disk space. Available: ${available_space}GB, Recommended: ${recommended_space}GB"
    if [[ "$DOCKER_MODE" == "true" ]]; then
      exit 1
    fi
    # In non-Docker mode, allow override
    read -p "Continue anyway? (y/n) " -n 1 -r
    echo
    if [[ ! $REPLY =~ ^[Yy]$ ]]; then
      exit 1
    fi
  else
    echo -e "${GREEN}Disk space check: ${available_space}GB available${NC}"
  fi

  for target in "${targets[@]}"
  do
    notify "Building for $target at $(date)"

    # Build it
    check_build_environment
    rm -f /src/$WORKDIR/out/build_date.txt
    unset BUILD_DATETIME
    source /src/$WORKDIR/build/envsetup.sh
    cd /src/$WORKDIR
    if [[ -z "$TARGET_RELEASE" ]]; then
      error "TARGET_RELEASE could not be determined. Sync first or set GOOGLE_BUILD_ID."
      exit 1
    fi
    lunch $target-$TARGET_RELEASE-user

    log_step "Starting build for $target"
    BUILD_START=$(date +%s)

    # Soong-only builds (GrapheneOS since 2026-12) have no separate targets for the boot
    # images: target-files-package builds them. Same test as upstream script/build-releases.
    build_targets="vendorbootimage vendorkernelbootimage target-files-package"
    if get_build_var report_config | grep -qx SOONG_ONLY=true; then
        build_targets="target-files-package"
    fi
    if ! m $build_targets 2>&1; then
        BUILD_END=$(date +%s)
        BUILD_TIME=$((BUILD_END - BUILD_START))
        echo -e "${RED}Build failed for $target after $((BUILD_TIME/60)) minutes!${NC}"
        cleanup_on_failure "$target"
        notify "Build failed for $target after $((BUILD_TIME/60)) minutes!"
        exit 2
    else
        BUILD_END=$(date +%s)
        BUILD_TIME=$((BUILD_END - BUILD_START))
        echo -e "${GREEN}Build for $target completed successfully in $((BUILD_TIME/60)) minutes!${NC}"
        notify "Build for $target completed successfully in $((BUILD_TIME/60)) minutes!"
    fi

    # Generate OTA stuff
    echo -e "${BLUE}Building OTA tools for $target${NC}"
    if ! m otatools-package 2>&1; then
        echo -e "${RED}OTA Tools failed for $target!${NC}"
        notify "OTA Tools failed for $target!"
        exit 2
    else
        echo -e "${GREEN}OTA Tools for $target packaged successfully!${NC}"
        notify "OTA Tools for $target packaged successfully!"
    fi

    # Debug: Show current directory and check for script
    echo -e "${BLUE}Current directory: $(pwd)${NC}"
    echo -e "${BLUE}Checking for script/finalize.sh...${NC}"
    ls -la script/finalize.sh 2>&1 || echo -e "${YELLOW}ls failed${NC}"

    # Ensure releases dir is writable (may be root-owned from Docker or a prior run)
    sudo mkdir -p /src/$WORKDIR/releases
    sudo chown $USR:$GRP /src/$WORKDIR/releases

    # Sign and package...
    if [[ -f script/finalize.sh ]]; then
        # Set password environment variable for any key operations in finalize.sh (empty if no CERTPASS)
        export password="${CERTPASS:-}"
        if ! script/finalize.sh; then
            unset password
            echo -e "${RED}finalize.sh failed for $target!${NC}"
            notify "finalize.sh failed for $target!"
            exit 1
        fi
        unset password
    else
        echo -e "${RED}finalize.sh not found!${NC}"
        notify "finalize.sh not found for $target!"
        exit 1
    fi

    # Fold the security preview release into the unsigned target_files before it gets signed.
    # If that isn't possible the build carries on without the preview patches.
    if [[ "$SECURITY_PREVIEW" == "true" ]]; then
        log_step "Merging security preview release for $target"
        target_files="/src/$WORKDIR/releases/$BUILD_NUMBER/$target-target_files.zip"
        sp_rc=0
        security_preview_merge "$target" "$target_files" || sp_rc=$?
        if [[ $sp_rc -eq 0 ]]; then
            sp_status[$target]="merged $SP_RESULT"
            success "Security preview $SP_RESULT merged for $target"
            notify "Security preview $SP_RESULT merged for $target"
        else
            if [[ $sp_rc -eq 2 ]]; then
                # target_files was rewritten but didn't check out, go back to what the build produced
                if ! cp -f "$OUT/obj/PACKAGING/target_files_intermediates/$target-target_files.zip" "$target_files"; then
                    error "Could not restore $target_files after a failed security preview merge"
                    notify "Security preview merge left a bad target_files for $target, build stopped"
                    exit 1
                fi
            fi
            sp_status[$target]="NOT merged"
            warning "Security preview not merged for $target, continuing with the plain source build"
            notify "Security preview NOT merged for $target, continuing without it"
        fi
    fi

    # generate-release.sh doesn't handle passwords directly - it uses decrypt-keys internally
    # Set the password environment variable for decrypt-keys (empty if no CERTPASS)
    export password="${CERTPASS:-}"
    if ! script/generate-release.sh $target $BUILD_NUMBER; then
        unset password
        echo -e "${RED}generate-release.sh failed for $target!${NC}"
        notify "Release generation failed for $target!"
        exit 1
    fi
    unset password
    notify "Release signed and packaged for $target!"

    if [[ "$ROOT_TYPE" == "magisk" ]]; then
      preinit="${preinit_devices[$target]}"
      # Without a preinit device the target is published unrooted, and still gets cleaned up and served below
      if [[ -z "$preinit" ]]; then
        root_status[$target]="NOT ROOTED (no preinit device configured)"
        warning "No preinit device configured for $target, skipping Magisk patching"
      else
        log_step "Using preinit device $preinit for $target"

        # Ensure we're in a good place to gen up (pre-rooted) incremental updates in the future
        # Actually patch the ota. Magisk version warnings are deliberately NOT ignored: patching a Magisk
        # release avbroot doesn't understand produces images that boot fine but silently have no root.
        ota_in="/src/$WORKDIR/releases/$BUILD_NUMBER/release-$target-$BUILD_NUMBER/$target-ota_update-$BUILD_NUMBER.zip"
        if magisk_patch_ota "$target" "$preinit" "$ota_in" "$ota_in.patched"; then
          root_status[$target]="rooted with $ROOT_RESULT"
          success "Rooted $target with $ROOT_RESULT"
          notify "Rooted $target with $ROOT_RESULT"
          # The Magisk app isn't part of the OTA; an outdated app can't talk to a newer Magisk daemon
          last_magisk=$(cat /build_mods/avbroot/.last_rooted_magisk 2>/dev/null) || last_magisk=""
          cur_magisk=$(magisk_apk_version /build_mods/avbroot/Magisk.apk)
          if [[ -n "$last_magisk" && "$last_magisk" != "$cur_magisk" ]]; then
            warning "Magisk changed from $last_magisk to $cur_magisk, update the Magisk app on your devices"
            notify "Magisk changed from $last_magisk to $cur_magisk in this build: update the Magisk app on your devices"
          fi
          echo "$cur_magisk" > /build_mods/avbroot/.last_rooted_magisk
        else
          root_status[$target]="NOT ROOTED ($ROOT_RESULT)"
          error "Could not root $target: $ROOT_RESULT"
          warning "Publishing $target WITHOUT root"
          notify "ROOT FAILED for $target, publishing it UNROOTED: $ROOT_RESULT"
        fi
      fi
    fi

    if [[ "$ROOT_TYPE" == "magisk" && "${root_status[$target]}" == rooted* ]]; then
      cd /src/$WORKDIR/releases/$BUILD_NUMBER/release-$target-$BUILD_NUMBER/ || exit 1
      # The image zip from generate-release.sh is the same file the factory zip carries as
      # <factory dir>/image-*.zip, so root it once and put it back at that exact path.
      factory_dir=$target-factory-$BUILD_NUMBER
      image_name=image-$target-$BUILD_NUMBER.zip
      rm -rf root stage factory
      # Keep the stock factory zip next to the rooted one
      cp -f $target-factory-$BUILD_NUMBER.zip $target-factory-$BUILD_NUMBER.zip.unpatched
      # Extract the partitions avbroot patched (boot images, system, vbmeta)
      /build_mods/avbroot/avbroot ota extract --input $target-ota_update-$BUILD_NUMBER.zip.patched --directory root/
      # Replace them inside the image zip
      zip -j $target-img-$BUILD_NUMBER.zip root/*
      # zip stores an entry under the path it is given. The stage dir gives it the factory dir prefix,
      # so the entry flash-all.sh uses is replaced instead of a second one being added at the top level.
      mkdir -p stage/$factory_dir
      ln $target-img-$BUILD_NUMBER.zip stage/$factory_dir/$image_name
      (cd stage && zip -0 ../$target-factory-$BUILD_NUMBER.zip $factory_dir/$image_name)
      rm -rf root stage
      if [[ "$(unzip -Z1 $target-factory-$BUILD_NUMBER.zip | grep -c "image-$target-")" != 1 ]]; then
        error "$target factory zip does not hold exactly one image zip"
        exit 1
      fi
      # Append ".unpatched" to the untouched ota zip
      mv /src/$WORKDIR/releases/$BUILD_NUMBER/release-$target-$BUILD_NUMBER/$target-ota_update-$BUILD_NUMBER.zip /src/$WORKDIR/releases/$BUILD_NUMBER/release-$target-$BUILD_NUMBER/$target-ota_update-$BUILD_NUMBER.zip.unpatched
      # Append ".patched" to the patched ota zip
      mv /src/$WORKDIR/releases/$BUILD_NUMBER/release-$target-$BUILD_NUMBER/$target-ota_update-$BUILD_NUMBER.zip.patched /src/$WORKDIR/releases/$BUILD_NUMBER/release-$target-$BUILD_NUMBER/$target-ota_update-$BUILD_NUMBER.zip
      cd /src/$WORKDIR/
    fi

    # Keep only what gets flashed or served: the factory zips, the OTAs and the channel metadata.
    # The image zip is inside the factory zip and the install zip is made before rooting.
    # The signed target_files and the unpacked otatools were only for generate-release.sh.
    log_step "Removing intermediate release files for $target"
    find /src/$WORKDIR/releases/$BUILD_NUMBER/release-$target-$BUILD_NUMBER -mindepth 1 -maxdepth 1 \
      ! -name "$target-factory-$BUILD_NUMBER.zip" ! -name "$target-factory-$BUILD_NUMBER.zip.unpatched" \
      ! -name "$target-ota_update-$BUILD_NUMBER.zip" ! -name "$target-ota_update-$BUILD_NUMBER.zip.unpatched" \
      ! -name "$target-incremental-*.zip" \
      ! -name "$target-stable" ! -name "$target-beta" ! -name "$target-alpha" ! -name "$target-testing" \
      -exec rm -rf {} +
    # The security preview check compares against the newest unsigned target_files, so only older builds' inputs go
    find /src/$WORKDIR/releases -mindepth 2 -maxdepth 2 \( -name "$target-target_files.zip" -o -name "$target-otatools.zip" \) \
      ! -path "/src/$WORKDIR/releases/$BUILD_NUMBER/*" -delete

    # Fin
    echo -e "${GREEN}Built releases/$BUILD_NUMBER/release-$target-$BUILD_NUMBER ${NC}"

    # Populate update server serve directory
    log_step "Populating update server for $target"
    SERVE_DIR="/src/$WORKDIR/releases/serve"
    RELEASE_DIR="/src/$WORKDIR/releases/$BUILD_NUMBER/release-$target-$BUILD_NUMBER"
    mkdir -p "$SERVE_DIR"

    # Metadata files (small, always overwrite with latest)
    for channel in stable beta alpha testing; do
      [[ -f "$RELEASE_DIR/$target-$channel" ]] && cp -f "$RELEASE_DIR/$target-$channel" "$SERVE_DIR/"
    done

    # OTA zip — hard link to avoid duplicating large files; fall back to copy
    OTA_ZIP="$RELEASE_DIR/$target-ota_update-$BUILD_NUMBER.zip"
    if [[ -f "$OTA_ZIP" ]]; then
      ln -f "$OTA_ZIP" "$SERVE_DIR/$target-ota_update-$BUILD_NUMBER.zip" 2>/dev/null || \
        cp -f "$OTA_ZIP" "$SERVE_DIR/$target-ota_update-$BUILD_NUMBER.zip"
    fi

    # Incremental OTAs if generated (available from second build onward)
    for inc in "$RELEASE_DIR/$target-incremental-"*.zip; do
      [[ -f "$inc" ]] && { ln -f "$inc" "$SERVE_DIR/$(basename "$inc")" 2>/dev/null || cp -f "$inc" "$SERVE_DIR/$(basename "$inc")"; }
    done
    notify "Update server populated for $target"

    if [[ -e /src/$WORKDIR/releases/$BUILD_NUMBER/release-$target-$BUILD_NUMBER/$target-factory-$BUILD_NUMBER.zip ]]; then
      notify "Factory image ready for $target at $(date)"
    fi
  done

  # set -u  # Would re-enable strict mode, but kept disabled for compatibility

  # Final summary
  echo -e "${GREEN}=== BUILD SUMMARY ===${NC}"
  log_step "Build completed for all targets"
  for target in "${targets[@]}"; do
    if [[ -e /src/$WORKDIR/releases/$BUILD_NUMBER/release-$target-$BUILD_NUMBER/$target-factory-$BUILD_NUMBER.zip ]]; then
      echo -e "${GREEN}✓ $target: Factory image ready${NC}"
    else
      echo -e "${RED}✗ $target: Build may have failed${NC}"
    fi
    if [[ "$SECURITY_PREVIEW" == "true" ]]; then
      echo -e "${BLUE}  $target security preview: ${sp_status[$target]:-NOT merged}${NC}"
    fi
    if [[ "$ROOT_TYPE" == "magisk" ]]; then
      if [[ "${root_status[$target]}" == rooted* ]]; then
        echo -e "${BLUE}  $target root: ${root_status[$target]}${NC}"
      else
        echo -e "${RED}  $target root: ${root_status[$target]:-NOT ROOTED}${NC}"
      fi
    fi
  done
  echo -e "${GREEN}===================${NC}"
fi
