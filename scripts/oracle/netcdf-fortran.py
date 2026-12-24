"""Prepare the pinned Ubuntu NetCDF Fortran packages in the oracle work directory."""
import fcntl
import hashlib
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile


def stage_netcdf(root, version, dev, runtime):
    url = "https://archive.ubuntu.com/ubuntu/pool/universe/n/netcdf-fortran"
    release = root / version
    with tempfile.TemporaryDirectory(dir=root) as scratch:
        stage = Path(scratch)
        for package, digest in (("libnetcdff-dev", dev), ("libnetcdff7", runtime)):
            name = f"{package}_{version}_amd64.deb"
            archive = (release if release.exists() else stage) / name
            if not release.exists():
                subprocess.run(["curl", "-qfsSL", "--proto", "=https", "-o", archive, f"{url}/{name}"],
                               check=True)
            if archive.is_symlink() or hashlib.sha256(archive.read_bytes()).hexdigest() != digest:
                raise ValueError("NetCDF Fortran package checksum")
            if not release.exists():
                subprocess.run(["dpkg-deb", "-x", archive, stage / "unpacked"], check=True)
        if not release.exists():
            usr = stage / "unpacked/usr"
            prefix = stage / "prefix"
            (prefix / "lib").mkdir(parents=True)
            shutil.copytree(usr / "include", prefix / "include")
            # Never expose the libnetcdff.so symlink or its shared object to the linker.
            shutil.copyfile(usr / "lib/x86_64-linux-gnu/libnetcdff.a", prefix / "lib/libnetcdff.a")
            shutil.rmtree(stage / "unpacked")
            stage.rename(release)


if __name__ == "__main__":
    job, version, dev, runtime = sys.argv[1:]
    root = Path("netcdf-fortran")
    root.mkdir(exist_ok=True)
    if root.is_symlink() or (root / version).is_symlink():
        raise ValueError("invalid NetCDF Fortran directory")
    with (root / ".lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        stage_netcdf(root, version, dev, runtime)
    (Path(job) / "netcdf-fortran.pin").write_text(f"{version}\n")
