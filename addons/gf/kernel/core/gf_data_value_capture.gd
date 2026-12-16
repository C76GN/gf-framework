# GFDataValueCapture: 有预算的纯数据捕获，区分值树与保留共享引用的无环快照。
# @api framework_internal
# @layer kernel/core
extends RefCounted


# --- 常量 ---

## Godot 原生深复制有独立的递归上限。更深的树先逐层分离，再复制剩余子树。
## [br]
## @api private
const _NATIVE_COPY_DEPTH: int = 100

## 同值异址键比较会交替递归 Variant 与容器。在 Godot 4.7 中第 51 层已超出比较预算。
## [br]
## @api private
const _MAX_KEY_DEPTH: int = 50


# --- 框架内部方法 ---

## 隔离纯值树，失败时丢弃全部部分副本。
## [br]
## @api framework_internal
## [br]
## @param value: 调用期间保持稳定的纯 Variant。
## [br]
## @schema value: Built-in values and containers without Object, Resource, Callable, Signal or RID.
## [br]
## @param limits: 正整数预算以及可选取消令牌。
## [br]
## @schema limits: Dictionary with max_items, max_depth, max_string_length, max_payload_bytes, max_elapsed_msec and cancel_token: GFCancellationView.
## [br]
## @return 捕获结果和处理计量。
## [br]
## @schema return: Dictionary with ok, value, error_kind, error_path, limit_kind, limit, observed, counts_complete, items, packed_items, payload_bytes and maximum_depth.
static func capture(value: Variant, limits: Dictionary = {}) -> Dictionary:
	return Capture.new(limits).run(value)


## 只检查常驻成本，不建立副本或搜索已经完成的共享分支。
## [br]
## @api framework_internal
## [br]
## @param value: 调用期间保持稳定的纯 Variant。
## [br]
## @schema value: Pure acyclic Variant graph with optional shared containers.
## [br]
## @param limits: 访问项数、深度和估算字节数上限。
## [br]
## @schema limits: Dictionary with max_items, max_depth and max_estimated_bytes.
## [br]
## @return 按出现次数计算的常驻成本。
## [br]
## @schema return: Dictionary with ok, error_kind, error_path, limit_kind, limit, observed, counts_complete, items, packed_items, estimated_bytes and maximum_depth.
static func check_storage(value: Variant, limits: Dictionary) -> Dictionary:
	var scan: Capture = Capture.new(limits, true)
	scan.begin(value, false)
	while not scan.advance():
		pass
	return scan.report


## 复制已通过准入的无环数据。顶层 Packed 数组也必须与内部存储隔离。
## [br]
## @api framework_internal
## [br]
## @param value: 已捕获的有限无环数据。
## [br]
## @schema value: A successfully captured pure value.
## [br]
## @param maximum_depth: 本次成功捕获报告中的最大深度。
## [br]
## @param links: 同次捕获的先序引用表。无共享时为空。
## [br]
## @return 独立的值副本。
## [br]
## @schema return: Detached value of the same type.
static func copy_captured(
	value: Variant,
	maximum_depth: int,
	links: PackedInt32Array
) -> Variant:
	return _GraphCopy.new(links).copy(value, maximum_depth)


# --- 内部类 ---

## 同一份引用表可用于保存与多次读取。每次复制只持有自己的目标容器。
## [br]
## @api private
class _GraphCopy extends RefCounted:


	# --- 私有变量 ---

	## 首次出现记为 -1，重复引用记录指向首次出现的序号。
	## [br]
	## @api private
	var _links: PackedInt32Array

	## 按访问顺序保存当前操作中的副本，绝不缓存跨次读回的可写对象。
	## [br]
	## @api private
	var _copies: Array = []


	# --- Godot 生命周期方法 ---

	## 引用表只包含整数，不持有调用者的数据。
	## [br]
	## @api private
	func _init(links: PackedInt32Array) -> void:
		_links = links


	# --- 框架内部方法 ---

	## 已完成的分支按序号直接复用，未共享的浅树走原生深复制。
	## [br]
	## @api framework_internal
	## [br]
	## @param value: 已通过准入检查的纯数据。
	## [br]
	## @schema value: A finite acyclic Variant graph.
	## [br]
	## @param depth: 从当前节点到最深叶子的深度上界。
	## [br]
	## @return 与当前复制操作内已有副本保留共享关系的值。
	## [br]
	## @schema return: Detached Variant with shared containers.
	func copy(value: Variant, depth: int) -> Variant:
		if not Capture.is_container(typeof(value)):
			return value
		var slot: int = _copies.size()
		if not _links.is_empty():
			var previous: int = _links[slot]
			_copies.append(null)
			if previous >= 0:
				return _copies[previous]
		var result: Variant = _copy_container(value, depth)
		if not _links.is_empty():
			_copies[slot] = result
		return result


	# --- 私有/辅助方法 ---

	## 键和值按捕获时相同的顺序复制，保留类型与字典键的引用关系。
	## [br]
	## @api private
	func _copy_container(value: Variant, depth: int) -> Variant:
		if value is Array:
			var values: Array = value
			if _links.is_empty() and depth <= _NATIVE_COPY_DEPTH:
				return values.duplicate(true)
			var result: Array = values.duplicate()
			for index: int in values.size():
				result[index] = copy(
					values[index],
					depth - 1
				)
			return result
		if value is Dictionary:
			var values: Dictionary = value
			if _links.is_empty() and depth <= _NATIVE_COPY_DEPTH:
				return values.duplicate(true)
			var result: Dictionary = Capture.empty_dictionary_like(values)
			for key: Variant in values:
				var copied_key: Variant = copy(
					key,
					depth - 1
				)
				result[copied_key] = copy(
					values[key],
					depth - 1
				)
			return result
		return Capture.duplicate_packed(value)


## 暂停在当前容器的下一个子项。字典按一次枚举的原始次序交替访问键和值。
## [br]
## @api private
class _Frame extends RefCounted:


	# --- 公共变量 ---

	## 当前容器的访问路径。
	## [br]
	## @api framework_internal
	var path: String

	## 字典按插入顺序保留键，包括容器键。
	## [br]
	## @api framework_internal
	## [br]
	## @schema keys: Source dictionary keys in iteration order.
	var keys: Array = []

	## 仅跟踪可原地修改的容器键，不能用原字典的过期散列证明枚举项唯一。
	## [br]
	## @api framework_internal
	## [br]
	## @schema seen_keys: Validated mutable container keys mapped to their first cursor position.
	var seen_keys: Dictionary = {}

	## 已访问的直接子项数。
	## [br]
	## @api framework_internal
	var cursor: int = 0

	## 本层的直接子项总数。
	## [br]
	## @api framework_internal
	var count: int

	## 当前容器的先序位置。
	## [br]
	## @api framework_internal
	var slot: int


## 单次捕获拥有计量、有限递归路径及取消状态。
## [br]
## @api framework_internal
class Capture extends RefCounted:


	# --- 常量 ---

	## 常驻成本中每项的固定开销，包含定长值本身。
	## [br]
	## @api private
	const _ITEM_BYTES: int = 64


	# --- 公共变量 ---

	## 写入时按出现次序保留已准入项。
	## [br]
	## @api framework_internal
	## [br]
	## @schema preorder: Preorder values for this capture only.
	var preorder: Array = []

	## 每项子树之后的第一个位置。
	## [br]
	## @api framework_internal
	var ends: PackedInt32Array = PackedInt32Array()

	## 调用完成后交付的计量，部分树不进入失败报告。
	## [br]
	## @api framework_internal
	## [br]
	## @schema report: Admission status, first failure path and counters.
	var report: Dictionary = {
		"ok": true,
		"error_kind": "",
		"error_path": "",
		"limit_kind": "",
		"limit": 0,
		"observed": 0,
		"counts_complete": false,
		"items": 0,
		"packed_items": 0,
		"maximum_depth": 0,
	}


	# --- 私有变量 ---

	## 常驻成本模式仅预检，调用方负责推进与执行预算。
	## [br]
	## @api private
	var _storage: bool = false

	## 在首次推进前只保留根引用。
	## [br]
	## @api private
	var _root: Variant

	## 由调用方决定是否保留写入所需的先序区间。
	## [br]
	## @api private
	var _record: bool = false

	## 与活动祖先一一对应的显式遍历栈。
	## [br]
	## @api private
	var _frames: Array[_Frame] = []

	## 最外层字典键的起始深度。键内嵌套字典的键和值都计入同一条散列路径。
	## [br]
	## @api private
	var _key_start: int = -1

	## 同一操作的固定硬预算。
	## [br]
	## @api private
	var _limits: Dictionary = {
		"max_items": 1000000,
		"max_depth": 64,
		"max_string_length": 1048576,
		"max_payload_bytes": 67108864,
		"max_elapsed_msec": 30000,
	}

	## 尚未完成复制的祖先容器，长度由深度预算限制。
	## [br]
	## @api private
	var _active: Array = []

	## 可选只读取消令牌。
	## [br]
	## @api private
	var _cancel_token: GFCancellationView = null

	## 操作开始的单调时钟。
	## [br]
	## @api private
	var _started: int = Time.get_ticks_msec()


	# --- Godot 生命周期方法 ---

	## 固定本次限制；非法配置在触碰输入前失败。
	## [br]
	## @api private
	func _init(limits: Dictionary, storage: bool = false) -> void:
		_storage = storage
		if _storage:
			report["estimated_bytes"] = 0
			_limits = {
				"max_items": 0,
				"max_depth": 0,
				"max_estimated_bytes": 0,
			}
			if limits.size() != _limits.size():
				_fail("invalid_limits", "$")
				return
		else:
			report["payload_bytes"] = 0
		for key: Variant in limits:
			if not (key is String or key is StringName):
				_fail("invalid_limits", "$")
				return
			if not _storage and key == "cancel_token":
				if limits[key] != null and not limits[key] is GFCancellationView:
					_fail("invalid_limits", "$")
					return
				_cancel_token = limits[key]
			elif (
				not _limits.has(key)
				or not limits[key] is int
				or limits[key] <= 0
			):
				_fail("invalid_limits", "$")
				return
			else:
				_limits[key] = limits[key]
		if _storage:
			_limits["max_key_depth"] = _MAX_KEY_DEPTH
		if _limits["max_depth"] > 256:
			_fail("invalid_limits", "$")


	# --- 框架内部方法 ---

	## 建立保留键和值类型的空字典。
	## [br]
	## @api framework_internal
	## [br]
	## @param source: 要保留键和值类型的字典。
	## [br]
	## @schema source: A Dictionary with non-object key and value types.
	## [br]
	## @return 保留类型声明的空字典。
	## [br]
	## @schema return: Empty Dictionary with the source type constraints.
	static func empty_dictionary_like(source: Dictionary) -> Dictionary:
		return Dictionary(
			{},
			source.get_typed_key_builtin(),
			source.get_typed_key_class_name(),
			source.get_typed_key_script(),
			source.get_typed_value_builtin(),
			source.get_typed_value_class_name(),
			source.get_typed_value_script()
		)


	## 对所有共享引用、内容可变的容器使用同一套键检查与身份索引。
	## [br]
	## @api framework_internal
	## [br]
	## @param kind: typeof 返回的类型。
	## [br]
	## @return 是否需要按容器处理。
	static func is_container(kind: int) -> bool:
		return (
			kind == TYPE_ARRAY
			or kind == TYPE_DICTIONARY
			or is_packed(kind)
		)


	## 准入和复制支持的连续数组类型。
	## [br]
	## @api framework_internal
	## [br]
	## @param kind: typeof 返回的类型。
	## [br]
	## @return 是否为连续数组。
	static func is_packed(kind: int) -> bool:
		return kind >= TYPE_PACKED_BYTE_ARRAY and kind <= TYPE_PACKED_VECTOR4_ARRAY


	## Packed 元素个数。
	## [br]
	## @api framework_internal
	## [br]
	## @param value: 连续数组。
	## [br]
	## @schema value: A packed array.
	## [br]
	## @return 元素个数。
	static func packed_count(value: Variant) -> int:
		match typeof(value):
			TYPE_PACKED_BYTE_ARRAY:
				var values: PackedByteArray = value
				return values.size()
			TYPE_PACKED_INT32_ARRAY:
				var values: PackedInt32Array = value
				return values.size()
			TYPE_PACKED_INT64_ARRAY:
				var values: PackedInt64Array = value
				return values.size()
			TYPE_PACKED_FLOAT32_ARRAY:
				var values: PackedFloat32Array = value
				return values.size()
			TYPE_PACKED_FLOAT64_ARRAY:
				var values: PackedFloat64Array = value
				return values.size()
			TYPE_PACKED_STRING_ARRAY:
				var values: PackedStringArray = value
				return values.size()
			TYPE_PACKED_VECTOR2_ARRAY:
				var values: PackedVector2Array = value
				return values.size()
			TYPE_PACKED_VECTOR3_ARRAY:
				var values: PackedVector3Array = value
				return values.size()
			TYPE_PACKED_VECTOR4_ARRAY:
				var values: PackedVector4Array = value
				return values.size()
			TYPE_PACKED_COLOR_ARRAY:
				var values: PackedColorArray = value
				return values.size()
		return 0


	## 隔离 Packed 数组，避免直接赋值共享可写存储。
	## [br]
	## @api framework_internal
	## [br]
	## @param value: 需要隔离的连续数组。
	## [br]
	## @schema value: A built-in Packed array.
	## [br]
	## @return 独立的同类型数组。
	## [br]
	## @schema return: Detached Packed array of the same type.
	static func duplicate_packed(value: Variant) -> Variant:
		match typeof(value):
			TYPE_PACKED_STRING_ARRAY:
				var strings: PackedStringArray = value
				return strings.duplicate()
			TYPE_PACKED_BYTE_ARRAY:
				var values: PackedByteArray = value
				return values.duplicate()
			TYPE_PACKED_INT32_ARRAY:
				var values: PackedInt32Array = value
				return values.duplicate()
			TYPE_PACKED_INT64_ARRAY:
				var values: PackedInt64Array = value
				return values.duplicate()
			TYPE_PACKED_FLOAT32_ARRAY:
				var values: PackedFloat32Array = value
				return values.duplicate()
			TYPE_PACKED_FLOAT64_ARRAY:
				var values: PackedFloat64Array = value
				return values.duplicate()
			TYPE_PACKED_VECTOR2_ARRAY:
				var values: PackedVector2Array = value
				return values.duplicate()
			TYPE_PACKED_VECTOR3_ARRAY:
				var values: PackedVector3Array = value
				return values.duplicate()
			TYPE_PACKED_VECTOR4_ARRAY:
				var values: PackedVector4Array = value
				return values.duplicate()
			TYPE_PACKED_COLOR_ARRAY:
				var values: PackedColorArray = value
				return values.duplicate()
		return null


	## 给中断报告定位尚未访问的下一项。
	## [br]
	## @api framework_internal
	## [br]
	## @return 下一个子项或待结束容器的路径。
	func next_path() -> String:
		if _frames.is_empty():
			return "$"
		var frame: _Frame = _frames[-1]
		if frame.cursor == frame.count:
			return frame.path
		if not frame.keys.is_empty():
			return (
				"%s[%d].%s"
				% [
					frame.path,
					frame.cursor >> 1,
					"key" if frame.cursor % 2 == 0 else "value",
				]
			)
		return (
			"%s[%d]"
			% [frame.path, frame.cursor]
		)


	## 为完整预检或正式写入准备同一个游标。
	## [br]
	## @api framework_internal
	## [br]
	## @param value: 保持稳定的根值。
	## [br]
	## @schema value: Candidate pure data graph.
	## [br]
	## @param record: 是否保留先序表。
	func begin(value: Variant, record: bool) -> void:
		_root = value
		_record = record


	## 推进一项、一个字符串或一个容器的结束位置。
	## [br]
	## @api framework_internal
	## [br]
	## @return 预检已完成或遇到首个错误时返回 true。
	func advance() -> bool:
		if not report["ok"] or report["counts_complete"]:
			return true
		if _frames.is_empty():
			_visit(_root, "$")
		else:
			var frame: _Frame = _frames[-1]
			var container: Variant = _active[-1]
			if frame.cursor == frame.count:
				if _record:
					ends[frame.slot] = preorder.size()
				if container is PackedStringArray:
					report["packed_items"] += frame.count
				var _finished: _Frame = _frames.pop_back()
				var _removed: Variant = _active.pop_back()
			else:
				_next_child(frame, container)
		report["counts_complete"] = report["ok"] and _frames.is_empty()
		return not report["ok"] or _frames.is_empty()


	## 每次操作使用新实例。只交付完整副本，失败计量描述已处理的输入。
	## [br]
	## @api framework_internal
	## [br]
	## @param value: 捕获期间保持稳定的输入。
	## [br]
	## @schema value: Pure Variant data governed by the operation limits.
	## [br]
	## @return 捕获计量。只在逻辑载荷模式下返回副本。
	## [br]
	## @schema return: Dictionary with ok, counters, error and limit diagnostics, and optional value.
	func run(value: Variant) -> Dictionary:
		var result: Variant = _copy_value(
			value,
			"$",
			0
		)
		var _within_budget: bool = _check("$")
		report["counts_complete"] = report["ok"]
		report["value"] = result if report["ok"] else null
		return report


	# --- 私有/辅助方法 ---

	## 保留可跳过整个共享子图的先序区间。
	## [br]
	## @api private
	func _visit(value: Variant, location: String) -> void:
		if _record:
			preorder.append(value)
			var _added: bool = ends.append(preorder.size())
		var _checked: Variant = _copy_value(
			value,
			location,
			_frames.size()
		)


	## 单个子项的下标和路径在恢复时保持一致。
	## [br]
	## @api private
	func _next_child(frame: _Frame, container: Variant) -> void:
		var index: int = frame.cursor
		frame.cursor += 1
		if container is Dictionary:
			var entries: Dictionary = container
			var key: Variant = frame.keys[index >> 1]
			if entries.size() != frame.keys.size():
				_fail("source_changed", frame.path)
				return
			var prefix: String = (
				"%s[%d]"
				% [frame.path, index >> 1]
			)
			if index % 2 == 0:
				if _key_start < 0:
					_key_start = _frames.size()
				_visit(
					key,
					prefix + ".key"
				)
			else:
				# 容器键的哈希会递归访问子项，等整个键通过预检后才能查值。
				if _key_start == _frames.size():
					_key_start = -1
				if is_container(typeof(key)):
					if frame.seen_keys.get_or_add(key, index) != index:
						_fail(
							"duplicate_key",
							prefix + ".key"
						)
						return
				if not entries.has(key):
					_fail("source_changed", frame.path)
					return
				_visit(
					entries[key],
					prefix + ".value"
				)
		elif container is PackedStringArray:
			var texts: PackedStringArray = container
			if texts.size() != frame.count:
				_fail("source_changed", frame.path)
				return
			var _charged: bool = _count_string(
				texts[index],
				"%s[%d]"
				% [frame.path, index]
			)
		else:
			var array: Array = container
			if array.size() != frame.count:
				_fail("source_changed", frame.path)
				return
			_visit(
				array[index],
				"%s[%d]"
				% [frame.path, index]
			)


	## 只有子项数量已通过准入时才展开容器。
	## [br]
	## @api private
	func _push(
		value: Variant,
		count: int,
		location: String
	) -> void:
		if count == 0:
			return
		var frame: _Frame = _Frame.new()
		frame.path = location
		frame.count = count
		frame.slot = preorder.size() - 1
		if value is Dictionary:
			var entries: Dictionary = value
			frame.keys = entries.keys()
		_active.append(value)
		_frames.append(frame)


	## 每条路径均独立检查深度和成本。只对当前路径检查循环。
	## [br]
	## @api private
	func _copy_value(
		value: Variant,
		path: String,
		depth: int
	) -> Variant:
		if not _check(path) or not _consume(
			"items",
			1,
			"max_items",
			path
		):
			return null
		if depth > _limits["max_depth"]:
			_limit(
				"max_depth",
				depth,
				path
			)
			return null
		var maximum_depth: int = report["maximum_depth"]
		report["maximum_depth"] = maxi(maximum_depth, depth)
		if _storage and not _charge_bytes(_ITEM_BYTES, path):
			return null
		if typeof(value) in [
			TYPE_OBJECT,
			TYPE_CALLABLE,
			TYPE_SIGNAL,
			TYPE_RID,
		]:
			_fail("unsupported_type", path)
			return null
		if value is Array or value is Dictionary:
			for ancestor: Variant in _active:
				if is_same(ancestor, value):
					_fail("cycle", path)
					return null
			if _storage:
				if _key_start >= 0 and depth - _key_start >= _MAX_KEY_DEPTH:
					_limit(
						"max_key_depth",
						depth - _key_start + 1,
						path
					)
					return null
				return _copy_container(
					value,
					path,
					depth
				)
			_active.append(value)
			var result: Variant = _copy_container(
				value,
				path,
				depth
			)
			var _removed_ancestor: Variant = _active.pop_back()
			return result
		if (
			value is String
			or value is StringName
			or value is NodePath
		):
			var text: String = str(value)
			if not _count_string(text, path):
				return null
			return value
		if is_packed(typeof(value)):
			if not _count_packed(value, path) or _storage:
				return null
			return duplicate_packed(value)
		return value if _count_fixed(
			typeof(value),
			path
		) else null


	## 累计常驻成本，失败计量只保留已完成的部分。
	## [br]
	## @api private
	func _charge_bytes(amount: int, path: String) -> bool:
		return _consume(
			"estimated_bytes",
			amount,
			"max_estimated_bytes",
			path
		)


	## 统计定长标量与数学类型。
	## [br]
	## @api private
	func _count_fixed(type: int, path: String) -> bool:
		var payload_size: int = _fixed_size(type)
		if payload_size < 0:
			_fail("unsupported_type", path)
			return false
		if _storage:
			return true
		return _consume(
			"payload_bytes",
			payload_size,
			"max_payload_bytes",
			path
		)


	## 先校验直接子项的最低成本，再分配目标容器。
	## [br]
	## @api private
	func _copy_container(
		value: Variant,
		path: String,
		depth: int
	) -> Variant:
		if value is Array:
			var source_array: Array = value
			if source_array.get_typed_builtin() == TYPE_OBJECT:
				_fail("unsupported_type", path)
				return null
			if not _admit_children(
				source_array.size(),
				path
			):
				return null
			if _storage:
				_push(
					value,
					source_array.size(),
					path
				)
				return null
			var array_copy: Array = Array(
				[],
				source_array.get_typed_builtin(),
				source_array.get_typed_class_name(),
				source_array.get_typed_script()
			)
			for index: int in source_array.size():
				var item: Variant = _copy_value(
					source_array[index],
					"%s[%d]"
					% [path, index],
					depth + 1
				)
				if not report["ok"]:
					return null
				array_copy.append(item)
			return array_copy
		var source: Dictionary = value
		if source.get_typed_key_builtin() == TYPE_OBJECT or source.get_typed_value_builtin() == TYPE_OBJECT:
			_fail("unsupported_type", path)
			return null
		var maximum_items: int = _limits["max_items"]
		if source.size() > (maximum_items >> 1):
			_limit(
				"max_items",
				_over_limit("max_items"),
				path
			)
			return null
		if not _admit_children(
			source.size() * 2,
			path
		):
			return null
		if _storage:
			_push(
				value,
				source.size() * 2,
				path
			)
			return null
		var result: Dictionary = empty_dictionary_like(source)
		var index: int = 0
		for key: Variant in source:
			var entry_path: String = (
				"%s[%d]"
				% [path, index]
			)
			var copied_key: Variant = _copy_value(
				key,
				entry_path + ".key",
				depth + 1
			)
			if not report["ok"]:
				return null
			var item: Variant = _copy_value(
				source[key],
				entry_path + ".value",
				depth + 1
			)
			if not report["ok"]:
				return null
			result[copied_key] = item
			index += 1
		return result


	## 用直接子项下界限制首次容器分配。
	## [br]
	## @api private
	func _admit_children(count: int, path: String) -> bool:
		var maximum_items: int = _limits["max_items"]
		var current_items: int = report["items"]
		if count > maximum_items - current_items:
			_limit(
				"max_items",
				current_items + count,
				path
			)
			return false
		return true


	## Packed 内容由类型保证元素形状，整数列直接按宽度计量并复制。
	## [br]
	## @api private
	func _count_packed(value: Variant, path: String) -> bool:
		var count: int = packed_count(value)
		if _storage:
			if value is PackedStringArray:
				if not _charge_bytes(
					count * _ITEM_BYTES,
					path
				):
					return false
				_push(
					value,
					count,
					path
				)
				return true
			elif not _charge_bytes(
				count * _packed_width(typeof(value)),
				path
			):
				return false
			report["packed_items"] += count
			return true
		if not _consume(
			"items",
			count,
			"max_items",
			path
		):
			return false
		report["packed_items"] += count
		if value is PackedStringArray:
			var strings: PackedStringArray = value
			for text: String in strings:
				if not _check(path) or not _count_string(text, path):
					return false
			return true
		var width: int = _packed_width(typeof(value))
		var maximum_bytes: int = _limits["max_payload_bytes"]
		# Int64 budgets require exact truncation before the multiplication overflow check.
		@warning_ignore("integer_division")
		var maximum_elements: int = maximum_bytes / width
		if count > maximum_elements:
			_limit(
				"max_payload_bytes",
				_over_limit("max_payload_bytes"),
				path
			)
			return false
		if not _consume(
			"payload_bytes",
			count * width,
			"max_payload_bytes",
			path
		):
			return false
		return true


	## 分段测量 UTF-8，临时字符串缓冲有固定上界。
	## [br]
	## @api private
	func _count_string(value: String, path: String) -> bool:
		if _storage:
			return _charge_bytes(
				value.length() * 4,
				path
			)
		if value.length() > _limits["max_string_length"]:
			_limit(
				"max_string_length",
				value.length(),
				path
			)
			return false
		for offset: int in range(
			0,
			value.length(),
			4096
		):
			if not _check(path) or not _consume(
				"payload_bytes",
				value.substr(offset, 4096).to_utf8_buffer().size(),
				"max_payload_bytes",
				path
			):
				return false
		return true


	## 上限诊断避免 int64 加一溢出。
	## [br]
	## @api private
	func _over_limit(name: String) -> int:
		var limit: int = _limits[name]
		return limit + 1 if limit < 9223372036854775807 else limit


	## 有溢出保护的累计计量。
	## [br]
	## @api private
	func _consume(
		counter: String,
		amount: int,
		limit_name: String,
		path: String
	) -> bool:
		var current: int = report[counter]
		var maximum: int = _limits[limit_name]
		if amount > maximum - current:
			_limit(
				limit_name,
				maximum + 1 if maximum < 9223372036854775807 else maximum,
				path
			)
			return false
		report[counter] = current + amount
		return true


	## 在受控步骤之间观察截止时间和取消。
	## [br]
	## @api private
	func _check(path: String) -> bool:
		if not report["ok"]:
			return false
		if _storage:
			return true
		if _cancel_token != null and _cancel_token.is_cancel_requested():
			_fail("cancelled", path)
			return false
		var elapsed: int = Time.get_ticks_msec() - _started
		if elapsed > _limits["max_elapsed_msec"]:
			_limit(
				"max_elapsed_msec",
				elapsed,
				path
			)
			return false
		return true


	## 保留第一项失败。
	## [br]
	## @api private
	func _fail(kind: String, path: String) -> void:
		if report["ok"]:
			report["ok"] = false
			report["error_kind"] = kind
			report["error_path"] = path


	## 限额失败保留对应的计量下界。
	## [br]
	## @api private
	func _limit(
		name: String,
		observed: int,
		path: String
	) -> void:
		_fail("limit_exceeded", path)
		report["limit_kind"] = name
		report["limit"] = _limits[name]
		report["observed"] = observed


	## 逻辑标量载荷宽度，容器管理成本由节点预算限制。
	## [br]
	## @api private
	func _fixed_size(type: int) -> int:
		match type:
			TYPE_NIL:
				return 0
			TYPE_BOOL:
				return 1
			TYPE_INT, TYPE_FLOAT:
				return 8
			TYPE_VECTOR2, TYPE_VECTOR2I:
				return 16
			TYPE_VECTOR3, TYPE_VECTOR3I:
				return 24
			TYPE_VECTOR4, TYPE_VECTOR4I, TYPE_RECT2, TYPE_RECT2I, TYPE_PLANE, TYPE_QUATERNION, TYPE_COLOR:
				return 32
			TYPE_TRANSFORM2D, TYPE_AABB:
				return 48
			TYPE_BASIS:
				return 72
			TYPE_TRANSFORM3D:
				return 96
			TYPE_PROJECTION:
				return 128
		return -1


	## 常驻预算按标准构建估算，逻辑载荷按能容纳双精度构建的固定宽度计量。
	## [br]
	## @api private
	func _packed_width(type: int) -> int:
		match type:
			TYPE_PACKED_BYTE_ARRAY:
				return 1
			TYPE_PACKED_INT32_ARRAY, TYPE_PACKED_FLOAT32_ARRAY:
				return 4
			TYPE_PACKED_INT64_ARRAY, TYPE_PACKED_FLOAT64_ARRAY:
				return 8
			TYPE_PACKED_VECTOR2_ARRAY:
				return 8 if _storage else 16
			TYPE_PACKED_VECTOR3_ARRAY:
				return 12 if _storage else 24
			TYPE_PACKED_VECTOR4_ARRAY, TYPE_PACKED_COLOR_ARRAY:
				return 16 if _storage else 32
		return 1
