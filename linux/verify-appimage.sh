#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C

repo_root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
# shellcheck source=native/build-common.sh
source "$repo_root/native/build-common.sh"

[[ $# -ge 1 && $# -le 2 ]] || build_error "Usage: $0 <AppImage> [maximum glibc version]"
image=$(realpath "$1")
max_glibc=${2:-}
scratch=$(mktemp -d)
trap 'rm -rf -- "$scratch"' EXIT
cd "$scratch"
"$image" --appimage-extract > /dev/null
app_dir=$scratch/squashfs-root
check_distribution_notices "$app_dir"
check_distribution_notices "$app_dir/usr/share/doc/pink-panther"
check_no_game_data "$app_dir"

bundled=$(find "$app_dir/usr/lib" -name '*.so*' -printf '%f\n' | sort)
listed=$(sed -n '/^lib[^[:space:]]*\.so/p' "$app_dir/SHARED-LIBRARIES.txt" | sort)
[[ -n "$bundled" && "$bundled" == "$listed" ]] ||
    build_error 'Bundled shared libraries differ from the source package list.'

glibc_needs() {
    local binary
    for binary in "$@"; do
        readelf -h "$binary" >/dev/null 2>&1 || continue
        readelf -W --version-info "$binary" | awk -v path="$binary" '
            /^Version needs section / { needs = 1; next }
            /^Version .* section / { needs = 0 }
            needs {
                for (i = 1; i < NF; i++) {
                    if ($i == "Name:" && $(i+1) ~ /^GLIBC_[0-9]+(\.[0-9]+)+$/)
                        print substr($(i+1), 7), path
                }
            }
        ' || return
    done
}

find "$app_dir" -type f -print0 > files
mapfile -d '' -t files < files
highest=$(glibc_needs "$image" "${files[@]}" | sort -k1,1V | tail -n 1)
[[ -n "$highest" ]] || build_error 'No glibc symbol version requirements found.'
printf 'Highest required glibc symbol version: %s (%s)\n' "${highest%% *}" "${highest#* }"
if [[ -n "$max_glibc" ]]; then
    highest_version=${highest%% *}
    [[ "$(printf '%s\n' "$highest_version" "$max_glibc" | sort -V | tail -n 1)" == "$max_glibc" ]] ||
        build_error "AppImage requires glibc $highest_version, above the $max_glibc baseline."
fi

export SDL_VIDEODRIVER=dummy SDL_AUDIODRIVER=dummy
"$image" --appimage-extract-and-run --help
export LD_LIBRARY_PATH="$app_dir/usr/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
check_pink_engine "$app_dir/usr/bin/scummvm"
