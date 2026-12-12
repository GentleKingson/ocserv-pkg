import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
import xml.etree.ElementTree as ET

import report


class ReportTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        for dist, arch in report.SYSTEMS:
            self.evidence(dist, arch=arch)

    def evidence(self, dist, attempt=1, arch="amd64"):
        path = self.root / "reports" / f"evidence-{dist}-{arch}-{attempt}"
        path.mkdir(parents=True, exist_ok=True)
        for name, value in {"status": "PASS", "passed": "\n".join(report.CASES),
                            "environment.log": f"VERSION_CODENAME={dist}\nARCH={arch}",
                            "package.log": f"digest\nARCH={arch}", "accel": "tcg"}.items():
            (path / name).write_text(value)
        return path

    def check(self, expected, dist="all", arch="all"):
        result = subprocess.run([sys.executable, report.__file__], cwd=self.root,
                                env=dict(os.environ, DIST=dist, ARCH=arch,
                                         RUN_RESULT="success", GITHUB_STEP_SUMMARY="summary"))
        self.assertEqual(result.returncode, int(expected == "FAILED"))
        summary = json.loads((self.root / "reports/summary.json").read_text())
        self.assertEqual(summary["verdict"], expected)
        return ET.parse(self.root / "reports/junit.xml")

    def test_complete(self):
        self.assertEqual(len(self.check("PASS").findall(".//testcase")), 400)

    def test_incomplete(self):
        (self.evidence("jammy") / "passed").write_text("ENV-01")
        self.check("FAILED")

    def test_missing_system(self):
        (self.evidence("jammy", arch="arm64") / "status").unlink()
        self.check("FAILED")

    def test_wrong_deb_arch(self):
        (self.evidence("noble", arch="arm64") / "package.log").write_text("ARCH=amd64")
        self.check("FAILED")

    def test_diagnostic(self):
        for dist, arch, size in [("trixie", "arm64", 1), ("jammy", "all", 2), ("all", "amd64", 5)]:
            xml = self.check("DIAGNOSTIC ONLY", dist, arch)
            self.assertEqual(len(xml.findall("testsuite")), size)

    def test_infra_retry(self):
        (self.evidence("noble") / "status").write_text("INFRA_ERROR")
        self.check("FAILED")
        self.evidence("noble", 2)
        self.check("PASS")

    def test_product_failure_is_final(self):
        (self.evidence("bookworm") / "status").write_text("FAIL")
        self.evidence("bookworm", 2)
        self.check("FAILED")
