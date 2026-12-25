import contextlib
import io
import json
import os
import sys
import tempfile
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import changelog_build as cb

RELEASES = [
    {"version": "1.35.54", "build": 97},
    {"version": "1.35.53", "build": 96},
    {"version": "1.35.52"},
]


class VerdictTest(unittest.TestCase):
    def ok(self, version, build, stores):
        return cb.verdict(RELEASES, version, build, stores)[0]

    def test_the_listed_build_passes_on_every_store(self):
        for stores in ("ios", "android", "both"):
            self.assertTrue(self.ok("1.35.54", 97, stores), stores)

    def test_an_iphone_may_ship_a_listed_version_under_a_higher_build(self):
        ok, message = cb.verdict(RELEASES, "1.35.54", 98, "ios")
        self.assertTrue(ok)
        self.assertIn("lists 1.35.54 as build 97", message)
        self.assertIn("build 98 may follow it", message)

    def test_android_and_both_still_need_the_exact_build(self):
        for stores in ("android", "both"):
            ok, message = cb.verdict(RELEASES, "1.35.54", 98, stores)
            self.assertFalse(ok, stores)
            self.assertIn("lists 1.35.54 with build 97, not 98", message)

    def test_an_iphone_build_below_the_listed_one_is_refused(self):
        ok, message = cb.verdict(RELEASES, "1.35.54", 96, "ios")
        self.assertFalse(ok)
        self.assertIn("this build or an earlier one", message)

    def test_an_unlisted_version_or_one_without_a_build_is_refused(self):
        self.assertFalse(self.ok("1.35.55", 99, "ios"))
        self.assertFalse(self.ok("1.35.52", 98, "ios"))
        self.assertIn("with build None", cb.verdict(RELEASES, "1.35.52", 98, "ios")[1])
        self.assertIn("with build none", cb.verdict(RELEASES, "1.35.55", 99, "android")[1])

    def test_a_version_listed_twice_is_refused_unless_exact(self):
        twice = RELEASES + [{"version": "1.35.54", "build": 95}]
        self.assertFalse(cb.verdict(twice, "1.35.54", 98, "ios")[0])


class MainTest(unittest.TestCase):
    def run_main(self, *args):
        with tempfile.NamedTemporaryFile("w", suffix=".json", delete=False) as handle:
            json.dump({"releases": RELEASES}, handle)
        self.addCleanup(os.unlink, handle.name)
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            code = cb.main([handle.name, *args])
        return code, out.getvalue()

    def test_exit_codes_and_the_annotation(self):
        self.assertEqual(self.run_main("1.35.54", "98", "ios")[0], 0)
        code, out = self.run_main("1.35.54", "98", "android")
        self.assertEqual(code, 1)
        self.assertTrue(out.startswith("::error::"))

    def test_bad_arguments(self):
        with self.assertRaisesRegex(SystemExit, "usage"):
            cb.main(["x.json", "1.35.54", "98x", "ios"])
        with self.assertRaisesRegex(SystemExit, "usage"):
            cb.main(["x.json", "1.35.54", "98", "mac"])


if __name__ == "__main__":
    unittest.main()
