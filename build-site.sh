#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "$0")"
project=$PWD
source_dir="$project/scummvm-src"
dist="$source_dir/build-emscripten"
site="$project/site"
patch="$project/scummvm-web.patch"

# This checkout also has workspace-local build tools for the isolated environment.
local_tools="$project/.build/deb-tools/usr"
if [[ -d "$local_tools/bin" ]]; then
    export PATH="$local_tools/bin:$PATH"
    export LD_LIBRARY_PATH="$local_tools/lib/x86_64-linux-gnu${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
fi

cd "$source_dir"
if ! git apply --reverse --check "$patch" 2>/dev/null; then
    git apply "$patch"
fi
JOBS=8 ./dists/emscripten/build.sh setup configure make dist \
    --disable-all-engines --enable-engine=pink \
    --disable-cloud --disable-updates --disable-debug \
    --disable-mt32emu --disable-translation --disable-tts \
    --opengl-mode=none --disable-opengl-game

mkdir -p "$site/data/games/peril" "$site/doc"
cp "$dist"/{scummvm.js,scummvm.wasm,favicon.ico} "$site/"
cp -R "$dist/data/." "$site/data/"
cp -R "$dist/doc/." "$site/doc/"
for name in PPTP.EXE PPTP.BRO PPTP.ORB; do
    test -f "$project/game-data/peril/$name"
    ln -sfn "../../../../game-data/peril/$name" "$site/data/games/peril/$name"
done
python3 dists/emscripten/build-make_http_index.py "$site/data"
