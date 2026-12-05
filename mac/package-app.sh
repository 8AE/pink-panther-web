#!/usr/bin/env bash
set -euo pipefail

repo_root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
# shellcheck source=native/build-common.sh
source "$repo_root/native/build-common.sh"
# shellcheck source=mac/bundle-common.sh
source "$repo_root/mac/bundle-common.sh"

[[ $# = 3 || $# = 4 ]] ||
    build_error "Usage: $0 <ScummVM.app> <pp-extract> <output-directory> [libSDL3.dylib]"
[[ "$(uname -s)" = Darwin ]] || build_error 'App packaging requires macOS.'
source_app=$1
extractor=$2
output_dir=$3
app_name='Pink Panther - Passport to Peril'
app=$output_dir/$app_name.app
[[ -x "$source_app/Contents/MacOS/scummvm" && -x "$extractor" ]] ||
    build_error 'Build ScummVM.app and pp-extract before packaging.'
[[ ! -e "$app" ]] || build_error "The output app already exists at $app."

mkdir -p "$output_dir"
stage=$(mktemp -d "$output_dir/.package.XXXXXX")
trap 'rm -rf -- "$stage"' EXIT
staged_app=$stage/$app_name.app
ditto "$source_app" "$staged_app"
contents=$staged_app/Contents
plist=$contents/Info.plist
plist_buddy=/usr/libexec/PlistBuddy
"$plist_buddy" -c "Set :CFBundleName $app_name" "$plist"
"$plist_buddy" -c "Set :CFBundleDisplayName $app_name" "$plist"
"$plist_buddy" -c 'Set :CFBundleIdentifier io.github.8ae.pinkpanther' "$plist"
"$plist_buddy" -c 'Set :CFBundleExecutable pink-panther' "$plist"
"$plist_buddy" -c "Add :LSMinimumSystemVersion string ${MACOSX_DEPLOYMENT_TARGET:-15.0}" "$plist"
for key in CFBundleDocumentTypes NSDockTilePlugIn SUFeedURL SUPublicDSAKeyFile SUPublicEDKey; do
    "$plist_buddy" -c "Delete :$key" "$plist"
done
plutil -lint "$plist"

install -m 755 "$repo_root/launcher/pink-panther.sh" "$contents/MacOS/pink-panther"
install -m 755 "$extractor" "$contents/MacOS/pp-extract"
extractor_license=$(dirname -- "$extractor")/LICENSE.cicdec
if [[ -f "$extractor_license" ]]; then
    install -m 644 "$extractor_license" "$contents/Resources/licenses/LICENSE.cicdec"
fi
mkdir -p "$contents/Frameworks"
bundle_targets=(-x "$contents/MacOS/scummvm" -x "$contents/MacOS/pp-extract")
if [[ -n "${4:-}" ]]; then
    # SDL2-compat loads SDL3 by name at runtime from its own directory.
    # It does not appear in SDL2-compat's Mach-O dependency list.
    bundled_sdl3=$contents/Frameworks/libSDL3.dylib
    install -m 755 "$4" "$bundled_sdl3"
    install_name_tool -id '@executable_path/../Frameworks/libSDL3.dylib' "$bundled_sdl3"
    bundle_targets+=(-x "$bundled_sdl3")
fi
dylibbundler -b -ns -d "$contents/Frameworks/" -p '@executable_path/../Frameworks/' \
    "${bundle_targets[@]}"
while IFS= read -r -d '' binary; do
    remove_brew_rpaths "$binary"
done < <(mach_o_files "$staged_app")

check_no_game_data "$staged_app"
inspect_bundle "$staged_app" "$(uname -m)"
sign_bundle "$staged_app"
mv -- "$staged_app" "$app"
