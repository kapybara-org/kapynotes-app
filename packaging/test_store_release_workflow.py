# Store release's own inputs and steps, read from .github/workflows/store-release.yml:
# the verify job's input check runs here as it runs on GitHub, and the iOS job's
# step conditions are evaluated for a pair of inputs, to show which steps run.

import os
import re
import shutil
import subprocess
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
WORKFLOW = os.path.join(HERE, "..", ".github", "workflows", "store-release.yml")

with open(WORKFLOW, encoding="utf-8") as handle:
    TEXT = handle.read()

INPUTS = ("ios_submit_only", "ios_testflight_only", "ios_hold_submit", "ios_manual_release",
          "ios_release_approved", "ios_testflight_talk", "android_upload_only",
          "android_promote_only", "android_promote_dry_run")


def job(name):
    match = re.search(rf"^  {name}:\n(.*?)(?=^  [a-z_]+:\n|\Z)", TEXT, re.S | re.M)
    assert match, name
    return match.group(1)


def steps(job_text):
    """[(title, condition)] for each step of a job, in order."""
    found = []
    for chunk in re.split(r"^      - ", job_text.split("\n    steps:\n", 1)[1], flags=re.M)[1:]:
        chunk = "        " + chunk
        name = re.search(r"^        name: (.+)$", chunk, re.M)
        uses = re.search(r"^        uses: (\S+)", chunk, re.M)
        run = re.search(r"^        run: (.+)$", chunk, re.M)
        title = name and name.group(1) or uses and uses.group(1).split("@")[0] or run.group(1)
        condition = re.search(r"^        if: (.+)$", chunk, re.M)
        found.append((title.strip(), condition and condition.group(1).strip()))
    return found


def evaluate(expression, inputs):
    """A GitHub Actions expression of the kinds this workflow uses, for these inputs.
    No step has run, so every step output reads as empty."""
    text = expression.strip()
    if text.startswith("${{"):
        text = text[3:-2].strip()
    text = text.replace("!=", " NE ").replace("!", " not ").replace(" NE ", " != ")
    text = text.replace("&&", " and ").replace("||", " or ")
    text = re.sub(r"\bsteps\.[\w.]+", "''", text)
    text = re.sub(r"\binputs\.(\w+)", lambda m: repr(inputs[m.group(1)]), text)
    text = text.replace("success()", "True").replace("failure()", "False").replace("always()", "True")
    return eval(text, {"__builtins__": {}}, {"True": True, "False": False})


def running(job_name, inputs):
    return [title for title, condition in steps(job(job_name))
            if condition is None or evaluate(condition, inputs)]


def dispatch(**chosen):
    inputs = {name: False for name in INPUTS}
    inputs.update({"stores": "ios", "ios_notes_file": "", "play_notes_file": "",
                   "ios_review_notes_file": "", "version": "1.37.0", "build_number": "108"})
    inputs.update(chosen)
    return inputs


def verify_script():
    block = TEXT.split("- name: Inputs must match pubspec.yaml and name real notes files\n", 1)[1]
    block = block.split("        run: |\n", 1)[1]
    lines = []
    for line in block.split("\n"):
        if line.strip() and not line.startswith("          "):
            break
        lines.append(line[10:])
    return "\n".join(lines)


class VerifyTest(unittest.TestCase):
    def setUp(self):
        self.work = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.work)
        os.makedirs(os.path.join(self.work, "packaging"))
        shutil.copy(os.path.join(HERE, "store_text.py"), os.path.join(self.work, "packaging"))
        with open(os.path.join(self.work, "pubspec.yaml"), "w") as handle:
            handle.write("name: kapy_notes\nversion: 1.37.0+108\n")
        self.write("ios.txt", "Kapy Notes 1.37.0\n\n- The menu button at the top left opens your notebooks.\n")
        self.write("play.txt", "Folders are now called notebooks.\n")

    def write(self, name, text):
        with open(os.path.join(self.work, name), "w", encoding="utf-8") as handle:
            handle.write(text)

    def verify(self, inputs):
        env = {
            "PATH": os.environ["PATH"], "GITHUB_WORKSPACE": os.path.realpath(self.work),
            "GITHUB_REF_NAME": "release/1.37.0-store",
            "VERSION": inputs["version"], "BUILD": inputs["build_number"],
            "IOS_NOTES": inputs["ios_notes_file"], "PLAY_NOTES": inputs["play_notes_file"],
            "STORES": inputs["stores"], "SUBMIT_ONLY": str(inputs["ios_submit_only"]).lower(),
            "HOLD": str(inputs["ios_hold_submit"]).lower(),
            "TESTFLIGHT": str(inputs["ios_testflight_only"]).lower(),
            "TALK": str(inputs["ios_testflight_talk"]).lower(),
            "MANUAL": str(inputs["ios_manual_release"]).lower(),
            "RELEASE": str(inputs["ios_release_approved"]).lower(),
            "REVIEW_NOTES": inputs["ios_review_notes_file"],
            "UPLOAD_ONLY": str(inputs["android_upload_only"]).lower(),
            "PROMOTE_ONLY": str(inputs["android_promote_only"]).lower(),
            "DRY_RUN": str(inputs["android_promote_dry_run"]).lower(),
        }
        done = subprocess.run(["bash", "-c", verify_script()], cwd=self.work, env=env,
                              capture_output=True, text=True)
        return done.returncode, done.stdout + done.stderr

    def test_testflight_with_submit_only_passes_with_or_without_what_to_test(self):
        for notes in ("", "ios.txt"):
            code, out = self.verify(dispatch(ios_testflight_only=True, ios_submit_only=True,
                                             ios_notes_file=notes))
            self.assertEqual(code, 0, out)
            self.assertIn("Releasing 1.37.0 (108) to ios", out)

    def test_testflight_still_refuses_hold_and_other_stores(self):
        for inputs in (dispatch(ios_testflight_only=True, ios_hold_submit=True),
                       dispatch(ios_testflight_only=True, ios_submit_only=True, ios_hold_submit=True),
                       dispatch(ios_testflight_only=True, stores="both", play_notes_file="play.txt")):
            code, out = self.verify(inputs)
            self.assertEqual(code, 1, inputs)
            self.assertIn("ios_testflight_only needs stores set to ios, without ios_hold_submit", out)

    def test_a_notes_file_with_a_character_apple_refuses_fails_before_any_build(self):
        self.write("bad.txt", "Kapy Notes 1.37.0\n\n- On an iPhone, ☰ opens your notebooks.\n")
        for inputs, label in (
                (dispatch(ios_testflight_only=True, ios_submit_only=True, ios_notes_file="bad.txt"),
                 "ios_notes_file"),
                (dispatch(ios_notes_file="bad.txt"), "ios_notes_file"),
                (dispatch(ios_notes_file="ios.txt", ios_review_notes_file="bad.txt"),
                 "ios_review_notes_file"),
                (dispatch(stores="android", play_notes_file="bad.txt"), "play_notes_file")):
            code, out = self.verify(inputs)
            self.assertEqual(code, 1, inputs)
            self.assertIn(f"{label} has U+2630 TRIGRAM FOR HEAVEN", out)
            self.assertNotIn("Releasing", out)

    def test_talking_without_testflight_only_is_refused(self):
        for inputs in (dispatch(ios_testflight_talk=True, ios_notes_file="ios.txt"),
                       dispatch(ios_testflight_talk=True, ios_submit_only=True, ios_notes_file="ios.txt")):
            code, out = self.verify(inputs)
            self.assertEqual(code, 1, inputs)
            self.assertIn("ios_testflight_talk needs ios_testflight_only", out)
            self.assertNotIn("Releasing", out)

    def test_an_ordinary_release_still_passes(self):
        code, out = self.verify(dispatch(stores="both", ios_notes_file="ios.txt",
                                         play_notes_file="play.txt"))
        self.assertEqual(code, 0, out)


class TestflightOfAnUploadedBuildTest(unittest.TestCase):
    inputs = dispatch(ios_testflight_only=True, ios_submit_only=True, ios_notes_file="ios.txt")

    def test_it_runs_on_linux_with_the_linux_key_folder(self):
        ios = job("ios")
        runs_on = re.search(r"^    runs-on: (.+)$", ios, re.M).group(1)
        key_dir = re.search(r"^      KEY_DIR: (.+)$", ios, re.M).group(1)
        self.assertEqual(evaluate(runs_on, self.inputs), "ubuntu-26.04")
        self.assertEqual(evaluate(key_dir, self.inputs), "/home/runner/.appstoreconnect/private_keys")

    def test_it_builds_nothing_and_touches_no_app_store_version(self):
        self.assertEqual(running("ios", self.inputs), [
            "actions/checkout",
            "Write the App Store Connect API key",
            "Install the App Store Connect client's dependencies",
            "Give the build to TestFlight's internal group",
            "Remove the API key",
        ])

    def test_it_needs_no_changelog_entry(self):
        self.assertNotIn("The changelog must list this version with this build",
                         running("verify", self.inputs))

    def test_the_testflight_step_finds_the_build_itself(self):
        ios = job("ios")
        step = ios.split("- name: Give the build to TestFlight's internal group\n", 1)[1].split("\n      - ", 1)[0]
        self.assertIn("asc_submit.py testflight", step)
        self.assertIn("VER: ${{ inputs.version }}", step)
        self.assertIn("WHAT_TO_TEST: ${{ inputs.ios_notes_file }}", step)

    def test_a_testflight_build_still_builds_and_uploads_without_submit_only(self):
        ran = running("ios", dispatch(ios_testflight_only=True))
        for title in ("Build the IPA", "Upload to App Store Connect", "Wait for the build to process",
                      "Give the build to TestFlight's internal group"):
            self.assertIn(title, ran)
        self.assertNotIn("Prepare the version, with no phased release", ran)

    def test_a_submission_of_an_uploaded_build_is_unchanged(self):
        ran = running("ios", dispatch(ios_submit_only=True, ios_notes_file="ios.txt"))
        self.assertNotIn("Build the IPA", ran)
        self.assertNotIn("Give the build to TestFlight's internal group", ran)
        for title in ("Prepare the version, with no phased release", "Submit for review",
                      "Confirm what was submitted"):
            self.assertIn(title, ran)


if __name__ == "__main__":
    unittest.main()
