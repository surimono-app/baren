"""Verify the shared input staging for Baren and reference TeX."""
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest

from compare_tex_document import stage_project


class ProjectStagingTest(unittest.TestCase):
    def test_locale_data_is_staged_under_its_original_path(self):
        with TemporaryDirectory() as temp:
            root = Path(temp)
            entry = root / 'source' / 'main.tex'
            name = Path('locale/en/locale-example.ini')
            source = entry.parent / name
            source.parent.mkdir(parents=True)
            entry.write_text('Hello', encoding='utf-8')
            source.write_bytes(b'key = value\r\n')
            source.with_suffix('.ini.bak').write_text('backup', encoding='utf-8')

            staged = root / 'staged'
            stage_project(entry, staged)
            self.assertEqual((staged / name).read_bytes(), source.read_bytes())
            self.assertFalse((staged / name.with_suffix('.ini.bak')).exists())

            source.write_bytes(b'x' * (1_048_576 + 1))
            with self.assertRaisesRegex(ValueError, '1 MiB per file'):
                stage_project(entry, root / 'oversized')
