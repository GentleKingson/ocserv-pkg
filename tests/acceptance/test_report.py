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
        for dist in report.SYSTEMS:
            self.evidence(dist)

    def evidence(self, dist, attempt=1):
        path = self.root / "reports" / f"evidence-{dist}-{attempt}"
        path.mkdir(parents=True, exist_ok=True)
        for name, value in {"status": "PASS", "passed": "\n".join(report.CASES),
                            "environment.log": f"VERSION_CODENAME={dist}", "package.log": "digest", "accel": "tcg"}.items():
            (path / name).write_text(value)
        return path

    def check(self, expected, systems=report.SYSTEMS):
        result = subprocess.run([sys.executable, report.__file__], cwd=self.root,
                                env=dict(os.environ, SYSTEMS=json.dumps(systems),
                                         RUN_RESULT="success", GITHUB_STEP_SUMMARY="summary"))
        self.assertEqual(result.returncode, int(expected == "FAILED"))
        summary = json.loads((self.root / "reports/summary.json").read_text())
        self.assertEqual(summary["verdict"], expected)
        return ET.parse(self.root / "reports/junit.xml")

    def test_complete(self):
        self.assertEqual(len(self.check("PASS").findall(".//testcase")), 200)

    def test_incomplete(self):
        (self.evidence("jammy") / "passed").write_text("ENV-01")
        self.check("FAILED")

    def test_missing_system(self):
        (self.evidence("jammy") / "status").unlink()
        self.check("FAILED")

    def test_partial_matrix(self):
        self.check("FAILED", report.SYSTEMS[:-1])

    def test_diagnostic(self):
        self.check("DIAGNOSTIC ONLY", ["trixie"])

    def test_infra_retry(self):
        (self.evidence("noble") / "status").write_text("INFRA_ERROR")
        self.check("FAILED")
        self.evidence("noble", 2)
        self.check("PASS")

    def test_product_failure_is_final(self):
        (self.evidence("bookworm") / "status").write_text("FAIL")
        self.evidence("bookworm", 2)
        self.check("FAILED")
