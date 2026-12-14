## GFUtf8: 只验证 Unicode 标量的 UTF-8 编码。原始零字节由具体格式处理。
## [br]
## @api public
## [br]
## @category runtime_service
## [br]
## @since unreleased
class_name GFUtf8
extends RefCounted


# --- 常量 ---

## 每字节最高位。八个字节均为 ASCII 时可直接跳过，不依赖字节序。
## [br]
## @api private
const _HIGH_BITS: int = ~0x7f7f7f7f7f7f7f7f


# --- 公共方法 ---

## 检查 UTF-8 编码及 Godot 字符串无法保留的原始零字节。允许编码签名，是否保留由文本协议决定。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param bytes: 要转换为文本的完整字节。
## [br]
## @return 编码合法且不含零字节时返回 true，空输入合法。
static func is_decodable_text(bytes: PackedByteArray) -> bool:
	return not bytes.has(0) and is_valid(bytes)


## 验证整个字节序列，不创建解码字符串。空输入合法。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param bytes: 原始输入。
## [br]
## @return 截断、过长编码、代理区或超出 Unicode 上限时为 false。
static func is_valid(bytes: PackedByteArray) -> bool:
	var index: int = 0
	var last_block: int = bytes.size() - 8
	while index < bytes.size():
		var first: int = bytes[index]
		if first <= 0x7f:
			index += 1
			while index <= last_block and (bytes.decode_u64(index) & _HIGH_BITS) == 0:
				index += 8
			continue
		if first >= 0xc2 and first <= 0xdf:
			if not _has_utf8_continuations(
				bytes,
				index,
				1
			):
				return false
			index += 2
			continue
		if first == 0xe0:
			if not _has_utf8_second_byte(
				bytes,
				index,
				0xa0,
				0xbf,
				2
			):
				return false
			index += 3
			continue
		if (
			(
				first >= 0xe1
				and first <= 0xec
			)
			or (
				first >= 0xee
				and first <= 0xef
			)
		):
			if not _has_utf8_continuations(
				bytes,
				index,
				2
			):
				return false
			index += 3
			continue
		if first == 0xed:
			if not _has_utf8_second_byte(
				bytes,
				index,
				0x80,
				0x9f,
				2
			):
				return false
			index += 3
			continue
		if first == 0xf0:
			if not _has_utf8_second_byte(
				bytes,
				index,
				0x90,
				0xbf,
				3
			):
				return false
			index += 4
			continue
		if first >= 0xf1 and first <= 0xf3:
			if not _has_utf8_continuations(
				bytes,
				index,
				3
			):
				return false
			index += 4
			continue
		if first == 0xf4:
			if not _has_utf8_second_byte(
				bytes,
				index,
				0x80,
				0x8f,
				3
			):
				return false
			index += 4
			continue
		return false
	return true


# --- 私有/辅助方法 ---

## 验证多字节序列的第二字节范围与后续 continuation 字节。
## [br]
## @api private
static func _has_utf8_second_byte(
	bytes: PackedByteArray,
	index: int,
	minimum_second: int,
	maximum_second: int,
	continuation_count: int
) -> bool:
	if index + continuation_count >= bytes.size():
		return false
	var second: int = bytes[index + 1]
	if second < minimum_second or second > maximum_second:
		return false
	for offset: int in range(
		2,
		continuation_count + 1
	):
		var continuation: int = bytes[index + offset]
		if continuation < 0x80 or continuation > 0xbf:
			return false
	return true


## 使用 UTF-8 continuation 字节范围委托检查多字节序列。
## [br]
## @api private
static func _has_utf8_continuations(
	bytes: PackedByteArray,
	index: int,
	continuation_count: int
) -> bool:
	return _has_utf8_second_byte(
		bytes,
		index,
		0x80,
		0xbf,
		continuation_count
	)
