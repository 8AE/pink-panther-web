"""Run the extractor and launcher against the fixtures from gen_installer.py."""

import os
from pathlib import Path
import shutil
import signal
import subprocess
import sys
import time
import traceback

from gen_installer import NAMES


ROOT, WORK = (Path(arg).resolve() for arg in sys.argv[1:])
FIXTURES = WORK / "fixtures"
ORIGINAL = FIXTURES / "original"
LAUNCHER = ROOT / "launcher" / "pink-panther.sh"
BIN = WORK / "bin"
EXTRACTOR = BIN / "pp-extract"
EXPECTED = " ".join(str((ORIGINAL / name).stat().st_size) for name in NAMES)
INSTALLER = "Install-PP1.exe"
TIMEOUT = 5
CHECKS = []


def check(label):
    def register(function):
        CHECKS.append((label, function))
        return function
    return register


def script(path, body):
    path.write_text("#!/bin/sh\n" + body, encoding="utf-8")
    path.chmod(0o755)


def run(*args, env=None):
    return subprocess.run(args, env=env, stdin=subprocess.DEVNULL, capture_output=True,
                          text=True, timeout=TIMEOUT)


def succeeded(result):
    assert result.returncode == 0, result


def failed(result, message):
    assert result.returncode != 0 and message in result.stderr, result


def identical(output):
    assert sorted(path.name for path in output.iterdir()) == sorted(NAMES), output
    for name in NAMES:
        assert (output / name).read_bytes() == (ORIGINAL / name).read_bytes(), name


def extract(fixture, output):
    return run(EXTRACTOR, FIXTURES / fixture / INSTALLER, output)


def round_trip(fixture):
    output = WORK / ("out-" + fixture)
    succeeded(extract(fixture, output))
    identical(output)


def bad_archive(fixture, message):
    output = WORK / ("out-" + fixture)
    failed(extract(fixture, output), message)
    assert not output.exists() or not list(output.iterdir()), list(output.iterdir())


@check("single-volume round trip, synced output, and canonical filenames only")
def single():
    round_trip("single")


@check("split-volume round trip across a bzip2 stream")
def split():
    round_trip("split")


@check("lowercase .d01 companion round trip")
def lowercase():
    round_trip("lowercase")


@check("missing companion reports an error and leaves no files")
def missing():
    bad_archive("missing", "missing .D01 or .d01 volume")


@check("truncated companion leaves no files")
def truncated():
    bad_archive("truncated", "invalid or truncated .D01 volume")


@check("invalid companion length leaves no files")
def bad_length():
    bad_archive("bad-length", "invalid or truncated .D01 volume")


@check("corrupt companion payload removes files staged before the error")
def bad_companion():
    bad_archive("bad-companion-stream", "corrupt bzip2 stream")


@check("corrupt single-volume bzip2 stream leaves no files")
def bad_stream():
    bad_archive("bad-stream", "corrupt bzip2 stream")


@check("--list reports paths, sizes and contiguous offsets")
def list_archive():
    result = run(EXTRACTOR, "--list", FIXTURES / "single" / INSTALLER)
    succeeded(result)
    header, *rows = result.stdout.splitlines()
    assert header == "bytes\tstored\toffset\tpath" and len(rows) == 4, result.stdout
    expected = {"peril\\PPTP.EXE": 4096, "peril\\pptp.bro": 8192,
                "PERIL\\PpTp.OrB": 65536, "other\\extra.txt": 15}
    position = 0
    for row in rows:
        size, stored, offset, path = row.split("\t")
        assert int(size) == expected.pop(path) and int(offset) == position, row
        assert int(stored) > 1, row
        position += int(stored)
    assert not expected, expected


@check("traversal path cannot stand in for a required file or escape the output directory")
def traversal():
    bad_archive("traversal", "PPTP.EXE: file is missing")
    assert not (WORK / "PPTP.EXE").exists()


@check("control character in a table path is rejected")
def odd_name():
    bad_archive("odd-name", "invalid path in file table")


@check("existing .part collision preserves the existing file and removes newly staged files")
def collision():
    output = WORK / "out-collision"
    output.mkdir()
    existing = output / "PPTP.BRO.part"
    existing.write_bytes(b"pre-existing")
    failed(extract("single", output), existing.name)
    assert list(output.iterdir()) == [existing] and existing.read_bytes() == b"pre-existing"


class App:
    def __init__(self, name):
        home = WORK / name / "home"
        home.mkdir(parents=True)
        xdg = WORK / name / "data"
        self.data = (home / "Library/Application Support/PinkPanther" if sys.platform == "darwin"
                     else xdg / "pink-panther")
        self.data.mkdir(parents=True)
        self.lock = self.data / ".setup-lock"
        self.scratch = self.data / ".setup-work"
        self.config = self.data / "scummvm.ini"
        self.remembered = self.data / "game-path.txt"
        self.log = self.data / "launcher.log"
        self.argv = self.data / "scummvm-argv"
        excluded = {"DISPLAY", "WAYLAND_DISPLAY", "APPDIR"}
        self.env = {key: value for key, value in os.environ.items()
                    if not key.startswith("PINKPANTHER_") and key not in excluded}
        self.env.update(HOME=str(home), XDG_DATA_HOME=str(xdg),
                        PINKPANTHER_BIN_DIR=str(BIN), PINKPANTHER_PICKER="none",
                        PINKPANTHER_EXPECTED_SIZES=EXPECTED, SCUMMVM_ARGV=str(self.argv))

    def launch(self, *args):
        if self.argv.exists():
            self.argv.unlink()
        return run(LAUNCHER, *args, env=self.env)

    def played(self, game_dir):
        assert self.argv.read_text().splitlines() == [f"--config={self.config}", "peril"]
        settings = self.config.read_text().split("[peril]\n", 1)[1].splitlines()
        assert all(line in settings for line in ("engineid=pink", "gameid=peril", f"path={game_dir}")), settings
        self.cleaned()

    def cleaned(self):
        assert not self.lock.exists() and not self.scratch.exists(), self.data


def installed(name):
    folder = WORK / name
    folder.mkdir()
    for original, case_name in zip(NAMES, ("pPtP.eXe", "pptp.BRo", "PpTP.orB")):
        shutil.copyfile(ORIGINAL / original, folder / case_name)
    return folder / "pPtP.eXe"


@check("first-run picker extracts and starts ScummVM with its dedicated config")
def first_run():
    APP.env["PINKPANTHER_TEST_PICK_FILE"] = str(FIXTURES / "installer path ; # = [é]" / INSTALLER)
    succeeded(APP.launch())
    identical(APP.data / "peril")
    APP.played(APP.data / "peril")


@check("second launch reuses the extraction without opening the picker")
def second_run():
    APP.env["PINKPANTHER_TEST_PICK_FILE"] = str(WORK / "would fail if picked.exe")
    succeeded(APP.launch())
    APP.played(APP.data / "peril")


@check("installed EXE route remembers a mixed-case game path with special characters")
def game_path():
    exe = installed("installed path ; # = [é]")
    APP.env.pop("PINKPANTHER_EXPECTED_SIZES")
    result = APP.launch(exe)
    succeeded(result)
    assert "differ in size from the reference release" in result.stderr, result
    APP.played(exe.parent)
    assert APP.remembered.read_text() == f"{exe.parent}\n"
    APP.env["PINKPANTHER_EXPECTED_SIZES"] = EXPECTED


@check("stale remembered path is removed and the extracted copy is reused")
def stale_path():
    APP.remembered.write_text(f"{WORK / 'missing game'}\n")
    succeeded(APP.launch())
    APP.played(APP.data / "peril")
    assert not APP.remembered.exists()


@check("extracted size mismatch is fatal and removes the partial extraction")
def size_mismatch():
    app = App("size-mismatch")
    app.env.pop("PINKPANTHER_EXPECTED_SIZES")
    failed(app.launch(FIXTURES / "split" / INSTALLER), "extracted game files differ in size")
    assert not any(path.exists() for path in (app.config, app.argv, app.data / "peril"))
    app.cleaned()


def dead_process(pid):
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return True
    return False


@check("a dead lock owner is reclaimed and an interrupted install is recovered")
def stale_lock():
    app = App("stale-lock")
    owner = subprocess.Popen(["sh", "-c", "exit 0"])
    owner.wait(timeout=TIMEOUT)
    assert dead_process(owner.pid)
    (app.lock / f"pid-{owner.pid}").mkdir(parents=True)
    shutil.copytree(ORIGINAL, app.scratch / "previous")
    (app.scratch / "peril").mkdir()
    (app.scratch / "peril" / "PPTP.EXE.part").touch()
    succeeded(app.launch())
    identical(app.data / "peril")
    app.played(app.data / "peril")


@check("a live lock blocks launch and leaves the owner's scratch data intact")
def live_lock():
    app = App("live-lock")
    marker = app.lock / f"pid-{os.getpid()}"
    marker.mkdir(parents=True)
    app.scratch.mkdir()
    sentinel = app.scratch / "sentinel"
    sentinel.write_bytes(b"in-progress data")
    failed(app.launch(ORIGINAL / NAMES[0]), "Could not lock game setup")
    assert list(app.lock.iterdir()) == [marker] and sentinel.read_bytes() == b"in-progress data"
    assert not app.config.exists() and not app.argv.exists()


@check("PINKPANTHER_EXE, PINKPANTHER_RESET and --choose select the requested game")
def overrides():
    app = App("overrides")
    exe = installed("reset path")
    app.env.update(PINKPANTHER_EXE=str(ORIGINAL / NAMES[0]), PINKPANTHER_TEST_PICK_FILE=str(exe))
    succeeded(app.launch())
    app.played(ORIGINAL)
    succeeded(app.launch("--choose"))
    app.played(exe.parent)
    app.env.update(PINKPANTHER_RESET="1", PINKPANTHER_TEST_PICK_FILE=str(ORIGINAL / NAMES[0]))
    succeeded(app.launch())
    app.played(ORIGINAL)


def isolated_desktop(app):
    desktop = app.data.parent / "desktop-bin"
    desktop.mkdir()
    for command in ("awk", "cat", "dirname", "mkdir", "mkfifo", "mv", "rm", "rmdir", "sh",
                    "sleep", "stat", "tail", "uname"):
        (desktop / command).symlink_to(shutil.which(command))
    app.env["PATH"] = str(desktop)
    app.env["DISPLAY"] = ":876"
    del app.env["PINKPANTHER_PICKER"]
    return desktop


def picker_error(app):
    result = app.launch()
    failed(result, "No file picker is available.")
    for message in ("Install zenity, kdialog or yad", "as an argument", "PINKPANTHER_EXE"):
        assert message in result.stderr and message in app.log.read_text(), result
    app.cleaned()


def no_dialogs():
    app = App("no-dialogs")
    isolated_desktop(app)
    picker_error(app)


def fallback_dialogs():
    app = App("fallback-dialogs")
    desktop = isolated_desktop(app)
    app.env["NOTICE"] = str(WORK / "notice-output")
    notice = Path(app.env["NOTICE"])
    script(desktop / "xmessage", 'cat >"$NOTICE"\n')
    script(desktop / "notify-send", 'printf "notify %s\\n" "$*" >"$NOTICE"\n')
    script(desktop / "xterm", 'shift\n"$@" </dev/null >"$NOTICE"\n')
    picker_error(app)
    assert notice.read_text().startswith("No file picker is available.")
    script(desktop / "xmessage", 'exit 1\n')
    picker_error(app)
    assert notice.read_text().startswith("notify ") and "No file picker" in notice.read_text()
    script(desktop / "notify-send", 'exit 1\n')
    picker_error(app)
    assert "No file picker" in notice.read_text() and "Press Enter to close" in notice.read_text()


def progress_app(mode):
    app = App(f"progress-{mode}")
    desktop = isolated_desktop(app)
    app.env.update(PICKER_PID=str(desktop / "picker.pid"), EXTRACT_PID=str(desktop / "extract.pid"),
                   EXTRACT_MODE=mode, REAL_EXTRACTOR=str(EXTRACTOR))
    script(desktop / "zenity", '''case $1 in
    --progress) printf '%s\\n' "$$" >"$PICKER_PID"; exec sleep 30 ;;
    --error) exit 0 ;;
    *) exit 2 ;;
esac
''')
    script(desktop / "pp-extract", '''printf '%s\\n' "$$" >"$EXTRACT_PID"
while [ ! -s "$PICKER_PID" ]; do sleep 0.02; done
case $EXTRACT_MODE in
    success) exec "$REAL_EXTRACTOR" "$@" ;;
    failure) exit 8 ;;
    killed) kill -KILL "$$" ;;
    *) exec sleep 30 ;;
esac
''')
    (desktop / "scummvm").symlink_to(BIN / "scummvm")
    app.env["PINKPANTHER_BIN_DIR"] = str(desktop)
    return app


def children_stopped(app):
    for child in ("PICKER_PID", "EXTRACT_PID"):
        pid = int(Path(app.env[child]).read_text())
        assert dead_process(pid), f"{child} {pid} survived"
    app.cleaned()


def progress_exit(mode):
    app = progress_app(mode)
    result = app.launch(FIXTURES / "split" / INSTALLER)
    if mode == "success":
        succeeded(result)
        app.played(app.data / "peril")
    else:
        failed(result, "Could not extract the game")
        assert not app.argv.exists()
    children_stopped(app)


def launcher_signal(signum):
    app = progress_app(signum.name)
    with subprocess.Popen([LAUNCHER, FIXTURES / "split" / INSTALLER], env=app.env,
                          stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                          start_new_session=True) as launcher:
        try:
            deadline = time.monotonic() + TIMEOUT
            while any(not Path(app.env[key]).exists() or not Path(app.env[key]).stat().st_size
                      for key in ("EXTRACT_PID", "PICKER_PID")):
                assert launcher.poll() is None and time.monotonic() < deadline, "children did not start"
                time.sleep(0.02)
            launcher.send_signal(signum)
            launcher.communicate(timeout=TIMEOUT)
            assert launcher.returncode != 0 and not app.argv.exists()
            children_stopped(app)
        finally:
            if launcher.poll() is None:
                os.killpg(launcher.pid, signal.SIGKILL)


if __name__ == "__main__":
    script(BIN / "scummvm", 'printf "%s\\n" "$@" >"$SCUMMVM_ARGV"\n')
    APP = App("launcher path ; # = [é]")
    if sys.platform.startswith("linux"):
        CHECKS.extend([
            ("no dialog tools or terminal logs a visible error", no_dialogs),
            ("Linux fallback tries xmessage, notify-send and terminal in order", fallback_dialogs),
        ])
        for mode in ("success", "failure", "killed"):
            CHECKS.append((f"progress dialog cleanup after extractor {mode}", lambda mode=mode: progress_exit(mode)))
        for signum in (signal.SIGINT, signal.SIGTERM, signal.SIGHUP):
            CHECKS.append((f"launcher {signum.name} cleans up children, scratch and lock",
                           lambda signum=signum: launcher_signal(signum)))

    errors = 0
    for label, function in CHECKS:
        try:
            function()
        except Exception:
            errors += 1
            print(f"FAIL {label}", flush=True)
            traceback.print_exc()
        else:
            print(f"PASS {label}", flush=True)
    sys.exit(bool(errors))
