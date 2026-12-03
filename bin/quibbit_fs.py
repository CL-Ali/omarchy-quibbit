"""Private filesystem helpers for Quibbit user data and configuration."""
from __future__ import annotations

import contextlib
import os
import stat
import tempfile
from pathlib import Path

DIR_MODE = 0o700
FILE_MODE = 0o600


def _require_real_owned_dir(path: Path) -> None:
    """Verify an existing path is a real, non-symlink directory owned by this user."""
    st = path.lstat()
    if stat.S_ISLNK(st.st_mode):
        raise PermissionError(f"refusing symlinked directory: {path}")
    if not stat.S_ISDIR(st.st_mode):
        raise NotADirectoryError(f"not a directory: {path}")
    if st.st_uid != os.getuid():
        raise PermissionError(f"refusing directory not owned by current user: {path}")


def ensure_private_dir(path: Path, mode: int = DIR_MODE) -> Path:
    """Create a real directory if missing and enforce restrictive permissions."""
    if path.is_symlink():
        raise PermissionError(f"refusing symlinked directory: {path}")
    if not path.exists():
        path.mkdir(mode=mode, parents=True, exist_ok=True)
    _require_real_owned_dir(path)
    st = path.lstat()
    if stat.S_IMODE(st.st_mode) != mode:
        os.chmod(path, mode)
    return path


def ensure_private_file(path: Path, mode: int = FILE_MODE) -> None:
    """Enforce restrictive permissions on an existing regular non-symlink file."""
    try:
        st = path.lstat()
    except OSError:
        return
    if stat.S_ISREG(st.st_mode) and st.st_uid == os.getuid() and stat.S_IMODE(st.st_mode) != mode:
        os.chmod(path, mode)


def open_private_lock(path: Path, mode: int = FILE_MODE):
    """Open or create a non-symlink lock file atomically with restrictive permissions."""
    parent = ensure_private_dir(path.parent)
    target = parent / path.name
    flags = os.O_CREAT | os.O_RDWR | getattr(os, "O_NOFOLLOW", 0)
    fd = os.open(target, flags, mode)
    try:
        st = os.fstat(fd)
        if not stat.S_ISREG(st.st_mode) or st.st_uid != os.getuid():
            raise PermissionError(f"invalid lock file: {target}")
        os.fchmod(fd, mode)
    except Exception:
        os.close(fd)
        raise
    return os.fdopen(fd, "a+", encoding="utf-8")


def read_private_bytes(path: Path) -> bytes:
    """Read a non-symlink regular file inside a non-symlink directory."""
    _require_real_owned_dir(path.parent)
    flags = os.O_RDONLY | getattr(os, "O_NOFOLLOW", 0)
    fd = os.open(path, flags)
    try:
        st = os.fstat(fd)
        if not stat.S_ISREG(st.st_mode) or st.st_uid != os.getuid():
            raise PermissionError(f"invalid regular file: {path}")
        with os.fdopen(fd, "rb") as handle:
            return handle.read()
    except Exception:
        with contextlib.suppress(OSError):
            os.close(fd)
        raise


def read_private_text(path: Path, encoding: str = "utf-8") -> str:
    """Read UTF-8 text from a non-symlink regular file."""
    return read_private_bytes(path).decode(encoding)


def write_private_bytes(path: Path, data: bytes, mode: int = FILE_MODE) -> None:
    """Atomically write bytes to a non-symlink file created with restrictive permissions."""
    parent = ensure_private_dir(path.parent)
    target = parent / path.name
    if target.is_symlink():
        raise PermissionError(f"refusing symlinked target file: {target}")
    fd, tmp_name = tempfile.mkstemp(prefix=f".{path.name}.", suffix=".tmp", dir=parent)
    try:
        os.fchmod(fd, mode)
        with os.fdopen(fd, "wb") as handle:
            handle.write(data)
            handle.flush()
        os.replace(tmp_name, target)
    except Exception:
        with contextlib.suppress(OSError):
            os.unlink(tmp_name)
        raise


def write_private_text(path: Path, text: str, mode: int = FILE_MODE) -> None:
    """Atomically write UTF-8 text to a non-symlink file created with restrictive permissions."""
    write_private_bytes(path, text.encode("utf-8"), mode=mode)


def tighten_tree_permissions(root: Path, dir_mode: int = DIR_MODE, file_mode: int = FILE_MODE) -> None:
    """Migrate a real Quibbit directory tree so directories are 0700 and files 0600."""
    try:
        _require_real_owned_dir(root)
    except OSError:
        return
    ensure_private_dir(root, dir_mode)
    for dirpath, dirnames, filenames in os.walk(root, followlinks=False):
        base = Path(dirpath)
        for dirname in dirnames:
            dpath = base / dirname
            with contextlib.suppress(OSError):
                st = dpath.lstat()
                if stat.S_ISDIR(st.st_mode) and st.st_uid == os.getuid():
                    if stat.S_IMODE(st.st_mode) != dir_mode:
                        os.chmod(dpath, dir_mode)
        for filename in filenames:
            fpath = base / filename
            with contextlib.suppress(OSError):
                ensure_private_file(fpath, file_mode)
