# Launcher and extractor tests

Run `tests/run-tests.sh` from the repository or `CC=clang tests/run-tests.sh` to select a compiler. The suite needs Python 3, `make`, a C compiler, and the zlib and bzip2 development libraries. It builds and runs in a temporary directory that it removes on exit.

The generator creates synthetic PE installers and expected output files. The tests cover extraction, malformed installers, remembered paths, file sizes, setup locking, and the ScummVM invocation. On Linux they also exercise dialog fallback and progress cleanup with stub commands.

The launcher accepts `PINKPANTHER_BIN_DIR` for the helper and player directory, `PINKPANTHER_PICKER=none` to disable the desktop picker, and `PINKPANTHER_TEST_PICK_FILE` to supply a selection. The `PINKPANTHER_EXPECTED_SIZES` test hook accepts three space-separated byte counts in EXE, BRO, ORB order.
