"""Compare the option trace from this exact fixture with the installed LaTeX and Baren."""
import argparse
import hashlib
import json
from pathlib import Path
from shutil import copyfile
import subprocess
import sys
from tempfile import TemporaryDirectory

FIXTURE = Path(__file__).resolve().parent
sys.path.insert(0, str(FIXTURE.parents[2] / "Tools"))
from serve_playground import reference_runtime, run_tex


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("--texmf-dist", type=Path)
    cli.add_argument("--native", type=Path)
    args = cli.parse_args()
    names = ["main.tex", "probeclass.cls", "probeopts.sty"]
    expected = (FIXTURE / "trace.txt").read_text(encoding="ascii").splitlines()
    report = {"sha256": {name: hashlib.sha256((FIXTURE / name).read_bytes()).hexdigest()
                         for name in names}}

    with reference_runtime(args.texmf_dist) as (engine, env), TemporaryDirectory() as temp:
        work = Path(temp)
        for name in names:
            copyfile(FIXTURE / name, work / name)
        result = run_tex([engine, "-no-shell-escape", "-no-parse-first-line", "-halt-on-error",
                          "-interaction=nonstopmode", "-fmt=pdflatex", "-progname=pdflatex",
                          r"\pdfoutput=0 \input{main.tex}"], work, env, 20)
        lines = result.decode("utf-8", "replace").splitlines()
        report["reference_format"] = next(line for line in lines if line.startswith("LaTeX2e "))
        report["reference"] = [line for line in lines if line.startswith("BAREN:")]
    if args.native:
        run = subprocess.run([args.native.resolve(), "check", FIXTURE / "main.tex"], check=True,
                             capture_output=True, text=True, timeout=30)
        report["native"] = [line for line in run.stderr.splitlines() if line.startswith("BAREN:")]
    for key in ("reference", "native"):
        if key in report and report[key] != expected:
            raise ValueError(f"{key}: {report[key]!r} differs from trace.txt")
    print(json.dumps(report, indent=2))


if __name__ == "__main__":
    main()
