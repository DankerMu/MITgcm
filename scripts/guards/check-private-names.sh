#!/usr/bin/env bash
# private-names: no file on its way into this public fork holds a name of the
# verification cluster, in its content or in its path.
#
#   check-private-names.sh              staged files, as staged (pre-commit)
#   check-private-names.sh --since-pin  files added or changed since the oracle
#                                       pin plus untracked files, as on disk
#
# The names come from the untracked file scripts/oracle/hpc.sh records them in;
# its header describes the format. When the current working tree has neither that
# file nor the connection settings, those of the main working tree are used; when
# neither tree has them (CI), there are 0 names and the guard passes.
#
# A name counts when it is not part of a longer word: next to an end of the name
# that is an ASCII letter or digit there is no other one. Names can be short, and
# a plain substring match would hit commit hashes.
#
# Only python3 reads the names. Nothing printed holds one, nor a matching line.
set +x # $ROOT may hold the user name, and `bash -x` would print it
set -u
. "$(dirname "$0")/lib.sh"
need_tool private-names python3 "install Python 3"

# setting <dotted.path> — constraint, without its message, which quotes $ROOT.
setting() {
  constraint "$1" 2> /dev/null || {
    echo "private-names: cannot read $1 from constraints.yaml" >&2
    return 2
  }
}

env_file=$(setting private_names.settings_file) || exit 2
names_file=$(setting private_names.names_file) || exit 2
case "$#:${1:-}" in
  0:) pin="" ;;
  1:--since-pin)
    pin=$(setting refactor_contract.oracle.pin) || exit 2
    if ! git -C "$ROOT" cat-file -e "$pin^{commit}" 2> /dev/null; then
      echo "private-names: oracle pin \"$pin\" is not in this clone — fetch full history (git fetch --unshallow)" >&2
      exit 2
    fi
    ;;
  *)
    echo "usage: check-private-names.sh [--since-pin]" >&2
    exit 2
    ;;
esac

python3 - "$ROOT" "$env_file" "$names_file" "$pin" <<'PY'
import os, re, subprocess, sys

root, env_file, names_file, pin = map(os.fsencode, sys.argv[1:])
LABEL = {b"alias": b"<cluster-host>", b"host": b"<cluster-host>", b"user": b"<cluster-user>",
         b"dir": b"<cluster-dir>", b"node": b"<cluster-node>"}
CONNECT = b"connect to the cluster once from that working tree (for example `make compare-result`)"


def stop(status, *lines):
    sys.stderr.buffer.write(b"".join(line + b"\n" for line in lines))
    sys.exit(status)


def git(*args):
    return subprocess.run([b"git", *args], cwd=root, check=True,
                          stdout=subprocess.PIPE, stderr=subprocess.DEVNULL).stdout


def load_names():
    """The recorded names, value -> placeholder; empty when no tree has either file."""
    common = os.path.join(root, git("rev-parse", "--git-common-dir").rstrip(b"\n"))
    for tree, where in (root, b"this working tree"), (os.path.dirname(common), b"the main working tree"):
        if os.path.lexists(os.path.join(tree, names_file)):
            break
        if os.path.lexists(os.path.join(tree, env_file)):
            stop(2, b"private-names: %s has %s but no %s, so the real names are unknown" % (where, env_file, names_file),
                 b"  fix: " + CONNECT)
    else:
        return {}
    names, problems, has_user = {}, [], False
    with open(os.path.join(tree, names_file), "rb") as handle:
        lines = handle.read().split(b"\n")
    if lines[-1] == b"":
        lines.pop()
    for number, line in enumerate(lines, 1):
        kind, _, value = line.partition(b" ")
        # Surrounding white space, a CR for one, would make the name match nothing.
        if kind not in LABEL or not value or value != value.strip():
            problems.append(b"  line %d: not \"<kind> <value>\"" % number)
        elif b"$" in value:
            problems.append(b"  line %d: the value holds an unexpanded variable" % number)
        else:
            names.setdefault(value, LABEL[kind])
            has_user = has_user or kind == b"user"
    if not has_user:
        problems.append(b"  no usable \"user\" line")
    if problems:
        stop(2, b"private-names: %s in %s is incomplete:" % (names_file, where), *problems,
             b"  fix: delete the lines named above, if any, then " + CONNECT)
    return names


def on_disk(path):
    """What git would store: a link's target, nothing for a nested repository."""
    full = os.path.join(root, path)
    if os.path.islink(full):
        return os.readlink(full)
    if os.path.isdir(full):
        return b""
    with open(full, "rb") as handle:
        return handle.read()


def files():
    """(path, content) of every file to check."""
    # --no-renames lists a renamed or copied file as added, with one path. T is a
    # file turned into a link, whose target is content too.
    raw = git("diff", "--raw", "-z", "--no-abbrev", "--no-renames", "--diff-filter=AMT",
              pin or "--cached", "--").split(b"\0")
    for meta, path in zip(raw[::2], raw[1::2]):
        _, mode, _, blob, _ = meta.split()
        if pin:
            yield path, on_disk(path)
        else:
            yield path, b"" if mode == b"160000" else git("cat-file", "blob", blob) # 160000: submodule
    if pin:
        for path in git("ls-files", "-z", "--others", "--exclude-standard").split(b"\0")[:-1]:
            yield path, on_disk(path)


def whole(name):
    """Regular expression for NAME where it is not part of a longer word."""
    word = rb"[0-9A-Za-z]"
    before = rb"(?<!%s)" % word if re.match(word, name[:1]) else b""
    after = rb"(?!%s)" % word if re.match(word, name[-1:]) else b""
    return before + re.escape(name) + after


def main():
    names = load_names()
    if not names:
        print(f"private-names: 0 names to look for (no {os.fsdecode(env_file)}, no {os.fsdecode(names_file)}).")
        return
    longest_first = sorted(names, key=len, reverse=True)
    held = re.compile(b"|".join(map(whole, longest_first)))
    # Printed paths lose every occurrence, inside a longer word too.
    printed = re.compile(b"|".join(map(re.escape, longest_first)))
    count, violations = 0, []
    for path, content in files():
        count += 1
        shown = b"  " + printed.sub(lambda found: names[found.group()], path)
        if held.search(path):
            violations.append(shown + b"  the path itself holds a name")
        violations += [b"%s:%d" % (shown, number)
                       for number, line in enumerate(content.split(b"\n"), 1) if held.search(line)]
    if violations:
        stop(1, b"private-names: cluster names in files on their way into this public fork:", *violations,
             b"  fix: write <cluster-host>, <cluster-user>, <cluster-dir> or <cluster-node> in place of the name.")
    print(f"private-names: {count} files checked for {len(names)} names, none found.")


try:
    main()
except Exception as error: # its message may quote a path, and exit status 1 would mean a violation
    stop(2, b"private-names: could not check the files (%s)" % type(error).__name__.encode())
PY
