# GFVariantAccess: 内核内部 Variant 收窄和选项读取辅助。
# [br]
# @api framework_internal
# [br]
# @layer kernel/core
extends RefCounted


# --- 常量 ---

## 有限纯数据树复制执行器，与图复制保持不同契约。
## [br]
## @api private
const _DATA_CAPTURE_SCRIPT = preload("res://addons/gf/kernel/core/gf_data_value_capture.gd")

## 混合整数与浮点比较允许的 int64 下界，包含该值。
## [br]
## @api private
const _INT64_MIN_AS_FLOAT: float = -9_223_372_036_854_775_808.0

## 混合整数与浮点比较的 int64 排他上界，避免把浮点舍入后的 2^63 转成整数。
## [br]
## @api private
const _INT64_MAX_EXCLUSIVE_AS_FLOAT: float = 9_223_372_036_854_775_808.0

## JSON 兼容转换遇到当前递归路径循环时写入的固定文本标记。
## [br]
## @api private
const _JSON_CIRCULAR_MARKER: String = "<circular_reference>"

## JSON 兼容转换超过递归深度预算的失败标记。
## [br]
## @api private
const _JSON_DEPTH_BUDGET_MARKER: String = "<max_depth>"

## JSON 兼容转换耗尽累计节点预算的失败标记。
## [br]
## @api private
const _JSON_NODE_BUDGET_MARKER: String = "<max_nodes>"

## JSON 兼容转换耗尽累计集合条目预算的失败标记。
## [br]
## @api private
const _JSON_COLLECTION_BUDGET_MARKER: String = "<max_collection_items>"

## JSON 兼容转换无法预留输出字节时的失败标记。
## [br]
## @api private
const _JSON_BYTE_BUDGET_MARKER: String = "<max_bytes>"

## 字典含 String/StringName 之外键类型时使用的失败标记。
## [br]
## @api private
const _JSON_INVALID_DICTIONARY_KEY_MARKER: String = "<invalid_dictionary_key>"

## 字典键转换为文本后发生同名冲突时使用的失败标记。
## [br]
## @api private
const _JSON_DICTIONARY_KEY_COLLISION_MARKER: String = "<dictionary_key_collision>"

## JSON 转换默认累计访问节点上限，供未指定预算时使用。
## [br]
## @api private
const _JSON_DEFAULT_MAX_NODES: int = 16_384

## JSON 转换默认累计集合条目上限，限制宽容器遍历量。
## [br]
## @api private
const _JSON_DEFAULT_MAX_COLLECTION_ITEMS: int = 65_536

## JSON 转换默认输出字节预算，包含结构符号、键和值。
## [br]
## @api private
const _JSON_DEFAULT_MAX_BYTES: int = 4 * 1024 * 1024

## 字典合并源预检默认递归深度上限，根位于零层。
## [br]
## @api private
const _MERGE_DEFAULT_MAX_DEPTH: int = 64

## 字典合并源预检默认累计节点上限，字典键和值分别计数。
## [br]
## @api private
const _MERGE_DEFAULT_MAX_NODES: int = 16_384

## 字典合并源预检默认累计集合条目上限。
## [br]
## @api private
const _MERGE_DEFAULT_MAX_COLLECTION_ITEMS: int = 65_536


# --- 框架内部方法 ---

## 安全比较两个 Variant 值是否等价。
## [br]
## @api framework_internal
## [br]
## @param left: 左值。
## [br]
## @schema left: Variant comparison value.
## [br]
## @param right: 右值。
## [br]
## @schema right: Variant comparison value.
## [br]
## @param options: 比较选项。支持 numeric_epsilon 和 match_string_names。
## [br]
## @schema options: Dictionary，可选字段：numeric_epsilon 只作用于 float/float，默认 0；match_string_names 为 true 时 String 与 StringName 按文本比较。
## [br]
## @return 两个值按 GF 通用 Variant 语义等价时返回 true。
## [br]
## @schema return: bool。
static func values_equal(
	left: Variant,
	right: Variant,
	options: Dictionary = {}
) -> bool:
	var left_type: int = typeof(left)
	var right_type: int = typeof(right)
	if left_type == right_type:
		if left_type == TYPE_FLOAT:
			return _float_values_equal(
				left,
				right,
				options
			)
		return left == right
	if _is_numeric_variant_type(left_type) and _is_numeric_variant_type(right_type):
		return _mixed_integer_float_values_equal(left, right)
	if (
		get_option_bool(
			options,
			"match_string_names",
			false
		)
		and _is_string_like_value(left)
		and _is_string_like_value(right)
	):
		return to_text(left) == to_text(right)
	return false


## 复制纯数据值树；共享子树按值展开，循环和对象被拒绝。
## [br]
## @api framework_internal
## [br]
## @param value: 稳定的纯 Variant 输入。
## [br]
## @schema value: Pure scalar, math and container values without object identity.
## [br]
## @param limits: 有限复制预算。
## [br]
## @schema limits: Same limits as GFDataSnapshot.capture.
## [br]
## @return 独立副本；失败返回 null。需要诊断时使用 copy_value。
## [br]
## @schema return: Detached Variant value or null.
static func duplicate_variant(value: Variant, limits: Dictionary = {}) -> Variant:
	return copy_value(value, limits)["value"]


## 返回有界值树复制结果，不输出部分树或错误日志。
## [br]
## @api framework_internal
## [br]
## @param value: 稳定的纯数据。
## [br]
## @schema value: Pure built-in Variant without Object, Callable, Signal, RID or cycles.
## [br]
## @param limits: 复制预算。
## [br]
## @schema limits: Positive max_items, max_depth, max_string_length, max_payload_bytes, max_elapsed_msec and optional cancel_token.
## [br]
## @return 捕获诊断与独立副本。
## [br]
## @schema return: Capture report with ok, value, counts_complete, items, packed_items, payload_bytes, maximum_depth, error_kind, error_path, limit_kind, limit and observed.
static func copy_value(value: Variant, limits: Dictionary = {}) -> Dictionary:
	return _DATA_CAPTURE_SCRIPT.capture(value, limits)


## 显式复制对象图，保留容器别名、循环及默认对象身份。
## 身份查找采用全图扫描，最坏为平方复杂度；纯数据应使用 copy_value。
## [br]
## @api framework_internal
## [br]
## @param value: 待复制的集合或 Resource 值。
## [br]
## @schema value: 内部 Variant 访问辅助值；可接受形态由当前函数契约定义。
## [br]
## @param deep: 是否复制嵌套集合内容。
## [br]
## @schema deep: bool，控制是否深复制。
## [br]
## @param duplicate_resources: 是否复制 Resource 值。
## [br]
## @schema duplicate_resources: bool，控制是否复制 Resource。
## [br]
## @return 支持复制时返回副本，否则返回原值。
## [br]
## @schema return: 内部 Variant 访问辅助结果；返回形态由当前函数契约定义。
static func duplicate_graph(
	value: Variant,
	deep: bool = true,
	duplicate_resources: bool = false
) -> Variant:
	if value is Dictionary:
		var dictionary: Dictionary = value
		if not deep:
			return dictionary.duplicate(false)
		return _duplicate_variant_safe(
			dictionary,
			duplicate_resources,
			[]
		)
	if value is Array:
		var array: Array = value
		if not deep:
			return array.duplicate(false)
		return _duplicate_variant_safe(
			array,
			duplicate_resources,
			[]
		)
	if deep and _is_packed_array_type(typeof(value)):
		return _duplicate_packed_array(value)
	if duplicate_resources and value is Resource:
		var resource: Resource = value
		return resource.duplicate(deep)
	return value


## 转换为可交给 JSON.stringify 的值。
## Dictionary 只接受 String/StringName key，并将 StringName 无损规范化为 String。
## [br]
## @api framework_internal
## [br]
## @param value: 待转换值。
## [br]
## @schema value: 任意 Variant。
## [br]
## @param max_depth: 集合递归深度上限。
## [br]
## @schema max_depth: int，防止异常循环或过深结构阻塞编辑器。
## [br]
## @param options: 转换预算选项。
## [br]
## @schema options: Dictionary，可选 max_nodes、max_collection_items、max_bytes 非负整数预算。
## [br]
## @return JSON 兼容值；非有限 float 使用稳定文本表示。
## [br]
## @schema return: JSON 兼容 Variant；预算耗尽、非法 Dictionary key 或 key 碰撞时返回稳定 marker。
static func to_json_compatible(
	value: Variant,
	max_depth: int = 32,
	options: Dictionary = {}
) -> Variant:
	var state: Dictionary = _make_json_conversion_state(max_depth, options)
	state["snapshot"] = false
	return _convert_json(value, state)


## 统计同名方法，包括 GDScript 保留的每一层继承声明。
## [br]
## @api framework_internal
## [br]
## @param script: 要检查的脚本，空脚本计为零。
## [br]
## @param method_name: 目标方法名。
## [br]
## @return 脚本方法表中同名声明的数目。
static func count_script_methods(script: Script, method_name: StringName) -> int:
	var count: int = 0
	if script != null:
		for method: Dictionary in script.get_script_method_list():
			if method.get("name") == method_name:
				count += 1
	return count


## 判断调用是否符合可见的方法签名。处理默认参数、可变参数以及 bind 和 unbind。
## [br]
## @api framework_internal
## [br]
## @param callback: 要调用的同步方法。
## [br]
## @param argument_types: 框架直接传入的参数类型。
## [br]
## @schema argument_types: Variant.Type values for the supplied positional arguments.
## [br]
## @return 可确定不匹配时拒绝。匿名函数的反射信息可能不完整，仍须校验实际调用结果。
## [br]
## @schema return: ok indicates a compatible call shape. Optional dictionary_types contains the first argument's key and value type names.
static func check_call(callback: Callable, argument_types: Array[int]) -> Dictionary:
	if not callback.is_valid():
		return { "ok": false }
	var supplied: int = argument_types.size() - callback.get_unbound_arguments_count()
	if supplied < 0:
		return { "ok": false }
	if (
		argument_types.is_empty()
		and callback.is_standard()
		and callback.get_argument_count() == 0
	):
		return { "ok": true }
	var owner: Object = callback.get_object()
	var method_name: StringName = callback.get_method()
	if owner == null or not owner.has_method(method_name):
		# 闭包的 argument_count 包括带默认值的参数。
		return { "ok": callback.get_argument_count() >= argument_types.size() }
	var bound: Array = callback.get_bound_arguments()
	var count: int = supplied + bound.size()
	var methods: Array[Dictionary] = owner.get_method_list()
	if owner is Script:
		var script: Script = owner
		methods.append_array(script.get_script_method_list())
	for method: Dictionary in methods:
		if method.get("name") != method_name:
			continue
		var args: Array = method["args"]
		var defaults: Array = method["default_args"]
		var flags: int = method["flags"]
		if (
			count < args.size() - defaults.size()
			or (
				count > args.size()
				and (flags & METHOD_FLAG_VARARG) == 0
			)
		):
			return { "ok": false }
		for index: int in mini(
			count,
			args.size()
		):
			var argument: Dictionary = args[index]
			var expected: int = argument["type"]
			var actual: int = argument_types[index] if index < supplied else typeof(bound[index - supplied])
			if expected == TYPE_NIL:
				continue
			if expected == actual:
				if index >= supplied and not _accepts_bound_argument(
					argument,
					bound[index - supplied]
				):
					return { "ok": false }
				continue
			if expected == TYPE_OBJECT and actual == TYPE_NIL:
				continue
			if _is_numeric_variant_type(expected) and _is_numeric_variant_type(actual):
				continue
			# String 可分别与 StringName、NodePath 互转。后两者不能越过 String 直接互转。
			if expected == TYPE_STRING and actual in [TYPE_STRING_NAME, TYPE_NODE_PATH]:
				continue
			if actual == TYPE_STRING and expected in [TYPE_STRING_NAME, TYPE_NODE_PATH]:
				continue
			return { "ok": false }
		if (
			supplied > 0
			and not args.is_empty()
			and argument_types[0] == TYPE_DICTIONARY
		):
			var first: Dictionary = args[0]
			if first.get("hint") == PROPERTY_HINT_DICTIONARY_TYPE:
				var hint: String = first["hint_string"]
				return { "ok": true, "dictionary_types": hint.split(";") }
		break
	return { "ok": true }


## 核对强类型字典的容器声明。部分类型为 Variant 时保留引擎允许的转换。
## [br]
## @api framework_internal
## [br]
## @param entry: 将传给回调的字典。
## [br]
## @schema entry: A serialized dictionary with its original type metadata.
## [br]
## @param types: check_call 返回的键和值类型名。
## [br]
## @return 无已知的容器类型冲突时返回 true。
static func accepts_dictionary(entry: Variant, types: PackedStringArray) -> bool:
	if not entry is Dictionary:
		return false
	var data: Dictionary = entry
	if types.size() != 2:
		return true
	if not data.is_typed():
		return false
	return _matches_container_type(
		types[0],
		data.get_typed_key_builtin(),
		data.get_typed_key_class_name(),
		data.get_typed_key_script()
	) and _matches_container_type(
		types[1],
		data.get_typed_value_builtin(),
		data.get_typed_value_class_name(),
		data.get_typed_value_script()
	)


## 已按值树投影通过深度、预算及无环检查的目标，逐位置脱离输入。浅副本保留类型约束。
## [br]
## @api framework_internal
## [br]
## @param value: 已校验的原始字典。
## [br]
## @schema value: Validated acyclic snapshot value tree.
## [br]
## @return 与原始值同类型的隔离目标。
## [br]
## @schema return: Detached typed value tree.
static func copy_snapshot_tree(value: Dictionary) -> Dictionary:
	var result: Dictionary = value.duplicate(false)
	for key: Variant in value:
		result[key] = _copy_tree_item(value[key])
	return result


## 复制已通过快照投影预算和无环检查的原始数据，保留容器类型和引用关系。
## [br]
## @api framework_internal
## [br]
## @param value: 已校验的快照字典。
## [br]
## @schema value: Acyclic dictionary with snapshot-compatible fields.
## [br]
## @return 不再引用输入中任何可变容器的副本。
## [br]
## @schema return: Detached dictionary preserving Array and Dictionary identities within the input.
static func copy_snapshot(value: Dictionary) -> Dictionary:
	return as_dictionary(
		_duplicate_variant_safe(
			value,
			false,
			{}
		)
	)


## 比较两个已投影的快照，同时检查共享引用没有被拆分或合并。
## [br]
## @api framework_internal
## [br]
## @param left: 当前投影。
## [br]
## @schema left: Bounded acyclic snapshot projection.
## [br]
## @param right: 预期投影。
## [br]
## @schema right: Bounded acyclic snapshot projection.
## [br]
## @return 投影值和容器引用关系都一致时返回 true。
static func snapshots_equal(left: Variant, right: Variant) -> bool:
	return values_equal(left, right) and _same_snapshot_links(
		left,
		right,
		{},
		{}
	)


## 生成独立的持久化值树。循环和运行时引用必须失败，不能将其替换成普通文本。
## [br]
## @api framework_internal
## [br]
## @param value: 原始输入，不预先复制。
## [br]
## @schema value: Root dictionary of a persisted state.
## [br]
## @param limits: JSON 预算。
## [br]
## @schema limits: Optional max_depth, max_nodes, max_collection_items and max_bytes.
## [br]
## @return 独立字典或首个错误标记。
## [br]
## @schema return: Detached dictionary or a failure marker string.
static func to_snapshot_json(value: Dictionary, limits: Dictionary = {}) -> Variant:
	return project_snapshot(value, limits).value


## 在一次受限投影中同时保留快照值和共享关系，供交付前稳定性比较。
## [br]
## @api framework_internal
## [br]
## @param source: 原始状态。
## [br]
## @schema source: Root dictionary of a persisted state.
## [br]
## @param limits: JSON 预算。
## [br]
## @schema limits: Optional max_depth, max_nodes, max_collection_items and max_bytes.
## [br]
## @param preserve_links: 是否按源容器身份保留共享关系。
## [br]
## @return 快照值或错误标记，以及本次比较所需的关系。
static func project_snapshot(
	source: Dictionary,
	limits: Dictionary,
	preserve_links: bool = true
) -> SnapshotProjection:
	var state: Dictionary = _make_json_conversion_state(
		get_option_int(
			limits,
			"max_depth",
			32
		),
		limits
	)
	state["snapshot"] = true
	if preserve_links:
		state["snapshot_links"] = {}
	var result: Variant = _convert_json(source, state)
	if not preserve_links or not result is Dictionary:
		return SnapshotProjection.new(result)
	return state["projection"]


## 恢复预检在一次投影内同时生成保留原始类型的隔离副本。仅用于图模式。
## [br]
## @api framework_internal
## [br]
## @param source: 要冻结的单个 Model 数据。
## [br]
## @schema source: Original model state with string or StringName keys.
## [br]
## @param limits: 与普通投影相同的容量限制。
## [br]
## @schema limits: Optional max_depth, max_nodes, max_collection_items and max_bytes.
## [br]
## @return 成功时交付投影和隔离副本，失败时不交付副本。
## [br]
## @schema return: Dictionary with projection: SnapshotProjection, copy: Dictionary on success, empty on failure.
static func prepare_snapshot_graph(source: Dictionary, limits: Dictionary) -> Dictionary:
	var state: Dictionary = _make_json_conversion_state(
		get_option_int(
			limits,
			"max_depth",
			32
		),
		limits
	)
	state["snapshot"] = true
	state["snapshot_links"] = {}
	var copies: Dictionary = {}
	state["restore_copies"] = copies
	var result: Variant = _convert_json(source, state)
	if not result is Dictionary:
		return {}
	var root: SnapshotProjection = state["projection"]
	return { "projection": root, "copy": copies[root] }


## 将已独占的历史数据按输入节点分帧投影。标量转换和容量计量与同步保存一致。
## [br]
## @api framework_internal
## [br]
## @param value: 整个处理期间归调用方独占的历史数据。
## [br]
## @schema value: Detached storage document returned by the history service.
## [br]
## @param limits: 持久化容量。
## [br]
## @schema limits: Positive max_depth, max_nodes, max_collection_items and max_bytes.
## [br]
## @param steps: 每帧最多处理的输入节点数。
## [br]
## @param next_frame: 恢复处理的帧信号。
## [br]
## @param work: 跨 Model 和重试共享的预算，历史投影独立使用 steps。
## [br]
## @param preserve_links: 是否保留共享关系。
## [br]
## @return 成功时返回独立字典，失败时仅返回错误标记。
## [br]
## @schema return: A detached JSON dictionary or a failure marker.
static func to_snapshot_json_async(
	value: Dictionary,
	limits: Dictionary,
	steps: int,
	next_frame: Signal,
	work: SnapshotWork = null,
	preserve_links: bool = true
) -> Variant:
	if steps <= 0 or next_frame.is_null():
		return "<invalid_schedule>"
	var state: Dictionary = _make_json_conversion_state(
		get_option_int(
			limits,
			"max_depth",
			32
		),
		limits
	)
	state["snapshot"] = true
	if preserve_links:
		state["snapshot_links"] = {}
	state["work"] = work if work != null else SnapshotWork.new(next_frame, steps)
	var projected: Variant = await _snapshot_branch(
		value,
		state,
		0
	)
	return state["failure_marker"] if state["failure_marker"] != "" else projected


## 将 Variant 收窄为 Dictionary 副本。
## [br]
## @api framework_internal
## [br]
## @param value: 待收窄值。
## [br]
## @schema value: 内部 Variant 访问辅助值；可接受形态由当前函数契约定义。
## [br]
## @param default_value: value 不是 Dictionary 时使用的兜底值。
## [br]
## @schema default_value: 内部 Variant 访问辅助兜底值；可接受形态由当前函数契约定义。
## [br]
## @param deep: 是否深复制返回的 Dictionary。
## [br]
## @schema deep: bool，控制是否深复制。
## [br]
## @return Dictionary 副本或兜底值副本。
## [br]
## @schema return: 内部 Variant 访问辅助结果；返回形态由当前函数契约定义。
static func to_dictionary(
	value: Variant,
	default_value: Dictionary = {},
	deep: bool = true
) -> Dictionary:
	return as_dictionary(value, default_value).duplicate(deep)


## 将 Variant 收窄为 Dictionary 引用。
## [br]
## @api framework_internal
## [br]
## @param value: 待收窄值。
## [br]
## @schema value: 内部 Variant 访问辅助值；可接受形态由当前函数契约定义。
## [br]
## @param default_value: value 不是 Dictionary 时使用的兜底值。
## [br]
## @schema default_value: 内部 Variant 访问辅助兜底值；可接受形态由当前函数契约定义。
## [br]
## @return Dictionary 引用或兜底值 引用。
## [br]
## @schema return: 内部 Variant 访问辅助结果；返回形态由当前函数契约定义。
static func as_dictionary(value: Variant, default_value: Variant = null) -> Dictionary:
	if value is Dictionary:
		var dictionary: Dictionary = value
		return dictionary
	if default_value is Dictionary:
		var fallback_dictionary: Dictionary = default_value
		return fallback_dictionary
	return {}


## 将 Variant 收窄为 Array 副本。
## [br]
## @api framework_internal
## [br]
## @param value: 待收窄值。
## [br]
## @schema value: 内部 Variant 访问辅助值；可接受形态由当前函数契约定义。
## [br]
## @param default_value: value 不是 Array 时使用的兜底值。
## [br]
## @schema default_value: 内部 Variant 访问辅助兜底值；可接受形态由当前函数契约定义。
## [br]
## @param deep: 是否深复制返回的 Array。
## [br]
## @schema deep: bool，控制是否深复制。
## [br]
## @return Array 副本或兜底值副本。
## [br]
## @schema return: 内部 Variant 访问辅助结果；返回形态由当前函数契约定义。
static func to_array(
	value: Variant,
	default_value: Array = [],
	deep: bool = true
) -> Array:
	return as_array(value, default_value).duplicate(deep)


## 将 Variant 收窄为 Array 引用。
## [br]
## @api framework_internal
## [br]
## @param value: 待收窄值。
## [br]
## @schema value: 内部 Variant 访问辅助值；可接受形态由当前函数契约定义。
## [br]
## @param default_value: value 不是 Array 时使用的兜底值。
## [br]
## @schema default_value: 内部 Variant 访问辅助兜底值；可接受形态由当前函数契约定义。
## [br]
## @return Array 引用或兜底值 引用。
## [br]
## @schema return: 内部 Variant 访问辅助结果；返回形态由当前函数契约定义。
static func as_array(value: Variant, default_value: Variant = null) -> Array:
	if value is Array:
		var array: Array = value
		return array
	if default_value is Array:
		var fallback_array: Array = default_value
		return fallback_array
	return []


# --- 框架内部方法（类型收窄） ---

## 将常见标量 Variant 收窄为 bool。
## [br]
## @api framework_internal
## [br]
## @param value: 待收窄值。
## [br]
## @schema value: 内部 Variant 访问辅助值；可接受形态由当前函数契约定义。
## [br]
## @param default_value: value 无法收窄时使用的 bool 兜底值。
## [br]
## @schema default_value: 内部 Variant 访问辅助兜底值；可接受形态由当前函数契约定义。
## [br]
## @return 收窄后的 bool 或兜底值。
## [br]
## @schema return: 内部 Variant 访问辅助结果；返回形态由当前函数契约定义。
static func to_bool(value: Variant, default_value: bool = false) -> bool:
	if value is bool:
		var bool_value: bool = value
		return bool_value
	if value is int:
		var int_value: int = value
		return int_value != 0
	if value is float:
		var float_value: float = value
		return not is_zero_approx(float_value)
	if value is String or value is StringName:
		var text: String = to_text(value).strip_edges().to_lower()
		if (
			text == "false"
			or text == "0"
			or text == "no"
			or text == "off"
		):
			return false
		if (
			text == "true"
			or text == "1"
			or text == "yes"
			or text == "on"
		):
			return true
	return default_value


## 将常见标量 Variant 收窄为 int。
## [br]
## @api framework_internal
## [br]
## @param value: 待收窄值。
## [br]
## @schema value: 内部 Variant 访问辅助值；可接受形态由当前函数契约定义。
## [br]
## @param default_value: value 无法收窄时使用的 int 兜底值。
## [br]
## @schema default_value: 内部 Variant 访问辅助兜底值；可接受形态由当前函数契约定义。
## [br]
## @return 收窄后的 int 或兜底值。
## [br]
## @schema return: 内部 Variant 访问辅助结果；返回形态由当前函数契约定义。
static func to_int(value: Variant, default_value: int = 0) -> int:
	if value is int:
		var int_value: int = value
		return int_value
	if value is bool:
		var bool_value: bool = value
		return 1 if bool_value else 0
	if value is float:
		var float_value: float = value
		return int(float_value)
	if value is String or value is StringName:
		var text: String = to_text(value).strip_edges()
		if text.is_valid_int():
			return text.to_int()
	return default_value


## 将常见标量 Variant 收窄为 float。
## [br]
## @api framework_internal
## [br]
## @param value: 待收窄值。
## [br]
## @schema value: 内部 Variant 访问辅助值；可接受形态由当前函数契约定义。
## [br]
## @param default_value: value 无法收窄时使用的 float 兜底值。
## [br]
## @schema default_value: 内部 Variant 访问辅助兜底值；可接受形态由当前函数契约定义。
## [br]
## @return 收窄后的 float 或兜底值。
## [br]
## @schema return: 内部 Variant 访问辅助结果；返回形态由当前函数契约定义。
static func to_float(value: Variant, default_value: float = 0.0) -> float:
	if value is float:
		var float_value: float = value
		return float_value
	if value is int:
		var int_value: int = value
		return float(int_value)
	if value is bool:
		var bool_value: bool = value
		return 1.0 if bool_value else 0.0
	if value is String or value is StringName:
		var text: String = to_text(value).strip_edges()
		if text.is_valid_float():
			return text.to_float()
	return default_value


## 将 Variant 收窄为文本。
## [br]
## @api framework_internal
## [br]
## @param value: 待收窄值。
## [br]
## @schema value: 内部 Variant 访问辅助值；可接受形态由当前函数契约定义。
## [br]
## @param default_value: value 为 null 时使用的文本兜底值。
## [br]
## @schema default_value: 内部 Variant 访问辅助兜底值；可接受形态由当前函数契约定义。
## [br]
## @return String 表示或兜底值。
## [br]
## @schema return: 内部 Variant 访问辅助结果；返回形态由当前函数契约定义。
static func to_text(value: Variant, default_value: String = "") -> String:
	if value is String:
		var text_value: String = value
		return text_value
	if value is StringName:
		var name_value: StringName = value
		return String(name_value)
	if value is NodePath:
		var path_value: NodePath = value
		return String(path_value)
	if value == null:
		return default_value
	return str(value)


## 将 Variant 收窄为 StringName。
## [br]
## @api framework_internal
## [br]
## @param value: 待收窄值。
## [br]
## @schema value: 内部 Variant 访问辅助值；可接受形态由当前函数契约定义。
## [br]
## @param default_value: value 为 null 时使用的 StringName 兜底值。
## [br]
## @schema default_value: 内部 Variant 访问辅助兜底值；可接受形态由当前函数契约定义。
## [br]
## @return StringName 值或兜底值。
## [br]
## @schema return: 内部 Variant 访问辅助结果；返回形态由当前函数契约定义。
static func to_string_name(value: Variant, default_value: StringName = &"") -> StringName:
	if value is StringName:
		var name_value: StringName = value
		return name_value
	if value == null:
		return default_value
	return StringName(to_text(value))


## 将 Variant 收窄为 Vector2。
## [br]
## @api framework_internal
## [br]
## @param value: 待收窄值。
## [br]
## @schema value: 内部 Variant 访问辅助值；可接受形态由当前函数契约定义。
## [br]
## @param default_value: value 无法收窄时使用的 Vector2 兜底值。
## [br]
## @schema default_value: 内部 Variant 访问辅助兜底值；可接受形态由当前函数契约定义。
## [br]
## @return Vector2 值或兜底值。
## [br]
## @schema return: 内部 Variant 访问辅助结果；返回形态由当前函数契约定义。
static func to_vector2(value: Variant, default_value: Vector2 = Vector2.ZERO) -> Vector2:
	if value is Vector2:
		var vector_2: Vector2 = value
		return vector_2
	if value is Vector2i:
		var vector_2i: Vector2i = value
		return Vector2(vector_2i.x, vector_2i.y)
	if value is Vector3:
		var vector_3: Vector3 = value
		return Vector2(vector_3.x, vector_3.y)
	if value is Vector3i:
		var vector_3i: Vector3i = value
		return Vector2(vector_3i.x, vector_3i.y)
	if value is Dictionary:
		var data: Dictionary = value
		if _has_any_key(
			data,
			["x", "y"]
		):
			return Vector2(
				get_option_float(
					data,
					"x",
					default_value.x
				),
				get_option_float(
					data,
					"y",
					default_value.y
				)
			)
	if value is Array:
		var values: Array = value
		if values.size() >= 2:
			return Vector2(
				to_float(
					values[0],
					default_value.x
				),
				to_float(
					values[1],
					default_value.y
				)
			)
	return default_value


## 将 Variant 收窄为 Vector3。
## [br]
## @api framework_internal
## [br]
## @param value: 待收窄值。
## [br]
## @schema value: 内部 Variant 访问辅助值；可接受形态由当前函数契约定义。
## [br]
## @param default_value: value 无法收窄时使用的 Vector3 兜底值。
## [br]
## @schema default_value: 内部 Variant 访问辅助兜底值；可接受形态由当前函数契约定义。
## [br]
## @return Vector3 值或兜底值。
## [br]
## @schema return: 内部 Variant 访问辅助结果；返回形态由当前函数契约定义。
static func to_vector3(value: Variant, default_value: Vector3 = Vector3.ZERO) -> Vector3:
	if value is Vector3:
		var vector_3: Vector3 = value
		return vector_3
	if value is Vector3i:
		var vector_3i: Vector3i = value
		return Vector3(
			vector_3i.x,
			vector_3i.y,
			vector_3i.z
		)
	if value is Vector2:
		var vector_2: Vector2 = value
		return Vector3(
			vector_2.x,
			vector_2.y,
			default_value.z
		)
	if value is Vector2i:
		var vector_2i: Vector2i = value
		return Vector3(
			vector_2i.x,
			vector_2i.y,
			default_value.z
		)
	if value is Dictionary:
		var data: Dictionary = value
		if _has_any_key(
			data,
			[
				"x",
				"y",
				"z",
			]
		):
			return Vector3(
				get_option_float(
					data,
					"x",
					default_value.x
				),
				get_option_float(
					data,
					"y",
					default_value.y
				),
				get_option_float(
					data,
					"z",
					default_value.z
				)
			)
	if value is Array:
		var values: Array = value
		if values.size() >= 3:
			return Vector3(
				to_float(
					values[0],
					default_value.x
				),
				to_float(
					values[1],
					default_value.y
				),
				to_float(
					values[2],
					default_value.z
				)
			)
		if values.size() >= 2:
			return Vector3(
				to_float(
					values[0],
					default_value.x
				),
				to_float(
					values[1],
					default_value.y
				),
				default_value.z
			)
	return default_value


## 将 Variant 收窄为 String 数组副本。
## [br]
## @api framework_internal
## [br]
## @param value: 待收窄值。
## [br]
## @schema value: 内部 Variant 访问辅助值；可接受形态由当前函数契约定义。
## [br]
## @param default_value: value 无法收窄时使用的数组兜底值。
## [br]
## @schema default_value: 内部 Variant 访问辅助兜底值；可接受形态由当前函数契约定义。
## [br]
## @return String 数组副本。
## [br]
## @schema return: 内部 Variant 访问辅助结果；返回形态由当前函数契约定义。
static func to_string_array(value: Variant, default_value: Array[String] = []) -> Array[String]:
	var result: Array[String] = []
	if value is PackedStringArray:
		for item: String in value:
			result.append(item)
		return result
	if value is Array:
		var values: Array = value
		for item: Variant in values:
			result.append(to_text(item))
		return result
	if value is String or value is StringName:
		var text: String = to_text(value)
		if not text.is_empty():
			result.append(text)
			return result
	return _copy_string_array(default_value)


## 将 Variant 收窄为 StringName 数组副本。
## [br]
## @api framework_internal
## [br]
## @param value: 待收窄值。
## [br]
## @schema value: 内部 Variant 访问辅助值；可接受形态由当前函数契约定义。
## [br]
## @param default_value: value 无法收窄时使用的数组兜底值。
## [br]
## @schema default_value: 内部 Variant 访问辅助兜底值；可接受形态由当前函数契约定义。
## [br]
## @return StringName 数组副本。
## [br]
## @schema return: 内部 Variant 访问辅助结果；返回形态由当前函数契约定义。
static func to_string_name_array(value: Variant, default_value: Array[StringName] = []) -> Array[StringName]:
	var result: Array[StringName] = []
	if value is PackedStringArray:
		for item: String in value:
			result.append(StringName(item))
		return result
	if value is Array:
		var values: Array = value
		for item: Variant in values:
			result.append(to_string_name(item))
		return result
	if value is String or value is StringName:
		var value_name: StringName = to_string_name(value)
		if value_name != &"":
			result.append(value_name)
			return result
	return _copy_string_name_array(default_value)


## 将 Variant 收窄为 int 数组副本。
## [br]
## @api framework_internal
## [br]
## @param value: 待收窄值。
## [br]
## @schema value: 内部 Variant 访问辅助值；可接受形态由当前函数契约定义。
## [br]
## @param default_value: value 无法收窄时使用的数组兜底值。
## [br]
## @schema default_value: 内部 Variant 访问辅助兜底值；可接受形态由当前函数契约定义。
## [br]
## @return int 数组副本。
## [br]
## @schema return: 内部 Variant 访问辅助结果；返回形态由当前函数契约定义。
static func to_int_array(value: Variant, default_value: Array[int] = []) -> Array[int]:
	var result: Array[int] = []
	if value is PackedInt32Array:
		for item: int in value:
			result.append(item)
		return result
	if value is PackedInt64Array:
		for item: int in value:
			result.append(item)
		return result
	if value is Array:
		var values: Array = value
		for item: Variant in values:
			result.append(to_int(item))
		return result
	if (
		value is int
		or value is bool
		or value is float
	):
		result.append(to_int(value))
		return result
	if value is String or value is StringName:
		var text: String = to_text(value).strip_edges()
		if text.is_valid_int():
			result.append(text.to_int())
			return result
	return _copy_int_array(default_value)


## 将 source 字段合并到 target。
## `String` 与 `StringName` 等价键会复用 target 中已有字段，避免重复键。
## [br]
## @api framework_internal
## [br]
## @param target: 接收合并字段的 Dictionary。
## [br]
## @schema target: Dictionary 合并目标。
## [br]
## @param source: 提供合并字段的 Dictionary。
## [br]
## @schema source: Dictionary 合并来源。
## [br]
## @param overwrite: 是否覆盖 target 中已存在的字段。
## [br]
## @schema overwrite: bool，控制是否覆盖已有字段。
## [br]
## @param recursive: 是否递归合并嵌套 Dictionary。
## [br]
## @schema recursive: bool，控制是否递归合并。
## [br]
## @param budget_options: source 图的预检预算。
## [br]
## @schema budget_options: Dictionary，可选 max_depth、max_nodes、max_collection_items 非负整数预算。
## [br]
## @return 被原地修改后的 target Dictionary。
## [br]
## @schema return: 预算合法时返回原地修改后的 target；超限时 push_error 并返回保持原样的 target。
static func merge_dictionary(
	target: Dictionary,
	source: Dictionary,
	overwrite: bool = true,
	recursive: bool = true,
	budget_options: Dictionary = {}
) -> Dictionary:
	var budget_failure: String = _validate_merge_source_budget(source, budget_options)
	if not budget_failure.is_empty():
		push_error("[GFVariantAccess][variant_access.merge_budget_exceeded] merge_dictionary failed: source exceeded the %s budget; target was not modified." % budget_failure)
		return target
	return _merge_dictionary(
		target,
		source,
		overwrite,
		recursive,
		[],
		[]
	)


## 读取选项字段，并支持 String 与 StringName 等价键。
## [br]
## @api framework_internal
## [br]
## @param options: 待读取的选项 Dictionary。
## [br]
## @schema options: Dictionary 选项载荷。
## [br]
## @param key: 选项键，可为 String 或 StringName。
## [br]
## @schema key: String、StringName 或其他 Dictionary key。
## [br]
## @param default_value: 选项缺失时使用的兜底值。
## [br]
## @schema default_value: 内部 Variant 访问辅助兜底值；可接受形态由当前函数契约定义。
## [br]
## @return 原始选项值或兜底值。
## [br]
## @schema return: 内部 Variant 访问辅助结果；返回形态由当前函数契约定义。
static func get_option_value(
	options: Dictionary,
	key: Variant,
	default_value: Variant = null
) -> Variant:
	return _get_key_value(
		options,
		key,
		default_value
	)


## 读取并收窄 bool 选项。
## [br]
## @api framework_internal
## [br]
## @param options: 待读取的选项 Dictionary。
## [br]
## @schema options: Dictionary 选项载荷。
## [br]
## @param key: 选项键，可为 String 或 StringName。
## [br]
## @schema key: String、StringName 或其他 Dictionary key。
## [br]
## @param default_value: 选项缺失或非法时使用的 bool 兜底值。
## [br]
## @schema default_value: 内部 Variant 访问辅助兜底值；可接受形态由当前函数契约定义。
## [br]
## @return 收窄后的 bool 或兜底值。
## [br]
## @schema return: 内部 Variant 访问辅助结果；返回形态由当前函数契约定义。
static func get_option_bool(
	options: Dictionary,
	key: Variant,
	default_value: bool = false
) -> bool:
	return to_bool(
		_get_key_value(
			options,
			key,
			default_value
		),
		default_value
	)


## 读取并收窄 int 选项。
## [br]
## @api framework_internal
## [br]
## @param options: 待读取的选项 Dictionary。
## [br]
## @schema options: Dictionary 选项载荷。
## [br]
## @param key: 选项键，可为 String 或 StringName。
## [br]
## @schema key: String、StringName 或其他 Dictionary key。
## [br]
## @param default_value: 选项缺失或非法时使用的 int 兜底值。
## [br]
## @schema default_value: 内部 Variant 访问辅助兜底值；可接受形态由当前函数契约定义。
## [br]
## @return 收窄后的 int 或兜底值。
## [br]
## @schema return: 内部 Variant 访问辅助结果；返回形态由当前函数契约定义。
static func get_option_int(
	options: Dictionary,
	key: Variant,
	default_value: int = 0
) -> int:
	return to_int(
		_get_key_value(
			options,
			key,
			default_value
		),
		default_value
	)


## 读取并收窄 float 选项。
## [br]
## @api framework_internal
## [br]
## @param options: 待读取的选项 Dictionary。
## [br]
## @schema options: Dictionary 选项载荷。
## [br]
## @param key: 选项键，可为 String 或 StringName。
## [br]
## @schema key: String、StringName 或其他 Dictionary key。
## [br]
## @param default_value: 选项缺失或非法时使用的 float 兜底值。
## [br]
## @schema default_value: 内部 Variant 访问辅助兜底值；可接受形态由当前函数契约定义。
## [br]
## @return 收窄后的 float 或兜底值。
## [br]
## @schema return: 内部 Variant 访问辅助结果；返回形态由当前函数契约定义。
static func get_option_float(
	options: Dictionary,
	key: Variant,
	default_value: float = 0.0
) -> float:
	return to_float(
		_get_key_value(
			options,
			key,
			default_value
		),
		default_value
	)


## 读取并收窄 String 选项。
## [br]
## @api framework_internal
## [br]
## @param options: 待读取的选项 Dictionary。
## [br]
## @schema options: Dictionary 选项载荷。
## [br]
## @param key: 选项键，可为 String 或 StringName。
## [br]
## @schema key: String、StringName 或其他 Dictionary key。
## [br]
## @param default_value: 选项缺失或非法时使用的 String 兜底值。
## [br]
## @schema default_value: 内部 Variant 访问辅助兜底值；可接受形态由当前函数契约定义。
## [br]
## @return 收窄后的 String 或兜底值。
## [br]
## @schema return: 内部 Variant 访问辅助结果；返回形态由当前函数契约定义。
static func get_option_string(
	options: Dictionary,
	key: Variant,
	default_value: String = ""
) -> String:
	return to_text(
		_get_key_value(
			options,
			key,
			default_value
		),
		default_value
	)


## 读取并收窄 StringName 选项。
## [br]
## @api framework_internal
## [br]
## @param options: 待读取的选项 Dictionary。
## [br]
## @schema options: Dictionary 选项载荷。
## [br]
## @param key: 选项键，可为 String 或 StringName。
## [br]
## @schema key: String、StringName 或其他 Dictionary key。
## [br]
## @param default_value: 选项缺失或非法时使用的 StringName 兜底值。
## [br]
## @schema default_value: 内部 Variant 访问辅助兜底值；可接受形态由当前函数契约定义。
## [br]
## @return 收窄后的 StringName 或兜底值。
## [br]
## @schema return: 内部 Variant 访问辅助结果；返回形态由当前函数契约定义。
static func get_option_string_name(
	options: Dictionary,
	key: Variant,
	default_value: StringName = &""
) -> StringName:
	return to_string_name(
		_get_key_value(
			options,
			key,
			default_value
		),
		default_value
	)


## 读取并收窄 Vector2 选项。
## [br]
## @api framework_internal
## [br]
## @param options: 待读取的选项 Dictionary。
## [br]
## @schema options: Dictionary 选项载荷。
## [br]
## @param key: 选项键，可为 String 或 StringName。
## [br]
## @schema key: String、StringName 或其他 Dictionary key。
## [br]
## @param default_value: 选项缺失或非法时使用的 Vector2 兜底值。
## [br]
## @schema default_value: 内部 Variant 访问辅助兜底值；可接受形态由当前函数契约定义。
## [br]
## @return Vector2 选项值或兜底值。
## [br]
## @schema return: 内部 Variant 访问辅助结果；返回形态由当前函数契约定义。
static func get_option_vector2(
	options: Dictionary,
	key: Variant,
	default_value: Vector2 = Vector2.ZERO
) -> Vector2:
	return to_vector2(
		_get_key_value(
			options,
			key,
			default_value
		),
		default_value
	)


## 读取并收窄 Vector3 选项。
## [br]
## @api framework_internal
## [br]
## @param options: 待读取的选项 Dictionary。
## [br]
## @schema options: Dictionary 选项载荷。
## [br]
## @param key: 选项键，可为 String 或 StringName。
## [br]
## @schema key: String、StringName 或其他 Dictionary key。
## [br]
## @param default_value: 选项缺失或非法时使用的 Vector3 兜底值。
## [br]
## @schema default_value: 内部 Variant 访问辅助兜底值；可接受形态由当前函数契约定义。
## [br]
## @return Vector3 选项值或兜底值。
## [br]
## @schema return: 内部 Variant 访问辅助结果；返回形态由当前函数契约定义。
static func get_option_vector3(
	options: Dictionary,
	key: Variant,
	default_value: Vector3 = Vector3.ZERO
) -> Vector3:
	return to_vector3(
		_get_key_value(
			options,
			key,
			default_value
		),
		default_value
	)


## 读取并收窄 Dictionary 选项副本。
## [br]
## @api framework_internal
## [br]
## @param options: 待读取的选项 Dictionary。
## [br]
## @schema options: Dictionary 选项载荷。
## [br]
## @param key: 选项键，可为 String 或 StringName。
## [br]
## @schema key: String、StringName 或其他 Dictionary key。
## [br]
## @param default_value: 选项缺失或非法时使用的 Dictionary 兜底值。
## [br]
## @schema default_value: 内部 Variant 访问辅助兜底值；可接受形态由当前函数契约定义。
## [br]
## @return Dictionary 选项副本或兜底值副本。
## [br]
## @schema return: 内部 Variant 访问辅助结果；返回形态由当前函数契约定义。
static func get_option_dictionary(
	options: Dictionary,
	key: Variant,
	default_value: Dictionary = {}
) -> Dictionary:
	return to_dictionary(
		_get_key_value(
			options,
			key,
			default_value
		),
		default_value
	)


## 读取并收窄 Array 选项副本。
## [br]
## @api framework_internal
## [br]
## @param options: 待读取的选项 Dictionary。
## [br]
## @schema options: Dictionary 选项载荷。
## [br]
## @param key: 选项键，可为 String 或 StringName。
## [br]
## @schema key: String、StringName 或其他 Dictionary key。
## [br]
## @param default_value: 选项缺失或非法时使用的数组兜底值。
## [br]
## @schema default_value: 内部 Variant 访问辅助兜底值；可接受形态由当前函数契约定义。
## [br]
## @return Array 选项副本或兜底值副本。
## [br]
## @schema return: 内部 Variant 访问辅助结果；返回形态由当前函数契约定义。
static func get_option_array(
	options: Dictionary,
	key: Variant,
	default_value: Array = []
) -> Array:
	return to_array(
		_get_key_value(
			options,
			key,
			default_value
		),
		default_value
	)


## 读取并收窄 String 数组选项副本。
## [br]
## @api framework_internal
## [br]
## @param options: 待读取的选项 Dictionary。
## [br]
## @schema options: Dictionary 选项载荷。
## [br]
## @param key: 选项键，可为 String 或 StringName。
## [br]
## @schema key: String、StringName 或其他 Dictionary key。
## [br]
## @param default_value: 选项缺失或非法时使用的数组兜底值。
## [br]
## @schema default_value: 内部 Variant 访问辅助兜底值；可接受形态由当前函数契约定义。
## [br]
## @return String 数组副本。
## [br]
## @schema return: 内部 Variant 访问辅助结果；返回形态由当前函数契约定义。
static func get_option_string_array(
	options: Dictionary,
	key: Variant,
	default_value: Array[String] = []
) -> Array[String]:
	return to_string_array(
		_get_key_value(
			options,
			key,
			default_value
		),
		default_value
	)


## 读取并收窄 StringName 数组选项副本。
## [br]
## @api framework_internal
## [br]
## @param options: 待读取的选项 Dictionary。
## [br]
## @schema options: Dictionary 选项载荷。
## [br]
## @param key: 选项键，可为 String 或 StringName。
## [br]
## @schema key: String、StringName 或其他 Dictionary key。
## [br]
## @param default_value: 选项缺失或非法时使用的数组兜底值。
## [br]
## @schema default_value: 内部 Variant 访问辅助兜底值；可接受形态由当前函数契约定义。
## [br]
## @return StringName 数组副本。
## [br]
## @schema return: 内部 Variant 访问辅助结果；返回形态由当前函数契约定义。
static func get_option_string_name_array(
	options: Dictionary,
	key: Variant,
	default_value: Array[StringName] = []
) -> Array[StringName]:
	return to_string_name_array(
		_get_key_value(
			options,
			key,
			default_value
		),
		default_value
	)


## 读取并收窄 int 数组选项副本。
## [br]
## @api framework_internal
## [br]
## @param options: 待读取的选项 Dictionary。
## [br]
## @schema options: Dictionary 选项载荷。
## [br]
## @param key: 选项键，可为 String 或 StringName。
## [br]
## @schema key: String、StringName 或其他 Dictionary key。
## [br]
## @param default_value: 选项缺失或非法时使用的数组兜底值。
## [br]
## @schema default_value: 内部 Variant 访问辅助兜底值；可接受形态由当前函数契约定义。
## [br]
## @return int 数组副本。
## [br]
## @schema return: 内部 Variant 访问辅助结果；返回形态由当前函数契约定义。
static func get_option_int_array(
	options: Dictionary,
	key: Variant,
	default_value: Array[int] = []
) -> Array[int]:
	return to_int_array(
		_get_key_value(
			options,
			key,
			default_value
		),
		default_value
	)


## 读取并收窄 PackedStringArray 选项副本。
## [br]
## @api framework_internal
## [br]
## @param options: 待读取的选项 Dictionary。
## [br]
## @schema options: Dictionary 选项载荷。
## [br]
## @param key: 选项键，可为 String 或 StringName。
## [br]
## @schema key: String、StringName 或其他 Dictionary key。
## [br]
## @param default_value: 选项缺失或非法时使用的 PackedStringArray 兜底值。
## [br]
## @schema default_value: 内部 Variant 访问辅助兜底值；可接受形态由当前函数契约定义。
## [br]
## @return PackedStringArray 选项副本或兜底值副本。
## [br]
## @schema return: 内部 Variant 访问辅助结果；返回形态由当前函数契约定义。
static func get_option_packed_string_array(
	options: Dictionary,
	key: Variant,
	default_value: PackedStringArray = PackedStringArray()
) -> PackedStringArray:
	var value: Variant = _get_key_value(
		options,
		key,
		default_value
	)
	if value is PackedStringArray:
		var packed_strings: PackedStringArray = value
		return packed_strings.duplicate()
	var result: PackedStringArray = PackedStringArray()
	if value is Array:
		var values: Array = value
		for item: Variant in values:
			var _appended_item: bool = result.append(to_text(item))
	elif value is String or value is StringName:
		var text: String = to_text(value)
		if not text.is_empty():
			var _appended_text: bool = result.append(text)
	else:
		result = default_value.duplicate()
	return result


# --- 私有/辅助方法 ---

## 值树中的每条边都独立复制。标量和 Packed 数组沿用原始类型。
## [br]
## @api private
static func _copy_tree_item(value: Variant) -> Variant:
	if value is Dictionary:
		return copy_snapshot_tree(as_dictionary(value))
	if value is Array:
		var items: Array = value
		var result: Array = items.duplicate(false)
		for i: int in items.size():
			result[i] = _copy_tree_item(items[i])
		return result
	if _is_packed_array_type(typeof(value)):
		return _duplicate_packed_array(value)
	return value


## 容器类型不协变。局部脚本只暴露原生基类名，仍可排除不同基类及具名全局脚本。
## [br]
## @api private
static func _matches_container_type(
	expected: String,
	builtin: int,
	native_class: StringName,
	script_value: Variant
) -> bool:
	if builtin == TYPE_NIL:
		return expected == "Variant" or expected.is_empty()
	if builtin != TYPE_OBJECT:
		return type_string(builtin) == expected
	if not script_value is Script:
		return String(native_class) == expected
	var script: Script = script_value
	var declared: StringName = script.get_global_name()
	return String(native_class if declared == &"" else declared) == expected


## 已绑定实参有真实值，可在调用前检查原生继承链、已命名的脚本基类和容器类型。
## [br]
## @api private
static func _accepts_bound_argument(argument: Dictionary, value: Variant) -> bool:
	if value is Object:
		if not is_instance_valid(value):
			return false
		var required: StringName = argument.get("class_name", &"")
		if required == &"":
			return true
		var instance: Object = value
		if ClassDB.class_exists(required):
			return instance.is_class(String(required))
		var script: Script = instance.get_script()
		while script != null:
			if script.get_global_name() == required:
				return true
			script = script.get_base_script()
		# 匿名内部类可能没有可识别的全局类型。仅拒绝能确定不匹配的声明。
		for registered: Dictionary in ProjectSettings.get_global_class_list():
			if registered.get("class") == required:
				return false
	elif value is Dictionary and argument.get("hint") == PROPERTY_HINT_DICTIONARY_TYPE:
		var types: String = argument["hint_string"]
		return accepts_dictionary(
			value,
			types.split(";")
		)
	elif value is Array and argument.get("hint") == PROPERTY_HINT_ARRAY_TYPE:
		var values: Array = value
		var expected: String = argument["hint_string"]
		if not values.is_typed():
			return false
		return _matches_container_type(
			expected,
			values.get_typed_builtin(),
			values.get_typed_class_name(),
			values.get_typed_script()
		)
	return true


## 原地合并源字典，递归时按目标与源的引用配对避免循环；已有嵌套字典继续合并，其他值按覆盖选项安全复制。
## [br]
## @api private
static func _merge_dictionary(
	target: Dictionary,
	source: Dictionary,
	overwrite: bool,
	recursive: bool,
	visited_targets: Array,
	visited_sources: Array
) -> Dictionary:
	if recursive:
		if _has_visited_dictionary_pair(
			visited_targets,
			visited_sources,
			target,
			source
		):
			return target
		visited_targets.append(target)
		visited_sources.append(source)
	for source_key: Variant in source.keys():
		var source_value: Variant = source[source_key]
		var target_has_key: bool = _has_equivalent_key(target, source_key)
		var target_key: Variant = _get_equivalent_key(target, source_key)
		if (
			recursive
			and target_has_key
			and get_option_value(target, source_key) is Dictionary
			and source_value is Dictionary
		):
			var target_dictionary: Dictionary = as_dictionary(target[target_key])
			var source_dictionary: Dictionary = as_dictionary(source_value)
			var _ignored_nested_merge: Dictionary = _merge_dictionary(
				target_dictionary,
				source_dictionary,
				overwrite,
				recursive,
				visited_targets,
				visited_sources
			)
			continue
		if overwrite or not target_has_key:
			target[target_key] = duplicate_graph(source_value)
	return target


## 逐一比较源与目标的引用身份配对，防止递归合并重复进入同一对字典。
## [br]
## @api private
static func _has_visited_dictionary_pair(
	visited_targets: Array,
	visited_sources: Array,
	target: Dictionary,
	source: Dictionary
) -> bool:
	for index: int in range(
		mini(
			visited_targets.size(),
			visited_sources.size()
		)
	):
		if is_same(
			visited_targets[index],
			target
		) and is_same(
			visited_sources[index],
			source
		):
			return true
	return false


## 为源字典建立独立深度、节点及集合预算状态并预遍历，返回首个超限原因；不修改合并目标。
## [br]
## @api private
static func _validate_merge_source_budget(source: Dictionary, budget_options: Dictionary) -> String:
	var state: Dictionary = {
		"max_depth": maxi(
			get_option_int(
				budget_options,
				"max_depth",
				_MERGE_DEFAULT_MAX_DEPTH
			),
			0
		),
		"max_nodes": maxi(
			get_option_int(
				budget_options,
				"max_nodes",
				_MERGE_DEFAULT_MAX_NODES
			),
			0
		),
		"max_collection_items": maxi(
			get_option_int(
				budget_options,
				"max_collection_items",
				_MERGE_DEFAULT_MAX_COLLECTION_ITEMS
			),
			0
		),
		"node_count": 0,
		"collection_item_count": 0,
		"active_collections": [],
	}
	return _visit_merge_source_budget(
		source,
		state,
		0
	)


## 递归计数源字典的键值及数组元素，当前路径循环不再展开；Packed Array 以长度批量计数，返回首个预算失败原因。
## [br]
## @api private
static func _visit_merge_source_budget(
	value: Variant,
	state: Dictionary,
	depth: int
) -> String:
	if depth > get_option_int(state, "max_depth"):
		return "max_depth"
	if not _consume_merge_nodes(state, 1):
		return "max_nodes"

	var value_type: int = typeof(value)
	if _is_packed_array_type(value_type):
		var packed_item_count: int = len(value)
		if not _consume_merge_collection_items(state, packed_item_count):
			return "max_collection_items"
		if packed_item_count > 0 and depth + 1 > get_option_int(state, "max_depth"):
			return "max_depth"
		if not _consume_merge_nodes(state, packed_item_count):
			return "max_nodes"
		return ""
	if value_type != TYPE_DICTIONARY and value_type != TYPE_ARRAY:
		return ""

	var active_collections: Array = _get_merge_active_collections(state)
	if _has_active_collection(active_collections, value):
		return ""
	active_collections.append(value)

	var failure: String
	if value is Dictionary:
		var dictionary: Dictionary = value
		if not _consume_merge_collection_items(
			state,
			dictionary.size()
		):
			failure = "max_collection_items"
		else:
			for key: Variant in dictionary.keys():
				failure = _visit_merge_source_budget(
					key,
					state,
					depth + 1
				)
				if not failure.is_empty():
					break
				failure = _visit_merge_source_budget(
					dictionary[key],
					state,
					depth + 1
				)
				if not failure.is_empty():
					break
	else:
		var array: Array = value
		if not _consume_merge_collection_items(
			state,
			array.size()
		):
			failure = "max_collection_items"
		else:
			for item: Variant in array:
				failure = _visit_merge_source_budget(
					item,
					state,
					depth + 1
				)
				if not failure.is_empty():
					break

	var _removed_collection: Variant = active_collections.pop_back()
	return failure


## 将非负节点量累加到合并状态，并检查累计值是否不超上限。
## [br]
## @api private
static func _consume_merge_nodes(state: Dictionary, amount: int) -> bool:
	var node_count: int = get_option_int(state, "node_count") + maxi(amount, 0)
	state["node_count"] = node_count
	return node_count <= get_option_int(state, "max_nodes")


## 将非负集合项数累加到合并状态，并检查累计值是否不超上限。
## [br]
## @api private
static func _consume_merge_collection_items(state: Dictionary, amount: int) -> bool:
	var item_count: int = get_option_int(state, "collection_item_count") + maxi(amount, 0)
	state["collection_item_count"] = item_count
	return item_count <= get_option_int(state, "max_collection_items")


## 读取合并预算状态中的活动集合数组；值缺失或类型不符时新建并保存。
## [br]
## @api private
static func _get_merge_active_collections(state: Dictionary) -> Array:
	var active_value: Variant = state.get("active_collections", [])
	if active_value is Array:
		var existing_active_collections: Array = active_value
		return existing_active_collections
	var created_active_collections: Array = []
	state["active_collections"] = created_active_collections
	return created_active_collections


## 已验证的无环图可按内容哈希分桶缩小查找范围。桶内始终按 is_same 核实身份。
## [br]
## @api private
static func _snapshot_bucket(index: Dictionary, source: Variant) -> Array:
	var key: int = hash(source)
	if not index.has(key):
		index[key] = []
	return index[key]


## 在完成每次路径预算计费后复用首次投影。循环和深度限制不会被共享引用绕过。
## [br]
## @api private
static func _remember_projection(
	source: Variant,
	projected: Variant,
	state: Dictionary,
	children: Dictionary = {}
) -> Variant:
	if not state.has("snapshot_links") or state["failure_marker"] != "":
		return projected
	if not _DATA_CAPTURE_SCRIPT.Capture.is_container(typeof(source)):
		return projected
	var index: Dictionary = state["snapshot_links"]
	var key: int = hash(source)
	var candidates: Variant = index.get(key)
	if candidates is Array:
		var pairs: Array = candidates
		var prior: SnapshotProjection = _get_visited_duplicate(pairs, source)
		if prior != null:
			state["projection"] = prior
			return prior.value
	elif candidates is _SnapshotBucket:
		var bucket: _SnapshotBucket = candidates
		var position: int = 0
		while position < bucket._outputs.size():
			var slot: int = bucket._find_block(
				source,
				position,
				_SnapshotBucket._BLOCK_SIZE
			)
			if slot >= 0:
				var existing: SnapshotProjection = bucket._outputs[slot]
				state["projection"] = existing
				return existing.value
			position += _SnapshotBucket._BLOCK_SIZE
	var node: SnapshotProjection = SnapshotProjection.new(projected, children)
	_add_projection_candidate(
		index,
		key,
		source,
		node
	)
	if state.has("restore_copies"):
		var copies: Dictionary = state["restore_copies"]
		copies[node] = _detach_projected_container(
			source,
			children,
			copies
		)
	state["projection"] = node
	return node.value


## 子节点先于父节点完成。浅副本沿用原始键和类型约束，只替换真实容器的边。
## [br]
## @api private
static func _detach_projected_container(
	source: Variant,
	children: Dictionary,
	copies: Dictionary
) -> Variant:
	if source is Dictionary:
		var dictionary: Dictionary = source
		var fields: Dictionary = dictionary.duplicate(false)
		if not children.is_empty():
			for key: Variant in dictionary:
				var child: SnapshotProjection = children.get(str(key))
				if child != null:
					fields[key] = copies[child]
		return fields
	if source is Array:
		var array: Array = source
		var items: Array = array.duplicate(false)
		for offset: int in children:
			items[offset] = copies[children[offset]]
		return items
	return _duplicate_packed_array(source)


## 小桶交替保存源容器与结果。查找确认未命中后才扩容，按原顺序转移，迁移不做身份比较。
## [br]
## @api private
static func _add_projection_candidate(
	index: Dictionary,
	key: int,
	source: Variant,
	output: Variant
) -> void:
	var found: Variant = index.get(key)
	if found == null:
		index[key] = [source, output]
		return
	if found is _SnapshotBucket:
		var bucket: _SnapshotBucket = found
		bucket._add(source, output)
		return
	var pairs: Array = found
	if pairs.size() < _SnapshotBucket._COMPACT_LIMIT * 2:
		pairs.append(source)
		pairs.append(output)
		return
	var expanded: _SnapshotBucket = _SnapshotBucket.new()
	for offset: int in range(
		0,
		pairs.size(),
		2
	):
		expanded._add(
			pairs[offset],
			pairs[offset + 1]
		)
	expanded._add(source, output)
	index[key] = expanded


## 在已经值相等的前提下，按字段名和下标建立双向一一映射。字典插入顺序不参与比较。
## [br]
## @api private
static func _same_snapshot_links(
	left: Variant,
	right: Variant,
	forward: Dictionary,
	reverse: Dictionary
) -> bool:
	if not _DATA_CAPTURE_SCRIPT.Capture.is_container(typeof(left)):
		return true
	var sources: Array = _snapshot_bucket(forward, left)
	var prior: Variant = _get_visited_duplicate(sources, left)
	if prior != null:
		return is_same(prior, right)
	var targets: Array = _snapshot_bucket(reverse, right)
	if _get_visited_duplicate(targets, right) != null:
		return false
	sources.append(left)
	sources.append(right)
	targets.append(right)
	targets.append(left)
	if left is Dictionary:
		var fields: Dictionary = left
		for key: Variant in fields:
			if not _same_snapshot_links(
				fields[key],
				right[key],
				forward,
				reverse
			):
				return false
	elif left is Array:
		var items: Array = left
		for position: int in items.size():
			if not _same_snapshot_links(
				items[position],
				right[position],
				forward,
				reverse
			):
				return false
	return true


## 按引用映射复制字典与数组并保留共享或循环关系，Packed Array 独立复制；可选 Resource 深复制，其他对象仍保留原引用。
## [br]
## @api private
static func _duplicate_variant_safe(
	value: Variant,
	duplicate_resources: bool,
	index: Variant
) -> Variant:
	if not value is Dictionary and not value is Array:
		if _DATA_CAPTURE_SCRIPT.Capture.is_packed(typeof(value)):
			if not index is Dictionary:
				return _duplicate_packed_array(value)
			var copies: Array = _snapshot_bucket(
				as_dictionary(index),
				value
			)
			var saved: Variant = _get_visited_duplicate(copies, value)
			if saved != null:
				return saved
			var packed: Variant = _duplicate_packed_array(value)
			copies.append(value)
			copies.append(packed)
			return packed
		if not duplicate_resources or not value is Resource:
			return value
	var visited: Array = _snapshot_bucket(
		as_dictionary(index),
		value
	) if index is Dictionary else as_array(index)
	if value is Dictionary:
		var dictionary: Dictionary = value
		var existing_dictionary: Variant = _get_visited_duplicate(visited, dictionary)
		if existing_dictionary is Dictionary:
			return existing_dictionary
		var dictionary_copy: Dictionary = dictionary.duplicate(false)
		dictionary_copy.clear()
		visited.append(dictionary)
		visited.append(dictionary_copy)
		for key: Variant in dictionary.keys():
			var copied_key: Variant = _duplicate_variant_safe(
				key,
				duplicate_resources,
				index
			)
			dictionary_copy[copied_key] = _duplicate_variant_safe(
				dictionary[key],
				duplicate_resources,
				index
			)
		return dictionary_copy
	if value is Array:
		var array: Array = value
		var existing_array: Variant = _get_visited_duplicate(visited, array)
		if existing_array is Array:
			return existing_array
		var array_copy: Array = array.duplicate(false)
		array_copy.clear()
		visited.append(array)
		visited.append(array_copy)
		for item: Variant in array:
			array_copy.append(
				_duplicate_variant_safe(
					item,
					duplicate_resources,
					index
				)
			)
		return array_copy
	if duplicate_resources and value is Resource:
		var resource: Resource = value
		var existing_resource: Variant = _get_visited_duplicate(visited, resource)
		if existing_resource is Resource:
			return existing_resource
		var resource_copy: Resource = resource.duplicate(true)
		if resource_copy == null:
			return null
		visited.append(resource)
		visited.append(resource_copy)
		return resource_copy
	return value


## 为支持的 Packed Array 类型返回 duplicate() 结果，其他值原样返回。
## [br]
## @api private
static func _duplicate_packed_array(value: Variant) -> Variant:
	if value is PackedByteArray:
		var packed_bytes: PackedByteArray = value
		return packed_bytes.duplicate()
	if value is PackedInt32Array:
		var packed_int32: PackedInt32Array = value
		return packed_int32.duplicate()
	if value is PackedInt64Array:
		var packed_int64: PackedInt64Array = value
		return packed_int64.duplicate()
	if value is PackedFloat32Array:
		var packed_float32: PackedFloat32Array = value
		return packed_float32.duplicate()
	if value is PackedFloat64Array:
		var packed_float64: PackedFloat64Array = value
		return packed_float64.duplicate()
	if value is PackedStringArray:
		var packed_strings: PackedStringArray = value
		return packed_strings.duplicate()
	if value is PackedVector2Array:
		var packed_vector2: PackedVector2Array = value
		return packed_vector2.duplicate()
	if value is PackedVector3Array:
		var packed_vector3: PackedVector3Array = value
		return packed_vector3.duplicate()
	if value is PackedVector4Array:
		var packed_vector4: PackedVector4Array = value
		return packed_vector4.duplicate()
	if value is PackedColorArray:
		var packed_colors: PackedColorArray = value
		return packed_colors.duplicate()
	return value


## 从复制记录中按源引用身份取回已创建副本；忽略非字典记录，未命中返回 null。
## [br]
## @api private
static func _get_visited_duplicate(visited: Array, source: Variant) -> Variant:
	# 相邻位置存原容器与副本。相同内容的独立容器只能用 is_same 区分。
	for position: int in range(
		0,
		visited.size(),
		2
	):
		if is_same(
			visited[position],
			source
		):
			return visited[position + 1]
	return null


## 先比较浮点精确相等；有限且不等时才应用非负 numeric_epsilon。
## [br]
## @api private
static func _float_values_equal(
	left: Variant,
	right: Variant,
	options: Dictionary
) -> bool:
	if not left is float or not right is float:
		return false
	var left_number: float = left
	var right_number: float = right
	if left_number == right_number:
		return true
	if (
		is_nan(left_number)
		or is_nan(right_number)
		or is_inf(left_number)
		or is_inf(right_number)
	):
		return false
	var epsilon: float = maxf(
		get_option_float(
			options,
			"numeric_epsilon",
			0.0
		),
		0.0
	)
	return epsilon > 0.0 and absf(left_number - right_number) <= epsilon


## 仅当浮点有限、无小数且处于 int64 可转换范围时执行双向回转比较，避免大整数被浮点舍入后误判相等。
## [br]
## @api private
static func _mixed_integer_float_values_equal(left: Variant, right: Variant) -> bool:
	var integer_value: int
	var float_value: float
	if left is int and right is float:
		integer_value = left
		float_value = right
	elif left is float and right is int:
		integer_value = right
		float_value = left
	else:
		return false
	if is_nan(float_value) or is_inf(float_value):
		return false
	if floorf(float_value) != float_value:
		return false
	if float_value < _INT64_MIN_AS_FLOAT or float_value >= _INT64_MAX_EXCLUSIVE_AS_FLOAT:
		return false
	var round_trip_integer: int = int(float_value)
	return round_trip_integer == integer_value and float(round_trip_integer) == float_value


## 判断 Variant 类型编号是否为 int 或 float。
## [br]
## @api private
static func _is_numeric_variant_type(variant_type: int) -> bool:
	return variant_type == TYPE_INT or variant_type == TYPE_FLOAT


## 判断 Variant 类型编号是否为支持复制或 JSON 转换的 Packed Array。
## [br]
## @api private
static func _is_packed_array_type(variant_type: int) -> bool:
	return (
		variant_type == TYPE_PACKED_BYTE_ARRAY
		or variant_type == TYPE_PACKED_INT32_ARRAY
		or variant_type == TYPE_PACKED_INT64_ARRAY
		or variant_type == TYPE_PACKED_FLOAT32_ARRAY
		or variant_type == TYPE_PACKED_FLOAT64_ARRAY
		or variant_type == TYPE_PACKED_STRING_ARRAY
		or variant_type == TYPE_PACKED_VECTOR2_ARRAY
		or variant_type == TYPE_PACKED_VECTOR3_ARRAY
		or variant_type == TYPE_PACKED_VECTOR4_ARRAY
		or variant_type == TYPE_PACKED_COLOR_ARRAY
	)


## 判断值是否为 String 或 StringName。
## [br]
## @api private
static func _is_string_like_value(value: Variant) -> bool:
	return value is String or value is StringName


## 将首个失败传播到根，防止发布部分结果。
## [br]
## @api private
static func _convert_json(value: Variant, state: Dictionary) -> Variant:
	var converted: Variant = _to_json_compatible(
		value,
		state,
		0
	)
	var failure_marker: String = get_option_string(state, "failure_marker")
	return failure_marker if not failure_marker.is_empty() else converted


## 在共享预算内递归转换 Variant，首个失败标记会阻止后续转换；集合交由专用 helper，常用向量和颜色转为组件字典，其他类型转文本。
## [br]
## @api private
static func _to_json_compatible(
	value: Variant,
	state: Dictionary,
	depth: int
) -> Variant:
	var existing_failure: String = get_option_string(state, "failure_marker")
	if not existing_failure.is_empty():
		return existing_failure
	if depth > get_option_int(state, "max_depth"):
		return _fail_json_conversion(state, _JSON_DEPTH_BUDGET_MARKER)
	if not _consume_json_node(state):
		return get_option_string(state, "failure_marker")

	var converted: Variant
	match typeof(value):
		TYPE_NIL, TYPE_BOOL, TYPE_INT, TYPE_STRING:
			converted = value
		TYPE_FLOAT:
			var float_value: float = value
			converted = _to_json_compatible_float(float_value)
		TYPE_STRING_NAME, TYPE_NODE_PATH:
			converted = str(value)
		TYPE_VECTOR2:
			var vector2_value: Vector2 = value
			converted = { "x": _to_json_compatible_float(vector2_value.x), "y": _to_json_compatible_float(vector2_value.y), }
		TYPE_VECTOR3:
			var vector3_value: Vector3 = value
			converted = {
				"x": _to_json_compatible_float(vector3_value.x),
				"y": _to_json_compatible_float(vector3_value.y),
				"z": _to_json_compatible_float(vector3_value.z),
			}
		TYPE_VECTOR4:
			var vector4_value: Vector4 = value
			converted = {
				"x": _to_json_compatible_float(vector4_value.x),
				"y": _to_json_compatible_float(vector4_value.y),
				"z": _to_json_compatible_float(vector4_value.z),
				"w": _to_json_compatible_float(vector4_value.w),
			}
		TYPE_COLOR:
			var color_value: Color = value
			converted = {
				"r": _to_json_compatible_float(color_value.r),
				"g": _to_json_compatible_float(color_value.g),
				"b": _to_json_compatible_float(color_value.b),
				"a": _to_json_compatible_float(color_value.a),
			}
		TYPE_DICTIONARY:
			var dictionary: Dictionary = value
			return _json_dictionary_to_compatible(
				dictionary,
				state,
				depth
			)
		TYPE_ARRAY:
			var array: Array = value
			return _json_array_to_compatible(
				array,
				state,
				depth
			)
		TYPE_PACKED_BYTE_ARRAY:
			var packed_bytes: PackedByteArray = value
			return _json_packed_array_to_compatible(
				packed_bytes,
				state,
				depth
			)
		TYPE_PACKED_INT32_ARRAY:
			var packed_int32: PackedInt32Array = value
			return _json_packed_array_to_compatible(
				packed_int32,
				state,
				depth
			)
		TYPE_PACKED_INT64_ARRAY:
			var packed_int64: PackedInt64Array = value
			return _json_packed_array_to_compatible(
				packed_int64,
				state,
				depth
			)
		TYPE_PACKED_STRING_ARRAY:
			var packed_strings: PackedStringArray = value
			return _json_packed_array_to_compatible(
				packed_strings,
				state,
				depth
			)
		TYPE_PACKED_FLOAT32_ARRAY:
			var packed_float32: PackedFloat32Array = value
			return _json_packed_array_to_compatible(
				packed_float32,
				state,
				depth
			)
		TYPE_PACKED_FLOAT64_ARRAY:
			var packed_float64: PackedFloat64Array = value
			return _json_packed_array_to_compatible(
				packed_float64,
				state,
				depth
			)
		TYPE_PACKED_VECTOR2_ARRAY:
			var packed_vector2: PackedVector2Array = value
			return _json_packed_array_to_compatible(
				packed_vector2,
				state,
				depth
			)
		TYPE_PACKED_VECTOR3_ARRAY:
			var packed_vector3: PackedVector3Array = value
			return _json_packed_array_to_compatible(
				packed_vector3,
				state,
				depth
			)
		TYPE_PACKED_VECTOR4_ARRAY:
			var packed_vector4: PackedVector4Array = value
			return _json_packed_array_to_compatible(
				packed_vector4,
				state,
				depth
			)
		TYPE_PACKED_COLOR_ARRAY:
			var packed_colors: PackedColorArray = value
			return _json_packed_array_to_compatible(
				packed_colors,
				state,
				depth
			)
		_:
			if state["snapshot"] and typeof(value) in [
				TYPE_OBJECT,
				TYPE_CALLABLE,
				TYPE_SIGNAL,
				TYPE_RID,
			]:
				return _fail_json_conversion(state, "<unsupported_type>")
			converted = str(value)
	# 投影生成的向量和颜色字典也会在加载时作为节点读回。
	if state["snapshot"] and converted is Dictionary:
		var components: Dictionary = converted
		return _json_dictionary_to_compatible(
			components,
			state,
			depth,
			false
		)
	if not _reserve_json_value_bytes(state, converted):
		return get_option_string(state, "failure_marker")
	return converted


## 两种遍历都在分配输出前预留容器容量与结构字节。
## [br]
## @api private
static func _reserve_json_collection(state: Dictionary, count: int) -> bool:
	return _consume_json_collection_items(state, count) and _reserve_json_bytes(
		state,
		2 + maxi(
			count - 1,
			0
		)
	)


## 普通字典和分帧投影统一处理键折叠、重名与 UTF-8 计量。
## [br]
## @api private
static func _json_key_text(
	key: Variant,
	seen: Dictionary,
	state: Dictionary
) -> String:
	if not key is String and not key is StringName:
		return _fail_json_conversion(state, _JSON_INVALID_DICTIONARY_KEY_MARKER)
	var key_text: String = str(key)
	if seen.has(key_text):
		return _fail_json_conversion(state, _JSON_DICTIONARY_KEY_COLLISION_MARKER)
	var encoded_key: String = JSON.stringify(key_text)
	if not _reserve_json_bytes(
		state,
		encoded_key.to_utf8_buffer().size() + 1
	):
		return get_option_string(state, "failure_marker")
	return key_text


## 独占来源在让帧期间保持不变。只在输入节点边界暂停，向量等固定大小标量仍一次处理。
## [br]
## @api private
static func _snapshot_branch(
	value: Variant,
	state: Dictionary,
	depth: int
) -> Variant:
	var work: SnapshotWork = state["work"]
	if not await work.consume_node():
		return _fail_json_conversion(
			state,
			String(work.failure)
		)
	if not _DATA_CAPTURE_SCRIPT.Capture.is_container(typeof(value)):
		var scalar: Variant = _to_json_compatible(
			value,
			state,
			depth
		)
		if state.has("snapshot_links"):
			state["fingerprint"] = hash(scalar)
		return scalar
	if depth > state["max_depth"]:
		return _fail_json_conversion(state, _JSON_DEPTH_BUDGET_MARKER)
	if not _consume_json_node(state):
		return state["failure_marker"]
	var active: Array = _get_json_active_collections(state)
	if _has_active_collection(active, value):
		return _fail_json_conversion(state, _JSON_CIRCULAR_MARKER)
	var count: int = len(value)
	if not _reserve_json_collection(state, count):
		return state["failure_marker"]
	active.append(value)
	var result: Variant
	# 在遍历中累积桶号。对整个源做 hash 会在末帧重新走完整棵树。
	var fingerprint: int = typeof(value)
	var linked: bool = state.has("snapshot_links")
	if value is Dictionary:
		var input: Dictionary = value
		var fields: Dictionary = {}
		for key: Variant in input:
			var key_text: String = _json_key_text(
				key,
				fields,
				state
			)
			if state["failure_marker"] != "":
				break
			fields[key_text] = await _snapshot_branch(
				input[key],
				state,
				depth + 1
			)
			if state["failure_marker"] != "":
				break
			if linked:
				var child_hash: int = state["fingerprint"]
				fingerprint = ((fingerprint * 31) ^ child_hash ^ hash(key_text)) & 0xffffffff
		result = fields
	else:
		var items: Array = []
		for index: int in count:
			items.append(
				await _snapshot_branch(
					value[index],
					state,
					depth + 1
				)
			)
			if state["failure_marker"] != "":
				break
			if linked:
				var child_hash: int = state["fingerprint"]
				fingerprint = ((fingerprint * 31) ^ child_hash) & 0xffffffff
		result = items
	var _removed: Variant = active.pop_back()
	if not linked or state["failure_marker"] != "":
		return result
	state["fingerprint"] = fingerprint
	var index: Dictionary = state["snapshot_links"]
	var candidates: Variant = index.get(fingerprint)
	if candidates == null:
		index[fingerprint] = [value, result]
		return result
	var bucket: _SnapshotBucket = candidates if candidates is _SnapshotBucket else null
	var pairs: Array
	var candidate_count: int
	if bucket == null:
		pairs = candidates
		candidate_count = pairs.size() >> 1
	else:
		candidate_count = bucket._outputs.size()
	var position: int = 0
	while position < candidate_count:
		var available: int = await work.available()
		if available <= 0:
			return _fail_json_conversion(
				state,
				String(work.failure)
			)
		var probes: int
		if bucket == null:
			probes = mini(
				available,
				candidate_count - position
			)
			for slot: int in range(
				position,
				position + probes
			):
				if is_same(
					pairs[slot * 2],
					value
				):
					work.compared(slot - position + 1)
					return pairs[slot * 2 + 1]
		else:
			probes = bucket._block_count(position, available)
			var slot: int = bucket._find_block(
				value,
				position,
				probes
			)
			if slot >= 0:
				work.compared(slot - position + 1)
				return bucket._outputs[slot]
		work.compared(probes)
		position += probes
	_add_projection_candidate(
		index,
		fingerprint,
		value,
		result
	)
	return result


## 检查当前路径循环、集合与字节预算并预检字符串键及碰撞，再递归转换值；失败写入共享状态，调用方据此处理部分结果。
## [br]
## @api private
static func _json_dictionary_to_compatible(
	dictionary: Dictionary,
	state: Dictionary,
	depth: int,
	source_container: bool = true
) -> Variant:
	var active_collections: Array = _get_json_active_collections(state)
	if _has_active_collection(active_collections, dictionary):
		return _json_marker_value(state, _JSON_CIRCULAR_MARKER)
	if not _reserve_json_collection(
		state,
		dictionary.size()
	):
		return get_option_string(state, "failure_marker")
	var source_keys: Array = dictionary.keys()
	var key_texts: Array[String] = []
	var seen_key_texts: Dictionary = {}
	for key: Variant in source_keys:
		var key_text: String = _json_key_text(
			key,
			seen_key_texts,
			state
		)
		if state["failure_marker"] != "":
			return state["failure_marker"]
		seen_key_texts[key_text] = true
		key_texts.append(key_text)

	active_collections.append(dictionary)
	var result: Dictionary = {}
	var children: Dictionary = {}
	for key_index: int in range(source_keys.size()):
		var key: Variant = source_keys[key_index]
		var key_text: String = key_texts[key_index]
		result[key_text] = _to_json_compatible(
			dictionary[key],
			state,
			depth + 1
		)
		if not get_option_string(state, "failure_marker").is_empty():
			break
		if state.has("snapshot_links") and _DATA_CAPTURE_SCRIPT.Capture.is_container(typeof(dictionary[key])):
			children[key_text] = state["projection"]
	var _removed_dictionary: Variant = active_collections.pop_back()
	# Component maps are freshly generated values. Only original containers have identity.
	if not source_container:
		return result
	return _remember_projection(
		dictionary,
		result,
		state,
		children
	)


## 用当前递归路径检测数组循环，再委托序列转换并弹出路径记录；同一数组在不同分支重用不算循环。
## [br]
## @api private
static func _json_array_to_compatible(
	array: Array,
	state: Dictionary,
	depth: int
) -> Variant:
	var active_collections: Array = _get_json_active_collections(state)
	if _has_active_collection(active_collections, array):
		return _json_marker_value(state, _JSON_CIRCULAR_MARKER)
	active_collections.append(array)
	var children: Dictionary = {}
	var result: Variant = _json_sequence_to_compatible(
		array,
		state,
		depth,
		children
	)
	var _removed_array: Variant = active_collections.pop_back()
	return _remember_projection(
		array,
		result,
		state,
		children
	)


## 先为 Packed Array 预留条目与结构字节，再逐项转为普通数组；共享失败状态出现后停止追加。
## [br]
## @api private
static func _json_packed_array_to_compatible(
	value: Variant,
	state: Dictionary,
	depth: int
) -> Variant:
	var item_count: int = len(value)
	if not _reserve_json_collection(state, item_count):
		return get_option_string(state, "failure_marker")

	var result: Array = []
	for index: int in range(item_count):
		result.append(
			_to_json_compatible(
				value[index],
				state,
				depth + 1
			)
		)
		if not get_option_string(state, "failure_marker").is_empty():
			break
	return _remember_projection(
		value,
		result,
		state
	)


## 先预留普通数组条目和结构字节，再在共享预算下递归转换元素；首个失败后停止，留给上层读取失败标记。
## [br]
## @api private
static func _json_sequence_to_compatible(
	values: Array,
	state: Dictionary,
	depth: int,
	children: Dictionary
) -> Variant:
	if not _reserve_json_collection(
		state,
		values.size()
	):
		return get_option_string(state, "failure_marker")

	var result: Array = []
	for item: Variant in values:
		result.append(
			_to_json_compatible(
				item,
				state,
				depth + 1
			)
		)
		if not get_option_string(state, "failure_marker").is_empty():
			break
		if state.has("snapshot_links") and _DATA_CAPTURE_SCRIPT.Capture.is_container(typeof(item)):
			children[result.size() - 1] = state["projection"]
	return result


## 创建 JSON 转换状态，并将深度、节点、集合项及字节预算限制为非负值。
## [br]
## @api private
static func _make_json_conversion_state(max_depth: int, options: Dictionary) -> Dictionary:
	return {
		"max_depth": maxi(max_depth, 0),
		"max_nodes": maxi(
			get_option_int(
				options,
				"max_nodes",
				_JSON_DEFAULT_MAX_NODES
			),
			0
		),
		"max_collection_items": maxi(
			get_option_int(
				options,
				"max_collection_items",
				_JSON_DEFAULT_MAX_COLLECTION_ITEMS
			),
			0
		),
		"max_bytes": maxi(
			get_option_int(
				options,
				"max_bytes",
				_JSON_DEFAULT_MAX_BYTES
			),
			0
		),
		"node_count": 0,
		"collection_item_count": 0,
		"byte_count": 0,
		"active_collections": [],
		"failure_marker": "",
	}


## 增加 JSON 转换节点计数；超过上限时记录节点预算失败。
## [br]
## @api private
static func _consume_json_node(state: Dictionary) -> bool:
	var node_count: int = get_option_int(state, "node_count") + 1
	state["node_count"] = node_count
	if node_count > get_option_int(state, "max_nodes"):
		var _failure: String = _fail_json_conversion(state, _JSON_NODE_BUDGET_MARKER)
		return false
	return true


## 增加 JSON 集合项计数；超过上限时记录集合预算失败。
## [br]
## @api private
static func _consume_json_collection_items(state: Dictionary, item_count: int) -> bool:
	var collection_item_count: int = get_option_int(state, "collection_item_count") + maxi(item_count, 0)
	state["collection_item_count"] = collection_item_count
	if collection_item_count > get_option_int(state, "max_collection_items"):
		var _failure: String = _fail_json_conversion(state, _JSON_COLLECTION_BUDGET_MARKER)
		return false
	return true


## JSON.stringify 值并按其 UTF-8 长度预留字节预算。
## [br]
## @api private
static func _reserve_json_value_bytes(state: Dictionary, value: Variant) -> bool:
	var encoded: String = JSON.stringify(value)
	return _reserve_json_bytes(
		state,
		encoded.to_utf8_buffer().size()
	)


## 累加非负字节数；超过预算时记录字节预算失败。
## [br]
## @api private
static func _reserve_json_bytes(state: Dictionary, byte_count: int) -> bool:
	var total_bytes: int = get_option_int(state, "byte_count") + maxi(byte_count, 0)
	state["byte_count"] = total_bytes
	if total_bytes > get_option_int(state, "max_bytes"):
		var _failure: String = _fail_json_conversion(state, _JSON_BYTE_BUDGET_MARKER)
		return false
	return true


## 为 marker 文本预留字节预算，超限时返回状态中的失败 marker。
## [br]
## @api private
static func _json_marker_value(state: Dictionary, marker: String) -> String:
	if state["snapshot"]:
		return _fail_json_conversion(state, marker)
	if not _reserve_json_value_bytes(state, marker):
		return get_option_string(state, "failure_marker")
	return marker


## 仅在尚无失败原因时保存 marker，并返回当前保存的失败值。
## [br]
## @api private
static func _fail_json_conversion(state: Dictionary, marker: String) -> String:
	if get_option_string(state, "failure_marker").is_empty():
		state["failure_marker"] = marker
	return get_option_string(state, "failure_marker")


## 读取 JSON 转换状态中的活动集合数组；缺失或类型错误时新建并保存。
## [br]
## @api private
static func _get_json_active_collections(state: Dictionary) -> Array:
	var active_value: Variant = state.get("active_collections", [])
	if active_value is Array:
		var existing_active_collections: Array = active_value
		return existing_active_collections
	var created_active_collections: Array = []
	state["active_collections"] = created_active_collections
	return created_active_collections


## 通过 is_same 按引用身份检查候选值是否已在活动集合栈中。
## [br]
## @api private
static func _has_active_collection(active_collections: Array, candidate: Variant) -> bool:
	for active_value: Variant in active_collections:
		if is_same(active_value, candidate):
			return true
	return false


## 将 NaN 和正负无穷转换为文本，其余浮点值原样返回。
## [br]
## @api private
static func _to_json_compatible_float(value: float) -> Variant:
	if is_nan(value):
		return "NaN"
	if is_inf(value):
		return "INF" if value > 0.0 else "-INF"
	return value


## 读取精确键；String 与 StringName 可互相回退匹配，否则返回默认值。
## [br]
## @api private
static func _get_key_value(
	data: Dictionary,
	key: Variant,
	default_value: Variant = null
) -> Variant:
	if data.has(key):
		return data[key]
	if key is StringName:
		var key_name: StringName = key
		var text_key: String = String(key_name)
		if data.has(text_key):
			return data[text_key]
	elif key is String:
		var key_text: String = key
		var name_key: StringName = StringName(key_text)
		if data.has(name_key):
			return data[name_key]
	return default_value


## 检查字典中是否存在精确键或 String/StringName 文本等价键。
## [br]
## @api private
static func _has_equivalent_key(data: Dictionary, key: Variant) -> bool:
	if data.has(key):
		return true
	if key is StringName:
		var key_name: StringName = key
		return data.has(String(key_name))
	if key is String:
		var key_text: String = key
		return data.has(StringName(key_text))
	return false


## 返回精确或文本等价的实际键；未命中时返回输入键。
## [br]
## @api private
static func _get_equivalent_key(data: Dictionary, key: Variant) -> Variant:
	if data.has(key):
		return key
	if key is StringName:
		var key_name: StringName = key
		var text_key: String = String(key_name)
		if data.has(text_key):
			return text_key
	if key is String:
		var key_text: String = key
		var name_key: StringName = StringName(key_text)
		if data.has(name_key):
			return name_key
	return key


## 判断候选键列表中是否至少有一个键在字典中等价存在。
## [br]
## @api private
static func _has_any_key(data: Dictionary, keys: Array) -> bool:
	for key: Variant in keys:
		if _has_equivalent_key(data, key):
			return true
	return false


## 逐项复制 String 数组。
## [br]
## @api private
static func _copy_string_array(values: Array[String]) -> Array[String]:
	var result: Array[String] = []
	for value: String in values:
		result.append(value)
	return result


## 逐项复制 StringName 数组。
## [br]
## @api private
static func _copy_string_name_array(values: Array[StringName]) -> Array[StringName]:
	var result: Array[StringName] = []
	for value: StringName in values:
		result.append(value)
	return result


## 逐项复制 int 数组。
## [br]
## @api private
static func _copy_int_array(values: Array[int]) -> Array[int]:
	var result: Array[int] = []
	for value: int in values:
		result.append(value)
	return result


# --- 内部类 ---

## 仅按身份判断同桶候选。每次原生扫描最多一个块，保留跨帧检查预算的机会。
## [br]
## @api private
class _SnapshotBucket extends RefCounted:


	# --- 常量 ---

	## 同指纹的不同源身份超过此数才转为分块存储。
	## [br]
	## @api private
	const _COMPACT_LIMIT: int = 16

	## 一次批量查找的最大比较次数。
	## [br]
	## @api private
	const _BLOCK_SIZE: int = 256


	# --- 私有变量 ---

	## 按同一全局下标取回已完成的投影节点或分帧结果。
	## [br]
	## @api private
	var _outputs: Array = []

	## 原始容器的强引用，按首次出现顺序分块。
	## [br]
	## @api private
	var _blocks: Array[Array] = []


	# --- 私有/辅助方法 ---

	## 每个不同的源身份只登记一次。
	## [br]
	## @api private
	func _add(source: Variant, output: Variant) -> void:
		if _outputs.size() % _BLOCK_SIZE == 0:
			_blocks.append([])
		_blocks[-1].append(source)
		_outputs.append(output)


	## 限制在本块的有效后缀和剩余帧预算内。
	## [br]
	## @api private
	func _block_count(position: int, available: int) -> int:
		return mini(
			available,
			mini(
				_BLOCK_SIZE - position % _BLOCK_SIZE,
				_outputs.size() - position
			)
		)


	## 整块批量查找，小桶和被预算切开的区间直接比较，避免为切片分配数组。
	## [br]
	## @api private
	func _find_block(
		source: Variant,
		position: int,
		count: int
	) -> int:
		@warning_ignore("integer_division")
		var block: Array = _blocks[position / _BLOCK_SIZE]
		var start: int = position % _BLOCK_SIZE
		var end: int = mini(
			start + count,
			block.size()
		)
		if (
			start == 0
			and end == block.size()
			and end >= _COMPACT_LIMIT
		):
			var found: int = block.find_custom(is_same.bind(source))
			return position + found if found >= 0 else -1
		for offset: int in range(start, end):
			if is_same(
				block[offset],
				source
			):
				return position + offset - start
		return -1


## 同次投影的值和真实容器共享关系，仅供交付前比较。对外只交付 value。
## [br]
## @api framework_internal
class SnapshotProjection:
	extends RefCounted


	# --- 公共变量 ---

	## 保留本次投影的结果或失败标记。
	## [br]
	## @api framework_internal
	## [br]
	## @schema value: Projected dictionary, nested collection or failure marker.
	var value: Variant


	# --- 私有变量 ---

	## 项目真实容器的子节点，分量字典不分配节点。
	## [br]
	## @api private
	var _children: Dictionary


	# --- Godot 生命周期方法 ---

	## 保存由同一遍投影得到的值和直接下级的容器关系。
	## [br]
	## @api framework_internal
	## [br]
	## @param projected: 此节点的值或失败标记。
	## [br]
	## @schema projected: Projected JSON value or failure marker.
	## [br]
	## @param children: 真实下级容器的节点映射。
	## [br]
	## @schema children: Projected keys or array indices mapped to SnapshotProjection nodes.
	func _init(projected: Variant = null, children: Dictionary = {}) -> void:
		value = projected
		_children = children


	# --- 框架内部方法 ---

	## 仅比较真实容器之间的边。值投影在对应位置等价于一个独立的叶节点。
	## [br]
	## @api framework_internal
	## [br]
	## @param other: 同一交付范围内的另一次投影。
	## [br]
	## @return 值与共享关系都一致时返回 true。
	func matches(other: SnapshotProjection) -> bool:
		if not value is Dictionary or not other.value is Dictionary:
			return false
		return value == other.value and _same_links(
			other,
			{},
			{}
		)


	# --- 私有/辅助方法 ---

	## 以节点实例为键做双向映射，既检查拆分也检查合并，重复父节点只展开一次。
	## [br]
	## @api private
	func _same_links(
		other: SnapshotProjection,
		forward: Dictionary,
		reverse: Dictionary
	) -> bool:
		if forward.has(self):
			return forward[self] == other
		if reverse.has(other):
			return false
		forward[self] = other
		reverse[other] = self
		for key: Variant in _children:
			var child: SnapshotProjection = _children[key]
			var target: SnapshotProjection = other._children.get(key)
			if target == null:
				target = SnapshotProjection.new()
			if not child._same_links(
				target,
				forward,
				reverse
			):
				return false
		for key: Variant in other._children:
			if not _children.has(key):
				var target: SnapshotProjection = other._children[key]
				if not SnapshotProjection.new()._same_links(
					target,
					forward,
					reverse
				):
					return false
		return true


## 跨让帧保留累计工作量。一步为访问一个投影节点或比较一次同桶身份。
## [br]
## @api framework_internal
class SnapshotWork extends RefCounted:


	# --- 公共变量 ---

	## 首个终止原因。
	## [br]
	## @api framework_internal
	var failure: StringName = &""

	## 实际执行的同桶身份比较次数。
	## [br]
	## @api framework_internal
	var comparisons: int = 0

	## 整个请求累计使用的步数。
	## [br]
	## @api framework_internal
	var spent: int = 0

	## 恢复后读取任何源数据前调用的检查。
	## [br]
	## @api framework_internal
	var guard: Callable

	## 由调用方提供的下一帧信号。
	## [br]
	## @api framework_internal
	var frame: Signal

	## 每帧最多处理的步数。
	## [br]
	## @api framework_internal
	var steps: int


	# --- 私有变量 ---

	## 整个请求的步数上限。
	## [br]
	## @api private
	var _total: int

	## 每帧时间目标。零表示只按步数。
	## [br]
	## @api private
	var _slice_usec: int

	## 当前帧开始计量的时点。
	## [br]
	## @api private
	var _frame_start: int

	## 本帧剩余工作量。
	## [br]
	## @api private
	var _remaining: int


	# --- Godot 生命周期方法 ---

	## 初始化帧额度和整次额度。
	## [br]
	## @api framework_internal
	## [br]
	## @param next_frame: 下一帧。
	## [br]
	## @param per_frame: 每帧步数。
	## [br]
	## @param total: 总步数。
	## [br]
	## @param slice_usec: 协作式时间目标，微秒。
	func _init(
		next_frame: Signal,
		per_frame: int,
		total: int = 9223372036854775807,
		slice_usec: int = 0
	) -> void:
		frame = next_frame
		steps = per_frame
		_total = total
		_slice_usec = slice_usec
		reset_frame()


	# --- 框架内部方法 ---

	## 仅在实际换帧后重置帧额度。
	## [br]
	## @api framework_internal
	func reset_frame() -> void:
		_remaining = steps
		_frame_start = Time.get_ticks_usec()


	## 扣除实际比较次数，命中时不计算桶中未遍历的后缀。
	## [br]
	## @api framework_internal
	## [br]
	## @param count: 实际比较次数。
	func compared(count: int) -> void:
		comparisons += count
		spent += count
		_remaining -= count


	## 按实际消耗计费，先检查总量，避免超限后还多等一帧。
	## [br]
	## @api framework_internal
	## [br]
	## @return 可用于下一批的步数，零表示终止。
	func available() -> int:
		if spent >= _total:
			failure = &"work_limit_exceeded"
			return 0
		var expired: bool = _slice_usec > 0 and Time.get_ticks_usec() - _frame_start >= _slice_usec
		if _remaining == 0 or expired:
			await frame
			reset_frame()
			if not guard.is_null() and not guard.call():
				failure = &"source_changed"
				return 0
		return mini(
			_remaining,
			_total - spent
		)


	## 所有递归分支共用一个预算。
	## [br]
	## @api framework_internal
	## [br]
	## @return 取得本节点额度时返回 true。
	func consume_node() -> bool:
		if await available() <= 0:
			return false
		spent += 1
		_remaining -= 1
		return true
