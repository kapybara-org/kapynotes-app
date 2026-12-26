import contextlib
import io
import json
import os
import plistlib
import sys
import tempfile
import unittest
import zipfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import ios_entitlements as ie

TEAM = "96V66447C6"
APP_ID = "com.kapybara.kapynotes"
WIDGET_ID = "com.kapybara.kapynotes.WriteNoteWidget"
SHARE_ID = "com.kapybara.kapynotes.Share"
APPLE = "com.apple.developer.applesignin"
GROUPS = "com.apple.security.application-groups"
GROUP = "group.com.kapybara.kapynotes"
SHARE_EXTENSION_ID = "com.kapybara.kapynotes.ShareExtension"
PROFILE = {"application-identifier": f"{TEAM}.x", "beta-reports-active": True,
           "com.apple.developer.team-identifier": TEAM, "get-task-allow": False}


def target(name, bundle_id, srcroot, wrapper="app", entitlements=""):
    settings = {"TARGET_NAME": name, "PRODUCT_BUNDLE_IDENTIFIER": bundle_id, "SRCROOT": srcroot,
                "WRAPPER_EXTENSION": wrapper, "FULL_PRODUCT_NAME": f"{name}.{wrapper}",
                "DEVELOPMENT_TEAM": TEAM}
    if entitlements:
        settings["CODE_SIGN_ENTITLEMENTS"] = entitlements
    return {"action": "build", "target": name, "buildSettings": settings}


def write_plist(path, value):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "wb") as handle:
        plistlib.dump(value, handle)


def bundle(path, bundle_id):
    write_plist(os.path.join(path, "Info.plist"), {"CFBundleIdentifier": bundle_id})


class Tree(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.dir = scratch.name

    def path(self, *parts):
        return os.path.join(self.dir, *parts)


class WantedTest(Tree):
    def test_the_projects_own_runner_entitlements_ask_for_sign_in_with_apple(self):
        ios = os.path.join(ie.ROOT, "ios")
        wanted = ie.wanted_from([
            target("Runner", APP_ID, ios, entitlements="Runner/Runner.entitlements"),
            target("WriteNoteWidgetExtension", WIDGET_ID, ios, wrapper="appex"),
            target("RunnerTests", "com.kapybara.kapynotes.RunnerTests", ios, wrapper="xctest"),
        ])
        self.assertEqual(set(wanted), {APP_ID, WIDGET_ID})
        self.assertEqual(wanted[APP_ID]["entitlements"], {APPLE: ["Default"], GROUPS: [GROUP]})
        self.assertEqual(wanted[APP_ID]["file"], "Runner/Runner.entitlements")
        self.assertEqual(wanted[WIDGET_ID]["entitlements"], {})
        self.assertIsNone(wanted[WIDGET_ID]["file"])

    def test_the_projects_own_share_extension_shares_the_apps_group(self):
        ios = os.path.join(ie.ROOT, "ios")
        wanted = ie.wanted_from([
            target("Runner", APP_ID, ios, entitlements="Runner/Runner.entitlements"),
            target("ShareExtension", SHARE_EXTENSION_ID, ios, wrapper="appex",
                   entitlements="ShareExtension/ShareExtension.entitlements"),
        ])
        self.assertEqual(wanted[SHARE_EXTENSION_ID]["entitlements"], {GROUPS: [GROUP]})
        self.assertEqual(wanted[SHARE_EXTENSION_ID]["file"], "ShareExtension/ShareExtension.entitlements")

    def test_expands_build_settings_and_the_team_prefix_as_xcode_does(self):
        write_plist(self.path("Share", "Share.entitlements"), {
            GROUPS: ["group.$(PRODUCT_BUNDLE_IDENTIFIER)"],
            "keychain-access-groups": ["$(AppIdentifierPrefix)${PRODUCT_BUNDLE_IDENTIFIER}"],
            "com.apple.developer.team": "$(TeamIdentifierPrefix:rfc1034identifier)shared",
        })
        wanted = ie.wanted_from([target("Share", SHARE_ID, self.dir, "appex", "Share/Share.entitlements")])
        self.assertEqual(wanted[SHARE_ID]["entitlements"], {
            GROUPS: [f"group.{SHARE_ID}"],
            "keychain-access-groups": [f"{TEAM}.{SHARE_ID}"],
            "com.apple.developer.team": f"{TEAM}.shared",
        })

    def test_a_variable_that_is_not_a_build_setting_stops_it(self):
        write_plist(self.path("a.entitlements"), {GROUPS: ["group.$(KAPY_GROUP)"]})
        with self.assertRaisesRegex(ie.Refused, r"a.entitlements uses \$\(KAPY_GROUP\)"):
            ie.wanted_from([target("Runner", APP_ID, self.dir, entitlements="a.entitlements")])

    def test_the_team_prefix_without_a_team_stops_it(self):
        write_plist(self.path("a.entitlements"), {"keychain-access-groups": ["$(AppIdentifierPrefix)shared"]})
        entry = target("Runner", APP_ID, self.dir, entitlements="a.entitlements")
        del entry["buildSettings"]["DEVELOPMENT_TEAM"]
        with self.assertRaisesRegex(ie.Refused, r"uses \$\(AppIdentifierPrefix\), but its target sets no DEVELOPMENT_TEAM"):
            ie.wanted_from([entry])

    def test_a_target_xcodebuild_lists_twice_counts_once(self):
        ios = os.path.join(ie.ROOT, "ios")
        runner = target("Runner", APP_ID, ios, entitlements="Runner/Runner.entitlements")
        widget = target("WriteNoteWidgetExtension", WIDGET_ID, ios, wrapper="appex")
        wanted = ie.wanted_from([runner, widget, dict(runner), dict(widget)])
        self.assertEqual(set(wanted), {APP_ID, WIDGET_ID})
        self.assertEqual(wanted[APP_ID]["entitlements"], {APPLE: ["Default"], GROUPS: [GROUP]})

    def test_the_same_target_listed_with_another_entitlements_file_stops_it(self):
        write_plist(self.path("a.entitlements"), {APPLE: ["Default"]})
        write_plist(self.path("b.entitlements"), {})
        with self.assertRaisesRegex(ie.Refused, f"two entries build {APP_ID} differently: file 'a.entitlements' "
                                                "against 'b.entitlements', entitlements "):
            ie.wanted_from([target("Runner", APP_ID, self.dir, entitlements="a.entitlements"),
                            target("Runner", APP_ID, self.dir, entitlements="b.entitlements")])

    def test_an_app_target_without_a_bundle_id_stops_it_but_other_targets_need_none(self):
        aggregate = {"target": "Flutter Assemble", "buildSettings": {"TARGET_NAME": "Flutter Assemble"}}
        bare = target("Runner", "", self.dir)
        with self.assertRaisesRegex(ie.Refused, "target Runner builds an .app but sets no PRODUCT_BUNDLE_IDENTIFIER"):
            ie.wanted_from([aggregate, bare])
        self.assertEqual(set(ie.wanted_from([aggregate, target("Runner", APP_ID, self.dir)])), {APP_ID})

    def test_a_missing_file_and_a_shared_bundle_id_stop_it(self):
        with self.assertRaisesRegex(ie.Refused, "names Runner/Gone.entitlements, which does not exist"):
            ie.wanted_from([target("Runner", APP_ID, self.dir, entitlements="Runner/Gone.entitlements")])
        with self.assertRaisesRegex(ie.Refused, f"two entries build {APP_ID} differently: target 'Runner' against "
                                                "'Other', product 'Runner.app' against 'Other.app'"):
            ie.wanted_from([target("Runner", APP_ID, self.dir), target("Other", APP_ID, self.dir)])
        with self.assertRaisesRegex(ie.Refused, "no app or extension target"):
            ie.wanted_from([target("RunnerTests", "x", self.dir, wrapper="xctest")])


class ParseSettingsTest(unittest.TestCase):
    def test_skips_lines_around_the_json_and_joins_every_array(self):
        first = json.dumps([target("Runner", APP_ID, "/ios")], indent=2)
        second = json.dumps([target("WriteNoteWidgetExtension", WIDGET_ID, "/ios", wrapper="appex")], indent=2)
        out = ("Command line invocation:\n    xcodebuild -showBuildSettings -json\n"
               "[MT] DVTPlugInManager: a plug-in was skipped\n"
               "Resolve Package Graph\n" + first + "\nnote: something\n" + second + "\n")
        self.assertEqual([ie.target_name(e) for e in ie.parse_settings(out)], ["Runner", "WriteNoteWidgetExtension"])

    def test_an_array_of_something_else_is_not_build_settings(self):
        with self.assertRaisesRegex(ie.Refused, "printed no build settings"):
            ie.parse_settings('[1, 2]\n["a"]\nnothing here\n')
        with self.assertRaisesRegex(ie.Refused, "printed no build settings"):
            ie.parse_settings("")

    def test_listing_names_each_entry_with_its_bundle_id_and_file(self):
        lines = ie.listing([target("Runner", APP_ID, "/ios", entitlements="Runner/Runner.entitlements"),
                            {"target": "Flutter Assemble", "buildSettings": {}}]).splitlines()
        self.assertEqual(lines, [f"  Runner: app, {APP_ID}, Runner/Runner.entitlements",
                                 "  Flutter Assemble: no wrapper, no bundle id, no entitlements file"])


def three_bundles():
    return {
        APP_ID: {"target": "Runner", "product": "Runner.app", "file": "Runner/Runner.entitlements",
                 "entitlements": {APPLE: ["Default"]}},
        WIDGET_ID: {"target": "WriteNoteWidgetExtension", "product": "WriteNoteWidgetExtension.appex",
                    "file": None, "entitlements": {}},
        SHARE_ID: {"target": "Share", "product": "Share.appex", "file": "Share/Share.entitlements",
                   "entitlements": {GROUPS: ["group.com.kapybara.kapynotes"]}},
    }


def lay_out_app(app, extensions=(("WriteNoteWidgetExtension", WIDGET_ID), ("Share", SHARE_ID))):
    bundle(app, APP_ID)
    os.makedirs(os.path.join(app, "Frameworks", "Flutter.framework"))
    os.makedirs(os.path.join(app, "Frameworks", "App.framework"))
    for name, bundle_id in extensions:
        appex = os.path.join(app, "PlugIns", f"{name}.appex")
        bundle(appex, bundle_id)
    share = os.path.join(app, "PlugIns", "Share.appex")
    if os.path.isdir(share):
        os.makedirs(os.path.join(share, "Frameworks", "Kit.framework"))
        open(os.path.join(share, "Frameworks", "libshare.dylib"), "w").close()


class SignTest(Tree):
    def setUp(self):
        super().setUp()
        self.archive = self.path("Runner.xcarchive")
        self.app = os.path.join(self.archive, "Products", "Applications", "Runner.app")
        lay_out_app(self.app)
        self.calls = []

    def run_codesign(self, args):
        entitlements = None
        if "--entitlements" in args:
            with open(args[args.index("--entitlements") + 1], "rb") as handle:
                entitlements = plistlib.load(handle)
        self.calls.append((os.path.relpath(args[-1], os.path.dirname(self.app)), args[:4], entitlements))

    def sign(self, wanted):
        with contextlib.redirect_stdout(io.StringIO()) as out:
            ie.sign(self.archive, wanted, run=self.run_codesign)
        return out.getvalue()

    def test_signs_ad_hoc_inside_out_each_bundle_with_its_own_entitlements(self):
        out = self.sign(three_bundles())
        order = [label for label, _, _ in self.calls]
        self.assertEqual(order[-1], "Runner.app")
        for label in order[:-1]:
            container = os.path.dirname(os.path.dirname(label))
            if container.endswith((".appex", ".app")):
                self.assertLess(order.index(label), order.index(container), label)
        self.assertEqual(set(order), {
            "Runner.app", "Runner.app/Frameworks/Flutter.framework", "Runner.app/Frameworks/App.framework",
            "Runner.app/PlugIns/WriteNoteWidgetExtension.appex", "Runner.app/PlugIns/Share.appex",
            "Runner.app/PlugIns/Share.appex/Frameworks/Kit.framework",
            "Runner.app/PlugIns/Share.appex/Frameworks/libshare.dylib",
        })
        signed = {label: entitlements for label, _, entitlements in self.calls}
        self.assertEqual(signed["Runner.app"], {APPLE: ["Default"]})
        self.assertEqual(signed["Runner.app/PlugIns/Share.appex"], {GROUPS: ["group.com.kapybara.kapynotes"]})
        self.assertIsNone(signed["Runner.app/PlugIns/WriteNoteWidgetExtension.appex"])
        self.assertIsNone(signed["Runner.app/Frameworks/Flutter.framework"])
        self.assertTrue(all(args == ["--force", "--sign", "-", "--timestamp=none"] for _, args, _ in self.calls))
        self.assertIn(f"Runner.app: {APPLE}", out)

    def test_a_bundle_no_target_builds_stops_it_before_signing_the_app(self):
        wanted = three_bundles()
        del wanted[SHARE_ID]
        with self.assertRaisesRegex(ie.Refused, f"Runner.app/PlugIns/Share.appex is {SHARE_ID}, which no target"):
            self.sign(wanted)
        self.assertNotIn("Runner.app", [label for label, _, _ in self.calls])

    def test_an_archive_without_one_app_stops_it(self):
        with self.assertRaisesRegex(ie.Refused, "should hold one app"):
            ie.sign(self.path("Empty.xcarchive"), three_bundles(), run=self.run_codesign)


class CheckTest(Tree):
    def ipa(self, extensions=(("WriteNoteWidgetExtension", WIDGET_ID), ("Share", SHARE_ID))):
        lay_out_app(self.path("Payload", "Runner.app"), extensions)
        ipa = self.path("kapy-ios.ipa")
        with zipfile.ZipFile(ipa, "w") as archive:
            for folder, _dirs, files in os.walk(self.path("Payload")):
                for name in files:
                    full = os.path.join(folder, name)
                    archive.write(full, os.path.relpath(full, self.dir))
        return ipa

    def check(self, signed, wanted=None, extensions=None):
        ipa = self.ipa() if extensions is None else self.ipa(extensions)

        def read(path):
            return signed[os.path.relpath(path, path[:path.index("Payload") + len("Payload")])]

        with contextlib.redirect_stdout(io.StringIO()):
            return ie.check(ipa, wanted or three_bundles(), read=read)

    def good(self):
        return {
            "Runner.app": {**PROFILE, APPLE: ["Default"]},
            "Runner.app/PlugIns/WriteNoteWidgetExtension.appex": dict(PROFILE),
            "Runner.app/PlugIns/Share.appex": {**PROFILE, GROUPS: ["group.com.kapybara.kapynotes"]},
        }

    def test_passes_when_every_bundle_carries_what_it_asks_for_beside_the_profiles_own(self):
        self.assertEqual(self.check(self.good()), [])

    def test_names_the_bundle_and_the_entitlement_the_export_dropped(self):
        signed = self.good()
        signed["Runner.app"] = dict(PROFILE)
        self.assertEqual(self.check(signed), [
            f"Runner.app is missing {APPLE}, which Runner/Runner.entitlements asks for"])

    def test_finds_a_drop_in_an_extension_among_several_bundles(self):
        signed = self.good()
        signed["Runner.app/PlugIns/Share.appex"] = dict(PROFILE)
        self.assertEqual(self.check(signed), [
            f"Runner.app/PlugIns/Share.appex is missing {GROUPS}, which Share/Share.entitlements asks for"])

    def test_a_different_value_is_a_problem_too(self):
        signed = self.good()
        signed["Runner.app/PlugIns/Share.appex"][GROUPS] = ["group.other"]
        problems = self.check(signed)
        self.assertEqual(len(problems), 1)
        self.assertIn(f"Share.appex has {GROUPS} as ['group.other']", problems[0])

    def test_an_extension_that_asks_for_entitlements_but_is_not_in_the_ipa(self):
        signed = self.good()
        problems = self.check(signed, extensions=(("WriteNoteWidgetExtension", WIDGET_ID),))
        self.assertEqual(problems, [
            f"Share.appex ({SHARE_ID}) asks for {GROUPS} in Share/Share.entitlements, but it is not in kapy-ios.ipa"])

    def test_a_bundle_no_target_builds(self):
        wanted = three_bundles()
        del wanted[WIDGET_ID]
        self.assertEqual(self.check(self.good(), wanted), [
            f"Runner.app/PlugIns/WriteNoteWidgetExtension.appex is {WIDGET_ID}, which no target in "
            "ios/Runner.xcodeproj builds"])

    def test_main_stops_with_a_plain_error_and_says_nothing_was_uploaded(self):
        ipa = self.ipa()
        signed = self.good()
        signed["Runner.app"] = dict(PROFILE)
        original = (ie.build_settings, ie.signed_entitlements)
        self.addCleanup(lambda: (setattr(ie, "build_settings", original[0]),
                                 setattr(ie, "signed_entitlements", original[1])))
        ie.build_settings = lambda: [
            target("Runner", APP_ID, os.path.join(ie.ROOT, "ios"), entitlements="Runner/Runner.entitlements"),
            target("WriteNoteWidgetExtension", WIDGET_ID, self.dir, wrapper="appex"),
            target("Share", SHARE_ID, self.dir, wrapper="appex"),
        ]
        ie.signed_entitlements = lambda path: signed[path[path.index("Runner.app"):]]
        err = io.StringIO()
        with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(err):
            with self.assertRaises(SystemExit) as stop:
                ie.main(["check", ipa])
        self.assertIn("nothing was uploaded", str(stop.exception))
        self.assertIn(f"error: Runner.app is missing {APPLE}, which Runner/Runner.entitlements asks for",
                      err.getvalue())

    def test_main_prints_the_targets_it_saw_before_a_refusal(self):
        original = ie.build_settings
        self.addCleanup(setattr, ie, "build_settings", original)
        ie.build_settings = lambda: [target("Runner", APP_ID, self.dir), target("Other", APP_ID, self.dir)]
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            with self.assertRaisesRegex(SystemExit, f"error: two entries build {APP_ID} differently"):
                ie.main(["sign", self.path("Runner.xcarchive")])
        self.assertIn(f"  Runner: app, {APP_ID}, no entitlements file\n  Other: app, {APP_ID}, no entitlements file",
                      out.getvalue())

    def test_main_refuses_a_wrong_mode(self):
        with self.assertRaisesRegex(SystemExit, "usage"):
            ie.main(["upload", "x"])


if __name__ == "__main__":
    unittest.main()
