# The Pink Panther: Passport to Peril

This private, locally served website plays *The Pink Panther: Passport to Peril* (1996, Windows) in a browser using a prebuilt ScummVM Emscripten/WebAssembly player. It uses the `pink` engine and game ID `peril`.

The private repository contains the player and build scripts. The copyrighted game files stay on your machine and are excluded from Git. The game is © Wanderlust Interactive and the Pink Panther character is © United Artists. Keep this repository and server private. Do not publish, deploy, or redistribute the game data.

## Get the game files

Follow the **Download** link on the Collection Chamber page. Their custom installer is advertised at about 352 MB to download and 752 MB installed. Keep the installer and its companion files together in the same directory. [Collection Chamber download page](https://collectionchamber.blogspot.com/p/pink-panthers-passport-to-peril.html)

### Windows

Run `Install-PP1.exe`. The default destination is `C:\Games\Collection Chamber\Pink Panther in Passport to Peril`. Uncheck **Launch…** if you only need the data. From the installed `peril` folder, copy `PPTP.EXE`, `PPTP.BRO`, and `PPTP.ORB` into `game-data/peril/` in your clone. The web player already includes ScummVM, so you can leave the bundled Windows `scummvm.exe` in the install directory.

### Linux and macOS

Use Wine to run the custom 32-bit Windows installer. It uses a different format from Inno Setup, so `innoextract` cannot open it. On macOS, use a Wine build that supports running 32-bit Windows programs on your Mac. On Debian or Ubuntu, enable i386 and install Wine and its 32-bit support:

```sh
sudo dpkg --add-architecture i386
sudo apt update
sudo apt install wine wine32
```

From the directory containing the installer, run `wine Install-PP1.exe` and click through **Next**, **Yes**, and **Start**. The silent `/S` switch did not work. Under your `WINEPREFIX` (default `~/.wine`), open `drive_c/Games/Collection Chamber/Pink Panther in Passport to Peril/peril/`. Copy the following three files into `game-data/peril/` in your clone. Use these spellings on case-sensitive filesystems.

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

The default bind is `0.0.0.0:8642`. To keep access on your own machine, run `python3 serve.py --host 127.0.0.1 --port 8642` on Linux or macOS, or `py -3 serve.py --host 127.0.0.1 --port 8642` on Windows.

Saves in `/home/web_user/saves` persist in the browser's IndexedDB. Use the same browser profile and origin each time. Switching between `localhost` and `127.0.0.1` changes the origin. Private browsing or clearing site data can erase saves.

## Rebuild the WebAssembly player

Install Python 3.9+, Bash, Git, GNU Make, `pkg-config`, `wget`, `tar`, `xz`, and `zip`. Put the three game files in `game-data/peril/` first so the build can generate the HTTP indexes. Clone and check out ScummVM yourself before running the script. Keep `scummvm-src/` local. Git ignores it.

```sh
git clone https://github.com/scummvm/scummvm.git scummvm-src && git -C scummvm-src checkout cf93dbbc8c6588ff19d53d9a735bf2fcd8130393
./build-site.sh
```

`build-site.sh` applies `scummvm-web.patch` and runs the upstream `dists/emscripten/build.sh setup configure make dist` with `JOBS=8`, `--disable-all-engines --enable-engine=pink`, and the other flags in the script. The upstream script installs Emscripten 4.0.10 into the ScummVM tree.

The patch uses HTTP Range reads for files over 16 MiB. It fetches 1 MiB blocks on demand and caches up to four blocks per open stream, so the browser can play without loading all of `PPTP.ORB` at once. WebAssembly memory starts at 128 MiB and can grow to 2 GiB. The player runs without threads and requires no COOP or COEP headers.
