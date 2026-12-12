#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Vorssaint

"""Fixture tests for build_inputs.py: when incremental test objects are trusted.

Runs in a temporary directory, without a compiler: an object file stands in
for the incremental state, and each case checks whether `prepare` keeps or
discards it after the build that `finish` recorded.
"""
from pathlib import Path
import contextlib
import importlib.util
import io
import os
import sys
import tempfile
import unittest

sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location("build_inputs", Path(__file__).with_name("build_inputs.py"))
build_inputs = importlib.util.module_from_spec(spec)
spec.loader.exec_module(build_inputs)


class BuildInputsTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        os.chdir(self.temporary.name)
        Path("obj").mkdir()
        Path("a.swift").write_text("a\n")
        self.files = ["a.swift"]

    def prepare(self, config="c1"):
        Path("obj/a.o").write_text("object")
        with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
            build_inputs.prepare("m", "obj", config, self.files)
        return Path("obj/a.o").exists()

    def finish(self, compiler_status=0, other_inputs_moved=False):
        with contextlib.redirect_stderr(io.StringIO()):
            return build_inputs.finish("m", compiler_status, other_inputs_moved, self.files)

    def state(self):
        return build_inputs.read_manifest("m")[1]

    def finished_build(self):
        self.prepare()
        self.assertEqual(self.finish(), 0)
        self.assertEqual(self.state(), "done")

    def test_objects_without_a_record_are_discarded(self):
        self.assertFalse(self.prepare())

    def test_finished_build_keeps_objects(self):
        self.finished_build()
        self.assertTrue(self.prepare())

    def test_normal_edit_keeps_objects(self):
        self.finished_build()
        Path("a.swift").write_text("b\n")
        os.utime("a.swift", ns=(1, os.stat("a.swift").st_mtime_ns + 1_000_000))
        self.assertTrue(self.prepare())

    def test_content_change_under_same_mtime_discards(self):
        self.finished_build()
        mtime = os.stat("a.swift").st_mtime_ns
        Path("a.swift").write_text("b\n")
        os.utime("a.swift", ns=(mtime, mtime))
        self.assertFalse(self.prepare())

    def test_config_change_discards(self):
        self.finished_build()
        self.assertFalse(self.prepare(config="c2"))

    def test_interrupted_build_discards(self):
        self.prepare()
        self.assertEqual(self.state(), "pending")
        self.assertFalse(self.prepare())

    def test_failed_compiler_stays_pending_and_discards(self):
        self.prepare()
        self.assertEqual(self.finish(compiler_status=1), 0)
        self.assertEqual(self.state(), "pending")
        self.assertFalse(self.prepare())

    def test_other_inputs_moving_stays_pending(self):
        self.prepare()
        self.assertEqual(self.finish(other_inputs_moved=True), 0)
        self.assertEqual(self.state(), "pending")
        self.assertFalse(self.prepare())

    def test_compiled_input_changing_during_build_fails_and_refreshes_mtime(self):
        self.prepare()
        mtime = os.stat("a.swift").st_mtime_ns
        Path("a.swift").write_text("b\n")
        os.utime("a.swift", ns=(mtime, mtime))
        self.assertEqual(self.finish(), build_inputs.CHANGED_DURING_BUILD)
        self.assertEqual(self.state(), "pending")
        self.assertNotEqual(os.stat("a.swift").st_mtime_ns, mtime)

    def test_finish_without_prepare_fails(self):
        self.finished_build()
        self.assertEqual(self.finish(), build_inputs.CHANGED_DURING_BUILD)

    def test_digest_follows_content_and_file_set(self):
        first = build_inputs.digest(build_inputs.snapshot(self.files))
        Path("b.swift").write_text("b\n")
        self.assertNotEqual(build_inputs.digest(build_inputs.snapshot(self.files + ["b.swift"])), first)
        Path("a.swift").write_text("changed\n")
        self.assertNotEqual(build_inputs.digest(build_inputs.snapshot(self.files)), first)


if __name__ == "__main__":
    unittest.main()
