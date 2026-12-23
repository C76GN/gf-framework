"""Tokenize caller-supplied text for project tools. No file discovery or policy."""

from __future__ import annotations

from dataclasses import dataclass


@dataclass(frozen=True)
class SourceToken:
	"""保留源码标记的类别、值、行号和原始文本，供项目工具处理显式传入的文本。"""
	kind: str
	value: str
	line: int
	raw: bool = False


def lex_gdscript(source: str) -> list[SourceToken]:
	"""Return exact identifiers and string literals while excluding comments."""
	return _lex_text(
		source,
		comment_markers=("#",),
		identifiers=True,
		punctuation=True,
		raw_strings=True,
	)


def _lex_text(
	source: str,
	*,
	comment_markers: tuple[str, ...],
	identifiers: bool,
	punctuation: bool,
	raw_strings: bool,
) -> list[SourceToken]:
	tokens: list[SourceToken] = []
	index = 0
	line = 1
	length = len(source)
	while index < length:
		character = source[index]
		if character == "\n":
			line += 1
			index += 1
			continue
		if character in comment_markers:
			newline = source.find("\n", index)
			if newline < 0:
				break
			index = newline
			continue
		if character in ("'", '"'):
			quote = character
			start_line = line
			raw_string = bool(
				raw_strings
				and index > 0
				and source[index - 1] == "r"
				and (
					index < 2
					or not (source[index - 2] == "_" or source[index - 2].isalnum())
				)
			)
			triple = source.startswith(quote * 3, index)
			index += 3 if triple else 1
			value: list[str] = []
			while index < length:
				if triple and source.startswith(quote * 3, index):
					index += 3
					break
				if not triple and source[index] == quote:
					index += 1
					break
				if (
					raw_string
					and source[index] == "\\"
					and index + 1 < length
					and source[index + 1] in ("\\", quote)
				):
					value.extend(("\\", source[index + 1]))
					index += 2
					continue
				if not raw_string and source[index] == "\\" and index + 1 < length:
					if source[index + 1] == "\n":
						line += 1
					value.append(source[index + 1])
					index += 2
					continue
				if source[index] == "\n":
					line += 1
				value.append(source[index])
				index += 1
			tokens.append(SourceToken("string", "".join(value), start_line, raw=raw_string))
			continue
		if identifiers and (character == "_" or character.isalpha()):
			start = index
			index += 1
			while index < length and (source[index] == "_" or source[index].isalnum()):
				index += 1
			tokens.append(SourceToken("identifier", source[start:index], line))
			continue
		if punctuation and character in "().,=":
			tokens.append(SourceToken("punctuation", character, line))
		index += 1
	return tokens
