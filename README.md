# The Pink Panther: Passport to Peril

Play *The Pink Panther: Passport to Peril* (1996, Windows) in a browser using a prebuilt ScummVM Emscripten/WebAssembly player. The player uses the `pink` engine and game ID `peril`.

The player code and build scripts are public. The game is copyrighted (© Wanderlust Interactive; Pink Panther © United Artists). Game files are not included and must never be committed. Do not publish, deploy, or redistribute the game data. Do not expose the local server publicly.

## Add your game files

Use your own copy of the game. If you already have an installation, copy `PPTP.EXE`, `PPTP.BRO`, and `PPTP.ORB` from the folder containing them into `game-data/peril/` in your clone.

If you have the game's installer, keep `Install-PP1.D01` beside `Install-PP1.exe` and follow the steps for your platform.

- **Windows** — Run `Install-PP1.exe`. After installation, look for the `peril` folder inside the folder you installed to.
- **Linux and macOS** — On Debian or Ubuntu, install Wine with 32-bit support using these commands. On macOS, use a Wine build that can run 32-bit Windows programs.

  ```sh
  sudo dpkg --add-architecture i386
  sudo apt update
  sudo apt install wine wine32
  ```

  Run `wine Install-PP1.exe` from the directory that also contains `Install-PP1.D01`. The installer is a custom Windows program that does not use Inno Setup, so `innoextract` cannot open it. After installation, search your Wine prefix's `drive_c/` (by default `~/.wine/drive_c/`) for the `peril` folder that contains `PPTP.EXE`.

The installer has no working silent `/S` switch. Click through **Next**, **Yes**, and **Start**. Uncheck **Launch** if you only need the data.

Copy only `PPTP.EXE`, `PPTP.BRO`, and `PPTP.ORB` from the installed `peril` folder into `game-data/peril/`. Leave the bundled `scummvm.exe` where it is and keep it out of `game-data/`. The web player already includes ScummVM.

Use these exact filenames in your clone, especially on case-sensitive filesystems.

```text
game-data/peril/
  PPTP.EXE
  PPTP.BRO
  PPTP.ORB
```

`PPTP.ORB` is about 590 MiB (618 MB).

## Run the prebuilt player

With Python 3.9 or newer, run the appropriate command from the clone:

| Platform | Command |
| --- | --- |
| Linux or macOS | `python3 serve.py` |
| Windows | `py -3 serve.py` |

At startup, `serve.py` creates relative symlinks under `site/data/games/peril/` so the player can serve the files at `/data/games/peril/`. On Windows, enable Developer Mode or run from an elevated terminal if symlink creation fails. You can also manually copy the three files into `site/data/games/peril/`, replacing any broken symlinks there, and rerun the server. The manual fallback uses extra disk space for the ORB.

Open <http://localhost:8642/> and click **Play**. Use the mouse to play, **F5** or **Ctrl+F5** to open ScummVM's save/load menu, and the player's **Fullscreen** button to go fullscreen. The prebuilt `site/` works without a rebuild.

The server binds to `127.0.0.1:8642` by default (<http://localhost:8642/>). To listen on all interfaces, run `python3 serve.py --host 0.0.0.0` on Linux or macOS, or `py -3 serve.py --host 0.0.0.0` on Windows. Do not expose the local server publicly.

Saves in `/home/web_user/saves` persist in the browser's IndexedDB. Use the same browser profile and origin each time. Switching between `localhost` and `127.0.0.1` changes the origin. Private browsing or clearing site data can erase saves.

## Rebuild the WebAssembly player

Install Python 3.9+, Bash, Git, GNU Make, `pkg-config`, `wget`, `tar`, `xz`, and `zip`. Put the three game files in `game-data/peril/` first so the build can generate the HTTP indexes. Clone and check out ScummVM yourself before running the script. Keep `scummvm-src/` local. Git ignores it.

```sh
git clone https://github.com/scummvm/scummvm.git scummvm-src && git -C scummvm-src checkout cf93dbbc8c6588ff19d53d9a735bf2fcd8130393
./build-site.sh
```

`build-site.sh` applies `scummvm-web.patch` and runs the upstream `dists/emscripten/build.sh setup configure make dist` with `JOBS=8`, `--disable-all-engines --enable-engine=pink`, and the other flags in the script. The upstream script installs Emscripten 4.0.10 into the ScummVM tree.

The patch uses HTTP Range reads for files over 16 MiB. It fetches 1 MiB blocks on demand and caches up to four blocks per open stream, so the browser can play without loading all of `PPTP.ORB` at once. WebAssembly memory starts at 128 MiB and can grow to 2 GiB. The player runs without threads and requires no COOP or COEP headers.
