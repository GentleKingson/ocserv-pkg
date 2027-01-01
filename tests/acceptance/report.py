"""Reject incomplete or inconsistent VM evidence, including missing retries."""
import json
import os
import re
import sys
from pathlib import Path
import xml.etree.ElementTree as ET

EL = {"rocky9": "9", "rocky10": "10", "almalinux9": "9", "almalinux10": "10"}
DISTS = ("bookworm", "trixie", "jammy", "noble", "resolute", *EL)
ARCHES = ("amd64", "arm64")
SYSTEMS = [(dist, arch) for dist in DISTS for arch in ARCHES]
COUNTS = dict(ENV=4, PKG=8, SVC=5, AUTH=3, VPN=10, MULTI=3, BOOT=3, CLEAN=4)
CASES = [f"{group}-{i:02}" for group, count in COUNTS.items() for i in range(1, count + 1)]


def matrix(dist, arch):
    images = Path(__file__).with_name("images").read_text().splitlines()
    if sorted(tuple(line.split()[:2]) for line in images) != sorted(SYSTEMS):
        raise ValueError("Expected one image per distribution and architecture")
    for line in images:
        name, _, target, digest, url = line.split()
        if not re.fullmatch(r"[a-f0-9]{64}", digest) or not url.startswith("https://"):
            raise ValueError(f"Invalid image pin: {name}")
        if name in EL and target != f"el{EL[name]}":
            raise ValueError(f"Wrong RPM target: {name}")
    selected = [(d, a) for d, a in SYSTEMS if dist in ("all", d) and arch in ("all", a)]
    if not selected:
        raise ValueError(f"Unknown acceptance target: {dist}/{arch}")
    return selected


def read(folder, key):
    path = folder / key
    return path.read_text().strip() if path.is_file() else ""


def collect(root, dist, arch):
    folder = root / f"evidence-{dist}-{arch}-1"
    retry = read(folder, "status") == "INFRA_ERROR"
    if retry:
        folder = root / f"evidence-{dist}-{arch}-2"
    passed = read(folder, "passed").split()
    status = read(folder, "status")
    accel = read(folder, "accel")
    if status == "PASS":
        env = read(folder, "environment.log").splitlines()
        package = read(folder, "package.log").splitlines()
        expected_arch = arch
        environment_ok = f"VERSION_CODENAME={dist}" in env
        if dist in EL:
            major = EL[dist]
            expected_arch = {"amd64": "x86_64", "arm64": "aarch64"}[arch]
            stages = ("INITIAL", "SERVICE", "REBOOT", "REINSTALL")
            environment_ok = (
                any(re.fullmatch(fr'ID="?{dist.removesuffix(major)}"?', line) for line in env)
                and any(re.fullmatch(fr'VERSION_ID="?{major}(\.\d+)?"?', line) for line in env)
                and [line for line in env if line.startswith("SELINUX_")]
                == [f"SELINUX_{stage}=Enforcing" for stage in stages]
                and any(line.endswith(f".el{major}") for line in package)
            )
        if (passed != CASES or accel not in ("kvm", "tcg")
                or not environment_ok or f"ARCH={expected_arch}" not in env
                or f"ARCH={expected_arch}" not in package):
            status = "INFRA_ERROR"
    elif status != "FAIL":
        status = "INFRA_ERROR"
    return dict(dist=dist, arch=arch, status=status, attempt=2 if retry else 1,
                accel=accel, phase=read(folder, "phase"), passed=passed)


def main():
    systems = matrix(os.environ["DIST"], os.environ["ARCH"])
    if sys.argv[1:] == ["--matrix"]:
        print(json.dumps([dict(dist=d, arch=a) for d, a in systems]))
        return
    root = Path("reports")
    root.mkdir(exist_ok=True)
    rows = [collect(root, dist, arch) for dist, arch in systems]
    full = systems == SYSTEMS
    ok = os.environ["RUN_RESULT"] == "success" and all(row["status"] == "PASS" for row in rows)
    verdict = ("PASS" if full else "DIAGNOSTIC ONLY") if ok else "FAILED"
    total = sum(len(row["passed"]) for row in rows)
    lines = [f"## VM acceptance · {verdict} · {total}/{len(rows) * len(CASES)}", "",
             "|OS|Arch|Mode|Attempt|Passed|Phase|Status|",
             "|---|---|---|---|---|---|---|"]
    suites = ET.Element("testsuites")
    for row in rows:
        target = f"{row['dist']}-{row['arch']}"
        status = row["status"]
        lines.append(f"|{row['dist']}|{row['arch']}|{row['accel']}|{row['attempt']}|{len(row['passed'])}/40|"
                     f"{row['phase']}|{status}|")
        suite = ET.SubElement(suites, "testsuite", name=target)
        for case in CASES:
            node = ET.SubElement(suite, "testcase", name=case, classname=target)
            if case not in row["passed"]:
                ET.SubElement(node, "skipped")
        if status != "PASS":
            node = ET.SubElement(suite, "testcase", name=row["phase"] or "infrastructure")
            ET.SubElement(node, "failure" if status == "FAIL" else "error", message=status)
        (root / f"{target}.json").write_text(json.dumps(row, indent=2))
        ET.ElementTree(suite).write(root / f"{target}.xml")
    ET.ElementTree(suites).write(root / "junit.xml")
    (root / "summary.json").write_text(json.dumps(dict(verdict=verdict, results=rows), indent=2))
    markdown = "\n".join(lines) + "\n"
    (root / "summary.md").write_text(markdown)
    Path(os.environ["GITHUB_STEP_SUMMARY"]).write_text(markdown)
    raise SystemExit(0 if ok and rows else 1)


if __name__ == "__main__":
    main()
