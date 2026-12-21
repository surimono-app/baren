"""Measure complete native CLI builds of small, reproducible examples."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import platform
import signal
import statistics
import subprocess
import sys
import tempfile
import time

PROCESS_TIMEOUT = 90
ROOT = Path(__file__).resolve().parents[1]
SAMPLES = {"minimal": 1, "references": 2, "hundred": 100}


def digest(path):
    h = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()


def inventory(cli):
    # SwiftPM builds keep the HTML assets alongside the executable.
    resources = {}
    for target in ("BarenCLI", "BarenHTMLAssets"):
        before = len(resources)
        for suffix in ("bundle", "resources"):
            folder = cli.parent / f"Baren_{target}.{suffix}"
            if folder.is_dir():
                for path in sorted(folder.rglob("*")):
                    if path.is_file():
                        resources[path.relative_to(cli.parent).as_posix()] = digest(path)
        if len(resources) == before:
            raise ValueError(f"Missing SwiftPM resources for {target} beside {cli.name}")
    return {"sha256": digest(cli), "resources": resources}


def sample(name):
    if name != "hundred":
        return (ROOT / "Examples" / name / "main.tex").read_bytes()
    pages = [
        rf"\noindent Sheet {i}. A measured fraction $\frac{{a+b}}{{c}}$.\par"
        for i in range(1, 101)
    ]
    body = "\n\\newpage\n".join(pages)
    return ("\\documentclass{baren}\n\\begin{document}\n" + body + "\n\\end{document}\n").encode()


def peak_bytes(value, system):
    if system == "Darwin":
        return value
    if system == "Linux":
        return value * 1024
    raise ValueError("Peak RSS units are defined here for macOS and Linux only")


def inspect_output(directory, pages):
    document = directory / "pages.json"
    auxiliary = directory / "current" / "auxiliary.json"
    html = directory / "index.html"
    data = json.loads(document.read_bytes())
    aux = json.loads(auxiliary.read_bytes())
    if not isinstance(data["pages"], list) or len(data["pages"]) != pages or not html.stat().st_size:
        raise ValueError("Unexpected page count or empty HTML")
    if not 1 <= aux["passes"] <= 5 or aux["status"] not in ("singlePass", "stable") or aux["unresolved"]:
        raise ValueError("References did not converge")
    return {
        "pages": pages, "passes": aux["passes"], "status": aux["status"],
        "sha256": {p.name: digest(p) for p in (document, auxiliary, html)},
    }


def wait_for_usage(pid, timeout):
    # This single-threaded command owns its timer. Polling would bias short samples.
    def expired(*_):
        raise TimeoutError(f"Child exceeded {timeout} seconds")

    if signal.getitimer(signal.ITIMER_REAL) != (0, 0):
        raise ValueError("Measurement needs an unused process timer")
    previous = signal.signal(signal.SIGALRM, expired)
    try:
        signal.setitimer(signal.ITIMER_REAL, timeout)
        return os.wait4(pid, 0)
    finally:
        signal.setitimer(signal.ITIMER_REAL, 0)
        signal.signal(signal.SIGALRM, previous)


def run_child(command, timeout=PROCESS_TIMEOUT):
    with tempfile.TemporaryFile() as errors:
        start = time.perf_counter_ns()
        with subprocess.Popen(command, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=errors) as child:
            try:
                _, status, usage = wait_for_usage(child.pid, timeout)
                elapsed = time.perf_counter_ns() - start
                child.returncode = os.waitstatus_to_exitcode(status)
            except BaseException:
                child.kill()
                raise
        errors.seek(0)
        diagnostics = errors.read()
        if child.returncode:
            raise ValueError(f"{Path(command[0]).name} exited with {child.returncode}: {diagnostics.decode(errors='replace')}")
        return diagnostics, {
            "wallNS": elapsed,
            "cpuUS": round((usage.ru_utime + usage.ru_stime) * 1_000_000),
            "peakRSSBytes": peak_bytes(usage.ru_maxrss, platform.system()),
        }


def trial(cli, entry, pages):
    with tempfile.TemporaryDirectory(prefix="baren-output-") as tmp:
        out = Path(tmp) / "build"
        command = [str(cli), "build", str(entry), "-o", str(out), "--max-passes", "5",
                   "--timeout-ms", "30000"]
        # On some systems the child can inherit a high-water mark at launch.
        # Keep a control beside every sample. Never subtract it from Baren's peak.
        control = "/usr/bin/true" if Path("/usr/bin/true").is_file() else "/bin/true"
        _, launch = run_child([control])
        diagnostics, row = run_child(command)
        output = inspect_output(out, pages)
        output["sha256"]["stderr"] = hashlib.sha256(diagnostics).hexdigest()
        return output, {**row, "controlPeakRSSBytes": launch["peakRSSBytes"]}


def measure(clis, name, repeats):
    peak_bytes(0, platform.system())
    if not clis or repeats < 1:
        raise ValueError("Choose at least one executable and one run")
    executables = {label: inventory(cli) for label, cli in clis.items()}
    samples = []
    reference = None
    with tempfile.TemporaryDirectory(prefix="baren-input-") as tmp:
        entry = Path(tmp) / "main.tex"
        entry.write_bytes(sample(name))
        source = digest(entry)
        for index in range(repeats):
            for label in (list(clis) if index % 2 == 0 else list(reversed(clis))):
                output, row = trial(clis[label], entry, SAMPLES[name])
                if reference is None:
                    reference = output
                if reference != output:
                    raise ValueError(f"Different output in {label}, trial {index + 1}")
                samples.append({"trial": index + 1, "label": label, **row})
        if source != digest(entry):
            raise ValueError("Input changed during measurement")
    if executables != {label: inventory(cli) for label, cli in clis.items()}:
        raise ValueError("Executable changed during measurement")
    medians = {
        label: {key: statistics.median(row[key] for row in samples if row["label"] == label)
                for key in ("wallNS", "cpuUS", "peakRSSBytes")}
        for label in clis
    }
    return {
        "profile": "fresh-process-build", "system": platform.system(), "release": platform.release(),
        "machine": platform.machine(), "case": name, "sourceSHA256": source,
        "executables": executables, "maxPasses": 5, "compileTimeoutMS": 30000,
        "waitTimeoutSeconds": PROCESS_TIMEOUT,
        "output": reference, "samples": samples, "medians": medians,
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cli", type=Path, required=True)
    parser.add_argument("--baseline", type=Path)
    parser.add_argument("--sample", choices=SAMPLES, default="references")
    parser.add_argument("--runs", type=int, default=5)
    args = parser.parse_args()
    if not 1 <= args.runs <= 100:
        parser.error("--runs must be between 1 and 100")
    clis = {"baseline": args.baseline.resolve()} if args.baseline else {}
    clis["candidate"] = args.cli.resolve()
    try:
        report = measure(clis, args.sample, args.runs)
    except (ValueError, KeyError, TypeError, OSError) as error:
        parser.error(str(error))
    print(json.dumps(report, indent=2, sort_keys=True))


if __name__ == "__main__":
    main()
