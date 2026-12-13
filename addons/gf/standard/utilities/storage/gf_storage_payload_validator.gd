# 纯值校验的同一遍历可同步执行或在协作执行器中分段执行。
# 只在独占图上暂停。迁移回调和默认值可以持有别名，必须同步检查并隔离。
extends RefCounted


# --- 信号 ---

## 仅由 advance 推进上一片保留的容器迭代器，不等待引擎帧或场景树。
## [br]
## @api private
signal _resume


# --- 常量 ---

## 异步存档载荷验证允许遍历的最大嵌套深度。
## [br]
## @api framework_internal
## [br]
const MAX_DEPTH: int = 128

## 异步存档载荷验证允许访问的最大值数量。
## [br]
## @api framework_internal
## [br]
const MAX_VALUES: int = 1_000_000

## 异步存档载荷验证允许计量的最大字节数。
## [br]
## @api framework_internal
## [br]
const MAX_BYTES: int = 64 * 1024 * 1024

## 每次只编码一小段，限制临时 UTF-8 缓冲区并保留协作检查点。
## [br]
## @api private
const _UTF8_BLOCK_CHARS: int = 256


# --- 私有变量 ---

## 已访问值的累计数，包含额外计入的键或打包项；失败报告保留超限时计数。
## [br]
## @api private
var _visited_values: int = 0

## 估算工作字节累计量；越界时可写为上限加一，不是实际编码长度。
## [br]
## @api private
var _visited_bytes: int = 0

## 入口规范化后的值数量预算，限制递归扫描规模。
## [br]
## @api private
var _max_values: int = 0

## 入口规范化后的估算字节预算，阻止超大文本或集合继续展开。
## [br]
## @api private
var _max_bytes: int = 0

## 最大递归深度，各子值访问时核对。
## [br]
## @api private
var _max_depth: int = 0

## 当前递归路径上的容器引用，用于发现环；离开时移除，允许跨分支共享。
## [br]
## @api private
var _active_collections: Array = []

## 首个失败类型；非空后后续递归立即停止。
## [br]
## @api private
var _failure_kind: String = ""

## 首个失败位置的可读路径，供报告展示。
## [br]
## @api private
var _failure_path: String = ""

## 失败位置的结构化路径副本，保留键或下标供机器定位。
## [br]
## @api private
var _failure_path_segments: Array[Dictionary] = []

## 失败值的 Variant 类型枚举；无失败时保持 TYPE_NIL。
## [br]
## @api private
var _variant_type: int = TYPE_NIL

## 失败值的可读类型名，与类型枚举同时记录。
## [br]
## @api private
var _variant_type_name: String = ""

## 协作执行器的计时源。同步及工作线程路径不使用时钟。
## [br]
## @api private
var _slice_clock: GFClock

## 当前片起点。按差值比较，避免给时钟加上任意大的时间配额。
## [br]
## @api private
var _started_usec: int = 0

## 零表示同步跑完，只有正值允许暂停。
## [br]
## @api private
var _budget_usec: int = 0

## 距下一次计时的工作量，短文档不为每个值读时钟。
## [br]
## @api private
var _remaining: int = 0

## 首次启动后只续跑已有的遍历。
## [br]
## @api private
var _started: bool = false

## 只有整个图返回后才能交付，未完成的空错误不等于成功。
## [br]
## @api private
var _finished: bool = false


# --- Godot 生命周期方法 ---

## 固定本次遍历的三个累计上限。
## [br]
## @api private
func _init(
	max_values: int = MAX_VALUES,
	max_bytes: int = MAX_BYTES,
	max_depth: int = MAX_DEPTH
) -> void:
	_max_values = maxi(max_values, 1)
	_max_bytes = maxi(max_bytes, 1)
	_max_depth = maxi(max_depth, 1)


# --- 框架内部方法 ---

## 开始或继续独占图。暂停时 GDScript 保存原生字典的迭代位置，避免复制全部键。
## [br]
## @api framework_internal
## [br]
## @param payload: 首片提供的独占交付图，后续调用不再取用。
## [br]
## @param budget_usec: 单片协作配额，零表示同步排空。
## [br]
## @param clock: 可选的单调计时源，仅用于协作让步。
## [br]
## @return: 已完成校验，包括拒绝交付。
## [br]
## @schema payload: 包含 payload 和 metadata 的独占字典。
func advance(
	payload: Dictionary,
	budget_usec: int,
	clock: GFClock = null
) -> bool:
	if _finished:
		return true
	_budget_usec = budget_usec
	_slice_clock = clock
	_started_usec = _now_usec() if _budget_usec > 0 else 0
	_remaining = 16
	if _started:
		_resume.emit()
	else:
		_started = true
		# 执行器只在这里创建一次协程。后续由同一执行器同步恢复，不泄露完成信号。
		_run.call(
			payload,
			0,
			false
		)
	return _finished


## 同步检查一个子树。多个默认值调用累计消耗同一份预算。
## [br]
## @api framework_internal
## [br]
## @param value: 待检查的值。
## [br]
## @param depth: 在交付图中的初始深度。
## [br]
## @param collect_path: 是否构建失败路径。
## [br]
## @return: 本次及先前检查均成功。
## [br]
## @schema value: 运行时 Variant 值，类型不受支持时拒绝。
func include_value(
	value: Variant,
	depth: int,
	collect_path: bool = false
) -> bool:
	if _started:
		return false
	_finished = false
	_run.call(
		value,
		depth,
		collect_path
	)
	return is_valid()


## 确认已完成并通过全部检查。
## [br]
## @api framework_internal
## [br]
## @return: 完成且无错误。
func is_valid() -> bool:
	return _finished and _failure_kind.is_empty()


## 构造不持有载荷的小型结果。
## [br]
## @api framework_internal
## [br]
## @return: 失败位置、类型和累计用量。
## [br]
## @schema return: ok、failure_kind、failure_path、path_segments、variant_type、variant_type_name、visited_values、visited_bytes。
func report() -> Dictionary:
	return {
		"ok": is_valid(),
		"failure_kind": _failure_kind,
		"failure_path": _failure_path,
		"path_segments": _failure_path_segments.duplicate(true),
		"variant_type": _variant_type,
		"variant_type_name": _variant_type_name,
		"visited_values": _visited_values,
		"visited_bytes": _visited_bytes,
	}


## 判断 Variant 类型是否属于线程载荷允许处理的内置类型。
## [br]
## @api framework_internal
## [br]
## @param value_type: 内置类型编号。
## [br]
## @return: 允许通过纯值边界的类型。
static func supports_type(value_type: Variant.Type) -> bool:
	return (
		value_type
		in [
			TYPE_NIL,
			TYPE_BOOL,
			TYPE_INT,
			TYPE_FLOAT,
			TYPE_STRING,
			TYPE_VECTOR2,
			TYPE_VECTOR2I,
			TYPE_RECT2,
			TYPE_RECT2I,
			TYPE_VECTOR3,
			TYPE_VECTOR3I,
			TYPE_TRANSFORM2D,
			TYPE_VECTOR4,
			TYPE_VECTOR4I,
			TYPE_PLANE,
			TYPE_QUATERNION,
			TYPE_AABB,
			TYPE_BASIS,
			TYPE_TRANSFORM3D,
			TYPE_PROJECTION,
			TYPE_COLOR,
			TYPE_STRING_NAME,
			TYPE_NODE_PATH,
			TYPE_DICTIONARY,
			TYPE_ARRAY,
			TYPE_PACKED_BYTE_ARRAY,
			TYPE_PACKED_INT32_ARRAY,
			TYPE_PACKED_INT64_ARRAY,
			TYPE_PACKED_FLOAT32_ARRAY,
			TYPE_PACKED_FLOAT64_ARRAY,
			TYPE_PACKED_STRING_ARRAY,
			TYPE_PACKED_VECTOR2_ARRAY,
			TYPE_PACKED_VECTOR3_ARRAY,
			TYPE_PACKED_COLOR_ARRAY,
			TYPE_PACKED_VECTOR4_ARRAY,
		]
	)


## 检查数组或字典的类型化元素及脚本类型是否受支持。
## [br]
## @api framework_internal
## [br]
## @param value: 待检查容器。
## [br]
## @param value_type: 该容器的类型。
## [br]
## @return: 类型声明不携带脚本或不支持的元素类型。
## [br]
## @schema value: 字典或数组，其他值无需容器检查。
static func supports_container(value: Variant, value_type: Variant.Type) -> bool:
	if value_type == TYPE_ARRAY:
		var array: Array = value
		if not array.is_typed():
			return true
		if array.get_typed_script() != null or not array.get_typed_class_name().is_empty():
			return false
		return supports_type(array.get_typed_builtin() as Variant.Type)
	if value_type == TYPE_DICTIONARY:
		var dictionary: Dictionary = value
		if not dictionary.is_typed():
			return true
		if (
			dictionary.get_typed_key_script() != null
			or dictionary.get_typed_value_script() != null
			or not dictionary.get_typed_key_class_name().is_empty()
			or not dictionary.get_typed_value_class_name().is_empty()
		):
			return false
		return (supports_type(dictionary.get_typed_key_builtin() as Variant.Type) and supports_type(dictionary.get_typed_value_builtin() as Variant.Type))
	return true


# --- 私有/辅助方法 ---

## 维护唯一的完成标志，递归失败也必须完整退栈。
## [br]
## @api private
func _run(
	value: Variant,
	depth: int,
	collect_path: bool
) -> void:
	await _visit(
		value,
		"$" if collect_path else "",
		[],
		depth,
		collect_path
	)
	_finished = true


## 截止时间使用请求时钟，分片使用独立的单调时钟。
## [br]
## @api private
func _now_usec() -> int:
	return _slice_clock.get_monotonic_usec() if _slice_clock != null else Time.get_ticks_usec()


## 一次检查至少完成一组工作，超时只让出执行权，永不重置数据预算。
## [br]
## @api private
func _should_pause() -> bool:
	return _budget_usec > 0 and _now_usec() - _started_usec >= _budget_usec


## 递归检查单个载荷值并更新预算、失败位置和类型信息。
## [br]
## @api private
## [br]
func _visit(
	value: Variant,
	path: String,
	path_segments: Array[Dictionary],
	depth: int,
	collect_failure_path: bool
) -> void:
	if not _failure_kind.is_empty():
		return
	if _budget_usec > 0:
		if _remaining == 0:
			_remaining = 16
			if _should_pause():
				await _resume
		_remaining -= 1
	var visited_values: int = _visited_values + 1
	_visited_values = visited_values
	if visited_values > _max_values:
		_set_payload_validation_failure(
			&"value_budget_exceeded",
			path,
			path_segments,
			typeof(value)
		)
		return
	if depth > _max_depth:
		_set_payload_validation_failure(
			&"depth_limit_exceeded",
			path,
			path_segments,
			typeof(value)
		)
		return

	var value_type: Variant.Type = typeof(value) as Variant.Type
	if not supports_type(value_type):
		_set_payload_validation_failure(
			&"unsupported_variant_type",
			path,
			path_segments,
			value_type
		)
		return
	if not supports_container(value, value_type):
		_set_payload_validation_failure(
			&"unsupported_typed_container",
			path,
			path_segments,
			value_type
		)
		return
	if not await _charge_thread_payload_bytes(
		value,
		value_type,
		path,
		path_segments
	):
		return
	var packed_element_count: int = _get_packed_array_element_count(value, value_type)
	if packed_element_count > 0:
		visited_values += packed_element_count
		_visited_values = visited_values
		if visited_values > _max_values:
			_set_payload_validation_failure(
				&"value_budget_exceeded",
				path,
				path_segments,
				value_type
			)
			return
	if not await _is_value_finite(
		value,
		value_type,
		packed_element_count
	):
		_set_payload_validation_failure(
			&"non_finite_number",
			path,
			path_segments,
			value_type
		)
		return
	if value_type != TYPE_ARRAY and value_type != TYPE_DICTIONARY:
		return

	for collection: Variant in _active_collections:
		if is_same(collection, value):
			_set_payload_validation_failure(
				&"circular_reference",
				path,
				path_segments,
				value_type
			)
			return
	_active_collections.append(value)
	if value_type == TYPE_ARRAY:
		var array: Array = value
		for index: int in range(array.size()):
			var item_path: String = ""
			var item_segments: Array[Dictionary] = path_segments
			if collect_failure_path:
				item_path = (
					"%s[%d]"
					% [path, index]
				)
				item_segments = path_segments.duplicate()
				item_segments.append({ "kind": "array_index", "index": index, })
			await _visit(
				array[index],
				item_path,
				item_segments,
				depth + 1,
				collect_failure_path
			)
			if not _failure_kind.is_empty():
				break
	else:
		var dictionary: Dictionary = value
		var entry_index: int = 0
		for key: Variant in dictionary:
			var key_path: String = ""
			var key_segments: Array[Dictionary] = path_segments
			if collect_failure_path:
				key_path = (
					"%s{key:%d}"
					% [path, entry_index]
				)
				key_segments = path_segments.duplicate()
				key_segments.append({ "kind": "dictionary_key", "entry_index": entry_index, })
			await _visit(
				key,
				key_path,
				key_segments,
				depth + 1,
				collect_failure_path
			)
			if not _failure_kind.is_empty():
				break
			var value_path: String = ""
			var value_segments: Array[Dictionary] = path_segments
			if collect_failure_path:
				value_path = (
					"%s{value:%d}"
					% [path, entry_index]
				)
				value_segments = path_segments.duplicate()
				value_segments.append({ "kind": "dictionary_value", "entry_index": entry_index, })
			await _visit(
				dictionary[key],
				value_path,
				value_segments,
				depth + 1,
				collect_failure_path
			)
			if not _failure_kind.is_empty():
				break
			entry_index += 1
	var _removed_collection: Variant = _active_collections.pop_back()


## 按剩余字节预算计量一个载荷值并记录超限错误。
## [br]
## @api private
## [br]
func _charge_thread_payload_bytes(
	value: Variant,
	value_type: Variant.Type,
	path: String,
	path_segments: Array[Dictionary]
) -> bool:
	var remaining_bytes: int = maxi(
		_max_bytes - _visited_bytes,
		0
	)
	var byte_count: int = await _measure_thread_payload_bytes(
		value,
		value_type,
		remaining_bytes
	)
	if byte_count > remaining_bytes:
		_visited_bytes = _max_bytes + 1
		_set_payload_validation_failure(
			&"byte_budget_exceeded",
			path,
			path_segments,
			value_type
		)
		return false
	_visited_bytes += byte_count
	return true


## 按 Variant 类型估算载荷值的存储字节数并受限提前返回。
## [br]
## @api private
## [br]
func _measure_thread_payload_bytes(
	value: Variant,
	value_type: Variant.Type,
	limit: int
) -> int:
	match value_type:
		TYPE_NIL:
			return 0
		TYPE_BOOL:
			return 1
		TYPE_INT, TYPE_FLOAT:
			return 8
		TYPE_STRING:
			var text: String = value
			return await _measure_utf8_bytes_bounded(text, limit)
		TYPE_STRING_NAME:
			var string_name_value: StringName = value
			return await _measure_utf8_bytes_bounded(
				String(string_name_value),
				limit
			)
		TYPE_NODE_PATH:
			var node_path_value: NodePath = value
			return await _measure_utf8_bytes_bounded(
				String(node_path_value),
				limit
			)
		TYPE_VECTOR2, TYPE_VECTOR2I:
			return 16
		TYPE_RECT2, TYPE_RECT2I, TYPE_VECTOR4, TYPE_VECTOR4I, TYPE_QUATERNION, TYPE_COLOR:
			return 32
		TYPE_VECTOR3, TYPE_VECTOR3I:
			return 24
		TYPE_TRANSFORM2D:
			return 48
		TYPE_PLANE:
			return 32
		TYPE_AABB:
			return 48
		TYPE_BASIS:
			return 72
		TYPE_TRANSFORM3D:
			return 96
		TYPE_PROJECTION:
			return 128
		TYPE_ARRAY, TYPE_DICTIONARY:
			return 16
		TYPE_PACKED_BYTE_ARRAY:
			var packed_bytes: PackedByteArray = value
			return _bounded_byte_product(
				packed_bytes.size(),
				1,
				limit
			)
		TYPE_PACKED_INT32_ARRAY, TYPE_PACKED_FLOAT32_ARRAY:
			return _bounded_byte_product(
				_get_packed_array_element_count(value, value_type),
				4,
				limit
			)
		TYPE_PACKED_INT64_ARRAY, TYPE_PACKED_FLOAT64_ARRAY:
			return _bounded_byte_product(
				_get_packed_array_element_count(value, value_type),
				8,
				limit
			)
		TYPE_PACKED_VECTOR2_ARRAY:
			return _bounded_byte_product(
				_get_packed_array_element_count(value, value_type),
				8,
				limit
			)
		TYPE_PACKED_VECTOR3_ARRAY:
			return _bounded_byte_product(
				_get_packed_array_element_count(value, value_type),
				12,
				limit
			)
		TYPE_PACKED_COLOR_ARRAY, TYPE_PACKED_VECTOR4_ARRAY:
			return _bounded_byte_product(
				_get_packed_array_element_count(value, value_type),
				16,
				limit
			)
		TYPE_PACKED_STRING_ARRAY:
			var packed_strings: PackedStringArray = value
			var total_bytes: int = 0
			for text: String in packed_strings:
				if _budget_usec > 0:
					if _remaining == 0:
						_remaining = 16
						if _should_pause():
							await _resume
					_remaining -= 1
				var remaining: int = limit - total_bytes
				if text.length() > remaining:
					return limit + 1
				if text.length() <= _UTF8_BLOCK_CHARS:
					total_bytes += text.to_utf8_buffer().size()
				else:
					total_bytes += await _measure_utf8_bytes_bounded(text, remaining)
				if total_bytes > limit:
					return limit + 1
			return total_bytes
	return limit + 1


## 在给定上限内计算元素数量与元素宽度的乘积。
## [br]
## @api private
## [br]
func _bounded_byte_product(
	element_count: int,
	element_width: int,
	limit: int
) -> int:
	if element_count < 0 or element_width <= 0:
		return limit + 1
	var maximum_element_count: int = int(float(limit) / float(element_width))
	if element_count > maximum_element_count:
		return limit + 1
	return element_count * element_width


## 按码点切块并用引擎计算 UTF-8 字节数。每个码点至少占一个字节。
## [br]
## @api private
## [br]
func _measure_utf8_bytes_bounded(text: String, limit: int) -> int:
	if text.length() > limit:
		return limit + 1
	var byte_count: int = 0
	for first: int in range(
		0,
		text.length(),
		_UTF8_BLOCK_CHARS
	):
		if first > 0 and _should_pause():
			await _resume
		byte_count += text.substr(first, _UTF8_BLOCK_CHARS).to_utf8_buffer().size()
		if byte_count > limit:
			return limit + 1
	return byte_count


## 返回支持的 PackedArray 中元素数量。
## [br]
## @api private
## [br]
func _get_packed_array_element_count(value: Variant, value_type: Variant.Type) -> int:
	match value_type:
		TYPE_PACKED_BYTE_ARRAY:
			var packed_bytes: PackedByteArray = value
			return packed_bytes.size()
		TYPE_PACKED_INT32_ARRAY:
			var packed_int_32: PackedInt32Array = value
			return packed_int_32.size()
		TYPE_PACKED_INT64_ARRAY:
			var packed_int_64: PackedInt64Array = value
			return packed_int_64.size()
		TYPE_PACKED_FLOAT32_ARRAY:
			var packed_float_32: PackedFloat32Array = value
			return packed_float_32.size()
		TYPE_PACKED_FLOAT64_ARRAY:
			var packed_float_64: PackedFloat64Array = value
			return packed_float_64.size()
		TYPE_PACKED_STRING_ARRAY:
			var packed_strings: PackedStringArray = value
			return packed_strings.size()
		TYPE_PACKED_VECTOR2_ARRAY:
			var packed_vector_2: PackedVector2Array = value
			return packed_vector_2.size()
		TYPE_PACKED_VECTOR3_ARRAY:
			var packed_vector_3: PackedVector3Array = value
			return packed_vector_3.size()
		TYPE_PACKED_COLOR_ARRAY:
			var packed_colors: PackedColorArray = value
			return packed_colors.size()
		TYPE_PACKED_VECTOR4_ARRAY:
			var packed_vector_4: PackedVector4Array = value
			return packed_vector_4.size()
	return 0


## 只对有浮点分量的列检查内容。连续执行时整列只分派一次，协作时在批次之间检查配额。
## [br]
## @api private
func _is_value_finite(
	value: Variant,
	value_type: Variant.Type,
	count: int
) -> bool:
	if count == 0:
		return _is_finite_scalar(value, value_type)
	if value_type in [
		TYPE_PACKED_BYTE_ARRAY,
		TYPE_PACKED_INT32_ARRAY,
		TYPE_PACKED_INT64_ARRAY,
		TYPE_PACKED_STRING_ARRAY,
	]:
		return true
	if _budget_usec == 0:
		return _is_range_finite(
			value,
			value_type,
			0,
			count
		)
	for first: int in range(
		0,
		count,
		256
	):
		if first > 0 and _should_pause():
			await _resume
		if not _is_range_finite(
			value,
			value_type,
			first,
			mini(
				first + 256,
				count
			)
		):
			return false
	return true


## 按列声明收窄一次，遍历原始索引区间，不构建切片或为每个元素解析 Variant 类型。
## [br]
## @api private
func _is_range_finite(
	value: Variant,
	value_type: Variant.Type,
	first: int,
	end: int
) -> bool:
	match value_type:
		TYPE_PACKED_FLOAT32_ARRAY:
			var floats: PackedFloat32Array = value
			for index: int in range(first, end):
				if not is_finite(floats[index]):
					return false
		TYPE_PACKED_FLOAT64_ARRAY:
			var doubles: PackedFloat64Array = value
			for index: int in range(first, end):
				if not is_finite(doubles[index]):
					return false
		TYPE_PACKED_VECTOR2_ARRAY:
			var vectors: PackedVector2Array = value
			for index: int in range(first, end):
				if not vectors[index].is_finite():
					return false
		TYPE_PACKED_VECTOR3_ARRAY:
			var vectors: PackedVector3Array = value
			for index: int in range(first, end):
				if not vectors[index].is_finite():
					return false
		TYPE_PACKED_VECTOR4_ARRAY:
			var vectors: PackedVector4Array = value
			for index: int in range(first, end):
				if not vectors[index].is_finite():
					return false
		TYPE_PACKED_COLOR_ARRAY:
			var colors: PackedColorArray = value
			for index: int in range(first, end):
				var color: Color = colors[index]
				if not (
					is_finite(color.r)
					and is_finite(color.g)
					and is_finite(color.b)
					and is_finite(color.a)
				):
					return false
		_:
			return false
	return true


## 检查单个固定宽度的值，Packed 列逐个分量也遵循同一规则。
## [br]
## @api private
func _is_finite_scalar(value: Variant, value_type: Variant.Type) -> bool:
	match value_type:
		TYPE_FLOAT:
			var float_value: float = value
			return is_finite(float_value)
		TYPE_VECTOR2:
			var vector_2: Vector2 = value
			return _are_finite_floats([vector_2.x, vector_2.y])
		TYPE_RECT2:
			var rect_2: Rect2 = value
			return _are_finite_floats(
				[
					rect_2.position.x,
					rect_2.position.y,
					rect_2.size.x,
					rect_2.size.y,
				]
			)
		TYPE_VECTOR3:
			var vector_3: Vector3 = value
			return _are_finite_floats(
				[
					vector_3.x,
					vector_3.y,
					vector_3.z,
				]
			)
		TYPE_TRANSFORM2D:
			var transform_2d: Transform2D = value
			return _are_finite_floats(
				[
					transform_2d.x.x,
					transform_2d.x.y,
					transform_2d.y.x,
					transform_2d.y.y,
					transform_2d.origin.x,
					transform_2d.origin.y,
				]
			)
		TYPE_VECTOR4:
			var vector_4: Vector4 = value
			return _are_finite_floats(
				[
					vector_4.x,
					vector_4.y,
					vector_4.z,
					vector_4.w,
				]
			)
		TYPE_PLANE:
			var plane: Plane = value
			return _are_finite_floats(
				[
					plane.normal.x,
					plane.normal.y,
					plane.normal.z,
					plane.d,
				]
			)
		TYPE_QUATERNION:
			var quaternion: Quaternion = value
			return _are_finite_floats(
				[
					quaternion.x,
					quaternion.y,
					quaternion.z,
					quaternion.w,
				]
			)
		TYPE_AABB:
			var bounds: AABB = value
			return _are_finite_floats(
				[
					bounds.position.x,
					bounds.position.y,
					bounds.position.z,
					bounds.size.x,
					bounds.size.y,
					bounds.size.z,
				]
			)
		TYPE_BASIS:
			var basis: Basis = value
			return _are_finite_floats(
				[
					basis.x.x,
					basis.x.y,
					basis.x.z,
					basis.y.x,
					basis.y.y,
					basis.y.z,
					basis.z.x,
					basis.z.y,
					basis.z.z,
				]
			)
		TYPE_TRANSFORM3D:
			var transform_3d: Transform3D = value
			return (_is_finite_scalar(transform_3d.basis, TYPE_BASIS) and _is_finite_scalar(transform_3d.origin, TYPE_VECTOR3))
		TYPE_PROJECTION:
			var projection: Projection = value
			return (
				_is_finite_scalar(projection.x, TYPE_VECTOR4)
				and _is_finite_scalar(projection.y, TYPE_VECTOR4)
				and _is_finite_scalar(projection.z, TYPE_VECTOR4)
				and _is_finite_scalar(projection.w, TYPE_VECTOR4)
			)
		TYPE_COLOR:
			var color: Color = value
			return _are_finite_floats(
				[
					color.r,
					color.g,
					color.b,
					color.a,
				]
			)

	return true


## 检查数组内所有浮点数是否有限。
## [br]
## @api private
## [br]
func _are_finite_floats(values: Array[float]) -> bool:
	for value: float in values:
		if not is_finite(value):
			return false
	return true


## 写入首个载荷校验错误类型、路径和 Variant 类型信息。
## [br]
## @api private
## [br]
func _set_payload_validation_failure(
	failure_kind: StringName,
	path: String,
	path_segments: Array[Dictionary],
	value_type: Variant.Type
) -> void:
	_failure_kind = String(failure_kind)
	_failure_path = path
	_failure_path_segments = path_segments.duplicate(true)
	_variant_type = int(value_type)
	_variant_type_name = type_string(value_type)
