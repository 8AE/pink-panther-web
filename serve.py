#!/usr/bin/env python3
import argparse
import json
import os
import re
import stat
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path


PROJECT = Path(__file__).resolve().parent
SITE = PROJECT / "site"
GAME = PROJECT / "game-data" / "peril"
GAME_FILES = {"PPTP.EXE", "PPTP.BRO", "PPTP.ORB"}
CHUNK_SIZE = 256 * 1024


def link_game_data():
    sources = {name: GAME / name for name in sorted(GAME_FILES)}
    if not all(source.is_file() for source in sources.values()):
        return

    games = SITE / "data" / "games"
    peril = games / "peril"
    peril.mkdir(parents=True, exist_ok=True)
    sizes = {}
    for name, source in sources.items():
        destination = peril / name
        target = Path(os.path.relpath(source, peril))
        if destination.is_symlink() and destination.readlink() != target:
            destination.unlink()
        if not destination.is_file():
            try:
                destination.symlink_to(target)
            except OSError as error:
                raise OSError(
                    f"Could not link {destination}: {error}. "
                    "On Windows, enable Developer Mode or use an elevated terminal. "
                    f"You can also replace any broken links and copy the three game files into {peril}."
                ) from error
        sizes[name] = destination.stat().st_size

    peril_index = peril / "index.json"
    if not peril_index.exists():
        peril_index.write_text(json.dumps(sizes) + "\n", encoding="utf-8")
    games_index = games / "index.json"
    entries = json.loads(games_index.read_text(encoding="utf-8")) if games_index.exists() else {}
    if "peril" not in entries:
        entries["peril"] = {}
        games_index.write_text(json.dumps(entries) + "\n", encoding="utf-8")


def byte_range(header, size):
    match = re.fullmatch(r"bytes=([0-9]*)-([0-9]*)", header.strip())
    if not match or size == 0:
        return None
    first, last = match.groups()
    try:
        if first:
            start = int(first)
            end = min(int(last), size - 1) if last else size - 1
        elif last:
            start, end = max(0, size - int(last)), size - 1
        else:
            return None
    except ValueError:
        return None
    return (start, end) if start <= end else None


class SiteHandler(SimpleHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    extensions_map = {
        **SimpleHTTPRequestHandler.extensions_map,
        ".wasm": "application/wasm",
        ".js": "text/javascript",
        ".data": "application/octet-stream",
        ".json": "application/json",
    }

    def __init__(self, *args, **kwargs):
        super().__init__(*args, directory=str(SITE), **kwargs)

    def send_head(self):
        path = Path(self.translate_path(self.path))
        try:
            if path.is_dir():
                path /= "index.html"
            resolved = path.resolve()
            if not resolved.is_relative_to(SITE) and not (
                resolved.parent == GAME and resolved.name in GAME_FILES
            ):
                self.send_error(404)
                return None
            if not stat.S_ISREG(resolved.stat().st_mode):
                self.send_error(404)
                return None
            file = resolved.open("rb")
        except (OSError, RuntimeError):
            self.send_error(404)
            return None

        try:
            size = os.fstat(file.fileno()).st_size
            header = self.headers.get("Range")
            if header is None:
                self.send_response(200)
                self.remaining = size
            else:
                span = byte_range(header, size)
                if span is None:
                    self.send_response(416)
                    self.send_header("Content-Range", f"bytes */{size}")
                    self.send_header("Content-Length", "0")
                    self.end_headers()
                    file.close()
                    return None
                start, end = span
                file.seek(start)
                self.remaining = end - start + 1
                self.send_response(206)
                self.send_header("Content-Range", f"bytes {start}-{end}/{size}")
            self.send_header("Content-Type", self.guess_type(str(path)))
            self.send_header("Content-Length", str(self.remaining))
            self.send_header("Accept-Ranges", "bytes")
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            return file
        except BaseException:
            file.close()
            raise

    def copyfile(self, source, outputfile):
        try:
            while self.remaining:
                data = source.read(min(CHUNK_SIZE, self.remaining))
                if not data:
                    break
                outputfile.write(data)
                self.remaining -= len(data)
        except (BrokenPipeError, ConnectionResetError):
            pass


def main():
    parser = argparse.ArgumentParser(description="Serve the local Passport to Peril site.")
    parser.add_argument("--host", default="127.0.0.1")
    parser.add_argument("--port", type=int, default=8642)
    args = parser.parse_args()
    try:
        link_game_data()
    except (OSError, ValueError) as error:
        parser.exit(1, f"Game data setup failed: {error}\n")
    with ThreadingHTTPServer((args.host, args.port), SiteHandler) as server:
        print(f"Serving {SITE} on {args.host}:{server.server_port}", flush=True)
        try:
            server.serve_forever()
        except KeyboardInterrupt:
            pass


if __name__ == "__main__":
    main()
