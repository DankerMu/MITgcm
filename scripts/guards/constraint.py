#!/usr/bin/env python3
"""constraint.py — read one value from constraints.yaml (stdlib only).

usage: constraint.py [--file PATH] <dotted.path>

Prints a scalar, or one list item per line. Exits 2 when the path is missing or
is not a scalar/list of scalars: a guard that cannot read its threshold must
fail, never fall back to a default.

Parses the YAML subset constraints.yaml keeps to: maps by indentation, block
lists of scalars or maps, inline lists, quoted or bare scalars, comments.
"""
import re
import sys

KEY_RE = re.compile(r"^([A-Za-z0-9_.-]+):(?:\s+(.*))?$")


def strip_comment(text):
    """Drop a trailing `# comment` that sits outside quotes."""
    quote = None
    for i, ch in enumerate(text):
        if quote:
            if ch == quote:
                quote = None
        elif ch in "\"'":
            quote = ch
        elif ch == "#" and (i == 0 or text[i - 1].isspace()):
            return text[:i].rstrip()
    return text.rstrip()


def split_inline(body):
    """Split the inside of `[a, "b, c"]` on commas outside quotes."""
    items, current, quote = [], "", None
    for ch in body:
        if quote:
            current += ch
            if ch == quote:
                quote = None
        elif ch in "\"'":
            quote = ch
            current += ch
        elif ch == ",":
            items.append(current)
            current = ""
        else:
            current += ch
    if current.strip():
        items.append(current)
    return [scalar(item) for item in items]


def scalar(text):
    text = text.strip()
    if text.startswith("[") and text.endswith("]"):
        return split_inline(text[1:-1])
    if len(text) >= 2 and text[0] == text[-1] and text[0] in "\"'":
        return text[1:-1]
    return text


def logical_lines(raw):
    lines = []
    for number, line in enumerate(raw.splitlines(), 1):
        content = strip_comment(line)
        if not content.strip():
            continue
        if "\t" in line[: len(line) - len(line.lstrip())]:
            raise ValueError(f"line {number}: tab indentation is not supported")
        lines.append((len(content) - len(content.lstrip()), content.strip(), number))
    return lines


def parse_block(lines, index, indent):
    """Parse the block whose first line is lines[index] at `indent`."""
    if lines[index][1].startswith("- "):
        return parse_list(lines, index, indent)
    return parse_map(lines, index, indent)


def parse_value(lines, index, indent, rest):
    """Value of a `key:` line: inline `rest`, or the deeper block that follows."""
    if rest is not None and rest != "":
        return scalar(rest), index
    if index < len(lines) and lines[index][0] > indent:
        return parse_block(lines, index, lines[index][0])
    return "", index


def parse_map(lines, index, indent):
    result = {}
    while index < len(lines) and lines[index][0] == indent:
        _, content, number = lines[index]
        match = KEY_RE.match(content)
        if not match:
            raise ValueError(f"line {number}: expected `key: value`, got {content!r}")
        result[match.group(1)], index = parse_value(lines, index + 1, indent, match.group(2))
    return result, index


def parse_list(lines, index, indent):
    result = []
    while index < len(lines) and lines[index][0] == indent and lines[index][1].startswith("- "):
        _, content, _ = lines[index]
        item = content[2:].strip()
        match = KEY_RE.match(item)
        if match and not item.startswith(("'", '"', "[")):
            # `- key: value` opens a map whose further keys sit at indent + 2.
            entry = {}
            entry[match.group(1)], index = parse_value(lines, index + 1, indent + 2, match.group(2))
            if index < len(lines) and lines[index][0] == indent + 2:
                more, index = parse_map(lines, index, indent + 2)
                entry.update(more)
            result.append(entry)
        else:
            result.append(scalar(item))
            index += 1
    return result, index


def load(path):
    with open(path, encoding="utf-8") as handle:
        lines = logical_lines(handle.read())
    if not lines:
        return {}
    data, index = parse_map(lines, 0, 0)
    if index != len(lines):
        raise ValueError(f"line {lines[index][2]}: unexpected indentation")
    return data


def lookup(data, dotted):
    node = data
    for part in dotted.split("."):
        if isinstance(node, dict) and part in node:
            node = node[part]
        else:
            raise KeyError(dotted)
    return node


def main(argv):
    path = "constraints.yaml"
    args = argv[1:]
    if len(args) >= 2 and args[0] == "--file":
        path, args = args[1], args[2:]
    if len(args) != 1:
        print("usage: constraint.py [--file PATH] <dotted.path>", file=sys.stderr)
        return 2
    try:
        value = lookup(load(path), args[0])
    except KeyError:
        print(f'constraint: path not found in {path}: "{args[0]}"', file=sys.stderr)
        return 2
    except (OSError, ValueError) as error:
        print(f"constraint: cannot read {path}: {error}", file=sys.stderr)
        return 2
    if isinstance(value, list) and all(isinstance(item, str) for item in value):
        for item in value:
            print(item)
        return 0
    if isinstance(value, str):
        print(value)
        return 0
    print(f'constraint: "{args[0]}" is not a scalar or a list of scalars', file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv))
