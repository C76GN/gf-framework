## 按显示端使用的分隔符扫描占位符。奇数个紧邻的反斜杠转义一次。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @category runtime_service
class_name GFTextPlaceholders
extends RefCounted


## 从指定字符偏移查找一个完整片段。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param text: 原始文本。
## [br]
## @param prefix: 起始分隔符。
## [br]
## @param suffix: 结束分隔符。
## [br]
## @param offset: 开始搜索的字符偏移。
## [br]
## @return: x 为起点、y 为结束后位置、z 为转义标记。找不到时 x 为 -1。
static func next_segment(
	text: String,
	prefix: String,
	suffix: String,
	offset: int
) -> Vector3i:
	if (
		prefix.is_empty()
		or suffix.is_empty()
		or offset < 0
	):
		return Vector3i(
			-1,
			0,
			0
		)
	var start: int = text.find(prefix, offset)
	if start < 0:
		return Vector3i(
			-1,
			0,
			0
		)
	var end: int = text.find(
		suffix,
		start + prefix.length()
	)
	if end < 0:
		return Vector3i(
			-1,
			0,
			0
		)
	var before: int = start
	while before > offset and text.unicode_at(before - 1) == 92:
		before -= 1
	return Vector3i(
		start,
		end + suffix.length(),
		(start - before) % 2
	)
