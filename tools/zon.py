"""Read ZON (Zig Object Notation), the format of the files in bikes/.

Supports the subset those files use: structs `.{ .field = value }`, tuples
`.{ a, b }`, numbers, strings, true/false/null, enum literals `.name` (read as
strings) and `//` comments. Structs become dicts and tuples become lists.
"""

from __future__ import annotations

import json
import re
from pathlib import Path
from typing import Any

_TOKEN = re.compile(
    r'\s+|//[^\n]*|(\.\{|[}=,]|"(?:[^"\\]|\\.)*"|\.?[A-Za-z_]\w*|[-+]?\d[\d_]*(?:\.\d[\d_]*)?(?:[eE][-+]?\d+)?)'
)


class ZonError(ValueError):
    pass


def _tokenize(text: str) -> list[str]:
    tokens: list[str] = []
    pos = 0
    while pos < len(text):
        m = _TOKEN.match(text, pos)
        if m is None:
            line = text.count("\n", 0, pos) + 1
            raise ZonError(f"line {line}: unexpected {text[pos]!r}")
        if m.group(1):
            tokens.append(m.group(1))
        pos = m.end()
    return tokens


class _Parser:
    def __init__(self, tokens: list[str]) -> None:
        self.tokens = tokens
        self.i = 0

    def peek(self, ahead: int = 0) -> str:
        j = self.i + ahead
        return self.tokens[j] if j < len(self.tokens) else ""

    def take(self, expected: str | None = None) -> str:
        tok = self.peek()
        if tok == "" or (expected is not None and tok != expected):
            want = repr(expected) if expected else "a value"
            raise ZonError(f"expected {want}, found {tok!r}" if tok else f"expected {want}, found end of file")
        self.i += 1
        return tok

    def value(self) -> Any:
        tok = self.take()
        if tok == ".{":
            return self._container()
        if tok.startswith('"'):
            return json.loads(tok)
        if tok in ("true", "false"):
            return tok == "true"
        if tok == "null":
            return None
        if tok.startswith("."):
            return tok[1:]
        number = tok.replace("_", "")
        try:
            return float(number) if any(c in number for c in ".eE") else int(number)
        except ValueError:
            raise ZonError(f"not a value: {tok!r}") from None

    def _container(self) -> Any:
        is_struct = self.peek().startswith(".") and self.peek(1) == "="
        fields: dict[str, Any] = {}
        items: list[Any] = []
        while self.peek() != "}":
            if is_struct:
                name = self.take()[1:]
                self.take("=")
                fields[name] = self.value()
            else:
                items.append(self.value())
            if self.peek() != "}":
                self.take(",")
        self.take("}")
        return fields if is_struct else items


def loads(text: str) -> Any:
    parser = _Parser(_tokenize(text))
    result = parser.value()
    if parser.peek():
        raise ZonError(f"unexpected {parser.peek()!r} after the value")
    return result


def load(path: Path) -> Any:
    try:
        return loads(path.read_text())
    except ZonError as e:
        raise ZonError(f"{path}: {e}") from None
