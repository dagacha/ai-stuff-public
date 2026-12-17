"""Scan large JSON requests without decoding opaque media into Python objects."""
import codecs
import json
import re

_SPECIAL = re.compile(rb'["\\\x00-\x1f]')
_NUMBER = re.compile(rb'-?(?:0|[1-9][0-9]*)(?:\.[0-9]+)?(?:[eE][+-]?[0-9]+)?')
_HEX = frozenset(b'0123456789abcdefABCDEF')
_SPACE = b' \t\r\n'
_MAX_DEPTH = 128
_MAX_SPANS = 65536


class ScanLimitError(ValueError):
    """A valid-looking request exceeds the scanner's resource limits."""


class _Scanner:
    def __init__(self, body, drop):
        self.body = body
        self.pos = 0
        self.drop = frozenset(drop)
        self.key_limit = max((len(k) for k in self.drop), default=0)
        self.key_limit = max(self.key_limit, len('messages'), len('content'), len('type'), len('file')) * 6
        self.spans = []

    def whitespace(self):
        body = self.body
        pos = self.pos
        while pos < len(body) and body[pos] in _SPACE:
            pos += 1
        self.pos = pos

    def string(self, decode=False):
        body = self.body
        start = self.pos
        if start >= len(body) or body[start] != 34:
            raise ValueError('expected string')
        pos = start + 1
        while pos < len(body):
            end = min(pos + 65536, len(body))
            match = _SPECIAL.search(body, pos, end)
            if match is None:
                pos = end
                continue
            pos = match.start()
            char = body[pos]
            if char == 34:
                self.pos = pos + 1
                if decode and pos - start - 1 <= self.key_limit:
                    return json.loads(body[start:self.pos])
                return None
            if char != 92 or pos + 1 >= len(body):
                raise ValueError('invalid string')
            escape = body[pos + 1]
            if escape == 117:
                if pos + 6 > len(body) or any(c not in _HEX for c in body[pos + 2:pos + 6]):
                    raise ValueError('invalid escape')
                pos += 6
            elif escape in b'"\\/bfnrt':
                pos += 2
            else:
                raise ValueError('invalid escape')
        raise ValueError('unterminated string')

    def value(self, context='', depth=0):
        if depth > _MAX_DEPTH:
            raise ScanLimitError('JSON nesting limit')
        self.whitespace()
        body = self.body
        if self.pos >= len(body):
            raise ValueError('missing value')
        char = body[self.pos]
        if char == 123:
            return self.object(context, depth)
        if char == 91:
            return self.array(context, depth)
        if char == 34:
            value = self.string(context == 'type')
            return context == 'type' and value == 'file'
        for literal in (b'true', b'false', b'null', b'NaN', b'Infinity', b'-Infinity'):
            if body.startswith(literal, self.pos):
                self.pos += len(literal)
                return False
        match = _NUMBER.match(body, self.pos)
        if match is None:
            raise ValueError('invalid value')
        self.pos = match.end()
        return False

    def array(self, context, depth):
        self.pos += 1
        self.whitespace()
        result = False
        if self.pos < len(self.body) and self.body[self.pos] == 93:
            self.pos += 1
            return result
        child = {'messages': 'message', 'content': 'part'}.get(context, '')
        while True:
            found = self.value(child, depth + 1)
            result = result or found
            self.whitespace()
            if self.pos >= len(self.body):
                raise ValueError('unterminated array')
            char = self.body[self.pos]
            self.pos += 1
            if char == 93:
                return result if child else False
            if char != 44:
                raise ValueError('invalid array')

    def object(self, context, depth):
        self.pos += 1
        self.whitespace()
        result = False
        kept = False
        run_start = None
        run_end = None
        comma = None
        if self.pos < len(self.body) and self.body[self.pos] == 125:
            self.pos += 1
            return result
        while True:
            self.whitespace()
            field_start = self.pos
            key = self.string(context in ('root', 'message', 'part'))
            self.whitespace()
            if self.pos >= len(self.body) or self.body[self.pos] != 58:
                raise ValueError('missing colon')
            self.pos += 1
            child = ''
            if context == 'root' and key == 'messages':
                child = 'messages'
            elif context == 'message' and key == 'content':
                child = 'content'
            elif context == 'part' and key == 'type':
                child = 'type'
            found = self.value(child, depth + 1)
            if child:
                result = found
            dropped = context == 'root' and key in self.drop
            if dropped:
                if run_start is None:
                    run_start = comma if kept else field_start
                run_end = self.pos
            else:
                if run_start is not None:
                    self.add_span(run_start, run_end if kept else field_start)
                    run_start = None
                kept = True
            self.whitespace()
            if self.pos >= len(self.body):
                raise ValueError('unterminated object')
            char = self.body[self.pos]
            if char == 125:
                if run_start is not None:
                    self.add_span(run_start, run_end)
                self.pos += 1
                return result
            if char != 44:
                raise ValueError('invalid object')
            comma = self.pos
            self.pos += 1

    def add_span(self, start, end):
        if len(self.spans) >= _MAX_SPANS:
            raise ScanLimitError('too many dropped field groups')
        self.spans.append((start, end))


def scan_request(body: bytes, drop: tuple[str, ...]) -> tuple[bool, list[tuple[int, int]]]:
    """Return actual file presence and byte ranges for top-level fields to remove.

    Invalid JSON raises ValueError; scanner resource limits raise ScanLimitError.
    """
    decoder = codecs.getincrementaldecoder('utf-8')('strict')
    view = memoryview(body)
    for pos in range(0, len(body), 65536):
        decoder.decode(view[pos:pos + 65536], final=False)
    decoder.decode(b'', final=True)
    scanner = _Scanner(body, drop)
    if body.startswith(codecs.BOM_UTF8):
        scanner.pos = len(codecs.BOM_UTF8)
    scanner.whitespace()
    if scanner.pos >= len(body) or body[scanner.pos] != 123:
        return False, []
    found = scanner.value('root')
    scanner.whitespace()
    if scanner.pos != len(body):
        raise ValueError('trailing data')
    return found, scanner.spans
