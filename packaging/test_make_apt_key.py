import os
import stat
import subprocess
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
SCRIPT = os.path.join(HERE, "linux", "make_apt_key.sh")

SECRET = "-----BEGIN PGP PRIVATE KEY BLOCK-----\nFAKE-SECRET-MATERIAL\n-----END PGP PRIVATE KEY BLOCK-----"
REVOCATION = "-----BEGIN PGP PUBLIC KEY BLOCK-----\nComment: Revocation certificate for FAKE\nFAKE\n-----END PGP PUBLIC KEY BLOCK-----"
PUBLIC = "-----BEGIN PGP PUBLIC KEY BLOCK-----\nFAKE-PUBLIC\n-----END PGP PUBLIC KEY BLOCK-----"

FAKE_DOCKER = r"""#!/usr/bin/env bash
n=$(ls "$CALLS" | grep -c '^docker-' || true)
printf '%s\0' "$@" > "$CALLS/docker-$n"
[[ "$1" == run ]] || exit 0
script="${@: -1}"
case "$script" in
  *"key generate"*) printf '%s\n%s\n' "$FAKE_SECRET" "$FAKE_REVOCATION" ;;
  *"key delete"*) cat >/dev/null; printf '%s\n' "$FAKE_PUBLIC" ;;
  *"inspect"*) cat >/dev/null; echo '  Fingerprint: 0123456789ABCDEF' ;;
esac
"""

FAKE_GH = r"""#!/usr/bin/env bash
case "$1 $2" in
  "secret list") exit 0 ;;
  "secret set") cat > "$CALLS/gh-secret" ;;
esac
"""

FAKE_STORE = r"""#!/usr/bin/env bash
cat > "$CALLS/store"
"""


def _write(path, text):
    with open(path, "w") as f:
        f.write(text)
    os.chmod(path, os.stat(path).st_mode | stat.S_IXUSR)


class ContainerOutputTest(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.TemporaryDirectory()
        self.bin = os.path.join(self.dir.name, "bin")
        self.calls = os.path.join(self.dir.name, "calls")
        os.mkdir(self.bin)
        os.mkdir(self.calls)
        _write(os.path.join(self.bin, "docker"), FAKE_DOCKER)
        _write(os.path.join(self.bin, "gh"), FAKE_GH)
        _write(os.path.join(self.bin, "store"), FAKE_STORE)

    def tearDown(self):
        self.dir.cleanup()

    def run_script(self):
        env = dict(
            os.environ,
            PATH=self.bin + os.pathsep + os.environ["PATH"],
            CALLS=self.calls,
            FAKE_SECRET=SECRET,
            FAKE_REVOCATION=REVOCATION,
            FAKE_PUBLIC=PUBLIC,
        )
        return subprocess.run(
            ["bash", SCRIPT, "store"], env=env, capture_output=True, text=True
        )

    def docker_runs(self):
        calls = []
        for name in sorted(os.listdir(self.calls)):
            if name.startswith("docker-"):
                with open(os.path.join(self.calls, name)) as f:
                    calls.append(f.read().split("\0")[:-1])
        return [c for c in calls if c and c[0] == "run"]

    def test_the_secret_reaches_both_stores_and_no_output(self):
        done = self.run_script()
        self.assertEqual(done.returncode, 0, done.stderr)
        self.assertNotIn("FAKE-SECRET", done.stdout + done.stderr)
        with open(os.path.join(self.calls, "gh-secret")) as f:
            self.assertIn("FAKE-SECRET-MATERIAL", f.read())
        with open(os.path.join(self.calls, "store")) as f:
            self.assertIn("Revocation certificate", f.read())

    def test_no_container_hands_its_output_to_a_docker_log(self):
        # The daemon's logging driver (json-file on disk, or journald) keeps a
        # copy of every container's standard output, attached or not, so the
        # container that prints the secret key must run with no log driver.
        done = self.run_script()
        self.assertEqual(done.returncode, 0, done.stderr)
        runs = self.docker_runs()
        self.assertEqual(len(runs), 3)
        for args in runs:
            joined = " ".join(args)
            self.assertTrue(
                "--log-driver=none" in args
                or "--log-driver none" in joined,
                "docker run without --log-driver none: " + joined,
            )


if __name__ == "__main__":
    unittest.main()
