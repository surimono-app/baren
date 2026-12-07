"""Recognize the finite empty Catalog PUT grammar without executing PostScript."""
import re

PAYLOAD = 'ps:SDict begin [ {Catalog}<<>> /PUT pdfmark end'
EXPECTED = ['ps:SDict', 'begin', '[', '{', 'Catalog', '}', '<<', '>>', '/PUT', 'pdfmark', 'end']
SPACE = ' \t\n\r\v\f'


def parse_empty_catalog_put(payload):
    if isinstance(payload, bytes):
        if not payload.lstrip(SPACE.encode()).startswith(b'ps:SDict') or b'/PUT' not in payload:
            return False
        payload = payload.decode('ascii', errors='strict')
    text = payload.lstrip(SPACE)
    if not text.startswith('ps:SDict') or '/PUT' not in text:
        return False
    if len(payload.encode('utf-8')) > 4096 or re.search(r'[^\x09-\x0d\x20-\x7e]|[()%\\]', text):
        raise ValueError('Unsupported Catalog PUT literal')
    tokens = re.findall(r'<<|>>|[{}\[\]]|/[^\s/{}\[\]<>]*|[^\s/{}\[\]<>]+|[<>]', text, re.ASCII)
    if tokens != EXPECTED:
        raise ValueError('Unsupported Catalog PUT: expected only an empty Catalog dictionary')
    return True
