#!/usr/bin/env python3
"""Source census for the migration feasibility gate (G0). Read-only and deterministic.

usage: migration/census.py [--names] [REPO_ROOT]

Prints every count that migration/FEASIBILITY.md cites, one section per letter.
With --names (make census-names), print only TSV: basename, repo-relative
source path (the template for generated files), port-set membership (0 or 1).
It reads tracked files only, so its output is reproducible while the frozen
trees equal the oracle pin, which `make frozen` proves.

Exit codes: 0 census printed; 2 the tree does not look like MITgcm, or a scan
came back implausibly empty (a wrong map must not look like a clean map).
"""
import argparse
import collections
import pathlib
import re
import subprocess
import sys

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--names", action="store_true")
parser.add_argument("root", nargs="?", default=".")
args = parser.parse_args()
ROOT = pathlib.Path(args.root).resolve()

# Candidate driver files: the names CONTEXT.md lists under "Which exact files of
# model/src/ are the Driver?", plus every packages_*.F dispatcher.
DRIVER_NAMED = [
    "the_model_main.F", "the_main_loop.F", "main_do_loop.F", "forward_step.F",
    "initialise_fixed.F", "initialise_varia.F", "do_the_model_io.F",
    "do_write_pickup.F", "ini_parms.F", "set_parms.F",
]
# eesupp/src families by file-name prefix; a file matching none is listed as "other".
FAMILIES = (
    ("exchange", r"^exch"),
    ("global reductions", r"^(global_|cumulsum)"),
    ("start-up and shutdown", r"^(main|ee[a-z_]*|ini_|all_proc_die|stop_if_error|check_threads|comm_stats)"),
    ("messages and formatted echo", r"^(print|write_utils|utils|open_copy|nml_|lef_zero)"),
    ("threads", r"^(bar|barrier|memsync|fool_the_compiler|ptwrapper|threadsafe)"),
    ("scatter, gather, cube corners", r"^(gather|scatter|fill_cs|send_|recv_|gsl)"),
    ("timers and system", r"^(timer|tim\.|setdir|setrlstk|sigreg|different_multiple|get_periodic|diff_phase|master_cpu|mds)"),
)
# Owner decision at G0 (2026-12-22): parameter reading stays Fortran. These are
# the files that read the namelists PARM01-05, PACKAGES and EEPARMS, plus the
# routine that derives parameters from them.
PARAMETER_READERS = ("model/src/ini_parms.F", "model/src/set_parms.F", "model/src/packages_boot.F",
                     "eesupp/src/eeset_parms.F")
CHURN_TAGS = ("checkpoint67a", "checkpoint68a", "checkpoint69a")
CALL = re.compile(r"\bCALL\s+([A-Z0-9_]+)", re.I)
ROUTINE = re.compile(r"^\s+(SUBROUTINE|(?:[A-Z0-9_*() ]+\s+)?FUNCTION)\s+([A-Z0-9_]+)", re.I | re.M)
INCLUDE = re.compile(r'^#\s*include\s+"([^"]+)"', re.M)
COMMON = re.compile(r"^\s+COMMON\s*/\s*([A-Z0-9_]+)\s*/", re.I | re.M)
MACRO = re.compile(r"\b(_EXCH_[A-Z0-9_]+|_GLOBAL_(?:SUM|MAX)_[A-Z0-9]+|_BARRIER|_BEGIN_MASTER|_END_MASTER)\b")
MACRO_CALL = re.compile(r"^#define\s+(_[A-Z0-9_]+)(?:\([^)]*\))?\s+CALL\s+([A-Z0-9_]+)", re.M)
KINDS = ("RL", "RS", "R4", "R8")
SOURCE_EXTENSIONS = (".F", ".F90", ".c", ".h")


def fail(message):
    print(f"census: {message}", file=sys.stderr)
    sys.exit(2)


def tracked(*paths):
    out = git("ls-files", "-z", "--", *paths)
    if out.returncode:
        fail(f"git ls-files failed: {out.stderr.strip()}")
    return [p for p in out.stdout.split("\0") if p]


def text(rel):
    try:
        return (ROOT / rel).read_text(encoding="latin-1")
    except OSError as error:
        fail(f"cannot read {rel}: {error.strerror}")


def code(rel):
    """Fixed-form Fortran with comment lines (C, c, *, ! in column 1) and blanks removed."""
    return "\n".join(l for l in text(rel).splitlines() if l.strip() and l[0] not in "Cc*!")


def lines(rels):
    return sum(len(text(r).splitlines()) for r in rels)


def count(pattern, rels, flags=re.I):
    """(matches, files with at least one match) over the code of rels."""
    rx = re.compile(pattern, flags)
    hits = [len(rx.findall(code(r))) for r in rels]
    return sum(hits), sum(1 for h in hits if h)


def git(*args):
    return subprocess.run(["git", "-C", str(ROOT), *args], capture_output=True, text=True)


def family(name):
    return next((label for label, pattern in FAMILIES if re.match(pattern, name)), "other")


def ad_list(rel):
    """Source names in an *_ad_diff.list, upper-cased extension (.f -> .F)."""
    names = set()
    for line in text(rel).splitlines():
        line = line.strip()
        if line and not line.startswith("#"):
            names.add(re.sub(r"\.f$", ".F", line))
    return names


TEMPLATE_RULE = re.compile(r"^([A-Za-z0-9_]+\.F):[ \t]*([A-Za-z0-9_]+\.template)[ \t]*$", re.M)
_targets = {}


def expand(rel):
    """Read actual .F targets from the Makefile alongside each template.

    Kinds vary even within eesupp. mnc and regrid use uppercase suffixes
    and mnc also changes the case of the stem.
    """
    directory, name = rel.rsplit("/", 1)
    if directory not in _targets:
        targets = _targets[directory] = {}
        for target, source in TEMPLATE_RULE.findall(text(f"{directory}/Makefile")):
            targets.setdefault(source, []).append(target)
    if name not in _targets[directory]:
        fail(f"{directory}/Makefile has no rule for {name}")
    return _targets[directory][name]


def kinds_of(rel):
    """The type kinds (RL, RS, R4, R8) a template is generated for."""
    stem = pathlib.Path(rel).stem
    return [k for k in KINDS if stem.replace("rx", k.lower()) + ".F" in expand(rel)]


def source_names(port_set):
    """Keep every origin: exposing one allowed name cannot hide a kernel file."""
    for rel in tracked("eesupp", "model", "pkg"):
        if not rel.endswith(SOURCE_EXTENSIONS + (".template",)):
            continue
        if any(c in rel for c in "\t\r\n"):
            fail(f"cannot represent source path in TSV: {rel!r}")
        names = expand(rel) if rel.endswith(".template") else [pathlib.Path(rel).name]
        for name in names:
            yield name, rel, int(rel in port_set)


if not (ROOT / "eesupp/src/main.F").exists() or not (ROOT / "model/src/the_main_loop.F").exists():
    fail(f"{ROOT} does not look like an MITgcm tree")

ee_src = [p for p in tracked("eesupp/src") if p.endswith((".F", ".template", ".c"))]
ee_inc = [p for p in tracked("eesupp/inc") if p.endswith(".h")]
kern_all = [p for p in tracked("model/src", "model/inc", "pkg") if p.endswith(SOURCE_EXTENSIONS)]
kern_f = [p for p in kern_all if p.endswith(".F")]
if len(ee_src) < 50 or len(kern_f) < 1000:
    fail(f"implausibly small scan: eesupp/src={len(ee_src)} kernel .F={len(kern_f)}")

# The name table and sections F/G must classify the exact same tracked files.
ad_model = ad_list("model/src/model_ad_diff.list")
ad_ee = ad_list("eesupp/src/eesupp_ad_diff.list") | ad_list("eesupp/src/exch_ad_diff.list")
drivers = sorted(set(DRIVER_NAMED) | {pathlib.Path(p).name for p in tracked("model/src") if re.match(r"model/src/packages_.*\.F$", p)})
# A template stays Fortran when any file it generates is listed.
stay = [p for p in ee_src if pathlib.Path(p).name in ad_ee
        or (p.endswith(".template") and set(expand(p)) & ad_ee)]
c_src = [p for p in ee_src if p.endswith(".c")]
port = [p for p in ee_src if p not in stay and p not in c_src]
readers = [p for p in PARAMETER_READERS if (ROOT / p).exists()]
if len(readers) != len(PARAMETER_READERS):
    fail("a parameter-reading file named in PARAMETER_READERS is missing")
port_ee = [p for p in port if p not in readers]
port_drivers = ["model/src/" + n for n in drivers if n not in ad_model and "model/src/" + n not in readers]
if args.names:
    for row in sorted(source_names(set(port_ee + port_drivers))):
        print(*row, sep="\t")
    sys.exit(0)

# ── A. execution environment inventory ─────────────────────────
print("== A. eesupp inventory")
ext = collections.Counter(pathlib.Path(p).suffix for p in ee_src)
generated = [n for p in ee_src if p.endswith(".template") for n in expand(p)]
print(f"eesupp/src: files={len(ee_src)} lines={lines(ee_src)} by_ext={dict(sorted(ext.items()))}")
per_template = collections.Counter(len(expand(p)) for p in ee_src if p.endswith(".template"))
print(f"eesupp/src: templates={ext['.template']} generating {len(generated)} sources; "
      f"templates by number of kinds generated: {dict(sorted(per_template.items()))}")
print(f"eesupp/src: Fortran sources after template expansion={ext['.F'] + len(generated)}")
print(f"eesupp/inc: files={len(ee_inc)} lines={lines(ee_inc)}")
by_family = collections.defaultdict(list)
for p in ee_src:
    by_family[family(pathlib.Path(p).name)].append(p)
for label, rels in sorted(by_family.items(), key=lambda kv: -lines(kv[1])):
    names = " (" + ", ".join(pathlib.Path(r).name for r in rels) + ")" if label == "other" else ""
    print(f"  {label:30s} files={len(rels):3d} lines={lines(rels):5d}{names}")

# ── B. the seam: eesupp routines referenced from model/ and pkg/ ──
subs, funcs = {}, {}
for p in ee_src:
    if p.endswith(".c"):
        continue
    for kind, name in ROUTINE.findall(code(p)):
        name = name.upper()
        is_typed = p.endswith(".template") and "RX" in name
        variants = [name.replace("RX", k) for k in kinds_of(p)] if is_typed else [name]
        for v in variants:
            (subs if kind.upper() == "SUBROUTINE" else funcs)[v] = p
call_sites, callers = collections.Counter(), collections.defaultdict(set)
func_rx = {n: re.compile(r"\b%s\s*\(" % n, re.I) for n in funcs}
func_sites = collections.Counter()
macros = collections.Counter()
for p in kern_all:
    body = code(p)
    for name in CALL.findall(body):
        name = name.upper()
        if name in subs:
            call_sites[name] += 1
            callers[name].add(p)
    for name, rx in func_rx.items():
        n = len(rx.findall(body))
        if n:
            func_sites[name] += n
            callers[name].add(p)
    macros.update(MACRO.findall(body))
if sum(call_sites.values()) == 0:
    fail("no call from model/ or pkg/ into eesupp found: the call scan is broken")
# A macro may have one definition per CPP branch: every target counts.
macro_targets = collections.defaultdict(set)
for macro, target in MACRO_CALL.findall(text("eesupp/inc/CPP_EEMACROS.h")):
    macro_targets[macro].add(target.upper())
if not macro_targets:
    fail("no call-expanding macro found in eesupp/inc/CPP_EEMACROS.h: the macro scan is broken")
via_macro = {t for m in macros for t in macro_targets.get(m, ()) if t in subs}
only_macro = sorted(via_macro - set(call_sites))
print("== B. seam between kernels (model/, pkg/) and eesupp")
print(f"routines defined in eesupp/src: subroutines={len(subs)} functions={len(funcs)} total={len(subs) + len(funcs)}")
print(f"referenced from kernels: subroutines by CALL={len(call_sites)} functions={len(func_sites)} "
      f"subroutines only through a macro={len(only_macro)} ({', '.join(only_macro) or 'none'}) "
      f"total={len(call_sites) + len(func_sites) + len(only_macro)}")
print(f"CALL sites={sum(call_sites.values())} function references={sum(func_sites.values())} "
      f"kernel files touching the seam={len(set().union(*callers.values()))}")
print("top subroutines:", ", ".join(f"{n}={c}" for n, c in call_sites.most_common(12)))
print("functions:", ", ".join(f"{n}={c}" for n, c in func_sites.most_common(8)))
print(f"CPP macro uses expanding to eesupp calls or directives: {sum(macros.values())};",
      ", ".join(f"{n}={c}" for n, c in macros.most_common(8)))

# ── C. shared state: headers and COMMON blocks ─────────────────
print("== C. shared state")
ee_headers = {pathlib.Path(p).name for p in ee_inc}
inc_use = collections.Counter(h for p in kern_all for h in set(INCLUDE.findall(text(p))) if h in ee_headers)
print("kernel files including an eesupp header:", ", ".join(f"{h}={c}" for h, c in inc_use.most_common(6)))
for label, rels in (("eesupp/inc", ee_inc), ("model/inc", [p for p in tracked("model/inc") if p.endswith(".h")])):
    blocks = {c.upper() for p in rels for c in COMMON.findall(code(p))}
    print(f"COMMON blocks declared in {label}: {len(blocks)}")

# ── D. dependence on the Fortran runtime (units, formatted I/O, namelists) ──
print("== D. Fortran runtime dependence in kernels (%d .F files)" % len(kern_f))
for label, pattern, flags in (
    ("WRITE(msgBuf,...) internal formatted writes", r"\bWRITE\s*\(\s*msgBuf", re.I),
    ("WRITE to standardMessageUnit/errorMessageUnit", r"\bWRITE\s*\(\s*(?:UNIT\s*=\s*)?(?:standardMessageUnit|errorMessageUnit)", re.I),
    ("WRITE(*,..), WRITE(6,..) or PRINT *", r"\bWRITE\s*\(\s*(?:\*|6)\s*,|^\s+PRINT\s*\*", re.I | re.M),
    ("NAMELIST declarations", r"^\s+NAMELIST\s*/", re.I | re.M),
):
    n, nf = count(pattern, kern_f, flags)
    print(f"{label}: sites={n} files={nf}")
driver_nml = ["model/src/ini_parms.F", "model/src/packages_boot.F", "eesupp/src/eeset_parms.F"]
for p in driver_nml:
    joined = []
    for l in (l for l in code(p).splitlines() if not l.startswith("#")):
        if len(l) > 5 and l[5] not in " 0" and joined:
            joined[-1] += l[6:]
        else:
            joined.append(l)
    groups = [(m.group(1), len([v for v in m.group(2).split(",") if v.strip()]))
              for m in (re.match(r"\s+NAMELIST\s*/\s*(\w+)\s*/(.*)", l, re.I) for l in joined) if m]
    print(f"namelists read by {p}:", ", ".join(f"{g}={n} vars" for g, n in groups))

# ── E. parallel machinery ──────────────────────────────────────
print("== E. parallel machinery")
ee_f = [p for p in ee_src if not p.endswith(".c")]
n, nf = count(r"\bMPI_[A-Z_]+\s*\(", ee_f)
print(f"MPI call sites in eesupp/src: sites={n} files={nf} of {len(ee_f)}")
mpi_kern = collections.Counter(p.split("/")[1] for p in kern_f if p.startswith("pkg/") and re.search(r"\bMPI_[A-Z_]+\s*\(", code(p), re.I))
print(f"kernel files calling MPI directly: model/src={count(r'MPI_[A-Z_]+ *[(]', [p for p in kern_f if p.startswith('model/')])[1]} "
      f"pkg={sum(mpi_kern.values())} ({', '.join(f'{k}={v}' for k, v in sorted(mpi_kern.items()))})")
print("C sources already in eesupp/src:", ", ".join(sorted(pathlib.Path(p).name for p in ee_src if p.endswith(".c"))))

# ── F. automatic differentiation ───────────────────────────────
print("== F. automatic differentiation")
toplevel = sorted(set(re.findall(r"-toplevel\s+'([a-z_]+)'", text("tools/adjoint_options/adjoint_default"))))
print("TAF top-level routine (tools/adjoint_options/adjoint_default):", ", ".join(toplevel))
print(f"sources handed to the AD tool: model/src={len(ad_model)} eesupp/src={len(ad_ee)}")
flow_text = text("eesupp/src/eesupp.flow")
print(f"eesupp routines described to TAF by flow directives (eesupp/src/eesupp.flow): "
      f"{len(set(re.findall(r'SUBROUTINE +([A-Za-z0-9_]+)', flow_text)))} routines, {len(re.findall(r'^CADJ', flow_text, re.M))} directives")
print("hand-written adjoints of eesupp routines:",
      ", ".join(sorted(p for p in tracked("pkg/autodiff", "eesupp/src") if re.search(r"(global_(sum|max)[a-z_]*_ad\.F|_ad\.template)$", p))))

# ── G. driver candidates and the AD test ───────────────────────
print("== G. driver candidates in model/src (AD = listed in model_ad_diff.list)")
where = {}
kern_templates = [p for p in tracked("model/src", "pkg") if p.endswith(".template")]
for p in kern_f + kern_templates + [p for p in ee_src if not p.endswith(".c")]:
    for _, name in ROUTINE.findall(code(p)):
        where.setdefault(name.upper().replace("RX", "RL") if p.endswith(".template") else name.upper(), p)
tot = {True: [0, 0], False: [0, 0]}
for name in drivers:
    rel = "model/src/" + name
    body, raw = code(rel), text(rel)
    callees = {c.upper() for c in CALL.findall(body)}
    split = collections.Counter((where.get(c, "?/").split("/")[0]) for c in callees)
    in_ad = name in ad_model
    n = len(raw.splitlines())
    tot[in_ad][0] += 1
    tot[in_ad][1] += n
    print(f"  {name:28s} lines={n:5d} callees={len(callees):3d} (model={split['model']:2d} pkg={split['pkg']:2d} eesupp={split['eesupp']:2d}) "
          f"cpp_ifs={len(re.findall(r'^# *if', raw, re.M)):3d} CADJ={len(re.findall(r'^CADJ', raw, re.M)):3d} AD={'yes' if in_ad else 'no'}")
print(f"driver candidates: {len(drivers)} files, {tot[True][1] + tot[False][1]} lines; "
      f"in the AD list: {tot[True][0]} files, {tot[True][1]} lines; not in it: {tot[False][0]} files, {tot[False][1]} lines")
ee_names = {pathlib.Path(p).name for p in ee_src if p.endswith(".F")} | set(generated)
ee_ad = sorted(ee_names & ad_ee)
missing = sorted(ad_ee - ee_names)
ee_ad_lines = 0
for name in ee_ad:
    src = "eesupp/src/" + name
    if not (ROOT / src).exists():
        src = next(p for p in ee_src if p.endswith(".template") and name in expand(p))
    ee_ad_lines += len(text(src).splitlines())
print(f"eesupp sources in an AD list: {len(ee_ad)} of {len(ee_names)} ({ee_ad_lines} lines, each template counted per generated file); "
      f"AD-list names with no eesupp source: {len(missing)} {missing}")
print(f"eesupp/src tracked sources: in an AD list={len(stay)} files, {lines(stay)} lines; already C={len(c_src)} files, "
      f"{lines(c_src)} lines; port candidates={len(port)} files, {lines(port)} lines")
print(f"parameter readers kept Fortran by owner decision: {len(readers)} files, {lines(readers)} lines")
print(f"port set after both rules: eesupp/src={len(port_ee)} files, {lines(port_ee)} lines; "
      f"model/src drivers={len(port_drivers)} files, {lines(port_drivers)} lines; "
      f"total={len(port_ee) + len(port_drivers)} files, {lines(port_ee) + lines(port_drivers)} lines")
port_family = collections.defaultdict(list)
for p in port_ee:
    port_family[family(pathlib.Path(p).name)].append(p)
print("port set by family:", ", ".join(f"{label}={len(rels)} files/{lines(rels)} lines"
                                         for label, rels in sorted(port_family.items(), key=lambda kv: -lines(kv[1]))))
print("port set, drivers:", ", ".join(pathlib.Path(p).name for p in port_drivers))

# ── H. experiments ─────────────────────────────────────────────
print("== H. experiments under verification/")
exp_files = tracked("verification")
exps = sorted({p.split("/")[1] for p in exp_files if p.count("/") >= 2})
subdirs = collections.defaultdict(set)
for p in exp_files:
    parts = p.split("/")
    if len(parts) >= 4:
        subdirs[parts[1]].add(parts[2])
stats = collections.Counter()
secondary = 0
for e in exps:
    s = subdirs[e]
    stats["forward (code/ and input/)"] += "code" in s and "input" in s
    stats["TAF adjoint (code_ad/)"] += "code_ad" in s
    stats["Tapenade adjoint (code_tap/)"] += "code_tap" in s
    stats["MPI size header (code/SIZE.h_mpi)"] += (ROOT / "verification" / e / "code/SIZE.h_mpi").exists()
    stats["multi-thread input (input/eedata.mth)"] += (ROOT / "verification" / e / "input/eedata.mth").exists()
    conf = ROOT / "verification" / e / "code/packages.conf"
    pk = conf.read_text(encoding="latin-1") if conf.exists() else ""
    stats["compiles exch2"] += bool(re.search(r"^\s*exch2\b", pk, re.M))
    stats["compiles mnc"] += bool(re.search(r"^\s*mnc\b", pk, re.M))
    secondary += len([d for d in s if d.startswith("input.")])
print(f"experiment directories: {len(exps)}")
for k, v in stats.items():
    print(f"  {k}: {v}")
print(f"  secondary forward input sets (input.*): {secondary}")
exp_file_set = set(exp_files)


def effective(exp, inp, name):
    """Namelist file NAME as input set INP of EXP sees it, '#' comment lines removed:
    a secondary input set takes every file it lacks from the primary one."""
    for d in (inp, "input"):
        rel = f"verification/{exp}/{d}/{name}"
        if rel in exp_file_set:
            return "\n".join(l for l in text(rel).splitlines() if not l.lstrip().startswith("#"))
    return ""


def namelist_flag(body, name, default):
    found = re.findall(rf"^\s*{name}\s*=\s*\.(TRUE|FALSE)\.", body, re.I | re.M)
    return found[-1].upper() == "TRUE" if found else default


mnc_sets = mnc_outdir = mnc_monitor_only = 0
for e in exps:
    s = subdirs[e]
    if not ("code" in s and "input" in s):
        continue
    for inp in ["input"] + sorted(d for d in s if d.startswith("input.")):
        if not namelist_flag(effective(e, inp, "data.pkg"), "useMNC", False):
            continue
        body = effective(e, inp, "data.mnc")
        exclusive = not namelist_flag(body, "outputTypesInclusive", False)
        mnc_sets += 1
        mnc_outdir += namelist_flag(body, "mnc_use_outdir", False)
        mnc_monitor_only += namelist_flag(body, "monitor_mnc", True) and exclusive
print(f"  forward input sets switching MNC on at run time (effective data.pkg): {mnc_sets}")
print(f"    writing NetCDF into an output subdirectory: {mnc_outdir}")
print(f"    writing monitor statistics to NetCDF only (no %MON lines): {mnc_monitor_only}")
shadow = collections.Counter()
ee_all = ee_names | {pathlib.Path(p).name for p in ee_inc}
for p in exp_files:
    parts = p.split("/")
    if len(parts) == 4 and parts[2].startswith("code"):
        if parts[3] in ee_all:
            shadow["eesupp:" + parts[3]] += 1
        elif parts[3] in drivers:
            shadow["driver:" + parts[3]] += 1
print("  experiment code dirs overriding an eesupp or driver file:",
      ", ".join(f"{k}={v}" for k, v in sorted(shadow.items(), key=lambda kv: (-kv[1], kv[0]))) or "none")

# ── I. build machinery ─────────────────────────────────────────
print("== I. tools/genmake2")
gm = text("tools/genmake2")
print(f"mentions of C++ (c++, CXX, .cpp, .cc): {len(re.findall(r'c[+][+]|CXX|[.]cpp|[.]cc[^a-z]', gm, re.I))}")
print("source discovery:", re.search(r"sfiles=`\( cd \$d; echo ([^`]*) \)`", gm).group(1), "and *.F90")
print(f"options that exclude a source file: {len(re.findall(r'^ +-(exclude|skip)[a-z]*', gm, re.M))}")
print("eesupp templates expanded when genmake2 runs:", "yes" if re.search(r'cd \$ROOTDIR"/eesupp/src/" && \$MAKE', gm) else "no",
      f"(tracked generated exch_xy_r*.F: {len([p for p in tracked('eesupp/src') if re.search(r'exch_xy_r[ls48][.]F$', p)])})")

# ── J. outbound edges: what eesupp/src calls outside itself ────
print("== J. outbound calls from eesupp/src into model/ and pkg/")
outbound = collections.defaultdict(set)
for p in ee_f:
    for name in CALL.findall(code(p)):
        name = name.upper().replace("RX", "RL") if p.endswith(".template") else name.upper()
        target = where.get(name, "")
        if target.startswith(("model/", "pkg/")):
            outbound[(target.rsplit("/", 1)[0], name)].add(pathlib.Path(p).name)
by_tree = collections.defaultdict(list)
for (tree, name), sources in sorted(outbound.items()):
    by_tree[tree].append(f"{name} <- {', '.join(sorted(sources))}")
for tree, items in sorted(by_tree.items()):
    print(f"  {tree}: {len(items)} routines: {'; '.join(items)}")
print(f"kernel routines called from eesupp/src: {len(outbound)} (a template routine counted once, as its RL variant)")

# ── K. upstream churn: what an upstream sync will ask to be re-ported ──
print("== K. upstream commits touching the slice, up to the oracle pin")
pin = subprocess.run([sys.executable, str(ROOT / "scripts/guards/constraint.py"), "--file", str(ROOT / "constraints.yaml"),
                      "refactor_contract.oracle.pin"], capture_output=True, text=True).stdout.strip()
slices = (
    ("all files", []),
    ("port set in eesupp/src", port_ee),
    ("port set in model/src", port_drivers),
    ("eesupp/inc", ["eesupp/inc"]),
    ("kept Fortran (AD lists, parameter readers)", stay + readers + ["model/src/" + n for n in drivers if n in ad_model]),
)
for tag in CHURN_TAGS:
    date = git("log", "-1", "--format=%cs", tag)
    if not pin or date.returncode != 0:
        print(f"  {tag}: unavailable (tag or pin missing in this clone)")
        continue
    counts = ", ".join(f"{label}={git('rev-list', '--count', f'{tag}..{pin}', '--', *paths).stdout.strip()}"
                       for label, paths in slices)
    print(f"  since {tag} ({date.stdout.strip()}): {counts}")
