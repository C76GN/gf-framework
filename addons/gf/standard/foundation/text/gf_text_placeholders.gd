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


# --- 公共方法 ---

## 返回原文中下一个需要处理的半开区间。未匹配的分隔符和普通反斜杠保留原文。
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
## @param offset: 开始扫描的字符偏移。
## [br]
## @param escape_policy: 解析模板时使用的转义策略。
## [br]
## @return: x、y 为原文起点和结束后位置。z 为 0 时解析占位符，1 时去掉区间开头一个反斜杠并保留其余字面文本。结束时 x 为 -1。
static func next_segment(
	text: String,
	prefix: String,
	suffix: String,
	offset: int,
	escape_policy: EscapePolicy = EscapePolicy.NONE
) -> Vector3i:
	if (
		offset < 0
		or prefix.is_empty()
		or suffix.is_empty()
	):
		return Vector3i(
			-1,
			0,
			0
		)
	var cursor: int = offset
	while cursor < text.length():
		var start: int = cursor
		var escaped: bool = false
		if escape_policy == EscapePolicy.BACKSLASH and text.unicode_at(cursor) == 92:
			if text.substr(
				cursor + 1,
				prefix.length()
			) == prefix:
				escaped = true
				start += 1
			elif cursor + 1 < text.length() and text.unicode_at(cursor + 1) == 92:
				return Vector3i(
					cursor,
					cursor + 2,
					1
				)
		if text.substr(
			start,
			prefix.length()
		) == prefix:
			var end: int = text.find(
				suffix,
				start + prefix.length()
			)
			if end >= 0:
				return Vector3i(
					cursor,
					end + suffix.length(),
					int(escaped)
				)
			# 后面已无结束符，剩余文本中只有成对反斜杠还需处理。
			var pair: int = text.find("\\\\", cursor) if escape_policy == EscapePolicy.BACKSLASH else -1
			return Vector3i(
				pair,
				pair + 2,
				1
			) if pair >= 0 else Vector3i(
				-1,
				0,
				0
			)
		cursor += 1
	return Vector3i(
		-1,
		0,
		0
	)
