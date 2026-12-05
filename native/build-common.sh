# shellcheck shell=bash
# Shared by the Linux and macOS build scripts.
scummvm_revision=cf93dbbc8c6588ff19d53d9a735bf2fcd8130393
scummvm_origin=https://github.com/scummvm/scummvm.git

build_error() {
    printf '%s\n' "$*" >&2
    exit 1
}

require_extractor_source() {
    extractor_dir=$1/native/pp-extract
    [[ -f "$extractor_dir/Makefile" ]] ||
        build_error "Missing $extractor_dir/Makefile. The native build requires the pp-extract sources."
}

prepare_scummvm() {
    local source_dir=$1
    if [[ ! -d "$source_dir/.git" ]]; then
        git init -q "$source_dir"
        git -C "$source_dir" remote add origin "$scummvm_origin"
    fi
    if [[ "$(git -C "$source_dir" rev-parse --verify HEAD 2>/dev/null)" != "$scummvm_revision" ]]; then
        git -C "$source_dir" fetch --depth 1 origin "$scummvm_revision"
        git -C "$source_dir" checkout --detach FETCH_HEAD
    fi
    [[ "$(git -C "$source_dir" rev-parse HEAD)" = "$scummvm_revision" ]] ||
        build_error 'The ScummVM checkout is at the wrong revision.'
    [[ -z "$(git -C "$source_dir" status --porcelain --untracked-files=no)" ]] ||
        build_error "Restore the pinned sources in $source_dir before building."
}

configure_scummvm() {
    ../scummvm-src/configure \
        --disable-all-engines --enable-engine=pink --disable-detection-full \
        --enable-release --disable-debug --enable-freetype2 --enable-zlib --enable-png \
        --disable-cloud --disable-libcurl --disable-updates --disable-mt32emu \
        --disable-tts --disable-fluidsynth --disable-fluidlite --disable-sonivox \
        --disable-discord --disable-sdlnet --disable-enet --disable-dlc \
        --disable-scummvmdlc --disable-lua --disable-nuked-opl --disable-timidity \
        --disable-alsa --disable-seq-midi --disable-sndio --disable-imgui \
        --disable-bink --disable-tinygl --disable-ogg --disable-vorbis \
        --disable-tremor --disable-mad --disable-flac --disable-faad \
        --disable-theoradec --disable-vpx --disable-readline --disable-gtk \
        --disable-libunity --disable-fribidi --disable-jpeg \
        --disable-gif --disable-nasm "$@"
}

check_no_game_data() {
    local bundle=$1 matches
    matches=$(find "$bundle" \( -iname 'PPTP.*' -o -iname '*.ORB' -o -iname '*.BRO' \
        -o -iname 'Install-PP1.*' \) -print)
    [[ -z "$matches" ]] || build_error "Found game data under $bundle:" "$matches"
}
