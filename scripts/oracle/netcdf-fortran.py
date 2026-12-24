"""Stage pinned Ubuntu packages on the login node, check again before building."""
import fcntl
import hashlib
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile


class PreparationError(Exception):
    """Only messages safe to publish in a verdict."""


def prefix_digest(prefix):
    required = {"include/netcdf.inc", "include/netcdf.mod", "lib/libnetcdff.a"}
    digest = hashlib.sha256()
    if prefix.is_symlink() or {p.name for p in prefix.iterdir()} != {"include", "lib"}:
        raise PreparationError("invalid prefix")
    for directory in (prefix / "include", prefix / "lib"):
        if directory.is_symlink() or not directory.is_dir():
            raise PreparationError("invalid prefix")
        for path in sorted(directory.iterdir()):
            name = path.relative_to(prefix).as_posix()
            if (path.is_symlink() or not path.is_file() or not path.stat().st_size or
                    (name not in required and not re.fullmatch(r"include/[a-zA-Z0-9_]+\.mod", name))):
                raise PreparationError("invalid prefix")
            required.discard(name)
            digest.update(name.encode() + b"\0" + hashlib.sha256(path.read_bytes()).digest())
    if required:
        raise PreparationError("invalid prefix")
    return digest.hexdigest()


def packages(directory, version, dev, runtime, download=False):
    url = "https://archive.ubuntu.com/ubuntu/pool/universe/n/netcdf-fortran"
    archives = []
    for package, digest in (("libnetcdff-dev", dev), ("libnetcdff7", runtime)):
        name = f"{package}_{version}_amd64.deb"
        archive = directory / name
        if download:
            subprocess.run(["curl", "-qfsSL", "--proto", "=https", "-o", archive, f"{url}/{name}"],
                           stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, check=True)
        if (archive.is_symlink() or not archive.is_file() or
                hashlib.sha256(archive.read_bytes()).hexdigest() != digest):
            raise PreparationError(f"{package} checksum mismatch")
        archives.append(archive)
    return archives


def stage_netcdf(release, pins):
    with tempfile.TemporaryDirectory(dir=release.parent) as scratch:
        stage = Path(scratch)
        for archive in packages(stage, *pins, download=True):
            subprocess.run(["dpkg-deb", "-x", archive, stage / "unpacked"],
                           stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, check=True)
        usr = stage / "unpacked/usr"
        prefix = stage / "prefix"
        (prefix / "lib").mkdir(parents=True)
        shutil.copytree(usr / "include", prefix / "include", symlinks=True)
        # Do not expose the libnetcdff.so symlink or shared object to the linker.
        shutil.copyfile(usr / "lib/x86_64-linux-gnu/libnetcdff.a", prefix / "lib/libnetcdff.a",
                        follow_symlinks=False)
        shutil.rmtree(stage / "unpacked")
        (stage / "complete").write_text(prefix_digest(prefix))
        stage.rename(release)


def main():
    action, directory = sys.argv[1:]
    pin = Path(__file__).with_suffix(".pin").read_text().strip()
    if not re.fullmatch(r"[0-9][0-9a-z.+~-]*( [0-9a-f]{64}){2}", pin):
        raise PreparationError("invalid pin")
    pins = pin.split()
    key = hashlib.sha256(pin.encode()).hexdigest()
    root = Path(directory) / "netcdf-fortran"
    release = root / key
    if action == "prepare":
        root.mkdir(exist_ok=True)
    if root.is_symlink() or (root / ".lock").is_symlink():
        raise PreparationError("invalid package directory")
    with (root / ".lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        if release.is_symlink():
            raise PreparationError("invalid package directory")
        if action == "prepare" and not release.exists():
            stage_netcdf(release, pins)
        else:
            packages(release, *pins)
            seal = release / "complete"
            if (seal.is_symlink() or not seal.is_file() or
                    seal.read_text() != prefix_digest(release / "prefix")):
                raise PreparationError("invalid prefix")
    print(pins[0], key)


if __name__ == "__main__":
    try:
        main()
    except PreparationError as error:
        print(error)
        sys.exit(2)
    except subprocess.CalledProcessError as error:
        print("download failed" if error.cmd[0] == "curl" else "extraction failed")
        sys.exit(2)
    except (OSError, ValueError):
        print("cannot read or write package files")
        sys.exit(2)
