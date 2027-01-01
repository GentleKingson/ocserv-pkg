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
                self.assertEqual((root / f"pkg/package{Path(asset).suffix}").read_text(), "sample\n")

    def test_rpm_build(self):
        for dist, target, arch, native in [("rocky9", "el9", "amd64", "x86_64"),
                                           ("almalinux10", "el10", "arm64", "aarch64")]:
            with self.subTest(dist=dist), tempfile.TemporaryDirectory() as tmp:
                root = Path(tmp)
                (root / "tests").symlink_to(Path(__file__).resolve().parents[1])
                (root / "VERSION").write_text("OCSERV_VERSION=1.6.1\nPKG_REVISION=2\n")
                (root / "Makefile").write_text(
                    "build:\n\tmkdir -p dist/$(DIST)-$(ARCH)\n"
                    f"\ttouch dist/$(DIST)-$(ARCH)/ocserv-1.6.1-2.{target}.{native}.rpm\n")
                subprocess.run(["bash", "tests/acceptance/package.sh"], cwd=root, check=True,
                               env=dict(os.environ, SOURCE="build", DIST=dist, ARCH=arch), capture_output=True)
                self.assertTrue((root / f"dist/{target}-{arch}").is_dir())
                self.assertTrue((root / "pkg/package.rpm").is_file())
                self.assertEqual((root / "pkg/version").read_text().strip(), f"1.6.1-2.{target}")

    def test_rpm_release(self):
        self.check_release("almalinux9", "1.6.1-2", "ocserv-1.6.1-2.el9.x86_64.rpm", "1.6.1-2.el9")
        self.check_release("rocky10", "1.6.1", "ocserv-1.6.1-1.el10.aarch64.rpm", "1.6.1-1.el10", "arm64")
        self.check_release("rocky9", "1.6.1-2", "ocserv-1.6.1-2.el9.x86_64.rpm", None)

    def test_first_revision(self):
        self.check_release("bookworm", "1.6.0", "ocserv_1.6.0-1.deb12_amd64.deb", "1.6.0-1~deb12")

    def test_later_revision(self):
        self.check_release("resolute", "1.6.0-12", "ocserv_1.6.0-12.ubuntu26.04_arm64.deb",
                           "1.6.0-12~ubuntu26.04", arch="arm64")

    def test_corrupt_download(self):
        self.check_release("trixie", "1.6.0", "ocserv_1.6.0-1.deb13_amd64.deb", None)
