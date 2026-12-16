# 可暂停的撤销快照。预检按出现次数记录先序区间，索引只按引用身份去重。
# @api framework_internal
# @layer standard/command
extends RefCounted


# --- 常量 ---

## 共用内核准入规则与容器构造器。
## [br]
## @api private
const _DATA = preload("res://addons/gf/kernel/core/gf_data_value_capture.gd")

## 每步最多比较的候选数、参与散列的字符数或定宽 Packed 元素数。
## [br]
## @api private
const _BLOCK: int = 1024


# --- 公共变量 ---

## 下一个可调度的阶段。
## [br]
## @api framework_internal
var stage: StringName = &"preflight"

## 准入状态与访问计量。
## [br]
## @api framework_internal
## [br]
## @schema report: Admission report for the current operation.
var report: Dictionary

## 只有 commit 阶段可发布的根值。
## [br]
## @api framework_internal
## [br]
## @schema result: Captured pure data graph.
var result: Variant

## 读回时每个容器指向首次复制的序号。
## [br]
## @api framework_internal
var links: PackedInt32Array = PackedInt32Array()


# --- 私有变量 ---

## 整次捕获共用的先序表与子树边界。
## [br]
## @api private
var _scan: _DATA.Capture

## 下一个先序位置。
## [br]
## @api private
var _cursor: int = 0

## 尚未完成的容器位置。
## [br]
## @api private
var _stack: PackedInt32Array = PackedInt32Array()

## 从已处理的直接子项计算指纹，避免递归散列。
## [br]
## @api private
var _hashes: PackedInt64Array = PackedInt64Array()

## Packed 叶子不含子容器，同一时间只有一个尚未完成的元素游标。
## [br]
## @api private
var _packed_index: int = 0

## 当前字符串中尚未混入指纹的首个字符。
## [br]
## @api private
var _text_offset: int = 0

## 首次只记先序位置。指纹重复时才分配分块候选桶，身份仍由 is_same 决定。
## [br]
## @api private
var _buckets: Dictionary[int, Variant] = {}

## 建索引时记下新增指纹，复制时逐块回收，避免一次性枚举所有键。
## [br]
## @api private
var _fingerprints: PackedInt64Array = PackedInt64Array()

## 尚未回收的首个指纹。
## [br]
## @api private
var _retired: int = 0

## 当前桶尚未检查的第一个候选。
## [br]
## @api private
var _offset: int = 0

## 重复容器位置到首次出现位置的映射。
## [br]
## @api private
var _aliases: PackedInt32Array = PackedInt32Array()

## 首次复制的位置到读回序号的映射。
## [br]
## @api private
var _slots: PackedInt32Array = PackedInt32Array()

## 正在接收子项的目标容器。
## [br]
## @api private
var _outputs: Array[_Output] = []


# --- Godot 生命周期方法 ---

## 启动只记录输入引用。第一项留给首个有效推进预算。
## [br]
## @api private
func _init(data: Variant, limits: Dictionary) -> void:
	_scan = _DATA.Capture.new(limits, true)
	_scan.begin(data, true)
	report = _scan.report


# --- 框架内部方法 ---

## 中断发生时的最后检查点。
## [br]
## @api framework_internal
## [br]
## @return 预检路径或根路径。
func location() -> String:
	return _scan.next_path() if stage == &"preflight" else "$"


## 推进一步。桶内比较按实际工作量扣除，首步由操作预先计费。
## [br]
## @api framework_internal
## [br]
## @param available: 本次最多可比较的候选数。
## [br]
## @return 需要额外计费的比较数。
func advance(available: int) -> int:
	match stage:
		&"preflight":
			if _scan.advance() and report["ok"]:
				stage = &"index"
		&"index":
			return _index(mini(available, _BLOCK))
		&"copy":
			_copy()
	return 0


# --- 私有/辅助方法 ---

## 叶子当场混入父指纹。容器完成身份判断后才把其首次序号混入父指纹。
## [br]
## @api private
func _index(available: int) -> int:
	if not _stack.is_empty() and _scan.ends[_stack[-1]] == _cursor:
		return _finish_container(available)
	var value: Variant = _scan.preorder[_cursor]
	var kind: int = typeof(value)
	if _is_container(kind):
		var _pushed: bool = _stack.append(_cursor)
		var _seeded: bool = _hashes.append(kind)
		if kind >= TYPE_PACKED_BYTE_ARRAY and _cursor != 0:
			var count: int = _DATA.Capture.packed_count(value)
			_mix(count)
			if kind != TYPE_PACKED_STRING_ARRAY:
				_mix_fixed_block(value, count)
	elif not _stack.is_empty():
		if value is String:
			var text: String = value
			if not _mix_text(text):
				return 0
		else:
			_mix(hash(value))
	_cursor += 1
	if _stack.is_empty():
		_start_copy()
	return 0


## 相同内容只决定候选桶，不能据此合并独立容器。
## [br]
## @api private
func _finish_container(available: int) -> int:
	var slot: int = _stack[-1]
	if slot == 0:
		_start_copy()
		return 0
	var value: Variant = _scan.preorder[slot]
	if value is PackedStringArray:
		var texts: PackedStringArray = value
		if _packed_index < texts.size():
			if _mix_text(texts[_packed_index]):
				_packed_index += 1
			return 0
	elif _packed_index > 0:
		_mix_fixed_block(
			value,
			_DATA.Capture.packed_count(value)
		)
		return 0
	var fingerprint: int = _hashes[-1]
	var candidate: Variant = _buckets.get(fingerprint)
	var bucket: _Bucket
	if candidate == null:
		_buckets[fingerprint] = slot
		var _tracked: bool = _fingerprints.append(fingerprint)
	elif candidate is int:
		var first: int = candidate
		bucket = _Bucket.new()
		bucket.blocks.append([_scan.preorder[first]])
		var _first_added: bool = bucket.slots.append(first)
		_buckets[fingerprint] = bucket
	else:
		bucket = candidate
	var extra: int = 0
	var canonical: int = slot
	if bucket != null:
		@warning_ignore("integer_division")
		var block: Array = bucket.blocks[_offset / _BLOCK]
		var start: int = _offset % _BLOCK
		var count: int = mini(
			available,
			block.size() - start
		)
		var index: int = -1
		if start == 0 and count == block.size():
			index = block.find_custom(is_same.bind(value))
		else:
			index = block.slice(
				start,
				start + count
			).find_custom(is_same.bind(value))
		if index >= 0:
			canonical = bucket.slots[_offset + index]
			if _aliases.is_empty():
				# 根节点不可能被后代引用，零保留给首次出现的位置。
				var _allocated: int = _aliases.resize(_scan.preorder.size())
				_aliases.fill(0)
			_aliases[slot] = canonical
			extra = index
		else:
			_offset += count
			extra = count - 1
			if _offset < bucket.slots.size():
				return extra
	if canonical == slot and bucket != null:
		if bucket.slots.size() % _BLOCK == 0:
			bucket.blocks.append([])
		var block: Array = bucket.blocks[-1]
		block.append(value)
		var _added: bool = bucket.slots.append(slot)
	_offset = 0
	_packed_index = 0
	var _shorter: int = _stack.resize(_stack.size() - 1)
	var _removed: int = _hashes.resize(_hashes.size() - 1)
	_mix(canonical)
	return extra


## 短数组直接散列。长数组逐块取片，最后一块归零，桶内恢复时不重复扫描。
## [br]
## @api private
func _mix_fixed_block(value: Variant, count: int) -> void:
	if count <= _BLOCK:
		_mix(hash(value))
		return
	var start: int = _packed_index
	var end: int = mini(
		start + _BLOCK,
		count
	)
	_packed_index = end if end < count else 0
	var chunk: Variant
	match typeof(value):
		TYPE_PACKED_BYTE_ARRAY:
			var items: PackedByteArray = value
			chunk = items.slice(start, end)
		TYPE_PACKED_INT32_ARRAY:
			var items: PackedInt32Array = value
			chunk = items.slice(start, end)
		TYPE_PACKED_INT64_ARRAY:
			var items: PackedInt64Array = value
			chunk = items.slice(start, end)
		TYPE_PACKED_FLOAT32_ARRAY:
			var items: PackedFloat32Array = value
			chunk = items.slice(start, end)
		TYPE_PACKED_FLOAT64_ARRAY:
			var items: PackedFloat64Array = value
			chunk = items.slice(start, end)
		TYPE_PACKED_VECTOR2_ARRAY:
			var items: PackedVector2Array = value
			chunk = items.slice(start, end)
		TYPE_PACKED_VECTOR3_ARRAY:
			var items: PackedVector3Array = value
			chunk = items.slice(start, end)
		TYPE_PACKED_VECTOR4_ARRAY:
			var items: PackedVector4Array = value
			chunk = items.slice(start, end)
		TYPE_PACKED_COLOR_ARRAY:
			var items: PackedColorArray = value
			chunk = items.slice(start, end)
	_mix(hash(chunk))


## 单次只处理一段文本。长度界定元素边界，身份比较恢复时不重复计算内容。
## [br]
## @api private
func _mix_text(text: String) -> bool:
	var length: int = text.length()
	if _text_offset == 0:
		_mix(length)
	if length <= _BLOCK:
		_mix(hash(text))
		return true
	_mix(hash(text.substr(_text_offset, _BLOCK)))
	_text_offset += _BLOCK
	if _text_offset < length:
		return false
	_text_offset = 0
	return true


## 单次只合并当前子项，使用 32 位指纹。
## [br]
## @api private
func _mix(part: int) -> void:
	_hashes[-1] = ((_hashes[-1] * 33) ^ part) & 0xFFFFFFFF


## 从首个准入项开始，重复引用直接跳过整个子树。
## [br]
## @api private
func _start_copy() -> void:
	if not _aliases.is_empty():
		var _allocated: int = _slots.resize(_scan.preorder.size())
	_cursor = 0
	stage = &"copy"


## 每次复制至多释放一个候选块。每个块至少对应一个首次出现的非根容器，
## 这些容器都要复制一次，因此最后一次复制完成前必定能排空索引。
## [br]
## @api private
func _retire_index_block() -> void:
	var fingerprint: int = _fingerprints[_retired]
	var candidate: Variant = _buckets[fingerprint]
	if candidate is _Bucket:
		var bucket: _Bucket = candidate
		if bucket.blocks.size() > 1:
			var _removed: Variant = bucket.blocks.pop_back()
			return
	var _erased: bool = _buckets.erase(fingerprint)
	_retired += 1


## 单次最多打开或完成一个容器。字典键完全构造后才插入。
## [br]
## @api private
func _copy() -> void:
	if _retired < _fingerprints.size():
		_retire_index_block()
	if not _outputs.is_empty() and _outputs[-1].end == _cursor:
		var complete: _Output = _outputs.pop_back()
		_attach(complete.value)
		return
	var slot: int = _cursor
	_cursor += 1
	var source: Variant = _scan.preorder[slot]
	_scan.preorder[slot] = null
	if not _is_container(typeof(source)):
		_attach(source)
		return
	if not _aliases.is_empty() and _aliases[slot] != 0:
		var original: int = _aliases[slot]
		var _linked: bool = links.append(_slots[original])
		_cursor = _scan.ends[slot]
		_attach(_scan.preorder[original])
		return
	var copy: Variant
	if source is Array:
		var items: Array = source
		copy = Array(
			[],
			items.get_typed_builtin(),
			items.get_typed_class_name(),
			items.get_typed_script()
		)
	elif source is Dictionary:
		var entries: Dictionary = source
		copy = _DATA.Capture.empty_dictionary_like(entries)
	else:
		copy = _DATA.Capture.duplicate_packed(source)
	if not _aliases.is_empty():
		_slots[slot] = links.size()
		var _allocated: bool = links.append(-1)
		# 原输入位置已消费，复用它保存后续别名所需的副本。
		_scan.preorder[slot] = copy
	if _cursor < _scan.ends[slot]:
		var frame: _Output = _Output.new()
		frame.value = copy
		frame.end = _scan.ends[slot]
		_outputs.append(frame)
	else:
		_attach(copy)


## 完整子项接入其父容器。根完成后单独等待提交检查点。
## [br]
## @api private
func _attach(value: Variant) -> void:
	if _outputs.is_empty():
		result = value
		stage = &"commit"
		return
	var parent: _Output = _outputs[-1]
	if parent.value is Array:
		var array: Array = parent.value
		array.append(value)
	elif parent.has_key:
		var dictionary: Dictionary = parent.value
		# 每个复制项必须占一个独立位置，否则后续读回无法按先序引用表还原。
		var previous_size: int = dictionary.size()
		dictionary[parent.key] = value
		if dictionary.size() != previous_size + 1:
			report["ok"] = false
			report["error_kind"] = "duplicate_key"
			report["error_path"] = location()
		parent.has_key = false
	else:
		parent.key = value
		parent.has_key = true


## 只有容器参与身份索引。
## [br]
## @api private
func _is_container(kind: int) -> bool:
	return (
		kind == TYPE_ARRAY
		or kind == TYPE_DICTIONARY
		or kind >= TYPE_PACKED_BYTE_ARRAY
	)


# --- 内部类 ---

## 固定长度分块使原生 find_custom 不会独占整个大桶。
## [br]
## @api private
class _Bucket extends RefCounted:


	# --- 公共变量 ---

	## 源容器分块。
	## [br]
	## @api framework_internal
	## [br]
	## @schema blocks: Arrays of candidate containers grouped by bounded search size.
	var blocks: Array[Array] = []

	## 每个候选对应的先序位置。
	## [br]
	## @api framework_internal
	var slots: PackedInt32Array = PackedInt32Array()


## 复制过程中仍在接收子项的容器。
## [br]
## @api private
class _Output extends RefCounted:


	# --- 公共变量 ---

	## 目标容器。
	## [br]
	## @api framework_internal
	## [br]
	## @schema value: Array or Dictionary receiving the copied child values.
	var value: Variant

	## 该容器子树之后的首个位置。
	## [br]
	## @api framework_internal
	var end: int

	## 已准备好完整的字典键。
	## [br]
	## @api framework_internal
	var has_key: bool = false

	## 等待对应值的键，允许 null。
	## [br]
	## @api framework_internal
	## [br]
	## @schema key: Pending dictionary key including null or an admitted container.
	var key: Variant
