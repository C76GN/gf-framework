## GFImageHeader: 限量探测 PNG、JPEG 的编码尺寸，不分配像素，不证明完整可解码。
## [br]
## @api public
## [br]
## @category runtime_service
## [br]
## @since unreleased
class_name GFImageHeader
extends RefCounted


# --- 公共方法 ---

## 读取至多指定前缀，不遍历图像数据。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param path: FileAccess 可读取的图片路径。
## [br]
## @param options: 文件、扫描和解码前尺寸预算。
## [br]
## @schema options: Dictionary，正整数 max_file_bytes、max_scan_bytes、max_source_pixels 和 max_dimension，默认分别为 64 MiB、1 MiB、67108864 和 65536。
## [br]
## @return 只报告编码像素，不应用方向元数据。
## [br]
## @schema return: Dictionary，status 为 ok、io、truncated、invalid、unsupported 或 budget。成功含 format 与 size。
static func read_file(path: String, options: Dictionary = {}) -> Dictionary:
	var file: FileAccess = FileAccess.open(path, FileAccess.READ)
	if file == null:
		return { "status": &"io" }
	var length: int = file.get_length()
	if length > _limit(
		options,
		"max_file_bytes",
		64 << 20,
		256 << 20
	):
		return { "status": &"budget" }
	var count: int = mini(
		length,
		_limit(
			options,
			"max_scan_bytes",
			1 << 20,
			4 << 20
		)
	)
	if count <= 0:
		return { "status": &"truncated" if length == 0 else &"budget" }
	var prefix: PackedByteArray = file.get_buffer(mini(count, 24))
	if (
		prefix.size() >= 2
		and prefix[0] == 255
		and prefix[1] == 216
		and count > 24
	):
		prefix.append_array(file.get_buffer(count - 24))
	file.close()
	var result: Dictionary = probe(
		prefix,
		0,
		-1,
		options
	)
	if result.status == &"truncated" and prefix.size() < length:
		return { "status": &"budget" if prefix.size() == count else &"io" }
	return result


## 在容器内只读指定范围，不复制整个区间。JPEG 最多扫描 4 MiB。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param bytes: 原始字节或容器。
## [br]
## @param offset: 图像起点。
## [br]
## @param length: 区间长度，-1 表示至末尾。
## [br]
## @param options: 与 read_file 相同，文件长度预算应用于区间。
## [br]
## @schema options: Dictionary，支持 max_file_bytes、max_scan_bytes、max_dimension、max_source_pixels。
## [br]
## @return 成功含格式与编码尺寸。遇到扫描上限与实际截断时分别报告。
## [br]
## @schema return: Dictionary，status 为 StringName，成功时 format 为 png 或 jpeg，size 为 Vector2i。
static func probe(
	bytes: PackedByteArray,
	offset: int = 0,
	length: int = -1,
	options: Dictionary = {}
) -> Dictionary:
	if (
		offset < 0
		or offset > bytes.size()
		or length < -1
		or length > bytes.size() - offset
	):
		return { "status": &"invalid" }
	var size: int = bytes.size() - offset if length == -1 else length
	var scan: int = _limit(
		options,
		"max_scan_bytes",
		1 << 20,
		4 << 20
	)
	if scan <= 0 or size > _limit(
		options,
		"max_file_bytes",
		64 << 20,
		256 << 20
	):
		return { "status": &"budget" }
	var end: int = offset + mini(size, scan)
	var short: Dictionary = { "status": &"budget" if size > scan else &"truncated" }
	if end - offset < 2:
		return short
	if bytes[offset] == 137 and bytes[offset + 1] == 80:
		if end - offset < 24:
			return short
		if bytes.slice(
			offset,
			offset + 16
		).hex_encode() != "89504e470d0a1a0a0000000d49484452":
			return { "status": &"invalid" }
		return _dimensions(
			&"png",
			_u16(
				bytes,
				offset + 16
			) * 65536 + _u16(
				bytes,
				offset + 18
			),
			_u16(
				bytes,
				offset + 20
			) * 65536 + _u16(
				bytes,
				offset + 22
			),
			options
		)
	if bytes[offset] != 255 or bytes[offset + 1] != 216:
		return { "status": &"unsupported" }
	return _jpeg(
		bytes,
		offset + 2,
		end,
		short,
		options
	)


# --- 私有/辅助方法 ---

## 限制所有正整数预算，错误的值不扩大读取范围。
## [br]
## @api private
static func _limit(
	options: Dictionary,
	key: String,
	fallback: int,
	ceiling: int
) -> int:
	var value: Variant = options.get(key, fallback)
	if not value is int or value <= 0:
		return -1
	var limit: int = value
	return mini(limit, ceiling)


## 读取两字节网络序整数。
## [br]
## @api private
static func _u16(bytes: PackedByteArray, offset: int) -> int:
	return (bytes[offset] << 8) | bytes[offset + 1]


## 在乘法之前限制单边尺寸。
## [br]
## @api private
static func _dimensions(
	format: StringName,
	width: int,
	height: int,
	options: Dictionary
) -> Dictionary:
	var edge: int = _limit(
		options,
		"max_dimension",
		65536,
		65536
	)
	var pixels: int = _limit(
		options,
		"max_source_pixels",
		64 << 20,
		256 << 20
	)
	if width <= 0 or height <= 0:
		return { "status": &"invalid" }
	if (
		width > edge
		or height > edge
		or width * height > pixels
	):
		return { "status": &"budget" }
	return {
		"status": &"ok",
		"format": format,
		"size": Vector2i(width, height),
	}


## 只跳过完整的标记段，遇到帧头后核对分量表长度。
## [br]
## @api private
static func _jpeg(
	bytes: PackedByteArray,
	cursor: int,
	end: int,
	short: Dictionary,
	options: Dictionary
) -> Dictionary:
	while cursor < end:
		if bytes[cursor] != 255:
			return { "status": &"invalid" }
		while cursor < end and bytes[cursor] == 255:
			cursor += 1
		if cursor >= end:
			return short
		var marker: int = bytes[cursor]
		cursor += 1
		if (
			marker == 0
			or (
				marker >= 0xd0
				and marker <= 0xda
			)
		):
			return { "status": &"invalid" }
		if marker == 1:
			continue
		if cursor + 2 > end:
			return short
		var span: int = _u16(bytes, cursor)
		if span < 2:
			return { "status": &"invalid" }
		if span > end - cursor:
			return short
		if (
			marker >= 0xc0
			and marker <= 0xcf
			and marker not in [
				0xc4,
				0xc8,
				0xcc,
			]
		):
			if span < 11 or span != 8 + 3 * bytes[cursor + 7]:
				return { "status": &"invalid" }
			return _dimensions(
				&"jpeg",
				_u16(
					bytes,
					cursor + 5
				),
				_u16(
					bytes,
					cursor + 3
				),
				options
			)
		cursor += span
	return short
