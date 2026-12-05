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
done

mkdir -p -- "$(dirname -- "$output_app")"
stage=$(mktemp -d "$(dirname -- "$output_app")/.merge.XXXXXX")
trap 'rm -rf -- "$stage"' EXIT
merged_app=$stage/${output_app##*/}
ditto "$arm_app" "$merged_app"

while IFS= read -r -d '' binary; do
    relative=${binary#"$intel_app"/}
    [[ -f "$arm_app/$relative" ]] || build_error "Missing arm64 counterpart to $relative."
    lipo -verify_arch arm64 "$arm_app/$relative"
done < <(mach_o_files "$intel_app")

while IFS= read -r -d '' binary; do
    relative=${binary#"$arm_app"/}
    counterpart=$intel_app/$relative
    [[ -f "$counterpart" ]] || build_error "Missing x86_64 counterpart to $relative."
    lipo -create -arch arm64 "$binary" -arch x86_64 "$counterpart" -output "$stage/merged"
    chmod 755 "$stage/merged"
    mv -f -- "$stage/merged" "$merged_app/$relative"
done < <(mach_o_files "$arm_app")

check_no_game_data "$merged_app"
inspect_bundle "$merged_app" arm64 x86_64
sign_bundle "$merged_app"
mv -- "$merged_app" "$output_app"
