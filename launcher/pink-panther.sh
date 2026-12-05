#!/bin/sh

title='Pink Panther - Passport to Peril'
prompt='Use your own copy of the game. Choose PPTP.EXE from the installed game or choose Install-PP1.exe with Install-PP1.D01 beside it.'
usage='Usage: pink-panther [--choose | <path-to-exe>]'
newline='
'
carriage_return=$(printf '\r')

case ${1-} in
    --help|-h) printf '%s\n' "$usage"; exit 0 ;;
    --choose)
        [ "$#" -eq 1 ] || { printf '%s\n' "$usage" >&2; exit 2; }
        force_picker=1
        shift
        ;;
    --) shift ;;
esac
[ "$#" -le 1 ] || { printf '%s\n' "$usage" >&2; exit 2; }

os=$(uname -s)
launcher_dir=$(CDPATH='' cd -P -- "$(dirname -- "$0")" && pwd -P) || exit 1
picker=
case $os in
    Darwin)
        data_dir=$HOME/Library/Application\ Support/PinkPanther
        bin_dir=$launcher_dir
        picker=mac
        ;;
    Linux)
        data_dir=${XDG_DATA_HOME:-$HOME/.local/share}/pink-panther
        if [ -x "$launcher_dir/usr/bin/scummvm" ]; then
            APPDIR=$launcher_dir
            bin_dir=$launcher_dir/usr/bin
        else
            bin_dir=$launcher_dir
            APPDIR=$(CDPATH='' cd -P -- "$bin_dir/../.." && pwd -P) || exit 1
        fi
        export APPDIR
        if [ -n "${DISPLAY:-${WAYLAND_DISPLAY:-}}" ]; then
            for tool in zenity kdialog yad; do
                if command -v "$tool" >/dev/null 2>&1; then
                    picker=$tool
                    break
                fi
            done
        fi
        ;;
    *) printf 'Unsupported platform: %s\n' "$os" >&2; exit 1 ;;
esac

notice() {
    kind=$1
    message=$2
    printf '%s\n' "$message" >&2
    case $picker in
        mac)
            /usr/bin/osascript - "$title" "$message" <<'APPLESCRIPT' >/dev/null
on run argv
    display dialog (item 2 of argv) with title (item 1 of argv) buttons {"OK"} default button "OK"
end run
APPLESCRIPT
            ;;
        zenity)
            "$picker" "--$kind" --title="$title" --text="$message"
            ;;
        yad)
            yad --title="$title" --text="$message" --button=OK:0
            ;;
        kdialog)
            case $kind in
                error) kdialog --title "$title" --error "$message" ;;
                *) kdialog --title "$title" --sorry "$message" ;;
            esac
            ;;
    esac
    return 0
}

die() {
    notice error "$1"
    exit 1
}

pick_exe() {
    case $picker in
        mac)
            /usr/bin/osascript - "$prompt" <<'APPLESCRIPT'
on run argv
    try
        return POSIX path of (choose file with prompt (item 1 of argv))
    on error number -128
        return ""
    end try
end run
APPLESCRIPT
            ;;
        zenity|yad) "$picker" --file-selection --title="$prompt" ;;
        kdialog) kdialog --title "$prompt" --getopenfilename "${HOME}/" ;;
        *)
            if [ -t 0 ]; then
                printf '%s\nPath to EXE: ' "$prompt" >&2
                IFS= read -r answer || return 1
                printf '%s\n' "$answer"
            else
                printf '%s\n' 'No file picker is available. Install zenity, kdialog or yad, run in a terminal, or pass the EXE path to the AppImage. You can also set PINKPANTHER_EXE.' >&2
                return 2
            fi
            ;;
    esac
}

# The caller expands the case-insensitive filename pattern.
first_readable_file() {
    for candidate do
        if [ -f "$candidate" ] && [ -r "$candidate" ]; then
            printf '%s\n' "$candidate"
            return 0
        fi
    done
    return 1
}

game_files() {
    [ -d "$1" ] &&
        game_exe=$(first_readable_file "$1"/[Pp][Pp][Tt][Pp].[Ee][Xx][Ee]) &&
        game_bro=$(first_readable_file "$1"/[Pp][Pp][Tt][Pp].[Bb][Rr][Oo]) &&
        game_orb=$(first_readable_file "$1"/[Pp][Pp][Tt][Pp].[Oo][Rr][Bb])
}

file_size() {
    case $os in
        Darwin) stat -L -f %z "$1" ;;
        Linux) stat -L -c %s "$1" ;;
    esac
}

check_sizes() {
    if [ "$(file_size "$game_exe")" != 594432 ] ||
       [ "$(file_size "$game_bro")" != 8945466 ] ||
       [ "$(file_size "$game_orb")" != 618203600 ]; then
        notice warning 'The game files differ in size from the reference release. The player will try to start with your copy.'
    fi
}

wait_notice() {
    message='Extracting your game files. Please wait.'
    printf '%s\n' "$message" >&2
    case $picker in
        mac)
            /usr/bin/osascript - "$title" "$message" <<'APPLESCRIPT' >/dev/null 2>&1
on run argv
    display notification (item 2 of argv) with title (item 1 of argv)
end run
APPLESCRIPT
            ;;
        zenity|yad)
            (
                until [ -e "$scratch/extraction-complete" ] || [ ! -d "$scratch" ]; do
                    printf '# %s\n' "$message"
                    sleep 1
                done
                printf '100\n'
            ) | "$picker" --progress --pulsate --no-cancel --auto-close \
                --title="$title" --text="$message" >/dev/null 2>&1 &
            notice_pid=$!
            ;;
        kdialog) kdialog --title "$title" --passivepopup "$message" 10 >/dev/null 2>&1 ;;
    esac
    return 0
}

cleanup() {
    if { [ -e "$scratch/previous" ] || [ -L "$scratch/previous" ]; } &&
       [ ! -e "$installed_data" ] && [ ! -L "$installed_data" ]; then
        mv "$scratch/previous" "$installed_data" || return 1
    fi
    rm -rf -- "$scratch"
}

extract_game() {
    [ -x "$bin_dir/pp-extract" ] || die 'The app is missing its pp-extract helper.'
    volume_stem=${1%.*}
    if ! first_readable_file "$volume_stem.D01" "$volume_stem.d01" >/dev/null; then
        die 'Place Install-PP1.D01 beside Install-PP1.exe and try again.'
    fi
    mkdir -- "$scratch/peril" || die 'Could not create the extraction folder.'
    wait_notice
    result=0
    "$bin_dir/pp-extract" "$1" "$scratch/peril" >"$scratch/extract.log" 2>&1 || result=$?
    if [ -n "${notice_pid:-}" ]; then
        : >"$scratch/extraction-complete"
        wait "$notice_pid" || :
    fi
    [ "$result" -eq 0 ] ||
        die "Could not extract the game (exit $result).$newline$(tail -n 6 "$scratch/extract.log")"
    game_files "$scratch/peril" || die 'Extraction did not produce PPTP.EXE, PPTP.BRO and PPTP.ORB.'
    check_sizes
    if [ -e "$installed_data" ] || [ -L "$installed_data" ]; then
        mv -- "$installed_data" "$scratch/previous" || die 'Could not move the previous extracted copy.'
    fi
    mv -- "$scratch/peril" "$installed_data" || die 'Could not install the extracted game files.'
}

write_config() {
    input=$config
    [ -f "$input" ] || input=/dev/null
    # A preconfigured target looks like an old install to the macOS backend.
    # Set its migration marker so the current default save directory is used.
    PINK_GAME_DIR=$game_dir PINK_OS=$os awk '
        function app_settings() {
            if (ENVIRON["PINK_OS"] == "Darwin")
                print "macos_savepath_migrated=true"
        }
        function game_settings() {
            print "engineid=pink"
            print "gameid=peril"
            print "description=The Pink Panther: Passport to Peril"
            print "path=" ENVIRON["PINK_GAME_DIR"]
            print "language=en"
            print "platform=windows"
            print "guioptions=sndNoMIDI lang_English"
        }
        /^\[/ {
            section = tolower($0)
            sub(/\].*/, "]", section)
            if (section == "[scummvm]") {
                print
                app_settings()
                app_found = 1
                next
            }
            if (section == "[peril]") {
                print
                game_settings()
                game_found = 1
                next
            }
        }
        section == "[scummvm]" && ENVIRON["PINK_OS"] == "Darwin" &&
            tolower($0) ~ /^[[:space:]]*macos_savepath_migrated[[:space:]]*=/ { next }
        section == "[peril]" &&
            tolower($0) ~ /^[[:space:]]*(engineid|gameid|description|path|language|platform|guioptions)[[:space:]]*=/ { next }
        { print }
        END {
            if (!app_found && ENVIRON["PINK_OS"] == "Darwin") {
                print "[scummvm]"
                app_settings()
                print ""
            }
            if (!game_found) {
                print "[peril]"
                game_settings()
            }
        }
    ' "$input" >"$scratch/scummvm.ini" && mv -f -- "$scratch/scummvm.ini" "$config"
}

validate_config_path() {
    case $1 in
        *"$newline"*|*"$carriage_return"*|*[[:space:]])
            die 'Choose a game folder without line breaks or trailing whitespace in its path.'
            ;;
    esac
}

[ -x "$bin_dir/scummvm" ] || die 'The app is missing its ScummVM player.'
umask 077
mkdir -p -- "$data_dir" || die "Could not create the app data directory at $data_dir"
data_dir=$(CDPATH='' cd -P -- "$data_dir" && pwd -P) || die 'Could not open the app data directory.'
validate_config_path "$data_dir"
installed_data=$data_dir/peril
remembered=$data_dir/game-path.txt
config=$data_dir/scummvm.ini
scratch=$data_dir/.setup-lock
mkdir -- "$scratch" || die "Could not lock game setup. Close any other launchers and try again. If setup was interrupted and the error persists, check the .setup-lock folder in the app data directory."
trap 'cleanup' EXIT
trap 'exit 1' HUP INT TERM

selected=${1-}
game_dir=
if [ -z "$selected" ] && [ "${force_picker:-${PINKPANTHER_RESET:-0}}" != 1 ]; then
    if [ -f "$remembered" ]; then
        IFS= read -r game_dir <"$remembered" || :
    else
        game_dir=$installed_data
    fi
    if ! game_files "$game_dir"; then
        game_dir=
        selected=${PINKPANTHER_EXE:-}
    fi
fi

if [ -z "$game_dir" ]; then
    if [ -z "$selected" ]; then
        result=0
        selected=$(pick_exe) || result=$?
        case $result in
            0) [ -n "$selected" ] || exit 0 ;;
            1) exit 0 ;;
            *) exit 1 ;;
        esac
    fi
    if [ ! -f "$selected" ] || [ ! -r "$selected" ]; then
        die "Could not read the selected EXE at $selected"
    fi
    validate_config_path "$selected"
    selected_dir=$(CDPATH='' cd -P -- "$(dirname -- "$selected")" && pwd -P) ||
        die 'Could not open the folder containing the selected EXE.'
    validate_config_path "$selected_dir"
    case ${selected##*/} in
        [Pp][Pp][Tt][Pp].[Ee][Xx][Ee])
            game_dir=$selected_dir
            game_files "$game_dir" || die 'PPTP.EXE needs PPTP.BRO and PPTP.ORB in the same folder.'
            check_sizes
            printf '%s\n' "$game_dir" >"$scratch/game-path.txt" || die 'Could not remember the game folder.'
            mv -f -- "$scratch/game-path.txt" "$remembered" || die 'Could not remember the game folder.'
            ;;
        [Ii][Nn][Ss][Tt][Aa][Ll][Ll]-[Pp][Pp]1.[Ee][Xx][Ee])
            extract_game "$selected_dir/${selected##*/}"
            game_dir=$installed_data
            rm -f -- "$remembered" || die 'Could not update the remembered game folder.'
            ;;
        *) die 'Choose PPTP.EXE or Install-PP1.exe.' ;;
    esac
fi
validate_config_path "$game_dir"
write_config || die "Could not update the ScummVM config at $config"
cleanup || die 'Could not finish cleaning up game setup.'
trap - EXIT HUP INT TERM
exec "$bin_dir/scummvm" "--config=$config" peril
