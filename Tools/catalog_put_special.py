"""Read bounded literal Catalog PUTs without executing driver code."""
import re

PAYLOAD = 'ps:SDict begin [ {Catalog}<<>> /PUT pdfmark end'
SPACE = ' \t\n\r\v\f'
LANGUAGE = re.compile(r'\(([A-Za-z]{2,3}(?:-[A-Za-z]{2})?)\)')
TITLE = ['/ViewerPreferences', '<<', '/DisplayDocTitle']


def parse_catalog_put(payload):
    if isinstance(payload, bytes):
        if not payload.lstrip(SPACE.encode()).startswith(b'ps:SDict') or b'/PUT' not in payload:
            return None
        payload = payload.decode('ascii', errors='strict')
    text = payload.lstrip(SPACE)
    if not text.startswith('ps:SDict') or '/PUT' not in text:
        return None
    if len(payload.encode('utf-8')) > 4096 or re.search(r'[^\x09-\x0d\x20-\x7e]|[%\\]', text):
        raise ValueError('Unsupported Catalog PUT literal')
    tokens = re.findall(r'<<|>>|[{}\[\]]|\([^()]*\)|/[^\s/{}\[\]<>()]*|[^\s/{}\[\]<>()]+|[<>()]', text, re.ASCII)
    if (len(tokens) < 11 or tokens[:7] != ['ps:SDict', 'begin', '[', '{', 'Catalog', '}', '<<']
            or tokens[-4:] != ['>>', '/PUT', 'pdfmark', 'end']):
        raise ValueError('Unsupported Catalog PUT envelope')
    items, fields = tokens[7:-4], {}
    while items:
        if len(items) >= 2 and items[0] == '/Lang' and 'language' not in fields and LANGUAGE.fullmatch(items[1]):
            fields['language'] = items[1][1:-1]
            items = items[2:]
        elif (len(items) >= 5 and items[:3] == TITLE and 'displayDocTitle' not in fields
              and items[3] in ('true', 'false') and items[4] == '>>'):
            fields['displayDocTitle'] = items[3] == 'true'
            items = items[5:]
        else:
            raise ValueError('Unsupported Catalog PUT entry')
    return fields


def canonical_payload(fields):
    body = ''
    if 'displayDocTitle' in fields:
        body += '/ViewerPreferences<</DisplayDocTitle ' + str(fields['displayDocTitle']).lower() + '>>'
    if 'language' in fields:
        body += '/Lang(' + fields['language'] + ')'
    return PAYLOAD.replace('<<>>', '<<' + body + '>>')
