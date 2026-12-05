#!/usr/bin/env bash
set -euo pipefail

repo_root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
# shellcheck source=native/build-common.sh
source "$repo_root/native/build-common.sh"
# shellcheck source=native/sdl3-version.env
source "$repo_root/native/sdl3-version.env"

[[ "$(uname -s)" = Darwin ]] || build_error 'The app build requires macOS.'
export MACOSX_DEPLOYMENT_TARGET=$macos_deployment_target
arch=$(uname -m)
case $arch in
    arm64|x86_64) ;;
    *) build_error "Unsupported Mac architecture $arch." ;;
esac
jobs=${JOBS:-$(sysctl -n hw.logicalcpu)}
build_dir=$repo_root/.build/macos/$arch
source_dir=$build_dir/scummvm-src
scummvm_build=$build_dir/scummvm-build
extractor_build=$build_dir/pp-extract
app=$build_dir/Pink\ Panther\ -\ Passport\ to\ Peril.app
archive=$build_dir/PinkPanther-PassportToPeril-macOS-$arch.zip

if ! command -v cmake >/dev/null || ! command -v pkg-config >/dev/null; then
    build_error 'Install cmake and pkgconf with Homebrew.'
fi
sdl_dir=$build_dir/sdl-$SDL3_VERSION-$MACOSX_DEPLOYMENT_TARGET
sdl_prefix=$sdl_dir/prefix
sdl_archive=SDL3-$SDL3_VERSION.tar.gz
mkdir -p "$sdl_dir"
(
    cd "$sdl_dir"
    if [[ ! -f "$sdl_archive" ]]; then
        curl --fail --location --retry 3 \
            "https://github.com/libsdl-org/SDL/releases/download/release-$SDL3_VERSION/$sdl_archive" \
            --output "$sdl_archive.download"
        printf '%s  %s\n' "$SDL3_SHA256" "$sdl_archive.download" | shasum -a 256 -c
        mv -- "$sdl_archive.download" "$sdl_archive"
    else
        printf '%s  %s\n' "$SDL3_SHA256" "$sdl_archive" | shasum -a 256 -c
    fi
    if [[ ! -s "$sdl_prefix/lib/libSDL3.0.dylib" ||
          ! -s "$sdl_prefix/share/licenses/SDL3/LICENSE.txt" ||
          ! -s "$sdl_prefix/lib/pkgconfig/sdl3.pc" ]]; then
        rm -rf -- "$sdl_prefix" "SDL3-$SDL3_VERSION" build
        tar -xzf "$sdl_archive"
        cmake -S "SDL3-$SDL3_VERSION" -B build -DCMAKE_BUILD_TYPE=Release \
            -DCMAKE_INSTALL_PREFIX="$sdl_prefix" -DCMAKE_INSTALL_LIBDIR=lib \
            -DCMAKE_OSX_ARCHITECTURES="$arch" -DCMAKE_OSX_DEPLOYMENT_TARGET="$MACOSX_DEPLOYMENT_TARGET" \
            -DCMAKE_SHARED_LINKER_FLAGS=-Wl,-headerpad_max_install_names \
            -DSDL_SHARED=ON -DSDL_STATIC=OFF -DSDL_TESTS=OFF -DSDL_TEST_LIBRARY=OFF \
            -DSDL_HIDAPI_LIBUSB=OFF -DSDL_FRAMEWORK=OFF
        cmake --build build --parallel "$jobs"
        cmake --install build
        rm -rf -- "SDL3-$SDL3_VERSION" build
    fi
)
export PKG_CONFIG_PATH="$sdl_prefix/lib/pkgconfig"
export PKG_CONFIG_LIBDIR="$PKG_CONFIG_PATH"
[[ "$(pkg-config --modversion sdl3)" == "$SDL3_VERSION" ]] ||
    build_error "Expected SDL $SDL3_VERSION from $sdl_prefix."

mkdir -p "$scummvm_build"
prepare_scummvm "$source_dir"
minimum_flag=-mmacosx-version-min=$MACOSX_DEPLOYMENT_TARGET
export CXXFLAGS="${CXXFLAGS:+$CXXFLAGS }$minimum_flag"
export LDFLAGS="${LDFLAGS:+$LDFLAGS }$minimum_flag -Wl,-headerpad_max_install_names"
(
    cd "$scummvm_build"
    configure_scummvm --disable-sparkle --disable-osx-dock-plugin --disable-taskbar \
        --prefer-sdl3 --disable-freetype2 --disable-png
    make -j "$jobs"
    rm -rf -- ScummVM.app
    # Use the configured link libraries and skip ports.mk's old signing step.
    # That make variable also selects the legacy icon, so restore the current icon.
    # shellcheck disable=SC2016
    make bundle 'OSX_STATIC_LIBS=$(LIBS)' OSX_ZLIB= MACOSX_LEOPARD_OR_BELOW=1
    install -m 644 "$source_dir/icons/scummvm.icns" ScummVM.app/Contents/Resources/scummvm.icns
)
build_extractor "$repo_root" "$extractor_build" "CFLAGS=${CFLAGS:--O2} $minimum_flag"
lipo "$extractor_build/pp-extract" -verify_arch "$arch"

rm -rf -- "$app"
"$repo_root/mac/package-app.sh" "$scummvm_build/ScummVM.app" \
    "$extractor_build/pp-extract" "$build_dir" "$source_dir" \
    "$scummvm_build/scummvm-configure.txt" "$sdl_prefix"
rm -f -- "$archive"
ditto -c -k --keepParent "$app" "$archive"
verify_dir=$(mktemp -d "$build_dir/.verify.XXXXXX")
trap 'rm -rf -- "$verify_dir"' EXIT
ditto -x -k "$archive" "$verify_dir"
codesign --verify --deep --strict "$verify_dir/${app##*/}"
check_distribution_notices "$verify_dir/${app##*/}/Contents/Resources"
printf 'Built %s\n' "$archive"
