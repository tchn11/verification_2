#!/usr/bin/env python3
"""Проверки учебной модели ELCAN через SPIN и GCC."""

import argparse
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile


ROOT = Path(__file__).resolve().parent


def command(args, folder, log):
    log_path = folder / log
    with log_path.open("w", encoding="utf-8") as stream:
        stream.write(subprocess.list2cmdline([str(arg) for arg in args]) + "\n\n")
        stream.flush()
        try:
            subprocess.run(
                args, cwd=folder, stdout=stream, stderr=subprocess.STDOUT,
                timeout=60, check=True,
            )
        except (OSError, subprocess.SubprocessError) as exc:
            raise RuntimeError(f"{exc}. См. {log_path}") from exc
    return log_path.read_text(encoding="utf-8", errors="replace")


def build(folder, spin, gcc, source, defines=(), structural=False):
    (folder / "main.pml").write_text(source, encoding="utf-8")
    shutil.copyfile(ROOT / "elcan.pml", folder / "elcan.pml")
    command([spin, *defines, "-a", "main.pml"], folder, "generate.log")
    suffix = ".exe" if os.name == "nt" else ""
    verifier = folder / ("pan" + suffix)
    flags = ["-DSAFETY", "-DNOCLAIM"] if structural else []
    command([gcc, "-O2", *flags, "-o", str(verifier), "pan.c"], folder, "compile.log")
    return verifier


def check(folder, verifier, spin, name, counterexample=False, defines=()):
    args = [str(verifier), "-m10000", "-w16", "-b"]
    if name == "structure":
        args.append("-q")
    else:
        args += ["-a", "-N", name]
    log = command(args, folder, f"{name}.log")
    errors = re.search(r"\berrors:\s*(\d+)", log)
    states = re.search(r"^\s*([\d.e+]+) states, stored", log, re.M)
    mode = (
        r"invalid end states\s+\+" if name == "structure"
        else r"acceptance\s+cycles\s+\+"
    )
    if (
        not errors or not states or not re.search(mode, log)
        or "Full statespace search" not in log
        or re.search(r"max search depth|depth limit reached|out of memory|"
                     r"cannot allocate|vectorsz is too small", log, re.I)
    ):
        raise RuntimeError(f"Нет полного результата SPIN: {folder / (name + '.log')}")

    count = int(errors[1])
    trace = None
    if count:
        trail = folder / "main.pml.trail"
        saved = folder / f"{name}.trail"
        if not trail.is_file():
            raise RuntimeError(f"Отсутствует контрпример для {name}")
        trail.replace(saved)
        trace = folder / f"{name}.replay.txt"
        replay = command(
            [spin, *defines, "-t", "-p", "-g", "-l", "-k", saved.name, "main.pml"],
            folder, trace.name,
        )
        if "trail ends" not in replay:
            raise RuntimeError(f"Контрпример не воспроизвёлся: {trace}")
    expected_errors = int(counterexample)
    passed = count == expected_errors and (
        counterexample or "search not completed" not in log.lower()
    )
    return {
        "name": name, "passed": passed, "expected_errors": expected_errors,
        "errors": count, "states": states[1], "replay": str(trace) if trace else None,
    }


def main():
    bundled = ROOT.parent / "lab1_temporal_logic" / ".tools" / "bin" / "spin"
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--spin", default=os.environ.get("SPIN") or
                        (str(bundled) if bundled.is_file() else "spin"))
    parser.add_argument("--cc", default=os.environ.get("CC") or "gcc")
    options = parser.parse_args()
    spin, gcc = (shutil.which(options.spin), shutil.which(options.cc))
    if not spin or not gcc:
        parser.error("Нужны SPIN и GCC. Укажите пути через --spin и --cc.")
    spin, gcc = str(Path(spin).resolve()), str(Path(gcc).resolve())
    output = ROOT / "build"
    output.mkdir(exist_ok=True)
    run = Path(tempfile.mkdtemp(prefix="run_", dir=output))
    print(f"Артефакты: {run}", flush=True)

    try:
        source = (ROOT / "properties.pml").read_text(encoding="utf-8")
        scenarios = json.loads((ROOT / "cases.json").read_text(encoding="utf-8"))
        claims = re.findall(r"^ltl\s+(\w+)\s*\{", source, re.M)
        if len(claims) != 11:
            raise RuntimeError("Ожидаются 10 требований и одно свойство завершения")
        if len({case["id"] for case in scenarios}) != len(scenarios):
            raise RuntimeError("Повторяющийся ID сценария")
        # A reachability witness alone would allow an alternative wrong outcome.
        source += '\nltl scenario_outcomes { [] (pc_finished -> witnessed) }\n'
        for case in scenarios:
            case["claim"] = "reach_" + case["name"]
            source += f'\nltl {case["claim"]} {{ [] !(scenario == {case["id"]} && witnessed) }}\n'

        command([spin, "-V"], run, "spin_version.log")
        command([gcc, "--version"], run, "gcc_version.log")
        rows = []

        def verify(folder, verifier, name, expected=False, defines=()):
            row = check(folder, verifier, spin, name, expected, defines)
            rows.append(row)
            status = "PASS" if row["passed"] else "FAIL"
            print(f"[{status}] {name}: errors={row['errors']}, states={row['states']}", flush=True)
            return row

        folder = run / "structure"
        folder.mkdir()
        verifier = build(folder, spin, gcc, '#include "elcan.pml"\n', structural=True)
        verify(folder, verifier, "structure")

        folder = run / "baseline"
        folder.mkdir()
        verifier = build(folder, spin, gcc, source)
        for name in claims:
            verify(folder, verifier, name)
        verify(folder, verifier, "scenario_outcomes")
        for case in scenarios:
            row = verify(folder, verifier, case["claim"], expected=True)
            row["scenario_expectation"] = case["expect"]

        folder = run / "early_commit_demo"
        folder.mkdir()
        defines = ["-DBROKEN_COMMIT", "-DONLY_EARLY_COMMIT"]
        verifier = build(folder, spin, gcc, source, defines)
        row = verify(folder, verifier, "p09_commit_requires_verified", True, defines)
        if row["replay"]:
            replay = Path(row["replay"]).read_text(encoding="utf-8")
            if "DEMO early COMMIT: blocks=1" not in replay:
                row["passed"] = False

        passed = sum(row["passed"] for row in rows)
        summary = {"total": len(rows), "passed": passed, "checks": rows}
        (run / "summary.json").write_text(
            json.dumps(summary, ensure_ascii=False, indent=2) + "\n", encoding="utf-8"
        )
        print(f"Итого: {passed}/{len(rows)}")
        return 0 if passed == len(rows) else 1
    except (OSError, ValueError, RuntimeError) as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main())
