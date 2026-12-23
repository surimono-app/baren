"""Check that the public documents still describe the files in this tree."""

from pathlib import Path
import re
import unittest
from urllib.parse import unquote

ROOT = Path(__file__).resolve().parents[1]


def documents():
    yield from (ROOT / name for name in ("README.md", "THIRD_PARTY_NOTICES.md", "Web/README.md"))
    yield from sorted((ROOT / "Tools").glob("*.md"))
    for folder in ("Notices", "Examples"):
        yield from sorted((ROOT / folder).rglob("*.md"))


def prose(path):
    return re.sub(r"^(```|~~~).*?^\1", "", path.read_text(encoding="utf-8"), flags=re.M | re.S)


def anchors(path):
    found = set()
    for title in re.findall(r"^#{1,6} +(.+?) *$", prose(path), flags=re.M):
        title = re.sub(r"\[([^]]*)\]\([^)]*\)", r"\1", title).lower()
        slug = re.sub(r"[^\w\- ]", "", title).replace(" ", "-")
        name, count = slug, 0
        while name in found:
            count += 1
            name = f"{slug}-{count}"
        found.add(name)
    return found


def links(path):
    for target in re.findall(r"\]\(([^)\s]+)\)", prose(path)):
        if not re.match(r"[a-z][a-z0-9+.-]*:", target):
            name, _, anchor = target.partition("#")
            yield target, (path.parent / unquote(name)).resolve() if name else path, anchor


class PublicDocumentTests(unittest.TestCase):
    def test_relative_links_resolve(self):
        for path in documents():
            for target, destination, anchor in links(path):
                with self.subTest(document=str(path.relative_to(ROOT)), link=target):
                    self.assertTrue(destination.is_relative_to(ROOT) and destination.exists())
                    if anchor and destination.suffix == ".md":
                        self.assertIn(anchor, anchors(destination))

    def test_notice_index_reaches_every_notice(self):
        index = ROOT / "THIRD_PARTY_NOTICES.md"
        linked = {destination for _, destination, _ in links(index)}
        notices = set((ROOT / "Notices").glob("*.md")) | set((ROOT / "Notices").glob("*/README.md"))
        missing = sorted(str(path.relative_to(ROOT)) for path in notices if path.resolve() not in linked)
        self.assertEqual(missing, [])

    def test_command_and_generator_tables_are_complete(self):
        source = (ROOT / "Sources/BarenCLI/main.swift").read_text(encoding="utf-8")
        usage = source.split('let help = """', 1)[1].split('"""', 1)[0]
        commands = set(re.findall(r"^  baren ([a-z][a-z-]*)", usage, flags=re.M)) | {"diagnose"}
        guide = (ROOT / "README.md").read_text(encoding="utf-8")
        section = guide.split("\n## Command-line features\n", 1)[1].split("\n## ", 1)[0]
        rows = "\n".join(line.split("|")[1] for line in section.splitlines() if line.startswith("| `"))
        self.assertEqual(sorted(commands - set(re.findall(r"`([a-z-]+)`", rows))), [])

        guide = (ROOT / "Tools/README.md").read_text(encoding="utf-8")
        generators = {path.name for path in (ROOT / "Tools").glob("build_*")}
        self.assertEqual(sorted(name for name in generators if f"`{name}`" not in guide), [])

    def test_every_request_operation_is_in_the_web_guide(self):
        source = (ROOT / "Sources/BarenWasm/main.swift").read_text(encoding="utf-8")
        cases = re.search(r"enum CompileOperation[^{]*{\s*case ([^\n]*)", source).group(1)
        operations = set(re.split(r",\s*", cases)) | set(re.findall(r'operation == "([A-Za-z]+)"', source))
        self.assertIn("compileProject", operations)
        guide = (ROOT / "Web/README.md").read_text(encoding="utf-8")
        rows = "\n".join(line for line in guide.splitlines() if line.startswith("|"))
        self.assertEqual(sorted(name for name in operations if f'`"{name}"`' not in rows), [])


if __name__ == "__main__":
    unittest.main()
