# shellcheck shell=bash
# Shared by the macOS packaging and universal merge scripts.

mach_o_files() {
    local path
    while IFS= read -r -d '' path; do
        case "$(file -b "$path")" in
            Mach-O*) printf '%s\0' "$path" ;;
        esac
    done < <(find "$1/Contents" -type f -print0)
}

remove_brew_rpaths() {
    local binary=$1 rpath load_commands
    load_commands=$(otool -l "$binary")
    while IFS= read -r rpath; do
        case $rpath in
            /opt/homebrew|/opt/homebrew/*|/usr/local|/usr/local/*)
                install_name_tool -delete_rpath "$rpath" "$binary"
                ;;
        esac
    done < <(awk '
        $1 == "cmd" { in_rpath = ($2 == "LC_RPATH") }
        in_rpath && $1 == "path" {
            sub(/^[[:space:]]*path /, "")
            sub(/ \(offset [0-9]+\)$/, "")
            print
        }
    ' <<<"$load_commands")
}

inspect_bundle() {
    local app=$1 path links dependency
    shift
    while IFS= read -r -d '' path; do
        file "$path"
        lipo -info "$path"
        lipo "$path" -verify_arch "$@"
        links=$(otool -L "$path")
        printf '%s\n' "$links"
        if grep -E '^[[:space:]]+(/opt/homebrew|/usr/local)(/|[[:space:]])' <<<"$links"; then
            build_error "An unpackaged library remains in $path."
        fi
        while IFS= read -r dependency; do
            [[ -f "$app/Contents/Frameworks/$dependency" ]] ||
                build_error "Missing bundled library $dependency for $path."
        done < <(sed -nE 's,^[[:space:]]+@executable_path/\.\./Frameworks/(.*) \(compatibility version.*$,\1,p' <<<"$links")
        xcrun vtool -show-build "$path"
    done < <(mach_o_files "$app")
}

sign_bundle() {
    local app=$1 path
    while IFS= read -r -d '' path; do
        codesign --force --sign - "$path"
    done < <(mach_o_files "$app")
    codesign --force --deep --sign - "$app"
    codesign --verify --deep --strict --verbose=2 "$app"
}
