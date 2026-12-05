#!/usr/bin/env python3
"""Download a public MEGA folder into an output directory."""

import argparse
import base64
import itertools
import json
from pathlib import Path
import re
import secrets
import sys
import time
from urllib.parse import urlsplit

import requests
from cryptography.hazmat.primitives.ciphers import Cipher, algorithms, modes


API = "https://g.api.mega.co.nz/cs"
TIMEOUT = (10, 60)
ZERO = bytes(16)
ATTEMPTS = 11  # Initial attempt plus ten retries.


def log(message):
    print(message, file=sys.stderr, flush=True)


def decode(value):
    return base64.b64decode(value + "=" * (-len(value) % 4), b"-_", validate=True)


def xor(left, right):
    return bytes(a ^ b for a, b in zip(left, right))


def decrypt(key, mode, data):
    cipher = Cipher(algorithms.AES(key), mode).decryptor()
    return cipher.update(data) + cipher.finalize()


def retry(label, operation):
    for attempt in range(ATTEMPTS):
        try:
            return operation()
        except (requests.RequestException, OSError, ValueError) as exc:
            if attempt == ATTEMPTS - 1:
                raise RuntimeError(f"{label}: {exc}") from exc
            delay = min(2 ** attempt, 30)
            log(f"{label}: {exc} (retry {attempt + 1} in {delay}s)")
            time.sleep(delay)


def api(session, sequence, folder_id, command):
    with session.post(API, params={"id": next(sequence), "n": folder_id},
                      json=[command], timeout=TIMEOUT) as response:
        response.raise_for_status()
        result = response.json()
    if isinstance(result, list) and len(result) == 1:
        result = result[0]
    if not isinstance(result, dict):
        raise OSError(f"MEGA API returned {result!r}")
    return result


def node_details(node, folder_key, share_handle, folder_id):
    entries = dict(entry.split(":", 1) for entry in node["k"].split("/"))
    wrapped = entries.get(share_handle) or entries.get(folder_id)
    if wrapped is None and len(entries) == 1:
        wrapped = next(iter(entries.values()))
    if wrapped is None:
        raise ValueError(f"No share key for node {node['h']}")
    raw = decode(wrapped)
    if len(raw) != (32 if node["t"] == 0 else 16):
        raise ValueError(f"Invalid key length for node {node['h']}")
    raw = decrypt(folder_key, modes.ECB(), raw)
    key = xor(raw[:16], raw[16:]) if node["t"] == 0 else raw
    attrs = decrypt(key, modes.CBC(ZERO), decode(node["a"])).rstrip(b"\0")
    if not attrs.startswith(b"MEGA"):
        raise ValueError(f"Invalid attributes for node {node['h']}")
    name = json.loads(attrs[4:])["n"]
    if (not isinstance(name, str) or name in ("", ".", "..")
            or re.search(r'[/\\:\x00]', name)):
        raise ValueError(f"Unsafe node name {name!r}")
    return name, key, raw[16:24], raw[24:32]


def meta_mac(path, key, nonce):
    # MEGA uses growing 128 KiB steps for the first eight chunks.
    aggregate = Cipher(algorithms.AES(key), modes.CBC(ZERO)).encryptor()
    mac = ZERO
    with path.open("rb") as file:
        for index in itertools.count(1):
            chunk = file.read(min(index, 8) * 128 * 1024)
            if not chunk:
                break
            chunk += bytes(-len(chunk) % 16)
            cipher = Cipher(algorithms.AES(key), modes.CBC(nonce * 2)).encryptor()
            mac = aggregate.update((cipher.update(chunk) + cipher.finalize())[-16:])
    aggregate.finalize()
    return xor(mac[:4], mac[4:8]) + xor(mac[8:12], mac[12:])


def download_url(value):
    url = urlsplit(value)
    if url.scheme not in ("http", "https") or not url.hostname:
        raise ValueError("Invalid MEGA download URL")
    return url._replace(scheme="https", netloc=url.netloc.removesuffix(":80"))


def stream(session, url, part, size, offset, key, nonce):
    headers = {"Accept-Encoding": "identity"}
    if offset:
        headers["Range"] = f"bytes={offset}-"
    response = session.get(url.geturl(), headers=headers, stream=True,
                           timeout=TIMEOUT, allow_redirects=False)
    native_range = offset and response.status_code in (200, 400, 416)
    if native_range:
        # MEGA storage servers also accept an inclusive range in the URL path.
        response.close()
        ranged = url._replace(path=f"{url.path.rstrip('/')}/{offset}-{size - 1}")
        response = session.get(ranged.geturl(), headers={"Accept-Encoding": "identity"},
                               stream=True, timeout=TIMEOUT, allow_redirects=False)
    with response:
        response.raise_for_status()
        if response.status_code == 206:
            expected = f"bytes {offset}-{size - 1}/{size}"
            if response.headers.get("Content-Range") != expected:
                raise OSError("Unexpected Content-Range")
        elif response.status_code != 200:
            raise OSError(f"Unexpected HTTP status {response.status_code}")
        elif offset and not native_range:
            raise OSError("Server did not honor the requested range")
        length = response.headers.get("Content-Length")
        if length is not None and int(length) != size - offset:
            raise OSError("Unexpected download length")
        block, skip = divmod(offset, 16)
        counter = nonce + block.to_bytes(8, "big")
        cipher = Cipher(algorithms.AES(key), modes.CTR(counter)).decryptor()
        cipher.update(bytes(skip))
        next_percent = (offset * 100 // size // 5 + 1) * 5
        with part.open("ab" if offset else "wb") as file:
            for chunk in response.iter_content(chunk_size=256 * 1024):
                if offset + len(chunk) > size:
                    raise OSError("Download exceeded the expected size")
                file.write(cipher.update(chunk))
                offset += len(chunk)
                percent = offset * 100 // size
                if percent >= next_percent:
                    log(f"{part.name}: {percent}%")
                    next_percent = (percent // 5 + 1) * 5
            file.write(cipher.finalize())


def download(session, sequence, folder_id, node, path, key, nonce, expected_mac):
    size = node["s"]
    part = path.with_name(path.name + ".part")
    for target in (path, part):
        if target.is_symlink() or (target.exists() and not target.is_file()):
            raise ValueError(f"Expected a regular file at {target}")
    if path.exists() and path.stat().st_size == size:
        log(f"Skipping {path}")
        return

    def attempt():
        offset = part.stat().st_size if part.exists() else 0
        if offset > size or size == 0:
            part.write_bytes(b"")
            offset = 0
        if offset < size:
            data = api(session, sequence, folder_id,
                       {"a": "g", "g": 1, "ssl": 2, "n": node["h"]})
            if not isinstance(data.get("g"), str):
                raise OSError("MEGA did not return a file download URL")
            stream(session, download_url(data["g"]), part, size, offset, key, nonce)
        if part.stat().st_size != size:
            raise OSError(f"Expected {size} bytes, got {part.stat().st_size}")

    retry(str(path), attempt)
    if meta_mac(part, key, nonce) != expected_mac:
        log(f"Warning: MEGA meta-MAC mismatch for {path}")
    part.replace(path)
    log(f"Downloaded {path}")


def download_folder(session, folder_id, folder_key, output):
    sequence = itertools.count(secrets.randbits(32))
    listing = retry("Listing folder", lambda: api(
        session, sequence, folder_id, {"a": "f", "c": 1, "r": 1}))
    nodes = {node["h"]: node for node in listing["f"] if node["t"] in (0, 1)}
    roots = [handle for handle, node in nodes.items()
             if node["t"] == 1 and node.get("p") not in nodes]
    if len(roots) != 1:
        raise ValueError("Expected one root folder in the MEGA listing")
    root = roots[0]
    paths = {root: output}
    pending = set(nodes) - {root}
    occupied = {output}
    files = []
    while pending:
        ready = sorted(handle for handle in pending
                       if nodes[handle].get("p") in paths)
        if not ready:
            raise ValueError("MEGA listing has disconnected or cyclic nodes")
        for handle in ready:
            node = nodes[handle]
            name, key, nonce, mac = node_details(node, folder_key, root, folder_id)
            path = paths[node["p"]] / name
            targets = {path}
            if node["t"] == 0:
                targets.add(path.with_name(name + ".part"))
                files.append((node, path, key, nonce, mac))
            else:
                paths[handle] = path
            if targets & occupied or any(target.is_symlink() for target in targets):
                raise ValueError(f"Conflicting or symbolic-link path: {path}")
            occupied.update(targets)
        pending.difference_update(ready)
    for path in paths.values():
        path.mkdir(parents=True, exist_ok=True)
    for node, path, key, nonce, mac in files:
        download(session, sequence, folder_id, node, path, key, nonce, mac)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("url")
    parser.add_argument("outdir", type=Path)
    args = parser.parse_args()
    try:
        match = re.fullmatch(r"https://mega\.nz/folder/([\w-]+)#([\w-]+)",
                             args.url, flags=re.ASCII)
        if not match or len(folder_key := decode(match[2])) != 16:
            raise ValueError("Expected https://mega.nz/folder/<FOLDERID>#<FOLDERKEY>")
        with requests.Session() as session:
            download_folder(session, match[1], folder_key, args.outdir.resolve())
    except (OSError, ValueError, RuntimeError, KeyError, TypeError) as exc:
        parser.exit(1, f"Error: {exc}\n")


if __name__ == "__main__":
    main()
