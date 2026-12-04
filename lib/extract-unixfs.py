"""Extract one Kubo UnixFS object into an empty private staging directory."""

import os
from pathlib import Path
import shutil
import sys
import tarfile


def extract(archive_path, staging, root, expected_type, expected_size):
    seen = set()
    directories = []
    with open(archive_path, "rb") as payload, tarfile.open(fileobj=payload, mode="r:") as archive:
        for entry in archive:
            parts = entry.name.split("/")
            if not root:
                root = parts[0]
            if (
                parts[0] != root
                or any(part in ("", ".", "..") or "\0" in part for part in parts)
                or entry.name in seen
                or not (entry.isdir() or entry.isreg())
                or entry.issparse()
            ):
                raise ValueError("Unexpected path or entry type in the UnixFS archive.")
            if not seen and (
                len(parts) != 1
                or (expected_type != "auto" and entry.isdir() != (expected_type == "1"))
                or (expected_type == "0" and entry.size != expected_size)
            ):
                raise ValueError("The archive root does not match the selected MFS entry.")
            target = staging.joinpath(*parts)
            seen.add(entry.name)
            if entry.isdir():
                target.mkdir()
                directories.append((target, entry.mode, entry.mtime))
            else:
                with archive.extractfile(entry) as source, target.open("xb") as output:
                    shutil.copyfileobj(source, output)
                restore_metadata(target, entry.mode, entry.mtime)

        payload.seek(archive.offset)
        if not seen or payload.read(1024) != bytes(1024):
            raise ValueError("The UnixFS archive is empty or incomplete.")

    for target, mode, mtime in reversed(directories):
        restore_metadata(target, mode, mtime)
    return root


def restore_metadata(path, mode, mtime):
    # Keep the owner's access for staging cleanup and drop privileged mode bits.
    path.chmod((mode & 0o777) | (0o700 if path.is_dir() else 0o600))
    os.utime(path, (mtime, mtime))


if __name__ == "__main__":
    _, archive, destination, cid, kind, size = sys.argv
    try:
        root = extract(archive, Path(destination), cid, kind, int(size))
        sys.stdout.buffer.write(os.fsencode(root) + b"\0")
    except (OSError, ValueError, OverflowError, tarfile.TarError):
        sys.exit("[ERROR] Could not safely extract the UnixFS archive.")
