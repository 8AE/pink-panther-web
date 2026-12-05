# shellcheck shell=bash
# Shared by the macOS packaging and universal merge scripts.
# macos_deployment_target is defined by native/build-common.sh.
# shellcheck disable=SC2154

mach_o_files() {
    local path
    while IFS= read -r -d '' path; do
        if [[ "$(file -b "$path")" == Mach-O* ]]; then
            printf '%s\0' "$path"
        fi
    done < <(find "$1/Contents" -type f -print0)
}

mach_o_rpaths() {
    otool -l "$@" | awk '
        $1 == "cmd" { in_rpath = ($2 == "LC_RPATH") }
        in_rpath && $1 == "path" {
            sub(/^[[:space:]]*path /, "")
            sub(/ \(offset [0-9]+\)$/, "")
            print
        }
    '
}

expand_dyld_path() {
    local path=$1 loader_dir=$2 executable_dir=$3
    case $path in
        @loader_path|@loader_path/*) printf '%s\n' "$loader_dir${path#@loader_path}" ;;
        @executable_path|@executable_path/*) printf '%s\n' "$executable_dir${path#@executable_path}" ;;
        /*) printf '%s\n' "$path" ;;
    esac
}

mach_o_rpath_dirs() {
    local binary=$1 executable_dir=$2 arch=$3 rpath rpaths
    rpaths=$(mach_o_rpaths -arch "$arch" "$binary") || return
    while IFS= read -r rpath; do
        case $rpath in
            /opt/homebrew|/opt/homebrew/*|/usr/local|/usr/local/*)
                build_error "$binary ($arch) has a Homebrew runpath: $rpath"
                ;;
        esac
        expand_dyld_path "$rpath" "${binary%/*}" "$executable_dir"
    done <<<"$rpaths"
}

inspect_mach_o_links() {
    local app=$1 binary=$2 executable=$3 arch=$4
    local executable_dir=${executable%/*} links rpath_dirs directory dependency candidate resolved
    links=$(otool -arch "$arch" -L "$binary")
    printf '%s\n' "$links"
    rpath_dirs=$(mach_o_rpath_dirs "$binary" "$executable_dir" "$arch")
    if [[ "$binary" != "$executable" && -f "$executable" ]]; then
        # Bundled libraries can inherit runpaths from the ScummVM executable.
        rpath_dirs+=$'\n'$(mach_o_rpath_dirs "$executable" "$executable_dir" "$arch")
    fi

    while IFS= read -r dependency; do
        case $dependency in
            /usr/lib/*|/System/Library/*) continue ;;
            @rpath/*)
                candidate=
                while IFS= read -r directory; do
                    [[ -n "$directory" && -f "$directory/${dependency#@rpath/}" ]] || continue
                    candidate=$directory/${dependency#@rpath/}
                    break
                done <<<"$rpath_dirs"
                ;;
            @executable_path/*|@loader_path/*)
                candidate=$(expand_dyld_path "$dependency" "${binary%/*}" "$executable_dir")
                ;;
            *) build_error "$binary ($arch) links to an unpackaged library: $dependency" ;;
        esac
        if [[ ! -f "$candidate" ]] ||
           ! resolved=$(realpath "$candidate") ||
           [[ "$resolved" != "$app/"* ]] ||
           ! lipo "$resolved" -verify_arch "$arch"; then
            build_error "$binary ($arch) cannot resolve $dependency inside the bundle."
        fi
    done < <(sed -nE 's/^[[:space:]]+(.+) \(compatibility version .+$/\1/p' <<<"$links")
}

check_mach_o_minimum() {
    local binary=$1 arch=$2 version
    version=$(otool -arch "$arch" -l "$binary" | awk '
        $1 == "cmd" { cmd = $2 }
        cmd == "LC_BUILD_VERSION" && $1 == "minos" { print $2 }
        cmd == "LC_VERSION_MIN_MACOSX" && $1 == "version" { print $2 }
    ')
    printf 'Minimum macOS for %s (%s): %s\n' "$binary" "$arch" "${version:-(missing)}"
    awk -v actual="$version" -v limit="$macos_deployment_target" '
        BEGIN {
            if (actual !~ /^[0-9]+\.[0-9]+(\.[0-9]+)?$/) exit 1
            split(actual, a, ".")
            split(limit, b, ".")
            for (i = 1; i <= 3; i++) {
                if (a[i] + 0 != b[i] + 0) exit (a[i] + 0 > b[i] + 0)
            }
        }
    ' || build_error "$binary ($arch) exceeds macOS $macos_deployment_target or has no valid minimum."
}

inspect_bundle() {
    local app path kind executable arch archs
    local -a architectures
    app=$(realpath "$1")
    shift
    [[ "$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' "$app/Contents/Info.plist")" == "$macos_deployment_target" ]] ||
        build_error "Expected macOS $macos_deployment_target in $app/Contents/Info.plist."
    while IFS= read -r -d '' path; do
        kind=$(file -b "$path")
        printf '%s: %s\n' "$path" "$kind"
        archs=$(lipo -archs "$path")
        printf 'Architectures: %s\n' "$archs"
        lipo "$path" -verify_arch "$@"
        executable=$app/Contents/MacOS/scummvm
        if [[ "$kind" == *executable* ]]; then
            executable=$path
        fi
        read -r -a architectures <<<"$archs"
        for arch in "${architectures[@]}"; do
            check_mach_o_minimum "$path" "$arch"
            inspect_mach_o_links "$app" "$path" "$executable" "$arch"
        done
    done < <(mach_o_files "$app")
}

sign_bundle() {
    local app=$1 path
    for path in "$app"/Contents/Frameworks/*.dylib; do
        [[ -f "$path" && ! -L "$path" ]] || continue
        codesign --force --sign - --timestamp=none "$path"
    done
    codesign --force --sign - --timestamp=none "$app/Contents/MacOS/scummvm"
    codesign --force --sign - --timestamp=none "$app/Contents/MacOS/pp-extract"
    codesign --force --sign - --timestamp=none "$app"
    codesign --verify --deep --strict --verbose=2 "$app"
}
