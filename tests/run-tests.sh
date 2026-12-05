#!/bin/sh
set -eu

root=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd -P)
work=$(mktemp -d /tmp/pink-panther-tests.XXXXXXXX)
trap 'rm -rf -- "$work"' 0
trap 'exit 1' HUP INT TERM

run_check() {
    label=$1
    shift
    if "$@"; then
        printf 'PASS %s\n' "$label"
    else
        printf 'FAIL %s\n' "$label" >&2
        exit 1
    fi
}

mkdir "$work/bin"
cp "$root/native/pp-extract/Makefile" "$root/native/pp-extract/pp-extract.c" "$work/bin/"
run_check 'build pp-extract' make -C "$work/bin" CC="${CC:-cc}"
run_check 'generate synthetic installers' python3 "$root/tests/gen_installer.py" "$work/fixtures"
PYTHONDONTWRITEBYTECODE=1 python3 "$root/tests/check.py" "$root" "$work"
