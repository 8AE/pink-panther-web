#!/bin/sh

title='Pink Panther - Passport to Peril'
prompt='Use your own copy of the game. Choose PPTP.EXE from the installed game or choose Install-PP1.exe with Install-PP1.D01 beside it.'
no_picker='No file picker is available. Install zenity, kdialog or yad, or pass the EXE path as an argument or through PINKPANTHER_EXE.'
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

bin_dir=${PINKPANTHER_BIN_DIR:-$bin_dir}
if [ "${PINKPANTHER_PICKER:-}" = none ]; then
    picker=
fi

report() {
    printf '%s\n' "$1" >&2
    if [ -n "${log_file:-}" ]; then
        printf '%s\n' "$1" >>"$log_file"
    fi
}

run_dialog() {
    "$@" <&3 3<&- &
    dialog_pid=$!
    dialog_status=0
    wait "$dialog_pid" || dialog_status=$?
    dialog_pid=
    return "$dialog_status"
} 3<&0

linux_notice() {
    [ -t 2 ] && return 0
    if command -v xmessage >/dev/null 2>&1 &&
        run_dialog xmessage -center -title "$title" -file - <<EOF
$1
EOF
    then
        return 0
    fi
    if command -v notify-send >/dev/null 2>&1 &&
        run_dialog notify-send -- "$title" "$1"; then
        return 0
    fi
    for terminal in x-terminal-emulator gnome-terminal konsole xterm; do
        command -v "$terminal" >/dev/null 2>&1 || continue
        case $terminal in
            gnome-terminal) terminal_option=-- ;;
            *) terminal_option=-e ;;
        esac
        if run_dialog "$terminal" "$terminal_option" sh -c '
            printf "%s\n\nPress Enter to close. " "$1"
            IFS= read -r ignored
        ' sh "$1"; then
            return 0
        fi
    done
    return 0
}

notice() {
    kind=$1
    message=$2
    report "$message"
    case $picker in
        mac)
            run_dialog /usr/bin/osascript - "$title" "$message" <<'APPLESCRIPT' >/dev/null
on run argv
    display dialog (item 2 of argv) with title (item 1 of argv) buttons {"OK"} default button "OK"
end run
APPLESCRIPT
            ;;
        zenity)
            run_dialog zenity "--$kind" --title="$title" --text="$message" || linux_notice "$message"
            ;;
        yad)
            run_dialog yad --title="$title" --text="$message" --button=OK:0 || linux_notice "$message"
            ;;
        kdialog)
            case $kind in
                error) run_dialog kdialog --title "$title" --error "$message" ;;
                *) run_dialog kdialog --title "$title" --sorry "$message" ;;
            esac || linux_notice "$message"
            ;;
        *) [ "$os" != Linux ] || linux_notice "$message" ;;
    esac
    return 0
}

die() {
    notice error "$1"
    exit 1
}

pick_exe() {
    if [ "${PINKPANTHER_TEST_PICK_FILE+x}" = x ]; then
        printf '%s\n' "$PINKPANTHER_TEST_PICK_FILE"
        return
    fi
    case $picker in
        mac)
            run_dialog /usr/bin/osascript - "$prompt" <<'APPLESCRIPT'
on run argv
    try
        return POSIX path of (choose file with prompt (item 1 of argv))
    on error number -128
        return ""
    end try
end run
APPLESCRIPT
            ;;
        zenity|yad) run_dialog "$picker" --file-selection --title="$prompt" ;;
        kdialog) run_dialog kdialog --title "$prompt" --getopenfilename "${HOME}/" ;;
        *)
            if [ -t 0 ]; then
                printf '%s\nPath to EXE: ' "$prompt" >&2
                IFS= read -r answer || return 1
                printf '%s\n' "$answer"
            else
                die "$no_picker$newline$prompt"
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
    [ "$(file_size "$game_exe")" = "$expected_exe" ] &&
        [ "$(file_size "$game_bro")" = "$expected_bro" ] &&
        [ "$(file_size "$game_orb")" = "$expected_orb" ]
}

start_progress() {
    message='Extracting your game files. Please wait.'
    report "$message"
    case $picker in
        mac)
            /usr/bin/osascript - "$title" "$message" <<'APPLESCRIPT' >/dev/null 2>&1 &
on run argv
    display notification (item 2 of argv) with title (item 1 of argv)
end run
APPLESCRIPT
            progress_pid=$!
            ;;
        zenity|yad)
            # Open both ends in children so a dialog failure cannot block setup.
            if mkfifo "$scratch/progress" && : >"$scratch/progress-message"; then
                "$picker" --progress --pulsate --no-cancel \
                    --title="$title" --text="$message" >/dev/null 2>&1 <"$scratch/progress" &
                progress_pid=$!
                tail -f "$scratch/progress-message" >"$scratch/progress" 2>/dev/null &
                progress_input_pid=$!
            fi
            ;;
        kdialog)
            kdialog --title "$title" --passivepopup "$message" 10 >/dev/null 2>&1 &
            progress_pid=$!
            ;;
    esac
    return 0
}

stop_child() {
    if [ -n "$1" ]; then
        kill -KILL "$1" 2>/dev/null || :
        wait "$1" 2>/dev/null || :
    fi
}

stop_progress() {
    stop_child "${progress_pid:-}"
    stop_child "${progress_input_pid:-}"
    progress_pid=
    progress_input_pid=
}

clear_scratch() {
    if { [ -e "$scratch/previous" ] || [ -L "$scratch/previous" ]; } &&
       [ ! -e "$installed_data" ] && [ ! -L "$installed_data" ]; then
        mv "$scratch/previous" "$installed_data" || return 1
    fi
    rm -rf -- "$scratch"
}

acquire_lock() {
    # A PID in the entry name publishes ownership with one mkdir. Reclaiming
    # one dead PID never removes an entry published by another launcher.
    for attempt in 1 2 3; do
        mkdir -p -- "$lock" || return 1
        mkdir -- "$lock_owner" 2>/dev/null && break
    done
    [ -d "$lock_owner" ] || return 1
    for owner in "$lock"/pid-*; do
        [ -d "$owner" ] && [ "$owner" != "$lock_owner" ] || continue
        owner_pid=${owner##*/pid-}
        case $owner_pid in
            ''|0*|*[!0-9]*) return 1 ;;
        esac
        if kill -0 "$owner_pid" 2>/dev/null; then
            return 1
        fi
        rmdir -- "$owner" 2>/dev/null || [ ! -d "$owner" ] || return 1
    done
    [ -d "$lock_owner" ] || return 1
    owns_lock=1
}

release_lock() {
    rmdir -- "$lock_owner" 2>/dev/null || [ ! -d "$lock_owner" ] || return 1
    # rmdir only removes an empty parent, even if another launcher is starting.
    rmdir -- "$lock" 2>/dev/null || :
}

cleanup() {
    trap '' HUP INT TERM
    stop_child "${extract_pid:-}"
    stop_child "${dialog_pid:-}"
    stop_progress
    if [ "${owns_lock:-}" = 1 ]; then
        clear_scratch || report 'Could not clean up the game setup folder.'
    fi
    release_lock
}

extract_game() {
    [ -x "$bin_dir/pp-extract" ] || die 'The app is missing its pp-extract helper.'
    volume_stem=${1%.*}
    if ! first_readable_file "$volume_stem.D01" "$volume_stem.d01" >/dev/null; then
        die 'Place Install-PP1.D01 beside Install-PP1.exe and try again.'
    fi
    mkdir -- "$scratch/peril" || die 'Could not create the extraction folder.'
    start_progress
    "$bin_dir/pp-extract" "$1" "$scratch/peril" >"$scratch/extract.log" 2>&1 &
    extract_pid=$!
    result=0
    wait "$extract_pid" || result=$?
    extract_pid=
    stop_progress
    [ "$result" -eq 0 ] ||
        die "Could not extract the game (exit $result).$newline$(tail -n 6 "$scratch/extract.log")"
    game_files "$scratch/peril" || die 'Extraction did not produce PPTP.EXE, PPTP.BRO and PPTP.ORB.'
    if ! check_sizes; then
        rm -rf -- "$scratch/peril"
        die 'The extracted game files differ in size from the reference release. Check your installer and try again.'
    fi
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

umask 077
mkdir -p -- "$data_dir" || die "Could not create the app data directory at $data_dir"
log_file=$data_dir/launcher.log
data_dir=$(CDPATH='' cd -P -- "$data_dir" && pwd -P) || die 'Could not open the app data directory.'
log_file=$data_dir/launcher.log
validate_config_path "$data_dir"
[ -x "$bin_dir/scummvm" ] || die 'The app is missing its ScummVM player.'
# Test hook for synthetic fixtures, in PPTP.EXE, PPTP.BRO, PPTP.ORB order.
IFS=' ' read -r expected_exe expected_bro expected_orb extra_sizes <<EOF
${PINKPANTHER_EXPECTED_SIZES-594432 8945466 618203600}
EOF
case $expected_exe:$expected_bro:$expected_orb in
    :*|*::*|*:|*[!0-9:]*) die 'Expected three file sizes in PINKPANTHER_EXPECTED_SIZES.' ;;
esac
[ -z "$extra_sizes" ] || die 'Expected three file sizes in PINKPANTHER_EXPECTED_SIZES.'
installed_data=$data_dir/peril
remembered=$data_dir/game-path.txt
config=$data_dir/scummvm.ini
scratch=$data_dir/.setup-work
lock=$data_dir/.setup-lock
lock_owner=$lock/pid-$$
trap 'cleanup' 0
trap 'exit 1' HUP INT TERM
acquire_lock || die 'Could not lock game setup. Close any other launchers and try again.'
clear_scratch && mkdir -- "$scratch" || die 'Could not prepare the game setup folder.'

selected=${1-}
game_dir=
if [ -z "$selected" ] && [ "${force_picker:-${PINKPANTHER_RESET:-0}}" != 1 ]; then
    if [ -f "$remembered" ]; then
        IFS= read -r game_dir <"$remembered" || :
        if ! game_files "$game_dir"; then
            game_dir=
            rm -f -- "$remembered" || die 'Could not remove the stale remembered game folder.'
        fi
    fi
    if [ -z "$game_dir" ]; then
        if game_files "$installed_data" && check_sizes; then
            game_dir=$installed_data
        else
            selected=${PINKPANTHER_EXE:-}
        fi
    fi
fi

if [ -z "$game_dir" ]; then
    if [ -z "$selected" ]; then
        result=0
        pick_exe >"$scratch/selected" || result=$?
        selected=$(cat "$scratch/selected")
        case $result in
            0) [ -n "$selected" ] || exit 0 ;;
            1) exit 0 ;;
            *) die "Could not open the file picker.$newline$no_picker" ;;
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
            check_sizes || notice warning 'The game files differ in size from the reference release. The player will try to start with your copy.'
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
clear_scratch || die 'Could not finish cleaning up game setup.'
owns_lock=
release_lock || die 'Could not release the game setup lock.'
trap - 0 HUP INT TERM
exec "$bin_dir/scummvm" "--config=$config" peril
