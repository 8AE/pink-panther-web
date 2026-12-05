#!/usr/bin/env bash
set -euo pipefail

repo_root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
# shellcheck source=native/build-common.sh
source "$repo_root/native/build-common.sh"
# shellcheck source=mac/bundle-common.sh
source "$repo_root/mac/bundle-common.sh"

[[ $# = 6 ]] ||
    build_error "Usage: $0 <ScummVM.app> <pp-extract> <output-directory> <ScummVM source> <configure record> <SDL prefix>"
[[ "$(uname -s)" = Darwin ]] || build_error 'App packaging requires macOS.'
source_app=$1
extractor=$2
output_dir=$3
source_dir=$4
configure_record=$5
sdl_prefix=$6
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
"$plist_buddy" -c "Add :LSMinimumSystemVersion string $macos_deployment_target" "$plist"
for key in CFBundleDocumentTypes NSDockTilePlugIn SUFeedURL SUPublicDSAKeyFile SUPublicEDKey; do
    "$plist_buddy" -c "Delete :$key" "$plist"
done
plutil -lint "$plist"

install -m 755 "$repo_root/launcher/pink-panther.sh" "$contents/MacOS/pink-panther"
install -m 755 "$extractor" "$contents/MacOS/pp-extract"
"$repo_root/packaging/write-notices.sh" macos "$contents/Resources" "$source_dir" \
    "$configure_record" "$sdl_prefix"
mkdir -p "$contents/Frameworks"
sdl=$contents/Frameworks/libSDL3.0.dylib
install -m 755 "$sdl_prefix/lib/libSDL3.0.dylib" "$sdl"
old_id=$(otool -D "$sdl" | sed -n '2p')
[[ -n "$old_id" ]] || build_error 'Cannot identify the SDL3 install name.'
new_id='@executable_path/../Frameworks/libSDL3.0.dylib'
install_name_tool -id "$new_id" "$sdl"
install_name_tool -change "$old_id" "$new_id" "$contents/MacOS/scummvm"

check_no_game_data "$staged_app"
inspect_bundle "$staged_app" "$(uname -m)"
links=$(otool -L "$contents/MacOS/scummvm")
grep -Fq "$new_id (" <<<"$links" ||
    build_error 'ScummVM must link directly to a bundled SDL3 dylib.'
sign_bundle "$staged_app"
mv -- "$staged_app" "$app"
