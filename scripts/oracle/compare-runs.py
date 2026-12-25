#!/usr/bin/env python3
"""compare-runs.py — compare: a candidate run directory reproduces the reference.

usage: compare-runs.py {single|mpi|mth|coupled} <reference-run-dir> <candidate-run-dir>

Compare regular files by relative path and byte content. In standard output
and error, compare every line except for timing and build identity values.
Compare NetCDF files by their data model, independent of their storage layout.
The reference must contain both monitor statistics and model state.

exit 0  identical      exit 1  the runs differ      exit 2  unable to compare
"""
from itertools import zip_longest
import os
import re
import stat
import sys
import warnings

STDOUT_NAME = "output.txt"
MONITORS = {
    "single": {STDOUT_NAME: ""}, "mpi": {"STDOUT.0000": ""}, "mth": {STDOUT_NAME: ""},
    "coupled": {"rank_1/STDOUT.0000": "ocean ", "rank_2/STDOUT.0000": "atmosphere "},
}
MONITOR_TAG = b"%MON"
STATE_SUFFIXES = (".data", ".meta", ".nc")
# Checkout metadata and the harness's own preparation log are not model output.
EXCLUDED = (".gitignore", "prepare_run.log")
MAX_REPORTED = 20
BUILD_ATTRIBUTES = {"build_user", "build_host", "build_date"}

# print.F, timers.F and eeintro_msg.F supply the prefix, labels and padding.
# Capture everything that must stay fixed, including the final line break.
VARIABLE_LINE = re.compile(
    rb"(\(PID\.TID [0-9]{4}\.[0-9]{4}\) )"
    rb"(?:( {10}User time:| {8}System time:| {4}Wall clock time:) +"
    rb"[+-]?[0-9]+(?:\.[0-9]*)?(?:E[+-][0-9]+)?"
    rb"|(// Build (?:user|host): {8})[A-Za-z0-9_.-]+"
    rb"|(// Build date: {8})(?:Mon|Tue|Wed|Thu|Fri|Sat|Sun) "
    rb"(?:Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec) (?: [1-9]|[12][0-9]|3[01]) "
    rb"(?:[01][0-9]|2[0-3]):[0-5][0-9]:[0-5][0-9] (?:[AP]M )?[A-Z]+ [0-9]{4})"
    rb"(\n?)"
)


def classify(run_dir):
    """Collect regular output paths without following links or losing scan errors."""
    if not stat.S_ISDIR(os.lstat(run_dir).st_mode):
        raise ValueError(f"not a run directory: {run_dir}")
    files = set()
    pending = [""]
    while pending:
        parent = pending.pop()
        with os.scandir(os.path.join(run_dir, parent)) as entries:
            for entry in sorted(entries, key=lambda e: e.name):
                name = os.path.join(parent, entry.name)
                mode = entry.stat(follow_symlinks=False).st_mode
                if stat.S_ISLNK(mode):
                    continue
                if stat.S_ISDIR(mode):
                    pending.append(name)
                elif not stat.S_ISREG(mode):
                    raise ValueError(f"not a regular file: {name}")
                elif entry.name not in EXCLUDED:
                    files.add(name)
    return files


def is_stream(name):
    base = os.path.basename(name)
    return base in (STDOUT_NAME, "stderr.txt") or base.startswith(("STDOUT.", "STDERR."))


def same_line(left, right):
    if left == right:
        return True
    if left is None or right is None:
        return False
    a = VARIABLE_LINE.fullmatch(left)
    b = VARIABLE_LINE.fullmatch(right)
    return a is not None and b is not None and a.groups() == b.groups()


def line_text(line):
    return "<EOF>" if line is None else repr(line)


def stream_differences(name, left, right):
    # Binary lines preserve invalid bytes, line endings and a missing last newline.
    with open(left, "rb") as a, open(right, "rb") as b:
        for number, (expected, actual) in enumerate(zip_longest(a, b), 1):
            if not same_line(expected, actual):
                yield (f"{name}  line {number} differs: expected {line_text(expected)}, "
                       f"got {line_text(actual)}")


def same_bytes(left, right):
    if os.path.getsize(left) != os.path.getsize(right):
        return False
    with open(left, "rb") as a, open(right, "rb") as b:
        while True:
            chunk_a, chunk_b = a.read(1 << 20), b.read(1 << 20)
            if chunk_a != chunk_b:
                return False
            if not chunk_a:
                return True


def nc_array(value):
    """Compare bits in native byte order, including NaN payloads and signed zero."""
    import numpy as np
    array = np.asarray(value)
    dtype = array.dtype.newbyteorder("=")
    raw = array.tolist() if dtype.hasobject else array.astype(dtype, copy=False).tobytes()
    return dtype, array.shape, raw


def nc_attributes(lib, obj, owner, required=(), varid=-1):
    # netCDF4.getncattr drops embedded NULs in NC_CHAR. Use the same loaded
    # netCDF library and its length for exact text, including non-UTF-8 bytes.
    import ctypes as c
    attrs = set(obj.ncattrs())
    for key in sorted(attrs.union(required)):
        label = f"{owner} attribute {key}"
        if key not in attrs:
            yield label, object()  # absence on both sides is still a violation
            continue
        args = obj._grpid, varid, key.encode()
        kind, length = c.c_int(), c.c_size_t()
        if lib.nc_inq_att(*args, c.byref(kind), c.byref(length)):
            raise ValueError(label)
        if kind.value == 2:  # NC_CHAR
            text = c.create_string_buffer(length.value)
            if lib.nc_get_att_text(*args, text):
                raise ValueError(label)
            value = text.raw
        else:
            value = nc_array(obj.getncattr(key, encoding="latin1"))
        yield label, (kind.value, None if key in required else value)


def nc_dimensions(lib, var, visible):
    # get_dims() and shape look up the closest dimension *by name*, even
    # when the variable uses an ancestor's dimension shadowed by that name.
    import ctypes as c
    rank = c.c_int()
    if lib.nc_inq_varndims(var._grpid, var._varid, c.byref(rank)) or rank.value != var.ndim:
        raise ValueError(f"cannot determine rank of {var.name}")
    ids = (c.c_int * rank.value)()
    if rank.value and lib.nc_inq_vardimid(var._grpid, var._varid, ids):
        raise ValueError(f"cannot determine dimensions of {var.name}")
    return tuple(visible[key] for key in ids)


def nc_blocks(var, shape):
    # Keep even a very wide row within 1 MiB for eight-byte values. Read a
    # scalar once. A zero-sized dimension gives ndindex no blocks to read.
    import numpy as np
    if not shape:
        yield var[()]
        return
    budget = 1 << 17
    sizes = []
    for size in reversed(shape):
        width = min(budget, max(1, size))
        sizes.insert(0, width)
        budget //= width
    counts = tuple((n + w - 1) // w for n, w in zip(shape, sizes))
    stride = np.ones(len(shape), dtype=np.intp)
    for index in np.ndindex(counts):
        # Direct netCDF4 reads allocate the output from count. Slice indexing
        # would clip to var.shape, which can lose the tail of an inherited axis.
        start = np.array(index, dtype=np.intp) * sizes
        count = np.minimum(sizes, shape - start)
        block = var._get(start, count, stride)
        if block.shape != tuple(count):
            raise ValueError("incomplete NetCDF block")
        yield block


def nc_fields(lib, group, inherited):
    """Emit a stable sequence of metadata and raw blocks, regardless of creation order."""
    path = group.path
    if group.cmptypes or group.enumtypes or group.vltypes:
        raise ValueError(f"unsupported user-defined NetCDF type in {path}")
    yield f"group {path}", None
    yield from nc_attributes(lib, group, f"group {path}", BUILD_ATTRIBUTES if path == "/" else ())
    visible = inherited.copy()
    for name, dim in sorted(group.dimensions.items()):
        visible[dim._dimid] = (path, name, len(dim))
        yield f"dimension {path.rstrip('/')}/{name}", (len(dim), dim.isunlimited())
    for name, var in sorted(group.variables.items()):
        label = f"variable {path.rstrip('/')}/{name}"
        dims = nc_dimensions(lib, var, visible)
        shape = tuple(dim[2] for dim in dims)
        dtype = str if var.dtype is str else var.dtype.newbyteorder("=")
        yield label, (dims, dtype)
        yield from nc_attributes(lib, var, label, varid=var._varid)
        try:
            for block in nc_blocks(var, shape):
                yield label, nc_array(block)
        except (OSError, ValueError, RuntimeError) as error:
            raise ValueError(f"cannot read {label}") from error
    for _, child in sorted(group.groups.items()):
        yield from nc_fields(lib, child, visible)


def netcdf_difference(name, left, right):
    """Report the first differing field. Even a late reference error takes priority."""
    try:
        import ctypes
        from netCDF4 import Dataset, _netCDF4
        lib = ctypes.CDLL(_netCDF4.__file__)
        functions = ("nc_inq_att", "nc_get_att_text", "nc_inq_varndims", "nc_inq_vardimid")
        if not all(hasattr(lib, function) for function in functions):
            raise ImportError("netCDF4 extension has no metadata reader")
    except (ImportError, OSError, RuntimeError, ValueError) as error:
        raise ValueError(f"{name}  netCDF4 reader unavailable") from error

    def records(path):
        if path is None:
            return
        try:
            with Dataset(path, "r") as ds:
                ds.set_auto_maskandscale(False)
                ds.set_auto_chartostring(False)
                yield from nc_fields(lib, ds, {})
        except (OSError, RuntimeError, ValueError, TypeError, LookupError, OverflowError, AttributeError, Warning) as error:
            yield None, str(error)

    with warnings.catch_warnings():
        # A reader that warns it skipped an unsupported variable cannot prove equality.
        warnings.simplefilter("error", UserWarning)
        difference = None
        items = zip_longest(records(left), records(right), fillvalue=("end of file", None))
        for (key, value), (other, data) in items:
            if key is None:
                raise ValueError(f"{name}  unreadable reference NetCDF: {value}")
            if other is None:
                difference = f"unreadable candidate NetCDF: {data}"
            elif not difference and key != other:
                difference = f"expected {key}, got {other}"
            elif not difference and value != data:
                difference = f"{key} differs"
        return difference


def fail_usage(message):
    print(f"compare: {message}", file=sys.stderr)
    return 2


def differences(ref_dir, cand_dir, reference, candidate, paired):
    for name in sorted(reference - candidate):
        if not is_stream(name) and name.endswith(".nc"):
            netcdf_difference(name, os.path.join(ref_dir, name), None)
        yield f"{name}  file missing from the candidate run"
    for name in sorted(candidate - reference):
        yield f"{name}  file missing from the reference run"
    for name in sorted(paired):
        left, right = os.path.join(ref_dir, name), os.path.join(cand_dir, name)
        if is_stream(name):
            yield from stream_differences(name, left, right)
        elif name.endswith(".nc"):
            message = netcdf_difference(name, left, right)
            if message:
                yield f"{name}  {message}"
        elif not same_bytes(left, right):
            yield f"{name}  file differs byte-for-byte"


def compare_runs(ref_dir, cand_dir, monitors):
    reference = classify(ref_dir)
    candidate = classify(cand_dir)
    ref_mon = 0
    for monitor, component in monitors.items():
        if monitor not in reference:
            return fail_usage(f'reference run has no {component}{monitor}: "{ref_dir}"')
        with open(os.path.join(ref_dir, monitor), "rb") as output:
            count = sum(MONITOR_TAG in line for line in output)
        if not count:
            return fail_usage(f'reference {component}{monitor} has no "{MONITOR_TAG.decode()}" lines — nothing would be compared')
        ref_mon += count
    if not any(name.endswith(STATE_SUFFIXES) for name in reference):
        return fail_usage("reference run has no .data/.meta/.nc state files — nothing would be compared")

    violations = []
    paired = reference & candidate
    count = 0
    for violation in differences(ref_dir, cand_dir, reference, candidate, paired):
        count += 1
        if count <= MAX_REPORTED:
            violations.append(violation)

    # job.sh checks these two messages together with the exit status.
    if count:
        print(f"compare: candidate does not reproduce the reference ({count} differences): "
              f"{len(paired)} files compared", file=sys.stderr)
        for line in violations:
            print(f"  {line}", file=sys.stderr)
        if count > MAX_REPORTED:
            print(f"  ... and {count - MAX_REPORTED} more", file=sys.stderr)
        print("  fix: correct the candidate. Never edit the reference, the pin or this comparator to get green.",
              file=sys.stderr)
        return 1

    print(f"compare: {ref_mon} monitor lines and {len(paired)} files identical.")
    return 0


def main(argv):
    if len(argv) != 4:
        return fail_usage("usage: compare-runs.py {single|mpi|mth|coupled} <reference-run-dir> <candidate-run-dir>")
    if argv[1] not in MONITORS:
        return fail_usage(f"unsupported run mode: {argv[1]}")
    try:
        return compare_runs(argv[2], argv[3], MONITORS[argv[1]])
    except (OSError, ValueError) as error:
        return fail_usage(str(error))


if __name__ == "__main__":
    sys.exit(main(sys.argv))
