## 以项目选择的语法扫描原始模板，偏移和区间均以 Unicode 字符计数。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @category runtime_service
class_name GFTextPlaceholders
extends RefCounted


# --- 枚举 ---

## 默认将反斜杠作为普通字符。BACKSLASH 允许转义完整占位符和反斜杠本身。
## [br]
## @api public
## [br]
## @since unreleased
enum EscapePolicy {
	## 保留原文中的反斜杠。
	NONE,
	## 允许转义完整占位符与反斜杠。
	BACKSLASH,
}


## 选择这次要识别的原模板语法，不改变项目配置的分隔符。
## [br]
## @api public
## [br]
## @since unreleased
enum Scope {
	## 同时识别变量和标记。
	ALL,
	## 只识别变量。
	VARIABLES,
	## 只识别标记。
	TOKENS,
}


# --- 公共方法 ---

## 在原模板上识别文字、变量及标记。标记中的变量保留为独立子片段。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param text: 原模板。
## [br]
## @param options: 分隔符和转义策略。
## [br]
## @param scope: 本次需要识别的模板结构。
## [br]
## @schema options: variable_prefix、variable_suffix、token_prefix、token_suffix 和 escape_policy。空分隔符关闭对应语法。
## [br]
## @return: 按原文顺序排列的片段。
## [br]
## @schema return: 每项含 kind（text、variable 或 token）、text 和 offset。转义文字另含 literal，标记另含 parts。
static func parse(
	text: String,
	options: Dictionary = {},
	scope: Scope = Scope.ALL
) -> Array[Dictionary]:
	var vp: String = GFVariantData.get_option_string(
		options,
		"variable_prefix",
		"{{"
	)
	var vs: String = GFVariantData.get_option_string(
		options,
		"variable_suffix",
		"}}"
	)
	var tp: String = GFVariantData.get_option_string(
		options,
		"token_prefix",
		":"
	)
	var ts: String = GFVariantData.get_option_string(
		options,
		"token_suffix",
		":"
	)
	if scope == Scope.VARIABLES:
		tp = ""
	elif scope == Scope.TOKENS:
		vp = ""
	var escapes: bool = GFVariantData.get_option_int(options, "escape_policy") == EscapePolicy.BACKSLASH
	var last_variable_end: int = text.rfind(vs) if not vs.is_empty() else -1
	var last_token_end: int = text.rfind(ts) if not ts.is_empty() else -1
	var rejected: Dictionary = {}
	var result: Array[Dictionary] = []
	var cursor: int = 0
	var start: int = 0
	while cursor < text.length():
		var at: int = cursor
		var escaped: bool = escapes and text.unicode_at(cursor) == 92
		if escaped:
			at += 1
		var node: Dictionary = {}
		var end: int = -1
		for attempt: int in (2 if escaped else 1):
			if (
				at + vp.length() <= last_variable_end
				and not vp.is_empty()
				and text.substr(
					at,
					vp.length()
				) == vp
			):
				end = text.find(
					vs,
					at + vp.length()
				)
				node = {
					"kind": "variable",
					"text": text.substr(
						at + vp.length(),
						end - at - vp.length()
					),
					"offset": at,
				}
				end += vs.length()
			elif (
				at + tp.length() <= last_token_end
				and not tp.is_empty()
				and text.substr(
					at,
					tp.length()
				) == tp
			):
				node = _token(
					text,
					at,
					tp,
					ts,
					vp,
					vs,
					last_variable_end,
					rejected
				)
				end = GFVariantData.get_option_int(
					node,
					"end",
					-1
				)
			if end >= 0:
				if escaped:
					node = {
						"kind": "text",
						"text": text.substr(
							at,
							end - at
						),
						"literal": true,
						"offset": cursor,
					}
				break
			if (
				escaped
				and at < text.length()
				and text.unicode_at(at) == 92
			):
				end = at + 1
				node = {
					"kind": "text",
					"text": "\\",
					"literal": true,
					"offset": cursor,
				}
				break
			escaped = false
			at = cursor
		if end < 0:
			cursor += 1
			continue
		if start < cursor:
			result.append(
				{
					"kind": "text",
					"text": text.substr(
						start,
						cursor - start
					),
					"offset": start,
				}
			)
		result.append(node)
		cursor = end
		start = end
	if start < text.length():
		result.append(
			{
				"kind": "text",
				"text": text.substr(start),
				"offset": start,
			}
		)
	return result


# --- 私有/辅助方法 ---

## 只在原文中识别标记名的常量字符与变量槽，变量值不会参与寻找结束符。
## [br]
## @api private
static func _token(
	text: String,
	start: int,
	tp: String,
	ts: String,
	vp: String,
	vs: String,
	last_variable_end: int,
	rejected: Dictionary
) -> Dictionary:
	var cursor: int = start + tp.length()
	var literal: int = cursor
	var parts: Array[Dictionary] = []
	var visited: PackedInt32Array = []
	while cursor < text.length():
		if text.substr(
			cursor,
			ts.length()
		) == ts:
			if cursor == start + tp.length():
				return {}
			if cursor > literal:
				parts.append(
					{
						"kind": "text",
						"text": text.substr(
							literal,
							cursor - literal
						),
						"offset": literal,
					}
				)
			var end: int = cursor + ts.length()
			return {
				"kind": "token",
				"text": text.substr(
					start,
					end - start
				),
				"parts": parts,
				"offset": start,
				"end": end,
			}
		if rejected.has(cursor):
			break
		var _tracked: bool = visited.append(cursor)
		if (
			not vp.is_empty()
			and cursor + vp.length() <= last_variable_end
			and text.substr(
				cursor,
				vp.length()
			) == vp
		):
			if cursor > literal:
				parts.append(
					{
						"kind": "text",
						"text": text.substr(
							literal,
							cursor - literal
						),
						"offset": literal,
					}
				)
			var close: int = text.find(
				vs,
				cursor + vp.length()
			)
			parts.append(
				{
					"kind": "variable",
					"text": text.substr(
						cursor + vp.length(),
						close - cursor - vp.length()
					),
					"offset": cursor,
				}
			)
			cursor = close + vs.length()
			literal = cursor
			continue
		var ch: int = text.unicode_at(cursor)
		if not (
			(
				ch >= 65
				and ch <= 90
			)
			or (
				ch >= 97
				and ch <= 122
			)
			or (
				ch >= 48
				and ch <= 57
			)
			or ch in [
				45,
				46,
				95,
			]
		):
			break
		cursor += 1
	for position: int in visited:
		rejected[position] = true
	return {}
