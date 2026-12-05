#!/usr/bin/env bash
set -euo pipefail

repo_root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
# shellcheck source=native/build-common.sh
source "$repo_root/native/build-common.sh"
# shellcheck source=mac/bundle-common.sh
source "$repo_root/mac/bundle-common.sh"

[[ $# = 3 ]] || build_error "Usage: $0 <arm64.app> <x86_64.app> <universal.app>"
[[ "$(uname -s)" = Darwin ]] || build_error 'Creating a universal app requires macOS.'
arm_app=${1%/}
intel_app=${2%/}
output_app=${3%/}
[[ ! -e "$output_app" ]] || build_error "The output app already exists at $output_app."
for app in "$arm_app" "$intel_app"; do
    [[ -x "$app/Contents/MacOS/scummvm" && -x "$app/Contents/MacOS/pp-extract" ]] ||
        build_error "Missing the player or extractor in $app."
    codesign --verify --deep --strict "$app"
    check_distribution_notices "$app/Contents/Resources"
done
cmp -s "$arm_app/Contents/Resources/SOURCE.txt" "$intel_app/Contents/Resources/SOURCE.txt" ||
    build_error 'The two bundles must have the same source revision and configure flags.'
cmp -s "$arm_app/Contents/Resources/NOTICE.txt" "$intel_app/Contents/Resources/NOTICE.txt" ||
    build_error 'The two bundles must have the same dependency notice.'

sdl_version() {
    otool -arch "$2" -L "$1/Contents/Frameworks/libSDL3.0.dylib" |
        sed -n '2s/.*(compatibility version \([^)]*\)).*/\1/p'
}

arm_sdl=$(sdl_version "$arm_app" arm64)
intel_sdl=$(sdl_version "$intel_app" x86_64)
[[ -n "$arm_sdl" && "$arm_sdl" == "$intel_sdl" ]] ||
    build_error "The two bundles have different SDL3 dylib versions: $arm_sdl and $intel_sdl."

bundle_files() (
    cd -- "$1" || exit
    {
        mach_o_files .
        find ./Contents -type l -name '*.dylib' -print0
    } | while IFS= read -r -d '' path; do
        printf '%s\n' "${path#./}"
    done | LC_ALL=C sort
)

arm_files=$(bundle_files "$arm_app")
intel_files=$(bundle_files "$intel_app")
if [[ "$arm_files" != "$intel_files" ]]; then
    printf 'arm64 Mach-O files and dylib aliases:\n%s\nx86_64 Mach-O files and dylib aliases:\n%s\n' \
        "${arm_files:-(none)}" "${intel_files:-(none)}" >&2
    build_error 'The two bundles must have matching Mach-O and dylib paths.'
fi

# A dependency can already be universal in an otherwise single-architecture app.
thin_slice() {
    local binary=$1 arch=$2 output=$3 archs
    archs=$(lipo -archs "$binary") || return
    if [[ "$archs" != "$arch" ]]; then
        lipo "$binary" -thin "$arch" -output "$output" || return
        binary=$output
    fi
    printf '%s\n' "$binary"
}

mkdir -p -- "$(dirname -- "$output_app")"
stage=$(mktemp -d "$(dirname -- "$output_app")/.merge.XXXXXX")
trap 'rm -rf -- "$stage"' EXIT
merged_app=$stage/${output_app##*/}
ditto "$arm_app" "$merged_app"

while IFS= read -r relative; do
    binary=$arm_app/$relative
    counterpart=$intel_app/$relative
    if [[ -L "$binary" || -L "$counterpart" ]]; then
        [[ -L "$binary" && -L "$counterpart" &&
           "$(readlink "$binary")" == "$(readlink "$counterpart")" ]] ||
            build_error "The two bundles have different dylib alias targets for $relative."
        continue
    fi
    arm_slice=$(thin_slice "$binary" arm64 "$stage/arm64")
    intel_slice=$(thin_slice "$counterpart" x86_64 "$stage/x86_64")
    lipo -create -arch arm64 "$arm_slice" -arch x86_64 "$intel_slice" -output "$stage/merged"
    chmod 755 "$stage/merged"
    mv -f -- "$stage/merged" "$merged_app/$relative"
done <<<"$arm_files"

check_no_game_data "$merged_app"
check_distribution_notices "$merged_app/Contents/Resources"
inspect_bundle "$merged_app" arm64 x86_64
sign_bundle "$merged_app"
mv -- "$merged_app" "$output_app"
