#!/usr/bin/env python3
"""Receive a verified release on the login node. Build it only in the Slurm job."""
import fcntl
import hashlib
import os
from pathlib import Path
import platform
import re
import subprocess
import sys
import tempfile


def verified(data, digest):
    if hashlib.sha256(data).hexdigest() != digest:
        raise ValueError("source checksum")
    return data


def inventory(prefix):
    """Check required entry points, then seal files and links including wrapper data."""
    for name in ("mpirun", "mpicc", "mpif77", "mpif90"):
        executable = prefix / "bin" / name
        if not executable.is_file() or not os.access(executable, os.X_OK):
            raise ValueError("missing MPI tool")
    # Open MPI 4.1 installs its generated Fortran modules in libdir.
    for name in ("include/mpi.h", "include/mpif.h", "lib/mpi.mod", "lib/libmpi.so", "lib/libmpi_mpifh.so"):
        if not (prefix / name).is_file():
            raise ValueError("incomplete MPI installation")
    seal = hashlib.sha256()
    for part in ("bin", "include", "lib", "share/openmpi"):
        if (prefix / part).is_symlink():
            raise ValueError("linked MPI directory")
        for path in sorted((prefix / part).rglob("*")):
            if path.is_symlink():
                path.resolve(strict=True).relative_to(prefix.resolve())
                content = os.readlink(path).encode()
            elif path.is_file():
                content = hashlib.sha256(path.read_bytes()).digest()
            else:
                continue
            seal.update(str(path.relative_to(prefix)).encode() + b"\0" + content + b"\0")
    return seal.hexdigest()


def install(prefix, archive, jobs):
    # DESTDIR stages the entire tree privately with the final prefix embedded.
    # Bundled libraries avoid differences in node packages. No fabric is needed
    # outside this single-node job, and MITgcm needs Fortran, not OpenSHMEM.
    env = dict(PATH=os.environ["PATH"], CC="gcc", FC="gfortran", CXX="g++", LC_ALL="C")
    with tempfile.TemporaryDirectory(dir=prefix.parent) as scratch:
        def run(*args, data=None):
            subprocess.run(args, input=data, env=env, cwd=scratch, check=True,
                           stdout=subprocess.DEVNULL, stderr=subprocess.STDOUT)

        run("tar", "-xjf", "-", "--strip-components=1", data=archive)
        # Cray and generic XPMEM are independent probes. Headers on the build
        # node do not guarantee a working kernel module on any execution node.
        run("./configure", "--prefix=" + str(prefix), "--with-pmix=internal",
            "--with-libevent=internal", "--with-hwloc=internal", "--enable-mpi-fortran=usempi",
            "--without-cray-xpmem", "--without-xpmem",
            "--without-verbs", "--without-ucx", "--without-ofi", "--disable-oshmem")
        run("make", "-j" + jobs)
        run("make", "install", "DESTDIR=" + scratch + "/stage")
        staged = Path(scratch + "/stage" + str(prefix))
        (staged / "complete").write_text(inventory(staged))
        staged.rename(prefix)


def prepare(root, data, release, jobs):
    # Hostnames differ across the allocation. Match the ABI and recipe instead.
    identity = hashlib.sha256(Path(__file__).read_bytes())
    identity.update(repr((release, platform.machine(), platform.libc_ver())).encode())
    for cc in ("gcc", "gfortran"):
        identity.update(subprocess.check_output([cc, "--version"]))
    key = identity.hexdigest()
    prefix = root / key
    with (root / (key + ".lock")).open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        if prefix.exists():
            if prefix.is_symlink() or (prefix / "complete").read_text() != inventory(prefix):
                raise ValueError("corrupt MPI installation")
            print("reused", key)
        else:
            install(prefix, data, jobs)
            print("built", key)


def main():
    action, directory, *jobs = sys.argv[1:]
    if action not in ("receive", "check", "prepare"):
        raise ValueError("unknown toolchain operation")
    version, digest = Path(__file__).with_suffix(".pin").read_text().split()
    if not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", version) or not re.fullmatch("[a-f0-9]{64}", digest):
        raise ValueError("invalid Open MPI pin")
    root = Path(directory) / "openmpi"
    root.mkdir(exist_ok=True)
    if root.is_symlink() or not root.is_dir():
        raise ValueError("invalid Open MPI directory")
    source = root / (digest + ".tar.bz2")
    if action == "receive":
        with tempfile.TemporaryDirectory(dir=root) as scratch:
            upload = Path(scratch) / "upload"
            upload.write_bytes(verified(sys.stdin.buffer.read(), digest))
            upload.replace(source)
        return
    if source.is_symlink() or not source.is_file():
        raise ValueError("missing MPI source")
    data = verified(source.read_bytes(), digest)
    if action == "prepare":
        if len(jobs) != 1 or not re.fullmatch("[1-9][0-9]*", jobs[0]):
            raise ValueError("invalid MPI build width")
        prepare(root, data, (version, digest), jobs[0])


if __name__ == "__main__":
    try:
        main()
    except subprocess.CalledProcessError as error:
        stage = "make install" if error.cmd[:2] == ("make", "install") else error.cmd[0]
        print(f"{stage} failed (exit {error.returncode})")
        sys.exit(2)
    except (ValueError, OSError, RuntimeError):
        # Exceptions include private paths. The caller can identify the stage.
        print("check the source checksum, installation integrity and shared directory")
        sys.exit(2)
