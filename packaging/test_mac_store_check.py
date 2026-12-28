import os
import plistlib
import stat
import sys
import tempfile
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import mac_store_check as msc

SANDBOXED = {msc.SANDBOX: True, "keychain-access-groups": ["96V66447C6.com.kapybara.kapynotes"]}
MACHO = b"\xcf\xfa\xed\xfe" + b"\0" * 60


def bundle(path, bundle_id, executable, extra=None):
    os.makedirs(os.path.join(path, "Contents", "MacOS"), exist_ok=True)
    info = {"CFBundleIdentifier": bundle_id, "CFBundleExecutable": executable, **(extra or {})}
    with open(os.path.join(path, "Contents", "Info.plist"), "wb") as f:
        plistlib.dump(info, f)
    tool(os.path.join(path, "Contents", "MacOS", executable))
    return path


def tool(path):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "wb") as f:
        f.write(MACHO)
    os.chmod(path, os.stat(path).st_mode | stat.S_IXUSR)


class CheckApp(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.app = bundle(os.path.join(self.tmp.name, msc.APP_NAME), msc.BUNDLE_ID, "Kapy Notes")
        os.makedirs(os.path.join(self.app, "Contents", "Frameworks", "FlutterMacOS.framework"))
        tool(os.path.join(self.app, "Contents", "Frameworks", "FlutterMacOS.framework", "FlutterMacOS"))
        self.entitlements = {}

    def tearDown(self):
        self.tmp.cleanup()

    def check(self):
        msc.check_app(self.app, lambda p: self.entitlements.get(p, SANDBOXED),
                      signer_of=lambda p: msc.TEAM_ID)

    def refused(self, words):
        with self.assertRaises(msc.Refused) as caught:
            self.check()
        self.assertIn(words, str(caught.exception))

    def test_the_store_copy_passes(self):
        self.check()

    def test_frameworks_are_not_processes(self):
        self.assertEqual([k for _, k in msc.processes(self.app)], ["bundle"])

    def test_sparkle_is_refused(self):
        os.makedirs(os.path.join(self.app, "Contents", "Frameworks", "Sparkle.framework"))
        self.refused("Sparkle is in the app: Contents/Frameworks/Sparkle.framework")

    def test_an_su_key_is_refused(self):
        bundle(self.app, msc.BUNDLE_ID, "Kapy Notes", {"SUFeedURL": "https://x", "SUPublicEDKey": "k"})
        self.refused("Info.plist keeps Sparkle's keys: SUFeedURL, SUPublicEDKey")

    def test_the_helper_is_refused(self):
        bundle(os.path.join(self.app, "Contents", "XPCServices", "KapyToolRunner.xpc"),
               "com.kapybara.kapynotes.KapyToolRunner", "KapyToolRunner")
        self.refused("the helper is in the app")

    def test_a_mach_lookup_exception_is_refused(self):
        self.entitlements[self.app] = {**SANDBOXED, msc.MACH_LOOKUP: ["x-spks"]}
        self.refused("keeps a mach-lookup exception")

    def test_get_task_allow_is_refused(self):
        self.entitlements[self.app] = {**SANDBOXED, "com.apple.security.get-task-allow": True}
        self.refused("get-task-allow")

    def test_an_unsandboxed_app_is_refused(self):
        self.entitlements[self.app] = {}
        self.refused("Kapy Notes.app runs without the sandbox")

    def test_an_unsandboxed_nested_service_is_refused(self):
        xpc = bundle(os.path.join(self.app, "Contents", "XPCServices", "Other.xpc"),
                     "com.kapybara.kapynotes.Other", "Other")
        self.entitlements[xpc] = {}
        self.refused("Other.xpc runs without the sandbox")

    def test_a_loose_tool_must_inherit_the_sandbox(self):
        loose = os.path.join(self.app, "Contents", "Resources", "ffmpeg")
        tool(loose)
        self.entitlements[loose] = {msc.SANDBOX: True}
        self.refused("ffmpeg doesn't inherit the app's sandbox")
        self.entitlements[loose] = {msc.SANDBOX: True, msc.INHERIT: True}
        self.check()

    def test_the_keychain_group_is_the_site_copys(self):
        self.entitlements[self.app] = {**SANDBOXED, "keychain-access-groups": ["96V66447C6."]}
        self.refused("has keychain group ['96V66447C6.'], not ['96V66447C6.com.kapybara.kapynotes']")
        self.entitlements[self.app] = {msc.SANDBOX: True}
        self.refused("has keychain group None")

    def test_an_unfilled_xcode_variable_is_refused(self):
        self.entitlements[self.app] = {
            **SANDBOXED, "keychain-access-groups": ["$(AppIdentifierPrefix)$(PRODUCT_BUNDLE_IDENTIFIER)"]}
        self.refused("keeps an Xcode variable in its entitlements")

    def test_another_team_is_refused_unless_unsigned(self):
        with self.assertRaises(msc.Refused):
            msc.check_app(self.app, lambda p: SANDBOXED, signer_of=lambda p: "OTHER")
        msc.check_app(self.app, lambda p: SANDBOXED, unsigned=True, signer_of=lambda p: "OTHER")

    def test_another_bundle_id_is_refused(self):
        bundle(self.app, "com.example.other", "Kapy Notes")
        self.refused("bundle id is com.example.other")


class InstallsInto(unittest.TestCase):
    def test_reads_each_component(self):
        with tempfile.TemporaryDirectory() as tmp:
            os.makedirs(os.path.join(tmp, "a.pkg"))
            with open(os.path.join(tmp, "a.pkg", "PackageInfo"), "w") as f:
                f.write('<pkg-info install-location="/Applications" identifier="x"/>')
            self.assertEqual(msc.installs_into(tmp), {"/Applications"})


if __name__ == "__main__":
    unittest.main()
