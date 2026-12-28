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

    def test_the_signed_build_masks_each_encoded_define(self):
        package = job("package")
        loop = re.search(r"for name in ([A-Z_ ]+); do\n(.*?)done", package, re.S)
        self.assertIsNotNone(loop, "the public log must not show a define in base64")
        self.assertEqual(loop.group(1).split(),
                         ["KAPYNOTES_GOOGLE_CLIENT_ID", "KAPYNOTES_GOOGLE_CLIENT_SECRET", "KAPYNOTES_MICROSOFT_CLIENT_ID"])
        self.assertIn("::add-mask::", loop.group(2))
        self.assertIn("base64", loop.group(2))
        self.assertLess(package.index("::add-mask::"), package.index("packaging/release.sh mac-store\n"))

    def test_the_upload_needs_signed_upload_and_the_approval(self):
        upload = job("upload")
        self.assertIn("if: ${{ inputs.signed && inputs.upload }}", upload)
        self.assertIn("environment: store-release", upload)
        self.assertIn("python3 packaging/mac_store_check.py", upload)
        self.assertNotIn("asc_submit", upload, "it sends nothing to review")


if __name__ == "__main__":
    unittest.main()
