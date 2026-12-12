#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Vorssaint

"""Keep the incremental test build honest about what it compiled.

The Swift driver decides what to recompile from modification times, so a file
whose content changes while its mtime stays (a restored backup, `cp -p`, a
checkout tool preserving times) would keep its old object and still link.
Before each build `prepare` compares every input with the snapshot the last
build compiled; an equal mtime over different content, other compiler settings,
or a build that never finished, discard the incremental objects instead of
trusting them. `finish` marks the snapshot done only when the compiler
succeeded and no input moved while it ran; any other ending leaves it pending,
so the next build discards those objects. Inputs that changed during the build
also get a fresh mtime.

    build_inputs.py prepare MANIFEST OBJECT_DIR CONFIG FILE...   prints digest
    build_inputs.py finish  MANIFEST COMPILER_STATUS OTHER_INPUTS_MOVED FILE...
                                                                 exit 3: changed
    build_inputs.py digest  FILE...                              prints digest
"""
from pathlib import Path
import hashlib
import os
import shutil
import sys

CHANGED_DURING_BUILD = 3


def snapshot(files):
    entries = {}
    for name in files:
        data = Path(name).read_bytes()
        entries[name] = (os.stat(name).st_mtime_ns, hashlib.sha256(data).hexdigest())
    return entries


def digest(entries):
    lines = "".join(f"{name}\t{sha}\n" for name, (_, sha) in sorted(entries.items()))
    return hashlib.sha256(lines.encode()).hexdigest()


def read_manifest(path):
    try:
        lines = Path(path).read_text().splitlines()
    except FileNotFoundError:
        return None
    if len(lines) < 2 or not lines[0].startswith("config ") or not lines[1].startswith("state "):
        return None
    entries = {}
    for line in lines[2:]:
        mtime, sha, name = line.split("\t", 2)
        entries[name] = (int(mtime), sha)
    return lines[0][7:], lines[1][6:], entries


def write_manifest(path, config, state, entries):
    body = f"config {config}\nstate {state}\n" + "".join(
        f"{mtime}\t{sha}\t{name}\n" for name, (mtime, sha) in sorted(entries.items()))
    temporary = Path(f"{path}.tmp")
    temporary.write_text(body)
    temporary.replace(path)


def has_objects(object_dir):
    return any(p.suffix in (".o", ".swiftdeps", ".priors") for p in Path(object_dir).glob("*"))


def prepare(manifest, object_dir, config, files):
    current = snapshot(files)
    previous = read_manifest(manifest)
    reason = None
    if has_objects(object_dir):
        if previous is None:
            reason = "no record of what they were compiled from"
        elif previous[1] != "done":
            reason = "the build that produced them failed or did not finish"
        elif previous[0] != config:
            reason = "compiler, SDK, flags or module headers changed"
        else:
            stale = [name for name, (mtime, sha) in current.items()
                     if name in previous[2] and previous[2][name][0] == mtime
                     and previous[2][name][1] != sha]
            if stale:
                reason = f"content changed under an unchanged mtime ({', '.join(stale[:3])})"
    if reason:
        print(f"▸ Discarding incremental test objects: {reason}", file=sys.stderr)
        shutil.rmtree(object_dir)
        Path(object_dir).mkdir(parents=True)
    write_manifest(manifest, config, "pending", current)
    print(digest(current))


def finish(manifest, compiler_status, other_inputs_moved, files):
    recorded = read_manifest(manifest)
    if recorded is None:
        print("✗ test build record is missing", file=sys.stderr)
        return CHANGED_DURING_BUILD
    config, state, before = recorded
    if state != "pending":
        print("✗ test build record was not opened by prepare", file=sys.stderr)
        return CHANGED_DURING_BUILD
    after = snapshot(files)
    changed = sorted(set(before) ^ set(after)
                     | {name for name in before.keys() & after.keys() if before[name] != after[name]})
    for name in changed:
        # The compiler may have recorded either version. A fresh mtime makes
        # the next build recompile it whatever was recorded.
        if Path(name).exists():
            os.utime(name)
    if compiler_status == 0 and not other_inputs_moved and not changed:
        write_manifest(manifest, config, "done", before)
    if changed:
        print(f"✗ Inputs changed while the test runner compiled: {', '.join(changed[:5])}", file=sys.stderr)
        return CHANGED_DURING_BUILD
    return 0


def main(argv):
    command = argv[1]
    if command == "prepare":
        prepare(argv[2], argv[3], argv[4], argv[5:])
        return 0
    if command == "finish":
        return finish(argv[2], int(argv[3]), argv[4] != "0", argv[5:])
    if command == "digest":
        print(digest(snapshot(argv[2:])))
        return 0
    print(f"unknown command {command}", file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv))
