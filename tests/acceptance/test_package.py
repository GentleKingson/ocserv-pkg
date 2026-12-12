import os
from pathlib import Path
import subprocess
import tempfile
import unittest


class PackageTest(unittest.TestCase):
    def check_release(self, dist, tag, asset, expected, arch="amd64"):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / "tests").symlink_to(Path(__file__).resolve().parents[1])
            gh = root / "gh"
            gh.write_text("""#!/bin/bash
set -eu
[[ $1 == release && $2 == download && $3 == "$TAG" && $7 == "$ASSET" ]]
echo sample >"$7"
sha256sum "$7" >SHA256SUMS
if [[ $CORRUPT == yes ]]; then echo changed >>"$7"; fi
""")
            gh.chmod(0o755)
            env = dict(os.environ, SOURCE="release", DIST=dist, ARCH=arch, TAG=tag, ASSET=asset,
                       CORRUPT="yes" if expected is None else "no",
                       PATH=tmp + os.pathsep + os.environ["PATH"])
            result = subprocess.run(["bash", "tests/acceptance/package.sh"], cwd=root,
                                    env=env, capture_output=True)
            if expected is None:
                self.assertNotEqual(result.returncode, 0)
            else:
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual((root / "pkg/version").read_text().strip(), expected)

    def test_first_revision(self):
        self.check_release("bookworm", "1.6.0", "ocserv_1.6.0-1.deb12_amd64.deb", "1.6.0-1~deb12")

    def test_later_revision(self):
        self.check_release("resolute", "1.6.0-12", "ocserv_1.6.0-12.ubuntu26.04_arm64.deb",
                           "1.6.0-12~ubuntu26.04", arch="arm64")

    def test_corrupt_download(self):
        self.check_release("trixie", "1.6.0", "ocserv_1.6.0-1.deb13_amd64.deb", None)
