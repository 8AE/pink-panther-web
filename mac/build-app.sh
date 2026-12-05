#!/usr/bin/env bash
set -euo pipefail

repo_root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
# shellcheck source=native/build-common.sh
source "$repo_root/native/build-common.sh"

[[ "$(uname -s)" = Darwin ]] || build_error 'The app build requires macOS.'
require_extractor_source "$repo_root"
export MACOSX_DEPLOYMENT_TARGET=${MACOSX_DEPLOYMENT_TARGET:-15.0}
arch=$(uname -m)
case $arch in
    arm64|x86_64) ;;
    *) build_error "Unsupported Mac architecture $arch." ;;
esac
jobs=${JOBS:-$(sysctl -n hw.logicalcpu)}
build_dir=$repo_root/.build/macos/$arch
source_dir=$build_dir/scummvm-src
scummvm_build=$build_dir/scummvm-build
app=$build_dir/Pink\ Panther\ -\ Passport\ to\ Peril.app
archive=$build_dir/PinkPanther-PassportToPeril-macOS-$arch.zip

sdl_prefix=$(brew --prefix sdl3)
export PKG_CONFIG_PATH="$sdl_prefix/lib/pkgconfig${PKG_CONFIG_PATH:+:$PKG_CONFIG_PATH}"
pkg-config --exists sdl3 || build_error 'Install SDL3 and pkgconf with Homebrew.'
command -v dylibbundler >/dev/null || build_error 'Install dylibbundler with Homebrew.'

mkdir -p "$scummvm_build"
prepare_scummvm "$source_dir"
(
    cd "$scummvm_build"
    # Leave space for dylibbundler to rewrite the SDL3 install name.
    export LDFLAGS="${LDFLAGS:+$LDFLAGS }-Wl,-headerpad_max_install_names"
    configure_scummvm --disable-sparkle --disable-osx-dock-plugin --disable-taskbar \
        --prefer-sdl3 --disable-freetype2 --disable-png
    make -j "$jobs"
    rm -rf -- ScummVM.app
    # Use the normal configured link libraries for the bundle target. The
    # upstream default expects a separate tree of static dependency archives.
    # shellcheck disable=SC2016
    make bundle 'OSX_STATIC_LIBS=$(LIBS)' OSX_ZLIB=
)
make -C "$extractor_dir"
lipo "$extractor_dir/pp-extract" -verify_arch "$arch"

rm -rf -- "$app"
"$repo_root/mac/package-app.sh" "$scummvm_build/ScummVM.app" \
    "$extractor_dir/pp-extract" "$build_dir"
rm -f -- "$archive"
ditto -c -k --keepParent "$app" "$archive"
verify_dir=$(mktemp -d "$build_dir/.verify.XXXXXX")
trap 'rm -rf -- "$verify_dir"' EXIT
ditto -x -k "$archive" "$verify_dir"
codesign --verify --deep --strict "$verify_dir/${app##*/}"
printf 'Built %s\n' "$archive"
