#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C

repo_root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
# shellcheck source=native/build-common.sh
source "$repo_root/native/build-common.sh"

[[ $# = 5 ]] || build_error "Usage: $0 <linux|macos> <output> <ScummVM source> <configure record> <AppDir or SDL prefix>"
platform=$1
output=$2
scummvm_source=$3
configure_record=$4
platform_input=$5
template_dir=$repo_root/packaging
project_url=https://github.com/8AE/pink-panther-web

build_commit=${SOURCE_BUILD_COMMIT:-${GITHUB_SHA:-}}
build_source=$project_url
if [[ "$(git -C "$repo_root" rev-parse --show-toplevel 2>/dev/null)" == "$repo_root" ]] &&
   checkout_commit=$(git -C "$repo_root" rev-parse --verify HEAD 2>/dev/null); then
    build_commit=$checkout_commit
    # Record source deviations in local builds as well as the base commit.
    if [[ -n "$(git -C "$repo_root" status --porcelain -- launcher mac linux native packaging)" ]]; then
        build_source_note='Local build includes changes from the working tree.'
    fi
fi
if [[ $build_commit =~ ^[0-9a-f]{40}$ ]]; then
    build_source=$project_url/tree/$build_commit
else
    build_commit='Unavailable (source archive without build revision metadata)'
fi

mkdir -p "$output/licenses"
sed -e "s|@SCUMMVM_REVISION@|$scummvm_revision|g" \
    -e "s|@BUILD_COMMIT@|$build_commit|" -e "s|@BUILD_SOURCE@|$build_source|" \
    "$template_dir/SOURCE.txt.in" > "$output/SOURCE.txt"
[[ -s "$configure_record" ]] || build_error "Missing ScummVM configure invocation at $configure_record."
cat "$configure_record" >> "$output/SOURCE.txt"
if [[ -n ${build_source_note:-} ]]; then
    printf '\n%s\n' "$build_source_note" >> "$output/SOURCE.txt"
fi

for license in "$scummvm_source"/COPYING* "$scummvm_source"/LICENSES/* \
    "$scummvm_source/AUTHORS" "$scummvm_source/COPYRIGHT" \
    "$repo_root/native/pp-extract/LICENSE.cicdec"; do
    [[ -s "$license" ]] || build_error "Missing license file $license."
    install -m 644 "$license" "$output/licenses/${license##*/}"
done

write_linux_packages() (
    # shellcheck source=/dev/null
    source /etc/os-release
    local app_dir=$1 library filename package binary_version source_package source_version
    local doc_dir=$output/licenses/packages
    case $ID in
        ubuntu|debian) ;;
        *) build_error "Package provenance requires Ubuntu or Debian. Found $PRETTY_NAME." ;;
    esac
    sed "s|@DISTRIBUTION@|$PRETTY_NAME|" "$template_dir/NOTICE-linux.txt.in" > "$output/NOTICE.txt"
    mkdir -p "$doc_dir"
    cp -L -R /usr/share/common-licenses "$output/licenses/"

    printf 'Bundled shared libraries from %s\n' "$PRETTY_NAME"
    for library in "$app_dir"/usr/lib/*.so*; do
        [[ -f "$library" ]] || build_error "Missing bundled library $library."
        filename=${library##*/}
        # linuxdeploy copies the libraries under their original basenames.
        # Filter out other installed architectures on multiarch builders.
        package=$(dpkg-query -S "*/$filename" | awk -v lib="$filename" '
            $2 ~ /\/x86_64-linux-gnu\// && substr($2, length($2) - length(lib)) == "/" lib {
                sub(/:$/, "", $1)
                print $1
            }
        ' | sort -u)
        [[ -n "$package" && "$package" != *$'\n'* ]] ||
            build_error "Cannot identify the installed package for $filename."
        IFS=$'\t' read -r binary_version source_package source_version < <(
            dpkg-query -W -f='${Version}\t${source:Package}\t${source:Version}\n' "$package"
        )
        [[ -n "$binary_version" && -n "$source_package" && -n "$source_version" ]] ||
            build_error "Incomplete source package metadata for $package."
        install -m 644 "/usr/share/doc/${package%%:*}/copyright" "$doc_dir/${package%%:*}.copyright"
        printf '\n%s\n  Binary: %s %s\n  Source: %s %s\n  apt source %s=%s\n' \
            "$filename" "$package" "$binary_version" "$source_package" "$source_version" \
            "$source_package" "$source_version"
        if [[ $ID == ubuntu ]]; then
            printf '  https://packages.ubuntu.com/source/%s/%s\n  https://launchpad.net/ubuntu/+source/%s/%s\n' \
                "$VERSION_CODENAME" "$source_package" "$source_package" "$source_version"
        else
            printf '  https://packages.debian.org/source/%s/%s\n  https://sources.debian.org/src/%s/%s/\n' \
                "$VERSION_CODENAME" "$source_package" "$source_package" "$source_version"
        fi
    done
)

case $platform in
    linux)
        write_linux_packages "$platform_input" > "$output/SHARED-LIBRARIES.txt"
        ;;
    macos)
        # shellcheck source=native/sdl3-version.env
        source "$repo_root/native/sdl3-version.env"
        sed -e "s|@SDL3_VERSION@|$SDL3_VERSION|g" -e "s|@SDL3_SHA256@|$SDL3_SHA256|" \
            -e "s|@MACOS_TARGET@|$macos_deployment_target|" \
            "$template_dir/NOTICE-macos.txt.in" > "$output/NOTICE.txt"
        install -m 644 "$platform_input/share/licenses/SDL3/LICENSE.txt" "$output/licenses/SDL3-LICENSE.txt"
        ;;
    *) build_error "Unknown notice platform $platform." ;;
esac

(cd "$output" && find licenses -type f -print | sort) > "$output/LICENSES.txt"
check_distribution_notices "$output"
