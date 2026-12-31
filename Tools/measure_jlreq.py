#!/usr/bin/env python3
"""Experimental comparison of two locked upLaTeX releases on Linux x86-64.

Supply local copies of the listed TeX Live archives. This tool runs only the
pinned engine and upDVItype, with shell escape and font generation disabled.
It builds temporary formats and never modifies an installed TeX distribution.
See UPLATEX.md for the workload, version selection and timing boundaries.
"""
import argparse
import io
import json
import os
from pathlib import Path
import platform
import re
import statistics
import subprocess
import sys
import tarfile
import tempfile
import time

from measure_build import wait_for_usage
from upstream_dvi import observe_dvi
from verify_jlreq import REFERENCE, ROOT, digest, fingerprint


ENGINES = REFERENCE.with_name("jlreq-engines.json")
YEARS = ("2024", "2025")
CLASS_DATE = "2024-10-04"
# All ten documents use the same dvips prologue, at the DVI origin
# on the first page. Fail on a changed special or an extra instruction.
EXPECTED_SPECIALS = [[0, 4736287, 4736287, "header=l3backend-dvips.pro"]]
MAX_ARCHIVE = 32 * 1024 * 1024
MAX_MEMBER = 16 * 1024 * 1024
COMMON = ["-no-shell-escape", "-no-parse-first-line", "-recorder", "-halt-on-error",
          "-interaction=nonstopmode", "-progname=uplatex", "-kanji=utf8", "-no-guess-input-enc"]


def require(condition, message):
    if not condition:
        raise ValueError(message)


def archive_path(year, name):
    return Path(year) / "archive" / (name + ".tar.xz")


def unpack(path, package, directory):
    """Authenticate all bytes before reading any member. Never follow archive links."""
    require(path.is_file() and 0 < package["bytes"] <= MAX_ARCHIVE, f"Missing or oversized archive {path}")
    with path.open("rb") as source:
        data = source.read(package["bytes"] + 1)
    require(len(data) == package["bytes"] and digest(data) == package["sha256"],
            f"Archive does not match the lock for {path.name}")
    wanted = set(package["members"])
    require(len(wanted) == len(package["members"]), "Duplicate member in archive lock")
    seen = set()
    with tarfile.open(fileobj=io.BytesIO(data), mode="r:xz") as archive:
        for member in archive:
            if member.name not in wanted:
                continue
            name = Path(member.name).name
            require(member.isfile() and 0 < member.size <= MAX_MEMBER and
                    re.fullmatch(r"[A-Za-z0-9_][A-Za-z0-9_.+-]*", name),
                    f"Expected a bounded regular file for {member.name}")
            # Use a fresh, flat tree. Each basename must identify a single file.
            with archive.extractfile(member) as source:
                payload = source.read()
            require(len(payload) == member.size, f"Truncated archive member {name}")
            dest = directory / ("uptex" if name == "euptex" else name)
            with dest.open("xb") as output:
                output.write(payload)
            dest.chmod(0o500 if dest.name in ("uptex", "updvitype") else 0o400)
            seen.add(member.name)
    require(wanted == seen, f"Missing archive member in {path.name}")


def patterns(original, expected):
    """Select the identical English, dummy and empty pattern sets from each distribution."""
    rows = [s for s in original.splitlines() if s.strip() and not s.startswith("%")]
    data = ("\n".join(rows[:6]) + "\n").encode()
    require(digest(data) == expected, "Unexpected hyphenation configuration")
    return data


def environment(tree, formats, empty):
    # No inherited TeX search paths. In particular, no trailing empty path
    # components that could fall back to an installed tree.
    return dict(PATH=str(tree), HOME=str(empty), LC_ALL="C.UTF-8", TZ="UTC",
                TEXMFCNF=str(tree), TEXMF=str(tree), TEXMFROOT=str(tree),
                TEXMFDIST=str(tree), TEXMFDBS=str(empty), TEXMFHOME=str(empty),
                TEXMFCONFIG=str(empty), TEXMFVAR=str(empty), TEXMFLOCAL=str(empty),
                TEXMFSYSCONFIG=str(empty), TEXMFSYSVAR=str(empty),
                TEXINPUTS=".:" + str(tree), TFMFONTS=".:" + str(tree),
                TEXFORMATS=str(formats), openin_any="p", openout_any="p",
                shell_escape="f", MKTEXPK="0", MKTEXTFM="0", MKTEXTEX="0",
                MKTEXFMT="0", SOURCE_DATE_EPOCH="1735689600", FORCE_SOURCE_DATE="1")


def run(command, job, env, timeout=120):
    """Measure one fresh process. Keep output processing outside the timer."""
    with tempfile.TemporaryFile() as output:
        start = time.perf_counter_ns()
        with subprocess.Popen(command, cwd=job, env=env, stdin=subprocess.DEVNULL,
                              stdout=output, stderr=subprocess.STDOUT) as child:
            try:
                _, status, usage = wait_for_usage(child.pid, timeout)
                wall = time.perf_counter_ns() - start
                child.returncode = os.waitstatus_to_exitcode(status)
            except BaseException:
                child.kill()
                raise
        output.seek(0)
        data = output.read(MAX_MEMBER + 1)
    require(len(data) <= MAX_MEMBER, "Unexpectedly large TeX output")
    if child.returncode:
        raise ValueError(f"{Path(command[0]).name} failed\n{data[-850:].decode(errors='replace')}")
    return data, wall, round((usage.ru_utime + usage.ru_stime) * 1_000_000)


def check_inputs(job, roots, name, expected_inputs, expected_output):
    lines = (job / (name + ".fls")).read_text().splitlines()
    require(lines and lines[0] == f"PWD {job}", "Unexpected TeX working directory")
    inputs, outputs = set(), set()
    for line in lines[1:]:
        kind, separator, value = line.partition(" ")
        require(separator and value and kind in ("INPUT", "OUTPUT"), "Malformed TeX recorder output")
        path = (job / value).resolve()
        if not path.is_relative_to(job):
            require(kind == "INPUT" and any(path.is_relative_to(root) for root in roots),
                    f"Unexpected external TeX access to {path.name}")
        (inputs if kind == "INPUT" else outputs).add(path)
    require(inputs.issuperset(expected_inputs) and expected_output in outputs, "Incomplete TeX recorder output")


def observations(log, aux, listing):
    result = observe_dvi(listing)
    pages = result["pages"]
    first = b"\\relax \n"
    last = (r"\gdef \@abspage@last{" + str(pages) + "}\n").encode()
    require(aux.startswith(first) and aux.endswith(last), "Unexpected auxiliary file envelope")
    messages = {}
    for line in log.splitlines():
        if line.startswith("BAREN-"):
            match = re.fullmatch(r"BAREN-([\w-]+)=(-?\d+|PASS|DIFFERENT)", line)
            require(match and match[1] not in messages, f"Unexpected trace {line!r}")
            messages[match[1]] = match[2]
    record = dict(pages=pages, glyphs=fingerprint(result["glyphs"]), rules=fingerprint(result["rules"]),
                  observations=messages, auxiliary=digest(aux[len(first):-len(last)]))
    counts = dict(pages=pages, glyphs=len(result["glyphs"]), rules=len(result["rules"]))
    return record, counts, result["specials"]


class Release:
    def __init__(self, year, directory, archives, lock, references):
        self.year = year
        self.info = lock[year]
        self.kernel = references["kernels"][year + "-11-01"]
        self.formats = directory / ("formats-" + year)
        self.tree = self.formats / "inputs"
        empty = self.formats / "empty"
        for path in (self.formats, self.tree, empty):
            path.mkdir()
        for name, package in self.info["packages"].items():
            unpack(archives / archive_path(year, name), package, self.tree)
        self.env = environment(self.tree, self.formats, empty)
        self.engine = self.tree / "uptex"
        self.tracer = self.tree / "updvitype"
        self.identity = dict(executable=digest(self.engine.read_bytes()),
                             updvitype=digest(self.tracer.read_bytes()))
        require(all(self.identity[key] == self.info[key] for key in self.identity),
                f"Unexpected executable in {year}")
        self.data = {}
        for name, sha in {**self.kernel["files"], **self.kernel["metrics"]}.items():
            raw = (self.tree / name).read_bytes()
            require(digest(raw) == sha, f"Unpinned input {year} {name}")
            self.data[name] = raw
        language = patterns((self.tree / "language.dat").read_text(), self.info["hyphenation"])
        (self.formats / "language.dat").write_bytes(language)
        # upTeX embeds the input filenames in its format. Use paths relative to
        # this isolated directory so the temporary root cannot change the dump.
        init_env = environment(Path("inputs"), Path("."), Path("empty"))
        output, _, _ = run([self.engine, *COMMON, "-ini", "-etex", "-jobname=uplatex", "uplatex.ini"],
                           self.formats, init_env, timeout=300)
        require(b"Beginning to dump" in output and b"\n!" not in output, "Failed to build upLaTeX")
        self.fmt = self.formats / "uplatex.fmt"
        check_inputs(self.formats, [self.tree], "uplatex",
                     [self.tree / "uplatex.ini", self.formats / "language.dat"], self.fmt)
        self.identity["format"] = digest(self.fmt.read_bytes())
        require(self.identity["format"] == self.info["format"], f"Unexpected upLaTeX format for {year}")

    def compile(self, case, content, dependencies):
        with tempfile.TemporaryDirectory(prefix="job-", dir=self.formats.parent) as temp:
            folder = Path(temp)
            sources = {**dependencies, "main.tex": content}
            for name, raw in sources.items():
                require(Path(name).name == name and name != "..", "Invalid project filename")
                with (folder / name).open("xb") as output:
                    output.write(raw)
            wall = cpu = 0
            for _ in range(2):
                data, elapsed, work = run([self.engine, *COMMON, "-fmt=uplatex", "main.tex"],
                                          folder, self.env)
                wall += elapsed
                cpu += work
                require(b"Output written on main.dvi" in data and b"\n!" not in data,
                        "upLaTeX did not produce a complete DVI file")
                check_inputs(folder, [self.tree, self.formats], "main",
                             [folder / "main.tex", folder / "jlreq.cls", self.fmt], folder / "main.dvi")
            require(all((folder / name).read_bytes() == raw for name, raw in sources.items()),
                    "A source changed during compilation")
            log = (folder / "main.log").read_text()
            header = log.splitlines()[0]
            require(f"(TeX Live {self.year})" in header and
                    header == self.identity.setdefault("banner", header), "Unexpected engine banner")
            for banner in self.kernel["engine"][1:]:
                require(banner in log, f"Unexpected kernel for {self.year}")
            report, _, _ = run([self.tracer, "-kanji=utf8", "-output-level=4",
                                "-show-opcodes", "main.dvi"], folder, self.env)
            aux = (folder / "main.aux").read_bytes()
            record, counts, specials = observations(log, aux, report.decode())
            require(specials == EXPECTED_SPECIALS, f"Changed DVI specials for {case['source']}")
            require(record == case["expected"], f"Changed layout, trace or auxiliary data for {case['source']}")
            return dict(wallNS=wall, cpuUS=cpu, counts=counts,
                        dvi=digest((folder / "main.dvi").read_bytes()), auxiliary=digest(aux))


def trial_order(case_index, trial):
    """Balance the first engine within both a trial and each case's trial pairs."""
    return YEARS if (case_index + trial) % 2 == 0 else YEARS[::-1]


def compare(releases, reference, trials):
    # The 2025 archive ships a newer class. Hold the class fixed and vary the
    # engine, kernel and associated support files as a single release profile.
    classes = {}
    for name, expected in reference["classes"][CLASS_DATE]["files"].items():
        raw = (releases["2024"].tree / name).read_bytes()
        require(digest(raw) == expected, f"Wrong jlreq class file {name}")
        classes[name] = raw

    cases = []
    for key, case in reference["fixtures"].items():
        raw = (ROOT / case["source"]).read_bytes()
        require(digest(raw) == case["sha256"], f"Changed fixture {key}")
        inputs = {}
        for year, release in releases.items():
            all_files = {**release.data, **classes}
            files = reference["commonInputs"] + case.get("extra", [])
            inputs[year] = {name: all_files[name] for name in files}
        cases.append((key, case, raw, inputs))
    require(len(cases) == 10, "Expected the ten locked horizontal jlreq fixtures")
    result = {
        year: {"identity": release.identity, "cases": {}, "trials": []}
        for year, release in releases.items()
    }
    # Include the warmup in the layout and byte stability checks only.
    for trial in range(trials + 1):
        totals = {year: dict(wallNS=0, cpuUS=0) for year in YEARS}
        for index, (key, case, raw, inputs) in enumerate(cases):
            for year in trial_order(index, trial):
                observation = releases[year].compile(case, raw, inputs[year])
                for field in totals[year]:
                    totals[year][field] += observation.pop(field)
                saved = result[year]["cases"].setdefault(key, observation)
                require(saved == observation, f"Unstable output for {key} on {year}")
        if trial:
            for year in YEARS:
                result[year]["trials"].append(totals[year])

    for summary in result.values():
        summary["counts"] = {
            key: sum(case["counts"][key] for case in summary["cases"].values())
            for key in ("pages", "glyphs", "rules")
        }
        if trials:
            summary["median"] = {
                field: statistics.median(row[field] for row in summary["trials"])
                for field in ("wallNS", "cpuUS")
            }
    return result


def comparison(result):
    """Separate changes in the DVI encoding from changes in the observed layout."""
    old, new = (result[year] for year in YEARS)
    cases = old["cases"]
    require(cases.keys() == new["cases"].keys(), "Mismatched cases")
    summary = dict(verifiedLayouts=len(cases))
    for field in ("dvi", "auxiliary"):
        summary[field + "BytesChanged"] = [
            name for name in cases if cases[name][field] != new["cases"][name][field]
        ]
    if old["trials"]:
        summary["medianChangePercent"] = {
            field: round(100 * (new["median"][field] / old["median"][field] - 1), 3)
            for field in ("wallNS", "cpuUS")
        }
    return summary


def program_digests():
    return {name: digest(Path(__file__).with_name(name).read_bytes())
            for name in ("measure_jlreq.py", "upstream_dvi.py", "verify_jlreq.py", "measure_build.py")}


def measure(archives, trials):
    require(platform.system() == "Linux" and platform.machine() == "x86_64",
            "The locked TeX Live binaries require x86-64 Linux")
    require(0 <= trials <= 20 and trials % 2 == 0, "Use zero or an even trial count up to 20")
    programs = program_digests()
    lock_bytes = ENGINES.read_bytes()
    reference_bytes = REFERENCE.read_bytes()
    lock = json.loads(lock_bytes)
    reference = json.loads(reference_bytes)
    with tempfile.TemporaryDirectory(prefix="baren-jlreq-") as temporary:
        directory = Path(temporary).resolve()
        require(re.fullmatch(r"/[A-Za-z0-9_./-]+", str(directory)),
                "Use only ASCII letters, digits, underscores, periods, slashes and hyphens "
                "in the temporary directory path")
        releases = {year: Release(year, directory, archives, lock, reference) for year in YEARS}
        result = compare(releases, reference, trials)
        for release in releases.values():
            require(digest(release.fmt.read_bytes()) == release.info["format"], "A format changed during use")
    require(programs == program_digests(), "Measurement program changed during use")
    return dict(classDate=CLASS_DATE, trials=trials, warmups=1, passes=2,
                measurement="Two fresh upLaTeX processes per source, summed over the ten fixtures",
                programs=programs, expectedSpecials=EXPECTED_SPECIALS, reference=digest(reference_bytes),
                lock=digest(lock_bytes), releases=result, comparison=comparison(result))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    group = parser.add_mutually_exclusive_group(required=True)
    group.add_argument("--list-archives", action="store_true", help="Print relative paths, without running TeX")
    group.add_argument("--archives", type=Path, help="Local root with YEAR/archive/*.tar.xz")
    parser.add_argument("--trials", type=int, default=6, help="Even trial count, or 0 to verify once")
    args = parser.parse_args()
    if args.list_archives:
        for year, profile in json.loads(ENGINES.read_bytes()).items():
            for name in profile["packages"]:
                print(archive_path(year, name))
        return
    try:
        result = measure(args.archives.resolve(), args.trials)
    except (OSError, TimeoutError, ValueError, tarfile.TarError) as exc:
        parser.exit(1, f"{exc}\n")
    json.dump(result, sys.stdout, indent=2, sort_keys=True)
    print()


if __name__ == "__main__":
    main()
