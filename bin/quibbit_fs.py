"""Private filesystem helpers for Quibbit user data and configuration."""
from __future__ import annotations

import contextlib
import os
import stat
import tempfile
from pathlib import Path

DIR_MODE = 0o700
FILE_MODE = 0o600


def ensure_private_dir(path: Path, mode: int = DIR_MODE) -> None:
    """Create a directory if missing and enforce restrictive permissions."""
    path.mkdir(mode=mode, parents=True, exist_ok=True)
    st = path.lstat()
    if stat.S_ISDIR(st.st_mode) and stat.S_IMODE(st.st_mode) != mode:
        os.chmod(path, mode)


def ensure_private_file(path: Path, mode: int = FILE_MODE) -> None:
    """Enforce restrictive permissions on an existing regular file."""
    try:
        st = path.lstat()
    except OSError:
        return
    if stat.S_ISREG(st.st_mode) and stat.S_IMODE(st.st_mode) != mode:
        os.chmod(path, mode)


def open_private_lock(path: Path, mode: int = FILE_MODE):
    """Open or create a lock file atomically with restrictive permissions."""
    ensure_private_dir(path.parent)
    fd = os.open(path, os.O_CREAT | os.O_RDWR, mode)
    try:
        os.fchmod(fd, mode)
    except Exception:
        os.close(fd)
        raise
    return os.fdopen(fd, "a+", encoding="utf-8")


def write_private_bytes(path: Path, data: bytes, mode: int = FILE_MODE) -> None:
    """Atomically write bytes to a file created with restrictive permissions."""
    ensure_private_dir(path.parent)
    fd, tmp_name = tempfile.mkstemp(prefix=f".{path.name}.", suffix=".tmp", dir=path.parent)
    try:
        os.fchmod(fd, mode)
        with os.fdopen(fd, "wb") as handle:
            handle.write(data)
            handle.flush()
        os.replace(tmp_name, path)
    except Exception:
        with contextlib.suppress(OSError):
            os.unlink(tmp_name)
        raise


def write_private_text(path: Path, text: str, mode: int = FILE_MODE) -> None:
    """Atomically write UTF-8 text to a file created with restrictive permissions."""
    write_private_bytes(path, text.encode("utf-8"), mode=mode)


def tighten_tree_permissions(root: Path, dir_mode: int = DIR_MODE, file_mode: int = FILE_MODE) -> None:
    """Migrate an existing directory tree so directories are 0700 and files 0600."""
    try:
        st = root.lstat()
    except OSError:
        return
    if not stat.S_ISDIR(st.st_mode):
        return
    ensure_private_dir(root, dir_mode)
    for dirpath, dirnames, filenames in os.walk(root, followlinks=False):
        base = Path(dirpath)
        for dirname in dirnames:
            dpath = base / dirname
            with contextlib.suppress(OSError):
                if stat.S_ISDIR(dpath.lstat().st_mode):
                    ensure_private_dir(dpath, dir_mode)
        for filename in filenames:
            fpath = base / filename
            with contextlib.suppress(OSError):
                ensure_private_file(fpath, file_mode)
