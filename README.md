# The Pink Panther: Passport to Peril

This public repository contains browser, macOS and Linux players for *The Pink Panther: Passport to Peril* (1996, Windows). They use ScummVM's `pink` engine and the game ID `peril`.

Use your own copy of the game. The game is © Wanderlust Interactive (Pink Panther © United Artists). Game files are excluded from the repository and all player bundles and must never be committed. Do not publish, deploy, or redistribute the game data. Do not expose the local server publicly.

## Native apps (macOS and Linux)

Download the macOS universal ZIP or the Linux AppImage from [Releases](https://github.com/8AE/pink-panther-web/releases) once a release is published. Each release also includes `SHA256SUMS` for checking the downloads.

Until then, open **Actions → native → latest successful run on `main` → Artifacts**. Actions downloads require a GitHub login and expire after 90 days. The Actions web UI wraps each artifact in an outer ZIP. Extract it to get the macOS ZIP or the Linux AppImage.

### macOS

Open `PinkPanther-PassportToPeril-macOS-universal.zip` and move **Pink Panther - Passport to Peril.app** to **Applications**. The universal app runs on Apple Silicon and Intel. Actions also provides individual architecture builds.

The app is ad-hoc signed and non-notarized. If Gatekeeper blocks the first launch, try **right-click → Open** on versions that offer it, or attempt to open the app and then go to **System Settings → Privacy & Security → Open Anyway**. You can also clear the quarantine attribute from this copy in Terminal. [Apple's Gatekeeper instructions](https://support.apple.com/en-us/102445)

```sh
xattr -dr com.apple.quarantine "/Applications/Pink Panther - Passport to Peril.app"
```

The app requires macOS 11 (Big Sur) or later on both architectures. SDL3 is built from pinned upstream source for both slices. The app no longer bundles Homebrew bottles.

### Linux

Download `PinkPanther-PassportToPeril-x86_64.AppImage`, then make it executable and run it.

```sh
chmod +x PinkPanther-PassportToPeril-x86_64.AppImage
./PinkPanther-PassportToPeril-x86_64.AppImage
```

`zenity`, `kdialog` and `yad` are optional. Install one for a graphical file picker. Without a picker, you can pass the EXE path as an argument or enter it in an attached terminal. The launcher reports errors via `xmessage`, `notify-send` or the terminal, depending on what is available, and writes `launcher.log` in the app data directory. If FUSE is missing, put `--appimage-extract-and-run` immediately after the AppImage name.

```sh
./PinkPanther-PassportToPeril-x86_64.AppImage --appimage-extract-and-run "/path/to/PPTP.EXE"
```

The CI AppImage targets x86_64 Linux with glibc 2.34 or newer. CI scans the Ubuntu 22.04 build for required glibc symbol versions and enforces that baseline. Local builds use the build machine's libraries and report their own glibc requirement.

The AppImage uses host copies of the C++ and GCC runtimes (`libstdc++.so.6`, `libgcc_s.so.1`), FreeType, zlib and libgpg-error. It also uses host ALSA and display libraries, including X11/XCB, Wayland client, DRM and GBM. The graphics backend may load host OpenGL or EGL drivers. SDL2 and the PulseAudio client library are bundled. Audio uses the host's ALSA devices or a PulseAudio-compatible server.

### First launch, saves and reset

Use your own copy of the game and choose one of these files at the prompt.

- **PPTP.EXE** from an installed game. Keep `PPTP.BRO` and `PPTP.ORB` in the same folder. The launcher accepts any letter case for these three names and records the folder in `game-path.txt`.
- **Install-PP1.exe** with **Install-PP1.D01** beside it. The app extracts the three game files into its `peril/` data subfolder. Wine is unnecessary.

The launcher requires all three files and warns if their sizes differ from the reference release. Later launches open the game directly. You can pass an EXE path on the command line or set `PINKPANTHER_EXE` to supply one when setup would otherwise prompt. On macOS, pass a path with `open -a "Pink Panther - Passport to Peril" --args "/path/to/PPTP.EXE"`.

| Platform | App data directory | Default ScummVM saves |
| --- | --- | --- |
| macOS | `~/Library/Application Support/PinkPanther/` | `~/Library/Application Support/ScummVM/Savegames/` |
| Linux | `${XDG_DATA_HOME:-$HOME/.local/share}/pink-panther/` | `${XDG_DATA_HOME:-$HOME/.local/share}/scummvm/saves/` |

Linux ScummVM uses `~/.scummvm/` instead if that legacy directory already exists. The app data directory holds the dedicated `scummvm.ini`, the remembered folder if set, and any extracted game files.

Run the AppImage with `--choose`, or on macOS use `open -a "Pink Panther - Passport to Peril" --args --choose`. Setting `PINKPANTHER_RESET=1` when running the launcher from a terminal also opens the picker. To forget an installed game's location, delete `game-path.txt`. If the app also has an extracted copy, it will use that copy on the next ordinary launch. To reset all app data, delete the app data directory. Your saves are stored separately.

### Build the native apps from source

The scripts fetch [ScummVM](https://github.com/scummvm/scummvm) at `cf93dbbc8c6588ff19d53d9a735bf2fcd8130393` into `.build/`, configure the `pink` engine, and build the extractor from `native/pp-extract/`. Set `JOBS` to limit parallel compilation. The same scripts run locally and in Actions.

- **Linux** builds on Ubuntu or Debian and needs Git, curl, a C and C++ toolchain, GNU Make, binutils, `pkg-config`, and the SDL2, FreeType, libpng, zlib and bzip2 development packages. Run `./linux/build-appimage.sh` to create the AppImage in `.build/appimage/`. The script downloads the pinned linuxdeploy release and runs it without FUSE.
- **macOS** needs the Xcode Command Line Tools and Homebrew. Run `brew install cmake pkgconf` and then `./mac/build-app.sh`. The script checks the upstream SDL3 tarball against `native/sdl3-version.env` before building it. The app and ZIP are in `.build/macos/<architecture>/`. On a Mac, use `mac/merge-universal.sh <arm64.app> <x86_64.app> <universal.app>` to merge and sign two architecture builds.

The macOS app includes `SOURCE.txt`, `NOTICE.txt` and the license texts in `Contents/Resources`. The AppImage includes them at its root and in `usr/share/doc/pink-panther/`, along with the list of bundled distribution packages and their source versions.

## Web player

The prebuilt `site/` uses ScummVM compiled to WebAssembly. If you already have the game installed, copy the three files listed below from your installation.

If you have the game's two-part installer, you can extract the files with a native app and copy them from its `peril/` folder. To run the Windows installer instead, keep `Install-PP1.D01` beside `Install-PP1.exe` and follow the steps for your platform.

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

Use these exact filenames, especially on case-sensitive filesystems.

```text
game-data/peril/
  PPTP.EXE
  PPTP.BRO
  PPTP.ORB
```

`PPTP.ORB` is about 590 MiB (618 MB).

### Run the prebuilt player

With Python 3.9 or newer, run the appropriate command from the clone:

| Platform | Command |
| --- | --- |
| Linux or macOS | `python3 serve.py` |
| Windows | `py -3 serve.py` |

At startup, `serve.py` creates relative symlinks under `site/data/games/peril/` so the player can serve the files at `/data/games/peril/`. On Windows, enable Developer Mode or run from an elevated terminal if symlink creation fails. You can also manually copy the three files into `site/data/games/peril/`, replacing any broken symlinks there, and rerun the server. The manual fallback uses extra disk space for the ORB.

Open <http://localhost:8642/> and click **Play**. Use the mouse to play, **F5** or **Ctrl+F5** to open ScummVM's save/load menu, and the player's **Fullscreen** button to go fullscreen. The prebuilt `site/` works without a rebuild.

The server binds to `127.0.0.1:8642` by default (<http://localhost:8642/>). To listen on all interfaces, run `python3 serve.py --host 0.0.0.0` on Linux or macOS, or `py -3 serve.py --host 0.0.0.0` on Windows. Do not expose the local server publicly.

Saves in `/home/web_user/saves` persist in the browser's IndexedDB. Use the same browser profile and origin each time. Switching between `localhost` and `127.0.0.1` changes the origin. Private browsing or clearing site data can erase saves.

### Rebuild the WebAssembly player

Install Python 3.9+, Bash, Git, GNU Make, `pkg-config`, `wget`, `tar`, `xz`, and `zip`. Put the three game files in `game-data/peril/` first so the build can generate the HTTP indexes. Clone and check out ScummVM yourself before running the script. Keep `scummvm-src/` local. Git ignores it.

```sh
git clone https://github.com/scummvm/scummvm.git scummvm-src && git -C scummvm-src checkout cf93dbbc8c6588ff19d53d9a735bf2fcd8130393
./build-site.sh
```

`build-site.sh` applies `scummvm-web.patch` and runs the upstream `dists/emscripten/build.sh setup configure make dist` with `JOBS=8`, `--disable-all-engines --enable-engine=pink`, and the other flags in the script. The upstream script installs Emscripten 4.0.10 into the ScummVM tree.

The patch uses HTTP Range reads for files over 16 MiB. It fetches 1 MiB blocks on demand and caches up to four blocks per open stream, so the browser can play without loading all of `PPTP.ORB` at once. WebAssembly memory starts at 128 MiB and can grow to 2 GiB. The player runs without threads and requires no COOP or COEP headers.
