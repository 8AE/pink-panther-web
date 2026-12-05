#!/usr/bin/env bash
set -euo pipefail

repo_root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
# shellcheck source=native/build-common.sh
source "$repo_root/native/build-common.sh"

[[ "$(uname -s)" = Linux && "$(uname -m)" = x86_64 ]] ||
    build_error 'The AppImage build requires x86_64 Linux.'
pkg-config --exists sdl2 freetype2 zlib libpng ||
    build_error 'Install the SDL2, FreeType, zlib and libpng development packages.'

build_dir=$repo_root/.build/appimage
source_dir=$build_dir/scummvm-src
scummvm_build=$build_dir/scummvm-build
extractor_build=$build_dir/pp-extract
app_dir=$build_dir/AppDir
image_name=PinkPanther-PassportToPeril-x86_64.AppImage
linuxdeploy_version=1-alpha-20251107-1
linuxdeploy_sha256=c20cd71e3a4e3b80c3483cef793cda3f4e990aca14014d23c544ca3ce1270b4d
linuxdeploy=$build_dir/linuxdeploy-$linuxdeploy_version-x86_64.AppImage
jobs=${JOBS:-$(getconf _NPROCESSORS_ONLN)}

mkdir -p "$scummvm_build"
prepare_scummvm "$source_dir"
(
    cd "$scummvm_build"
    configure_scummvm --prefix=/usr
    make -j "$jobs"
)
build_extractor "$repo_root" "$extractor_build"

rm -rf -- "$app_dir"
make -C "$scummvm_build" install DESTDIR="$app_dir" prefix=/usr
rm -- "$app_dir/usr/share/applications/org.scummvm.scummvm.desktop" \
    "$app_dir/usr/share/metainfo/org.scummvm.scummvm.metainfo.xml"
install -m 755 "$extractor_build/pp-extract" "$app_dir/usr/bin/pp-extract"
install -m 755 "$repo_root/launcher/pink-panther.sh" "$app_dir/usr/bin/pink-panther"

if [[ ! -f "$linuxdeploy" ]]; then
    curl --fail --location --retry 3 \
        "https://github.com/linuxdeploy/linuxdeploy/releases/download/$linuxdeploy_version/linuxdeploy-x86_64.AppImage" \
        --output "$linuxdeploy.download"
    mv -- "$linuxdeploy.download" "$linuxdeploy"
fi
printf '%s  %s\n' "$linuxdeploy_sha256" "$linuxdeploy" | sha256sum --check
chmod +x "$linuxdeploy"

# Run dependency discovery on both executables already installed in AppDir.
(
    cd "$build_dir"
    rm -f -- "$image_name"
    "$linuxdeploy" --appimage-extract-and-run --appdir "$app_dir" \
        --deploy-deps-only "$app_dir/usr/bin/scummvm" \
        --deploy-deps-only "$app_dir/usr/bin/pp-extract" \
        --desktop-file "$repo_root/linux/pink-panther.desktop" \
        --icon-file "$source_dir/icons/scummvm.svg" \
        --custom-apprun "$repo_root/launcher/pink-panther.sh"

    doc_dir=$app_dir/usr/share/doc/pink-panther
    "$repo_root/packaging/write-notices.sh" linux "$doc_dir" "$source_dir" \
        "$scummvm_build/scummvm-configure.txt" "$app_dir"
    cp -R "$doc_dir/." "$app_dir/"
    check_no_game_data "$app_dir"

    ARCH=x86_64 LDAI_OUTPUT="$image_name" OUTPUT="$image_name" \
        "$linuxdeploy" --appimage-extract-and-run --appdir "$app_dir" --output appimage
)
[[ -x "$build_dir/$image_name" ]] || build_error "Missing $image_name after packaging."
"$repo_root/linux/verify-appimage.sh" "$build_dir/$image_name" "${APPIMAGE_MAX_GLIBC:-}"
file "$app_dir/usr/bin/scummvm" "$app_dir/usr/bin/pp-extract" "$build_dir/$image_name"
printf 'Built %s\n' "$build_dir/$image_name"
