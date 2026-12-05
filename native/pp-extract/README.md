# pp-extract

Extracts the three Passport to Peril game files from the game's installer (`Install-PP1.exe` with `Install-PP1.D01`). Keep both files from your own copy of the game in the same directory. The extractor also accepts `Install-PP1.d01` and runs without Wine.

## Build and run

Build with a C99 compiler and the zlib and libbz2 headers and libraries. Run these commands from the repository root.

```sh
# macOS
make -C native/pp-extract CC=clang

# Linux
make -C native/pp-extract CC=gcc

native/pp-extract/pp-extract --list game-download/Install-PP1.exe
native/pp-extract/pp-extract game-download/Install-PP1.exe .build/peril
```

`--list` reads the file table from the EXE alone. It prints the 42 file entries with their uncompressed sizes, stored sizes, and offsets into the data block. Extraction creates the output directory if its parent exists. It stages `PPTP.EXE`, `PPTP.BRO`, and `PPTP.ORB` as `.part` files and renames each into place after all three streams pass validation. A pre-existing `.part` file blocks extraction, and a successful rename replaces any existing file of the same name.

## Installer format

The Clickteam Install Creator overlay starts at `0x3d000`, just after the last PE section's raw data. The extractor computes that boundary from the PE headers and checks the overlay signature. The zlib-compressed `0x143A` block contains a build-30 file table. The bzip2 stream at offset 250464 belongs to the `0x1436` metadata block, which the extractor skips.

The `0x7F7F` block declares the total size of the data payload. Four-byte little-endian length words precede the first volume's data and the `.D01` continuation. File offsets index the combined payload with those words omitted. Each stored file begins with a one-byte compression method. The three `peril\PPTP.*` entries use method 2, bzip2, and the ORB stream crosses into `.D01`. Extraction checks the bzip2 stream terminator and checksums and uses fixed-size input and output buffers.

The format reference is William Engelmann's **cicdec** (BSD 3-Clause). [Upstream source](https://github.com/Bioruebe/cicdec) · [License notice](LICENSE.cicdec)
