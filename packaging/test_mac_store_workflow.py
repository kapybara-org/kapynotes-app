# The Mac App Store workflow uploads nothing unless asked, by hand, twice:
# read from .github/workflows/mac-store.yml.

import os
import re
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
with open(os.path.join(HERE, "..", ".github", "workflows", "mac-store.yml"), encoding="utf-8") as f:
    TEXT = f.read()


def job(name):
    match = re.search(rf"^  {name}:\n(.*?)(?=^  [a-z_]+:\n|\Z)", TEXT, re.S | re.M)
    assert match, name
    return match.group(1)


class MacStoreWorkflow(unittest.TestCase):
    def test_only_a_person_starts_it(self):
        on = re.search(r"^on:\n(.*?)^\S", TEXT, re.S | re.M).group(1)
        self.assertEqual(re.findall(r"^  (\w+):", on, re.M), ["workflow_dispatch"])

    def test_upload_is_off_unless_asked(self):
        self.assertRegex(TEXT, r"upload:\n        description: [^\n]+\n        type: boolean\n        default: false")
        self.assertRegex(TEXT, r"signed:\n        description: [^\n]+\n        type: boolean\n        default: false")

    def test_the_package_job_uploads_nothing(self):
        package = job("package")
        for word in ("upload_ios", "altool", "--upload", "iTMSTransporter", "asc_submit"):
            self.assertNotIn(word, package)
        self.assertIn("packaging/release.sh mac-store-unsigned", package)

    def test_the_upload_needs_signed_upload_and_the_approval(self):
        upload = job("upload")
        self.assertIn("if: ${{ inputs.signed && inputs.upload }}", upload)
        self.assertIn("environment: store-release", upload)
        self.assertIn("python3 packaging/mac_store_check.py", upload)
        self.assertNotIn("asc_submit", upload, "it sends nothing to review")


if __name__ == "__main__":
    unittest.main()
