"""Reject incomplete or inconsistent VM evidence, including missing retries."""
import json
import os
from pathlib import Path
import xml.etree.ElementTree as ET

SYSTEMS = [line.split()[0] for line in Path(__file__).with_name("images").read_text().splitlines()]
COUNTS = dict(ENV=4, PKG=8, SVC=5, AUTH=3, VPN=10, MULTI=3, BOOT=3, CLEAN=4)
CASES = [f"{group}-{i:02}" for group, count in COUNTS.items() for i in range(1, count + 1)]


def read(folder, key):
    path = folder / key
    return path.read_text().strip() if path.is_file() else ""


def collect(root, dist):
    folder = root / f"evidence-{dist}-1"
    retry = read(folder, "status") == "INFRA_ERROR"
    if retry:
        folder = root / f"evidence-{dist}-2"
    passed = read(folder, "passed").split()
    status = read(folder, "status")
    accel = read(folder, "accel")
    if status == "PASS":
        if (passed != CASES or accel not in ("kvm", "tcg")
                or f"VERSION_CODENAME={dist}" not in read(folder, "environment.log").splitlines()
                or not read(folder, "package.log")):
            status = "INFRA_ERROR"
    elif status != "FAIL":
        status = "INFRA_ERROR"
    return dict(dist=dist, status=status, attempt=2 if retry else 1,
                accel=accel, phase=read(folder, "phase"), passed=passed)


def main():
    root = Path("reports")
    root.mkdir(exist_ok=True)
    systems = json.loads(os.environ["SYSTEMS"])
    rows = [collect(root, dist) for dist in systems]
    full = systems == SYSTEMS and len(set(systems)) == len(systems) == 5
    diagnostic = len(systems) == 1 and systems[0] in SYSTEMS
    ok = (full or diagnostic) and os.environ["RUN_RESULT"] == "success" and all(
        row["status"] == "PASS" for row in rows
    )
    verdict = ("PASS" if full else "DIAGNOSTIC ONLY") if ok else "FAILED"
    lines = [f"## VM acceptance · {verdict}", "", "|OS|Mode|Attempt|Passed|Phase|Status|",
             "|---|---|---|---|---|---|"]
    suites = ET.Element("testsuites")
    for row in rows:
        dist, status = row["dist"], row["status"]
        lines.append(f"|{dist}|{row['accel']}|{row['attempt']}|{len(row['passed'])}/40|"
                     f"{row['phase']}|{status}|")
        suite = ET.SubElement(suites, "testsuite", name=dist)
        for case in CASES:
            node = ET.SubElement(suite, "testcase", name=case, classname=dist)
            if case not in row["passed"]:
                ET.SubElement(node, "skipped")
        if status != "PASS":
            node = ET.SubElement(suite, "testcase", name=row["phase"] or "infrastructure")
            ET.SubElement(node, "failure" if status == "FAIL" else "error", message=status)
        (root / f"{dist}.json").write_text(json.dumps(row, indent=2))
        ET.ElementTree(suite).write(root / f"{dist}.xml")
    ET.ElementTree(suites).write(root / "junit.xml")
    (root / "summary.json").write_text(json.dumps(dict(verdict=verdict, results=rows), indent=2))
    markdown = "\n".join(lines) + "\n"
    (root / "summary.md").write_text(markdown)
    Path(os.environ["GITHUB_STEP_SUMMARY"]).write_text(markdown)
    raise SystemExit(0 if ok and rows else 1)


if __name__ == "__main__":
    main()
