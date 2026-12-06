#!/usr/bin/env bash

set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=common.sh
source "$SCRIPT_DIR/common.sh"

echo_config_once

for cmd in \
  git python3 cmake ninja zip unzip readelf curl sha256sum \
  dpkg-deb patchelf file nm nproc tar xz jq patch \
  "clang-${TERMUX_HOST_LLVM_MAJOR_VERSION}" "clang++-${TERMUX_HOST_LLVM_MAJOR_VERSION}" lld; do
  require_cmd "$cmd"
done

[ -d "/data/data/com.termux/files/usr" ] && [ -w "/data/data/com.termux/files/usr" ] \
  || die "/data/data/com.termux/files/usr must exist and be writable by $(id -un) (run: sudo mkdir -p /data/data/com.termux/files/usr && sudo chown -R \$(id -un):\$(id -gn) /data)"

if [ ! -d "$TERMUX_PACKAGES_DIR/.git" ]; then
  log "Cloning termux-packages at pinned commit $TERMUX_PACKAGES_COMMIT into $TERMUX_PACKAGES_DIR"
  rm -rf "$TERMUX_PACKAGES_DIR"
  git clone --no-checkout --depth 1 https://github.com/termux/termux-packages.git "$TERMUX_PACKAGES_DIR"
fi
git -C "$TERMUX_PACKAGES_DIR" fetch --depth 1 origin "$TERMUX_PACKAGES_COMMIT"
git -C "$TERMUX_PACKAGES_DIR" checkout --force --detach "$TERMUX_PACKAGES_COMMIT"
git -C "$TERMUX_PACKAGES_DIR" reset --hard "$TERMUX_PACKAGES_COMMIT"


rm -rf \
  "$TERMUX_PACKAGES_DIR/packages/python-cffi-android" \
  "$TERMUX_PACKAGES_DIR/packages/python-curl-cffi-android" \
  "$TERMUX_PACKAGES_DIR/packages/aria2-next"

"$SCRIPT_DIR/apply-termux-patches.sh" "$TERMUX_PACKAGES_DIR"
[ "$(git -C "$TERMUX_PACKAGES_DIR" rev-parse HEAD)" = "$TERMUX_PACKAGES_COMMIT" ] \
  || die "termux-packages checkout does not match pinned commit $TERMUX_PACKAGES_COMMIT"

require_file "$TERMUX_JAVA_HOME/bin/java" "host JDK java executable"
JAVA_VERSION="$("$TERMUX_JAVA_HOME/bin/java" -version 2>&1 | head -n1)"
log "Host JDK ready at $TERMUX_JAVA_HOME ($JAVA_VERSION)"


if [ ! -d "$TERMUX_NDK_ROOT" ]; then
  log "Running termux-packages' own Android SDK/NDK setup script"
  (
    cd "$TERMUX_PACKAGES_DIR"
    
    
    for attempt in 1 2 3; do
      if ANDROID_HOME="$ANDROID_SDK_ROOT" NDK="$TERMUX_NDK_ROOT" ./scripts/setup-android-sdk.sh; then
        break
      fi
      warn "setup-android-sdk.sh failed (attempt $attempt/3), retrying"
      [ "$attempt" -eq 3 ] && die "setup-android-sdk.sh did not succeed after 3 attempts"
    done
  )
fi
require_dir "$TERMUX_NDK_ROOT" "expected host NDK after setup-android-sdk.sh"
require_file "$TERMUX_NDK_ROOT/source.properties" "NDK provenance metadata"
NDK_REVISION="$(sed -n 's/^Pkg\.Revision[[:space:]]*=[[:space:]]*//p' "$TERMUX_NDK_ROOT/source.properties" | head -1)"
[ "$NDK_REVISION" = "$TERMUX_NDK_REVISION" ] \
  || die "NDK revision mismatch: expected $TERMUX_NDK_REVISION, found ${NDK_REVISION:-unknown} at $TERMUX_NDK_ROOT"
log "Termux NDK ready at $TERMUX_NDK_ROOT (Pkg.Revision=$NDK_REVISION)"

if [ ! -d "$ANDROID_SDK_ROOT" ]; then
  warn "ANDROID_SDK_ROOT ($ANDROID_SDK_ROOT) not found."
  warn "curl-impersonate/quickjs-ng builds below use \$TERMUX_NDK_ROOT directly"
  warn "via -DCMAKE_TOOLCHAIN_FILE, so a separate Android Studio SDK install"
  warn "is optional as long as the NDK toolchain files under TERMUX_NDK_ROOT exist."
fi

PROVENANCE_FILE="$OUT_DIR/build-provenance.env"
{
  printf 'TERMUX_PACKAGES_COMMIT=%s\n' "$TERMUX_PACKAGES_COMMIT"
  printf 'CURL_IMPERSONATE_COMMIT=%s\n' "$CURL_IMPERSONATE_COMMIT"
  printf 'CURL_CFFI_COMMIT=%s\n' "$CURL_CFFI_COMMIT"
  printf 'QUICKJS_NG_COMMIT=%s\n' "$QUICKJS_NG_COMMIT"
  printf 'FFMPEG_MAKER_COMMIT=%s\n' "$FFMPEG_MAKER_COMMIT"
  printf 'FFMPEG_VERSION=%s\n' "$FFMPEG_VERSION"
  printf 'ARIA2_NEXT_COMMIT=%s\n' "$ARIA2_NEXT_COMMIT"
  printf 'TERMUX_PYTHON_VERSION=%s\n' "$(python_full_version)"
  printf 'ANDROID_NDK_REVISION=%s\n' "$NDK_REVISION"
  printf 'TERMUX_JAVA_HOME=%s\n' "$TERMUX_JAVA_HOME"
  printf 'JAVA_VERSION=%s\n' "$JAVA_VERSION"
  printf 'TERMUX_NDK_HOST_ROOT=%s\n' "$TERMUX_NDK_ROOT"
  printf 'TERMUX_HOST_LLVM_MAJOR_VERSION=%s\n' "$TERMUX_HOST_LLVM_MAJOR_VERSION"
  printf 'CERTIFI_VERSION=%s\n' "$CERTIFI_VERSION"
  printf 'CMAKE_VERSION=%s\n' "$(cmake --version | head -1)"
  printf 'NINJA_VERSION=%s\n' "$(ninja --version)"
  printf 'PYTHON_VERSION=%s\n' "$(python3 --version 2>&1)"
  printf 'GIT_VERSION=%s\n' "$(git --version)"
} > "$PROVENANCE_FILE"
log "Wrote build provenance: $PROVENANCE_FILE"

log "Toolchain setup complete."
