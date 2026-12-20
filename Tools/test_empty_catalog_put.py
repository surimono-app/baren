"""Keep the physical-DVI comparator's accepted PUT grammar finite."""
import json
import hashlib
from pathlib import Path
import re
import unittest

from catalog_put_special import PAYLOAD, parse_catalog_put

FIXTURES = Path(__file__).resolve().parents[1] / 'Tests/Fixtures/empty-catalog-put'


class EmptyCatalogPutParserTests(unittest.TestCase):
    def test_literal_delimiters_and_ascii_whitespace(self):
        for payload in (PAYLOAD, 'ps:SDict begin[{Catalog}<<>>/PUT pdfmark end',
                        '\tps:SDict\nbegin\r[\v{\fCatalog } << >> /PUT pdfmark end\t'):
            self.assertIsNotNone(parse_catalog_put(payload))
            self.assertIsNotNone(parse_catalog_put(payload.encode('ascii')))

    def test_original_fixture_boundaries_are_preserved(self):
        frozen = json.loads((FIXTURES / 'expected.json').read_bytes())
        for name, expected in frozen['cases'].items():
            raw = (FIXTURES / name).read_bytes()
            self.assertEqual(hashlib.sha256(raw).hexdigest(), expected['sha256'], name)
            source = raw.decode('utf-8')
            observed = 0
            # The fixed fixtures use one-line specials with balanced braces.
            for line in source.splitlines():
                for payload in re.findall(r'\\special\{(\s*ps:(?:[^{}]|\{[^{}]*\})*/PUT[^{}]*?end\s*)\}', line):
                    observed += 1
                    with self.subTest(name=name):
                        if expected['supported']:
                            self.assertIsNotNone(parse_catalog_put(payload))
                        else:
                            with self.assertRaises(ValueError):
                                parse_catalog_put(payload)
            self.assertEqual(observed, source.count('/PUT'), name)

    def test_nonempty_actions_objects_and_programs_reject(self):
        for body in ('{Catalog}<< /PageMode /UseNone >>', '{ThisPage}<<>>', '{Catalog}<<>> readonly',
                     '{Catalog} dup pop <<>>', '{Catalog}<< /OpenAction << /S /JavaScript >> >>',
                     '{Catalog}<< /OpenAction << /S /Launch /F (file) >> >>', '{Catalog}', '{Catalog}<<>> 1',
                     '{Catalog}< < > >', '{Catalog}<<>>%comment\n', '{Catalog}<<>>\u00a0', '{Catalog}<<>>\0'):
            with self.subTest(body=body), self.assertRaises(ValueError):
                parse_catalog_put('ps:SDict begin [ ' + body + ' /PUT pdfmark end')
        for payload in (PAYLOAD + ' 1 pop', PAYLOAD.replace('/PUT', '/PUTX'),
                        PAYLOAD.replace('/PUT pdfmark', '/PUTpdfmark'),
                        PAYLOAD.replace('pdfmark end', 'pdfmarkend'), ' ' * 4096 + PAYLOAD):
            with self.subTest(payload=payload[:80]), self.assertRaises(ValueError):
                parse_catalog_put(payload)

    def test_compact_preferences_and_language(self):
        body = '/ViewerPreferences<</DisplayDocTitle false>>/Lang(en-US)'
        self.assertEqual(parse_catalog_put(PAYLOAD.replace('<<>>', '<<' + body + '>>')),
                         dict(language='en-US', displayDocTitle=False))
        for bad in ('/Lang((en))', '/Lang(en)/Lang(ja)', '/Lang( en )', '/Lang(a)', body + body,
                    '/ViewerPreferences<</DisplayDocTitle false/HideToolbar true>>'):
            with self.subTest(bad=bad), self.assertRaises(ValueError):
                parse_catalog_put(PAYLOAD.replace('<<>>', '<<' + bad + '>>'))

    def test_other_specials_are_not_silently_skipped(self):
        for payload in ('ps: arbitrary code', 'header=test.pro',
                        'ps:SDict begin [/PageMode /UseNone /DOCVIEW pdfmark end'):
            self.assertIsNone(parse_catalog_put(payload))


if __name__ == '__main__':
    unittest.main()
