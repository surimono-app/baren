"""Exercise loopback access and response contracts without requiring TeX in unit tests."""
from http.client import HTTPConnection
from http.server import HTTPServer
import json
import threading
import unittest
from unittest.mock import patch

from serve_playground import PlaygroundHandler, project


class QuietHandler(PlaygroundHandler):
    def log_message(self, *args):
        pass


class ProjectValidationTest(unittest.TestCase):
    def test_locale_data_uses_the_existing_project_limits(self):
        name = 'locale/en/locale-example.ini'
        files = {'main.tex': 'Hello', name: 'key = value'}
        data = {'entry': 'main.tex', 'files': files}
        for distributed in ([], [name]):
            with self.subTest(distributed=distributed):
                self.assertEqual(project(dict(data, distributionFiles=distributed)), ('main.tex', files))
        for invalid in ('../' + name, name + '.bak', 'locale//sample.ini'):
            with self.subTest(name=invalid), self.assertRaisesRegex(ValueError, 'names and types'):
                project(dict(data, files={'main.tex': 'Hello', invalid: 'key = value'}))
        with self.assertRaisesRegex(ValueError, 'distribution input'):
            project(dict(data, distributionFiles=['missing.ini']))
        with self.assertRaisesRegex(ValueError, '512 KiB'):
            project(dict(data, files={'main.tex': 'Hello', name: 'x' * (512 * 1024)}))
        with self.assertRaisesRegex(ValueError, 'entry .tex'):
            project(dict(data, entry=name))

    def test_local_and_distributed_substyles_are_inputs_only(self):
        files = {'main.tex': 'A', 'caps/skin.sto': 'B', 'journal.rtx': 'C'}
        data = {'entry': 'main.tex', 'files': files, 'distributionFiles': ['journal.rtx']}
        self.assertEqual(project(data), ('main.tex', files))
        for name in ('caps/skin.sto', 'journal.rtx'):
            with self.subTest(name=name), self.assertRaisesRegex(ValueError, 'entry .tex'):
                project(dict(data, entry=name))
        for name in ('../skin.sto', 'journal.rtx.bak'):
            with self.subTest(name=name), self.assertRaises(ValueError):
                project(dict(data, files={**files, name: 'D'}))


class PlaygroundTest(unittest.TestCase):
    def setUp(self):
        self.httpd = HTTPServer(('127.0.0.1', 0), QuietHandler)
        self.httpd.playground = b'playground'
        self.httpd.reference = ('pdftex', {})
        self.httpd.module = None
        self.thread = threading.Thread(target=self.httpd.serve_forever, kwargs={'poll_interval':0.01}, daemon=True)
        self.thread.start()

    def tearDown(self):
        self.httpd.shutdown()
        self.thread.join()
        self.httpd.server_close()

    def request(self, method, url, headers=None, payload=None):
        with_conn = HTTPConnection('127.0.0.1',self.httpd.server_port,timeout=3)
        try:
            with_conn.request(method,url,body=json.dumps(payload) if payload is not None else None,headers=headers or {})
            response = with_conn.getresponse()
            return response.status,response.read()
        finally:
            with_conn.close()

    def test_local_only(self):
        self.assertEqual(self.request('GET','/'),(200,b'playground'))
        self.assertTrue(json.loads(self.request('GET','/api/capabilities')[1])['reference'])
        self.assertEqual(self.request('GET','/',{'Host':'example.com'})[0],403)
        for origin in (None,'https://example.com','null'):
            self.assertEqual(self.request('POST','/api/reference',{'Origin':origin} if origin else {})[0],403)

    def test_reference_protocol(self):
        origin = f'http://127.0.0.1:{self.httpd.server_port}'
        head = {'Origin':origin,'Content-Type':'application/json'}
        data = {'entry':'main.tex','files':{'main.tex':'Hello'}}
        with patch('serve_playground.compile_reference', return_value={'producer':'reference-dvi'}) as runner:
            status, raw = self.request('POST','/api/reference',head,data)
            self.assertEqual((status,json.loads(raw)),(200,{'ok':True,'document':{'producer':'reference-dvi'}}))
            runner.assert_called_once_with(data,self.httpd.reference)
        self.assertEqual(self.request('POST','/api/reference',{'Origin':origin},data)[0],415)
        self.httpd.reference = None
        self.assertEqual(self.request('POST','/api/reference',head,data)[0],404)

    def test_reference_rejects_other_engine_declarations(self):
        data = {'entry':'main.tex', 'files':{'main.tex':'Hello'}}
        for engine in ('xelatex', 'lualatex', 'platex', 'uplatex', 'unknown'):
            with self.assertRaisesRegex(ValueError, 'pdfLaTeX'):
                project(dict(data, latexEngine=engine))
        with self.assertRaisesRegex(ValueError, 'pdfLaTeX'):
            project(dict(data, engineProfile='uptex'))
        self.assertEqual(project(dict(data, latexEngine='pdflatex', engineProfile='standard')),
                         ('main.tex', data['files']))

    def test_source_limits(self):
        self.assertEqual(project({'entry':'main.tex','files':{'main.tex':'A','sub/chap.tex':'B'}})[0],'main.tex')
        for name in ('../secret.tex', '/secret.tex', 'bad%name.tex','.secret.tex','a//s.tex','binary.bin'):
            with self.subTest(name=name), self.assertRaises(ValueError):
                project({'entry':'main.tex','files':{'main.tex':'A',name:'test'}})
        with self.assertRaises(ValueError):
            project({'entry':'main.tex','files':{'main.tex':'a'*524289}})

    def test_timestamp_metadata_requires_existing_inputs_and_utc_seconds(self):
        data = {'entry': 'main.tex', 'files': {'main.tex': 'Hello'}}
        valid = {'seconds': 1609459200, 'utcOffset': 0}
        self.assertEqual(project(dict(data, fileTimes={'main.tex': valid})), ('main.tex', data['files']))
        for item in [None, [], {'missing': valid}, {'main.tex': {}}, {'main.tex': dict(valid, seconds=True)},
                     {'main.tex': dict(valid, utcOffset=3600)}, {'main.tex': dict(valid, seconds=2**63)}]:
            with self.subTest(item=item), self.assertRaises(ValueError):
                project(dict(data, fileTimes=item))

    def test_distribution_metadata_requires_distinct_existing_inputs(self):
        data = {'entry':'main.tex', 'files':{'main.tex':'Hello', 'size10.clo':'Class dependency'}}
        self.assertEqual(project(dict(data, distributionFiles=['size10.clo'])), ('main.tex', data['files']))
        for names in ['main.tex', [False], ['missing.tex'], ['main.tex', 'main.tex']]:
            with self.subTest(names=names), self.assertRaisesRegex(ValueError, 'distribution input'):
                project(dict(data, distributionFiles=names))
