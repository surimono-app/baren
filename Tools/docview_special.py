"""Parse only the finite DOCVIEW pdfmark profile; never evaluate PostScript."""
import math
import re
import struct


def normalized_number(value):
    real = struct.unpack('!f', struct.pack('!f', value))[0]
    minimum = struct.unpack('!f', struct.pack('!f', 0.0001))[0]
    if real != 0 and abs(real) < minimum:
        raise ValueError('DOCVIEW small nonzero coordinates are unsupported')
    short = float(format(real, '.6g'))
    return short


def parse_docview(payload):
    if isinstance(payload, bytes):
        if not payload.lstrip().startswith(b'ps:SDict') or b'/DOCVIEW' not in payload:
            return None
        payload = payload.decode('ascii', errors='strict')
    text = payload.strip()
    if not text.startswith('ps:SDict') or '/DOCVIEW' not in text:
        return None
    if len(text.encode('utf-8')) > 4096 or re.search(r'[^\x09-\x0d\x20-\x7e]|[(){}<>%\\]', text):
        raise ValueError('Unsupported DOCVIEW literal')
    tokens = re.findall(r'/[^\s/\[\]]*|\[|\]|[^\s/\[\]]+', text, re.ASCII)
    if (len(tokens) > 64 or tokens[:3] != ['ps:SDict', 'begin', '[']
            or tokens[-3:] != ['/DOCVIEW', 'pdfmark', 'end']):
        raise ValueError('Unsupported DOCVIEW declaration')
    fields, i, seen, result = tokens[3:-3], 0, set(), {}
    page, view = None, None

    def take():
        nonlocal i
        if i >= len(fields):
            raise ValueError('Missing DOCVIEW operand')
        value = fields[i]
        i += 1
        return value

    def number():
        value = take()
        if value == 'null':
            return None
        if len(value) > 64 or not re.fullmatch(r'[+-]?(?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+)', value):
            raise ValueError('Unsupported DOCVIEW number')
        parsed = float(value)
        if not math.isfinite(parsed) or abs(parsed) > 999_999:
            raise ValueError('DOCVIEW coordinate limit')
        normalized = normalized_number(parsed)
        significant = value.lstrip('+-').replace('.', '').lstrip('0').rstrip('0')
        if len(significant) > 6:
            raise ValueError('DOCVIEW decimal precision exceeds six significant digits')
        return normalized

    while i < len(fields):
        key = take()
        if key in seen:
            raise ValueError('Duplicate DOCVIEW field')
        seen.add(key)
        if key == '/PageMode':
            value = take()
            if value not in ('/UseNone', '/UseOutlines', '/UseThumbs'):
                raise ValueError('Unsupported DOCVIEW PageMode')
            result['pageMode'] = value[1:]
        elif key == '/Page':
            value = take()
            if not re.fullmatch('[0-9]+', value) or not 1 <= int(value) <= 65535:
                raise ValueError('Unsupported DOCVIEW page')
            page = int(value)
        elif key == '/View':
            if take() != '[':
                raise ValueError('Expected DOCVIEW view array')
            value = take()
            arity = {'/Fit': 0, '/FitH': 1, '/FitV': 1, '/XYZ': 3}.get(value)
            if arity is None:
                raise ValueError('Unsupported DOCVIEW view')
            view = {'kind': value[1:], 'parameters': [number() for _ in range(arity)]}
            if take() != ']':
                raise ValueError('Unsupported DOCVIEW view arity')
        else:
            raise ValueError('Unknown DOCVIEW field: ' + key)
    if (page is None) != (view is None):
        raise ValueError('DOCVIEW Page and View must occur together')
    if view is not None:
        result['destination'] = dict(page=page, **view)
    if not result:
        raise ValueError('Empty DOCVIEW is unsupported')
    return result


def merge_docview(previous, update):
    """Omitted fields retain the previous shipped declaration's values."""
    return dict(previous or {}, **update)
