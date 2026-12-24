"""Exercise the uploaded comparator CLI with real NetCDF files in an isolated uv environment."""
from pathlib import Path
import subprocess
import sys
import tempfile

import netCDF4
import numpy as np


def write_file(path, change=""):
    if change == "invalid":
        path.write_bytes(b"not a NetCDF file")
        return
    packed = change == "layout"
    with netCDF4.Dataset(path, "w") as ds:
        for key in ("build_user", "build_host", "build_date"):
            if change != "missing " + key:
                ds.setncattr(key, "different length" if change == key else "fixture")
        if change != "missing units":
            ds.units = "km" if change == "units" else "m"
        if change == "added":
            ds.setncattr("extra", "value")
        ds.levels = np.array([1, 3 if change == "levels" else 2], dtype="i2" if change == "attr type" else "i4")
        ds.raw = b"a\0b" if change == "raw" else b"ab\0"
        ds.createDimension("t", None if change != "unlimited" else 2)
        ds.createDimension("x", 3 if change == "length" else 2)
        ds.createDimension("empty", None)
        if change == "extra dimension":
            ds.createDimension("y", 2)
        ds.createVariable("blank", "i4", ("empty",))
        ds.createVariable("count", "i4").assignValue(9 if change == "scalar" else 8)
        if change == "extra variable":
            ds.createVariable("other", "i4")
        label = ds.createVariable("label", "S1", ("x",))
        label[:2] = np.array([b"A", b"B" if change == "char" else b"C"])
        label.setncattr("_Encoding", "ascii")
        ds.createVariable("row", str, ("x",))[:2] = np.array(["alpha", "beta" if change == "text" else "gamma"], object)
        ds.createVariable("clock", "i4", ("t",))[:] = [1, 2]
        axes = ("x", "t") if change == "axes" else ("t", "x")
        var = ds.createVariable("temp", "i4" if change == "type" else "i2", axes,
                                compression="zlib" if packed else None, fill_value=-1)
        var.set_auto_maskandscale(False)
        var.build_date = "changed" if change == "variable attr" else "stable"
        var.tags = np.array([2, 4 if change == "tags" else 3], dtype="i2")
        var.missing_value = np.array([-1, -2], dtype=var.dtype)
        var.scale_factor = 0.0
        var[:, :2] = np.array([[0, 1], [-2 if change == "masked" else -1, 9 if change == "data" else 8]], var.dtype)
        group = ds.createGroup("tile")
        group.build_host = "elsewhere" if change == "group attr" else "constant"
        group.createVariable("depth", "f8").assignValue(-0.0 if change == "group data" else 0.0)
        if change == "extra group":
            ds.createGroup("second")
        if change == "unsupported":
            ds.createEnumType(np.int8, "condition", {"cold": 1})
        if change == "shape":
            ds.createVariable("blank2", "i4", ("empty", "x"))
        else:
            ds.createVariable("blank2", "i4", ("empty",))
        if change in ("large", "tail"):
            ds.createDimension("n", 1048577)
            big = ds.createVariable("seq", "i4", ("n",))
            big[:] = np.arange(1048577, dtype="i4")
            if change == "tail":
                big[-1] = -5
        if change in ("checksum", "damaged"):
            data = np.array([182761, 220001, 359021, 769043], dtype="i4")
            ds.createDimension("checksum", 4)
            ds.createVariable("payload", "i4", ("checksum",), fletcher32=True)[:] = data
    if change == "damaged":
        raw = path.read_bytes()
        offset = raw.index(data.tobytes())
        path.write_bytes(raw[:offset] + bytes([raw[offset] ^ 1]) + raw[offset + 1:])


def verify(root):
    ref, cand = [root / side / "nest" / "only.nc" for side in ("ref", "cand")]
    for path in (ref, cand):
        path.parent.mkdir(parents=True)
        (path.parent.parent / "output.txt").write_bytes(b"%MON level=1\n")
    checks = failures = 0

    def check(label, status, *texts, isolated=False):
        nonlocal checks, failures
        checks += 1
        cmd = [sys.executable] + (["-S"] if isolated else [])
        cmd += ["scripts/oracle/compare-runs.py", "single", str(root / "ref"), str(root / "cand")]
        result = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        output = result.stdout
        if status == 1:
            texts += ("compare: candidate does not reproduce the reference", "nest/only.nc")
        if result.returncode != status or any(text not in output for text in texts):
            failures += 1
            print(f"FAIL NetCDF {label}: expected {status} and {texts}, got {result.returncode}: {output}")

    (root / "ref/eta.data").touch()
    (root / "cand/eta.data").touch()
    check("no module without NetCDF", 0, "2 files identical.", isolated=True)
    (root / "ref/eta.data").unlink()
    (root / "cand/eta.data").unlink()
    write_file(cand)
    check("only candidate state", 2, "no .data/.meta/.nc state files")
    cand.rename(ref)
    check("only reference state", 1, "file missing from the candidate")
    for key in ("", "layout", "build_user", "build_host", "build_date"):
        write_file(cand, key)
        check(key or "NetCDF alone", 0, "compare: 1 monitor lines and 2 files identical.")
    check("reader missing", 2, "netCDF4", isolated=True)
    for change, field in (("units", "attribute units"), ("missing units", "attribute units"),
                          ("added", "attribute extra"), ("levels", "attribute levels"),
                          ("raw", "attribute raw"), ("attr type", "attribute levels"),
                          ("scalar", "variable /count"), ("extra dimension", "dimension /y"),
                          ("length", "dimension /x"), ("unlimited", "dimension /t"),
                          ("extra variable", "variable /other"), ("shape", "variable /blank2"),
                          ("type", "variable /temp"), ("axes", "variable /temp"), ("data", "variable /temp"),
                          ("masked", "variable /temp"), ("variable attr", "attribute build_date"),
                          ("tags", "attribute tags"), ("char", "variable /label"), ("text", "variable /row"),
                          ("group data", "variable /tile/depth"), ("group attr", "attribute build_host"),
                          ("extra group", "group /second"), ("invalid", "unreadable candidate NetCDF"),
                          ("unsupported", "unsupported user-defined")):
        write_file(cand, change)
        check(change, 1, field)
    for key in ("build_user", "build_host", "build_date"):
        write_file(ref)
        write_file(cand, "missing " + key)
        check("candidate lacks " + key, 1, key)
        write_file(ref, "missing " + key)
        check("both lack " + key, 1, key)
        write_file(cand)
        check("reference lacks " + key, 1, key)
    write_file(ref, "large")
    write_file(cand, "tail")
    check("last block", 1, "seq")
    write_file(ref, "checksum")
    write_file(cand, "damaged")
    check("candidate read fails mid-file", 1, "candidate", "payload")
    for bad in ("invalid", "damaged", "unsupported"):
        write_file(ref, bad)
        for other in ("", "invalid", None):
            if other is None:
                cand.unlink()
            else:
                write_file(cand, other)
            check(f"reference {bad}, candidate {other}", 2, "reference", "nest/only.nc")
    print(f"NetCDF: {checks} checks, {failures} failed")
    return failures


if netCDF4.__version__ != sys.argv[1]:
    sys.exit("NetCDF fixture did not get the pinned netCDF4 version")
with tempfile.TemporaryDirectory() as directory:
    sys.exit(bool(verify(Path(directory))))
