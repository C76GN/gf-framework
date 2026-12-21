@tool

# v6 归属声明按 NFC 和 Unicode 完整大小写折叠比较，真实加载仍使用原始路径。
extends RefCounted


# --- 常量 ---

## 由 tests/gf_core/tools/project_bootstrap/build_ownership_unicode.py 生成。
## [br]
## @api private
const _TABLE: String = "res://addons/gf/tools/project_bootstrap/templates/modules/ownership_unicode.json"

## Unicode 17.0.0 的规范分解、组合、组合类与完整折叠数据。
## [br]
## @api private
const _SHA256: String = "dc8cfb928a7feaf76ec0ec397013dad90ddef9da6c19a32833c856122b7a6685"


# --- 私有变量 ---

## 首次遇到非 ASCII 路径时才读取，缺失或损坏时停止接线。
## [br]
## @api private
static var _tables: Dictionary = {}


# --- 框架内部方法 ---

## 按项目契约的可移植路径规则建立声明身份，不使用发布文件的长度和目录限制。
## [br]
## @api framework_internal
## [br]
## @param path: 原始归属声明路径。
## [br]
## @return 可用于路径段比较的折叠身份，无效或无法确认时为空。
static func ownership_key(path: String) -> String:
	if not path.begins_with("res://") or path.contains("\\"):
		return ""
	var folded: String = path.to_lower() if path.to_utf8_buffer().size() == path.length() else _fold(path)
	if folded.is_empty():
		return ""
	var parts: PackedStringArray = folded.trim_prefix("res://").split("/")
	if (
		parts.size() >= 2
		and parts[0] == "addons"
		and parts[1] == "gf"
	):
		return ""
	var invalid: RegEx = RegEx.create_from_string("[\\x00-\\x1f\\x7f<>:\"|?*\\[\\]]|[ .]\\z|^(aux|con|nul|prn|com[1-9]|lpt[1-9])(\\.|\\z)")
	for part: String in parts:
		if part.is_empty() or invalid.search(part) != null:
			return ""
	return folded


# --- 私有/辅助方法 ---

## 先做规范分解，并按组合类稳定排序。兼容分解会错误合并不同文件名。
## [br]
## @api private
static func _fold(path: String) -> String:
	if _tables.is_empty():
		var source: String = FileAccess.get_file_as_string(_TABLE).strip_edges()
		if source.sha256_text() != _SHA256:
			return ""
		_tables = JSON.parse_string(source)
	var classes: Dictionary = _tables["classes"]
	var decomposition: Dictionary = _tables["decompose"]
	var marks: Dictionary = {}
	var ordered: Array[String] = []
	for letter: String in path:
		var expanded: String = decomposition.get(letter, letter)
		for part: String in expanded:
			var combining_class: float = classes.get(part, 0.0)
			var rank: int = int(combining_class)
			if rank == 0:
				_flush(marks, ordered)
				ordered.append(part)
			else:
				if not marks.has(rank):
					marks[rank] = []
				var bucket: Array = marks[rank]
				bucket.append(part)
	_flush(marks, ordered)
	var composed: Array[String] = _compose(ordered, classes)
	var fold: Dictionary = _tables["fold"]
	for index: int in composed.size():
		composed[index] = fold.get(
			composed[index],
			composed[index]
		)
	return "".join(composed)


## 保留组合类相同的字符的输入顺序。
## [br]
## @api private
static func _flush(marks: Dictionary, ordered: Array[String]) -> void:
	if marks.is_empty():
		return
	var keys: Array = marks.keys()
	keys.sort()
	for key: int in keys:
		for part: String in marks[key]:
			ordered.append(part)
	marks.clear()


## 按 Unicode 规范组合，已被前一个组合字符阻挡时保留原值。
## [br]
## @api private
static func _compose(ordered: Array[String], classes: Dictionary) -> Array[String]:
	var output: Array[String] = []
	var start: int = -1
	var previous: int = 0
	for part: String in ordered:
		var combining_class: float = classes.get(part, 0.0)
		var rank: int = int(combining_class)
		var unblocked: bool = previous == 0 or previous < rank
		if start >= 0 and unblocked:
			var joined: String = _pair(
				output[start],
				part
			)
			if not joined.is_empty():
				output[start] = joined
				continue
		if rank == 0:
			start = output.size()
		previous = rank
		output.append(part)
	return output


## Unicode 的现代谚文音节按 L、V、T 组合，其他字符使用规范组合表。
## [br]
## @api private
static func _pair(left: String, right: String) -> String:
	var first: int = left.unicode_at(0)
	var second: int = right.unicode_at(0)
	var leading: int = first - 0x1100
	var vowel: int = second - 0x1161
	if (
		leading >= 0
		and leading < 19
		and vowel >= 0
		and vowel < 21
	):
		return String.chr(0xAC00 + (leading * 21 + vowel) * 28)
	var syllable: int = first - 0xAC00
	var trailing: int = second - 0x11A7
	if (
		syllable >= 0
		and syllable < 11172
		and syllable % 28 == 0
		and trailing > 0
		and trailing < 28
	):
		return String.chr(first + trailing)
	var pairs: Dictionary = _tables["compose"]
	return pairs.get(
		left + right,
		""
	)
