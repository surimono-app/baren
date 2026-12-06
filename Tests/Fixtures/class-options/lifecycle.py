"""Exercise option lifecycle edge cases against the same files on LaTeX and Baren."""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory

sys.path.insert(0, str(Path(__file__).resolve().parents[3] / "Tools"))
from serve_playground import reference_runtime, run_tex


def project(preamble, classes=None):
    return {"main.tex": preamble + r"\begin{document}X\end{document}",
            "base.cls": r"\def\normalsize{}", **(classes or {})}


def examples():
    base = r"\documentclass{base}"
    first = r"\DeclareOption*{\typeout{BAREN:A=\CurrentOption}}\ProcessOptions*"
    forward = {"first.sty": first, "proxy.sty": r"\RequirePackageWithOptions{first}"}
    yield "forward-loaded", project(base + r"\usepackage[a]{first}\usepackage[b]{proxy}\usepackage[b]{first}", forward), ["BAREN:A=a"]
    yield "forward-fresh", project(base + r"\usepackage[b]{proxy}", forward), ["BAREN:A=b"]
    yield "forward-list", project(base + r"\usepackage[b]{proxy}", {
        "proxy.sty": r"\RequirePackageWithOptions{first,second}",
        "first.sty": first + r"\RequirePackage[explicit]{second}",
        "second.sty": r"\DeclareOption*{\typeout{BAREN:B=\CurrentOption}}\ProcessOptions*"
    }), ["BAREN:B=explicit"]

    sample = base + r"\usepackage[a,b]{sample}"
    decl = (r"\DeclareOption{a}{\typeout{BAREN:A}}\DeclareOption{b}{\ExecuteOptions{a}\typeout{BAREN:B}}"
            r"\DeclareOption*{\typeout{BAREN:OTHER=\CurrentOption}}")
    for name, commands, markers in [
        ("repeat", r"\ProcessOptions\ExecuteOptions{a}\ProcessOptions", []),
        ("repeat-star", r"\ProcessOptions\ProcessOptions*", ["BAREN:OTHER=a", "BAREN:OTHER=b"]),
        ("redeclare", r"\ProcessOptions\DeclareOption{b}{\typeout{BAREN:NEW}}\ProcessOptions", ["BAREN:NEW"]),
    ]:
        yield name, project(sample, {"sample.sty": decl + commands}), ["BAREN:A", "BAREN:B", *markers]
    for name, command in [("require",r"\RequirePackage{dep}"), ("load",r"\LoadClass{base}")]:
        yield "restricted-" + name, project(r"\documentclass[a]{sample}", {
            "sample.cls": r"\DeclareOption{a}{" + command + r"}\ProcessOptions", "dep.sty":""
        }), "Options Section"

    for phase, command in [("normal", r"\ProcessOptions"), ("star", r"\ProcessOptions*"), ("defaults", r"\ExecuteOptions{a,b}")]:
        for scanner, number in [("literal","1"), ("expression",r"\number\numexpr1")]:
            cls = (r"\def\normalsize{}\def\record#1{\typeout{BAREN:#1}}\DeclareOption{a}{\count207=" + number +
                   r"}\DeclareOption{b}{\ifnum\count207=1 \record{OK}\else\record{STALE}\fi}" + command)
            yield f"numeric-{phase}-{scanner}", project(r"\documentclass[a,b]{sample}", {"sample.cls":cls}), ["BAREN:OK"]
    yield "class-eof", project(r"\documentclass{outer}\ifnum\count207=1 \typeout{BAREN:OK}\else\typeout{BAREN:STALE}\fi",
                               {"outer.cls":r"\LoadClass{base}\count207=1%"}), ["BAREN:OK"]


def run_wasm(binary, cases):
    js = """
    const fs = require('node:fs');
    require(process.argv[1]);
    (async () => {
      const module = await WebAssembly.compile(fs.readFileSync(process.argv[2]));
      const entries = JSON.parse(fs.readFileSync(0, 'utf8'));
      const results = {};
      for (const [name, files] of entries) {
        try {
          const document = await BarenWASI.run(module, {entry:'main.tex', files});
          results[name] = [true, document.messages.join('\\n')];
        } catch (error) { results[name] = [false, error.message]; }
      }
      console.log(JSON.stringify(results));
    })().catch(error => { console.error(error); process.exitCode = 1; });
    """
    host = Path(__file__).resolve().parents[3] / "Web/wasi-host.js"
    request = [(name, files) for name, files, _ in cases]
    result = subprocess.run(["node", "-e", js, str(host), str(binary.resolve())],
                            input=json.dumps(request), capture_output=True, text=True, check=True, timeout=120)
    return json.loads(result.stdout)


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("--texmf-dist", type=Path)
    cli.add_argument("--native", type=Path, required=True)
    cli.add_argument("--wasm", type=Path)
    args = cli.parse_args()
    cases = list(examples())
    wasm = run_wasm(args.wasm, cases) if args.wasm else {}
    report = {}
    with reference_runtime(args.texmf_dist) as (engine, env):
        for name, files, expected in cases:
            with TemporaryDirectory() as temp:
                work = Path(temp)
                for path, source in files.items():
                    (work / path).write_text(source, encoding="ascii")
                try:
                    reference = run_tex([engine, "-no-shell-escape", "-halt-on-error", "-interaction=nonstopmode",
                                         "-fmt=pdflatex", "-progname=pdflatex", r"\pdfoutput=0 \input{main.tex}"], work, env, 20)
                    ref_ok, ref_text = True, reference.decode("utf-8", "replace")
                except ValueError as error:
                    ref_ok, ref_text = False, str(error)
                swift = subprocess.run([str(args.native.resolve()), "check", str(work / "main.tex")],
                                       capture_output=True, text=True, timeout=30)
                observations = [("reference", ref_ok, ref_text), ("native", swift.returncode == 0, swift.stderr)]
                if args.wasm:
                    ok, text = wasm[name]
                    observations.append(("wasm", ok, text))
                for key, ok, text in observations:
                    if isinstance(expected, str):
                        if ok or expected not in text:
                            raise ValueError(f"{name} {key}: expected diagnostic {expected!r}, got {text!r}")
                    else:
                        actual = [line for line in text.splitlines() if line.startswith("BAREN:")]
                        if not ok or actual != expected:
                            raise ValueError(f"{name} {key}: expected {expected!r}, got {text!r}")
                report[name] = {"checked": [item[0] for item in observations], "expected": expected,
                                "input_sha256": {p: hashlib.sha256(s.encode("ascii")).hexdigest() for p,s in files.items()}}
    print(json.dumps(report, indent=2))


if __name__ == "__main__":
    main()
