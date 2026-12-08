@tool
# 只读 Godot 4 RSRC/RSCC 的索引和根对象的 script 属性。跳过属性值，不构造资源。
extends RefCounted


# --- 常量 ---

## 单次菜单查询所接受的表项与非定长属性数量。
## [br]
## @api private
const _MAX_ENTRIES: int = 65536

## 字符串、压缩块和元数据的读取上限。大资源的属性数据可直接跳过。
## [br]
## @api private
const _MAX_METADATA_BYTES: int = 8 * 1024 * 1024

## Godot 二进制格式中以 real_t 为单位的定长值。
## [br]
## @api private
const _REAL_COMPONENTS: Dictionary[int, int] = {
	4: 1,
	10: 2,
	11: 4,
	12: 3,
	13: 4,
	14: 4,
	15: 6,
	16: 9,
	17: 12,
	18: 6,
	50: 4,
	52: 16,
}

## 与 real_t 精度无关的定长值，单位为字节。
## [br]
## @api private
const _FIXED_BYTES: Dictionary[int, int] = {
	1: 0,
	2: 4,
	3: 4,
	20: 16,
	23: 4,
	40: 8,
	41: 8,
	42: 0,
	43: 0,
	45: 8,
	46: 16,
	47: 12,
	51: 16,
}


# --- 私有变量 ---

## 当前资源文件。
## [br]
## @api private
var _file: FileAccess

## 游标及已读取结构是否有效。
## [br]
## @api private
var _valid: bool = true

## 下一次读取的逻辑位置。
## [br]
## @api private
var _position: int = 0

## 解压后的逻辑长度。
## [br]
## @api private
var _length: int = 0

## 本次查询剩余元数据预算。
## [br]
## @api private
var _remaining: int = _MAX_METADATA_BYTES

## 资源使用的大端标志。
## [br]
## @api private
var _big_endian: bool = false

## 该文件中 real_t 的字节数。
## [br]
## @api private
var _real_bytes: int = 4

## 属性名字符串表。
## [br]
## @api private
var _strings: PackedStringArray = PackedStringArray()

## 外部资源路径及可选 UID。
## [br]
## @api private
var _external: Array[Dictionary] = []

## 内部对象的逻辑偏移。
## [br]
## @api private
var _internal: PackedInt64Array = PackedInt64Array()

## RSCC 压缩算法。
## [br]
## @api private
var _mode: int = 0

## 逻辑块大小，零表示未压缩。
## [br]
## @api private
var _block_size: int = 0

## 压缩块在磁盘上的边界。
## [br]
## @api private
var _blocks: PackedInt64Array = PackedInt64Array()

## 当前已解压的块编号。
## [br]
## @api private
var _cached_block: int = -1

## 当前块的逻辑字节。
## [br]
## @api private
var _cached_bytes: PackedByteArray = PackedByteArray()


# --- 框架内部方法 ---

## 读取根绑定，返回 path 或嵌入脚本 source。实例只服务于一个文件。
## [br]
## @api framework_internal
## [br]
## @layer kernel/editor
## [br]
## @param file: 已打开、位于文件起点的原生二进制资源。
## [br]
## @return 根脚本描述，或无脚本根对象的原生类型。无法确认时返回空字典。
## [br]
## @schema return: Dictionary with path and optional uid, embedded source, or native_type for a root without a script.
func read_script(file: FileAccess) -> Dictionary:
	_file = file
	_length = file.get_length()
	if _length < 24:
		return {}
	var magic: String = file.get_buffer(4).get_string_from_ascii()
	if magic == "RSCC":
		if not _open_blocks():
			return {}
	elif magic == "RSRC":
		_position = 4
	else:
		return {}
	var endian_flag: int = _uint(4)
	var _reserved_real: int = _uint(4)
	_big_endian = endian_flag != 0
	if _uint(4) != 4:
		return {}
	var _minor: int = _uint(4)
	var version: int = _uint(4)
	if version < 4 or version > 6:
		return {}
	var native_type: String = _string()
	_skip(8)
	var flags: int = _uint(4)
	_real_bytes = 8 if flags & 4 else 4
	_skip(8)
	if flags & 8:
		_skip_string()
	_skip(44)
	for _i: int in range(_count()):
		if not _valid:
			return {}
		var _added: bool = _strings.append(_string())
	for _i: int in range(_count()):
		if not _valid:
			return {}
		var _type: String = _string()
		var path: String = _string()
		var uid: int = _uint(8) if flags & 2 else ResourceUID.INVALID_ID
		_external.append({ "path": path, "uid": uid })
	for _i: int in range(_count()):
		if not _valid:
			return {}
		_skip_string()
		var _added: bool = _internal.append(_uint(8))
	if not _valid or _internal.is_empty():
		return {}
	var table_end: int = _position
	var root: int = _internal[-1]
	if root < table_end or root >= _length:
		return {}
	_position = root
	if _string() != native_type:
		return {}
	if not _seek_last_property("script"):
		return { "native_type": native_type } if _valid else {}
	var variant_type: int = _uint(4)
	if variant_type == 1:
		return { "native_type": native_type } if _valid else {}
	if variant_type != 24:
		return {}
	match _uint(4):
		1:
			_skip_string()
			var path: String = _string()
			return { "path": path } if _valid else {}
		2:
			var index: int = _uint(4)
			if not _valid or index >= _internal.size() - 1:
				return {}
			_position = _internal[index]
			if (
				_position < table_end
				or _position >= root
				or _string() != "GDScript"
			):
				return {}
			if not _seek_last_property("script/source") or _uint(4) != 5:
				return {}
			var source: String = _string()
			return { "source": source } if _valid else {}
		3:
			var index: int = _uint(4)
			if _valid and index < _external.size():
				return _external[index]
	return {}


# --- 私有/辅助方法 ---

## 校验分块的物理位置；按需解压，使根对象可以位于大资源末尾。
## [br]
## @api private
func _open_blocks() -> bool:
	_mode = _file.get_32()
	_block_size = _file.get_32()
	var total: int = _file.get_32()
	if (
		_block_size <= 0
		or _block_size > _MAX_METADATA_BYTES
		or total <= 0
		or _mode > FileAccess.COMPRESSION_BROTLI
	):
		return false
	@warning_ignore("integer_division")
	var count: int = total / _block_size + 1
	var offset: int = 16 + count * 4
	if count > _MAX_ENTRIES or offset > _length - 4:
		return false
	for _i: int in range(count):
		var _added: bool = _blocks.append(offset)
		var size: int = _file.get_32()
		if size > _MAX_METADATA_BYTES or offset + size > _length - 4:
			return false
		offset += size
	var _end_added: bool = _blocks.append(offset)
	if offset != _length - 4:
		return false
	_file.seek(offset)
	if _file.get_buffer(4).get_string_from_ascii() != "RSCC":
		return false
	_length = total
	return true


## 同名属性按写入顺序覆盖。完整扫描后将游标移回最终值，预算不足时保留未知状态。
## [br]
## @api private
func _seek_last_property(wanted: String) -> bool:
	var last_value: int = -1
	for _i: int in range(_count()):
		var property_name: String = _name()
		if not _valid:
			return false
		if property_name == wanted:
			last_value = _position
		_skip_value(
			_uint(4),
			0
		)
	if not _valid or last_value < 0:
		return false
	_position = last_value
	return true


## 跳过 Godot 4 二进制 Variant。对象引用只作为索引或路径读取。
## [br]
## @api private
func _skip_value(tag: int, depth: int) -> void:
	if not _valid or depth > 32:
		_valid = false
		return
	if _FIXED_BYTES.has(tag):
		_skip(_FIXED_BYTES[tag])
		return
	if _REAL_COMPONENTS.has(tag):
		_skip(_REAL_COMPONENTS[tag] * _real_bytes)
		return
	match tag:
		5, 44:
			_skip_string()
		22:
			var names: int = _uint(2)
			var subnames: int = _uint(2) & 0x7fff
			for _i: int in range(names + subnames):
				if not _valid:
					return
				var _part: String = _name()
		24:
			match _uint(4):
				0:
					pass
				1:
					_skip_string()
					_skip_string()
				2, 3:
					_skip(4)
				_:
					_valid = false
		26, 30:
			var count: int = _count(true) * (2 if tag == 26 else 1)
			for _i: int in range(count):
				if not _valid:
					return
				_skip_value(
					_uint(4),
					depth + 1
				)
		31:
			_skip((_uint(4) + 3) & ~3)
		32, 33:
			_skip(_uint(4) * 4)
		34:
			for _i: int in range(_count()):
				if not _valid:
					return
				_skip_string()
		35:
			_skip(_uint(4) * 3 * _real_bytes)
		36:
			_skip(_uint(4) * 16)
		37:
			_skip(_uint(4) * 2 * _real_bytes)
		48, 49:
			_skip(_uint(4) * 8)
		53:
			_skip(_uint(4) * 4 * _real_bytes)
		_:
			_valid = false


## 读取索引项数并限制循环成本。
## [br]
## @api private
func _count(shared_bit: bool = false) -> int:
	var count: int = _uint(4)
	if shared_bit:
		count &= 0x7fffffff
	if count > _MAX_ENTRIES:
		_valid = false
	return count if _valid else 0


## 从字符串表或内联字节读取属性名。
## [br]
## @api private
func _name() -> String:
	var index: int = _uint(4)
	if index & 0x80000000:
		return _bytes(index & 0x7fffffff).get_string_from_utf8()
	if index >= _strings.size():
		_valid = false
		return ""
	return _strings[index]


## 读取 Godot 格式的 UTF-8 字符串。
## [br]
## @api private
func _string() -> String:
	return _bytes(_uint(4)).get_string_from_utf8()


## 跳过长度前缀字符串，不为其内容分配空间。
## [br]
## @api private
func _skip_string() -> void:
	_skip(_uint(4))


## 移动逻辑游标并拒绝越界偏移。
## [br]
## @api private
func _skip(count: int) -> void:
	if count < 0 or count > _length - _position:
		_valid = false
		return
	_position += count


## 读取定宽整数，使用资源声明的字节序。
## [br]
## @api private
func _uint(width: int) -> int:
	var bytes: PackedByteArray = _bytes(width)
	if bytes.size() != width:
		return 0
	if _big_endian:
		bytes.reverse()
	match width:
		2:
			return bytes.decode_u16(0)
		4:
			return bytes.decode_u32(0)
		_:
			return bytes.decode_s64(0)


## 将逻辑切片映射到文件或压缩块，限制元数据工作量。
## [br]
## @api private
func _bytes(count: int) -> PackedByteArray:
	if (
		not _valid
		or count < 0
		or count > _remaining
		or count > _length - _position
	):
		_valid = false
		return PackedByteArray()
	_remaining -= count
	if _block_size == 0:
		_file.seek(_position)
		_position += count
		var bytes: PackedByteArray = _file.get_buffer(count)
		_valid = bytes.size() == count
		return bytes
	var result: PackedByteArray = PackedByteArray()
	while result.size() < count:
		@warning_ignore("integer_division")
		var index: int = _position / _block_size
		if index != _cached_block:
			_file.seek(_blocks[index])
			var compressed: PackedByteArray = _file.get_buffer(_blocks[index + 1] - _blocks[index])
			var expected: int = mini(
				_block_size,
				_length - index * _block_size
			)
			_cached_bytes = compressed.decompress(expected, _mode)
			if _cached_bytes.size() != expected:
				_valid = false
				return PackedByteArray()
			_cached_block = index
		var offset: int = _position % _block_size
		var size: int = mini(
			count - result.size(),
			_cached_bytes.size() - offset
		)
		result.append_array(
			_cached_bytes.slice(
				offset,
				offset + size
			)
		)
		_position += size
	return result
