#!/usr/bin/env bash
set -euo pipefail

usage() {
    cat <<'EOF'
Usage: ./build-macos.sh [--configuration Debug|ReleaseLocal] [--test] [--skip-core]

Build Ghostty for macOS, using macos/build.nu for the app.

  --configuration NAME  Xcode configuration (default: Debug)
  --test                Also run unit tests (excludes UI tests)
  --skip-core           Reuse the existing Zig core and resources (Swift-only changes)
  -h, --help            Show this help

Requires full Xcode (26+), Metal Toolchain, Nushell (nu), and the Zig
version required by build.zig.zon. Zig is optional with --skip-core.
The script does not install or launch the app.
Zig can also be provided via ZIG_BIN or .zig-cache/toolchains/zig-VERSION/zig.
EOF
}

fail() {
    echo "Error: $*" >&2
    exit 1
}

configuration=ReleaseLocal
run_tests=false
skip_core=false
while [[ $# -gt 0 ]]; do
    case "$1" in
        --configuration)
            [[ $# -ge 2 ]] || fail '--configuration requires a value'
            configuration=$2
            shift 2
            ;;
        --test) run_tests=true; shift ;;
        --skip-core) skip_core=true; shift ;;
        -h|--help) usage; exit 0 ;;
        *) fail "Unknown argument: $1 (see --help)" ;;
    esac
done

case "$configuration" in
    Debug|ReleaseLocal) ;;
    *) fail 'Configuration must be Debug or ReleaseLocal' ;;
esac

[[ $(uname -s) == Darwin ]] || fail 'This script requires macOS'
repo_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
cd "$repo_dir"

command -v nu >/dev/null 2>&1 || fail 'Nushell (nu) is missing. Install it with: brew install nushell'
if [[ $skip_core == false ]]; then
    required_zig=$(sed -n 's/.*minimum_zig_version = "\([^"]*\)".*/\1/p' build.zig.zon)
    [[ -n "$required_zig" ]] || fail 'Cannot read the required Zig version from build.zig.zon'
    zig_bin=${ZIG_BIN:-}
    if [[ -z "$zig_bin" ]]; then
        if [[ -x "$repo_dir/.zig-cache/toolchains/zig-$required_zig/zig" ]]; then
            zig_bin="$repo_dir/.zig-cache/toolchains/zig-$required_zig/zig"
        else
            zig_bin=$(command -v zig) || fail "Zig $required_zig is missing. Set ZIG_BIN to its executable or add it to PATH"
        fi
    fi
    "$zig_bin" version
else
    [[ -d macos/GhosttyKit.xcframework && -d zig-out/share ]] ||
        fail 'Core framework or resources are missing. Run again without --skip-core'
fi

developer_dir=${DEVELOPER_DIR:-$(/usr/bin/xcode-select -p)}
[[ -d "$developer_dir/Platforms/MacOSX.platform" ]] ||
    fail 'Full Xcode is required. Select it with: sudo xcode-select --switch /Applications/Xcode.app'
/usr/bin/env DEVELOPER_DIR="$developer_dir" /usr/bin/xcrun --sdk macosx --show-sdk-path >/dev/null

if [[ $skip_core == false ]]; then
    echo 'Building Zig core and resources...'
    zig_args=(build -Demit-macos-app=false -Demit-xcframework=true)
    if [[ $configuration == ReleaseLocal ]]; then
        zig_args+=(-Doptimize=fast)
    fi
    DEVELOPER_DIR="$developer_dir" "$zig_bin" "${zig_args[@]}"
fi

echo "Building macOS app ($configuration)..."
DEVELOPER_DIR="$developer_dir" nu macos/build.nu --configuration "$configuration"
if [[ $run_tests == true ]]; then
    echo 'Running unit tests...'
    DEVELOPER_DIR="$developer_dir" nu macos/build.nu --configuration "$configuration" --action test
fi

app_path="$repo_dir/macos/build/$configuration/Ghostty.app"
[[ -x "$app_path/Contents/MacOS/ghostty" ]] || fail "Built app was not found at: $app_path"
echo "Build complete: $app_path"
