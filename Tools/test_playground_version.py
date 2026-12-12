import unittest

from build_playground import ROOT, read, source_version


class PlaygroundVersionTests(unittest.TestCase):
    def test_current_source_has_one_cli_version(self):
        cli = read(ROOT / "Sources/BarenCLI/main.swift")
        self.assertIn(f'private let version = "{source_version(cli)}"', cli)

    def test_release_and_prerelease_versions(self):
        for value in ("1.2.3", "0.43.0-prototype", "1.2.3-rc.1"):
            self.assertEqual(source_version(f'private let version = "{value}"\n'), value)

    def test_missing_ambiguous_and_unsafe_versions_fail_the_build(self):
        line = 'private let version = "1.2.3"\n'
        for source in ("", line * 2, line.replace("1.2.3", "1.2.3-<tag>")):
            with self.assertRaisesRegex(ValueError, "one Baren CLI version"):
                source_version(source)
