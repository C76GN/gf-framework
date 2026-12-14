## GFObjectPropertyTools: Godot Object 属性访问辅助。
##
## 集中处理属性列表查询、属性路径读写、可写性判断和基础类型校验。
## 它不负责属性绑定、自动派发、表达式执行或业务字段解释。
## [br]
## @api public
## [br]
## @category runtime_service
## [br]
## @since 3.17.0
## [br]
## @layer kernel/core
class_name GFObjectPropertyTools
extends RefCounted


# --- 常量 ---

## 安全读取 Godot 属性描述及转换属性名时使用的 Variant 辅助脚本。
## [br]
## @api private
const _GF_VARIANT_ACCESS_SCRIPT = preload("res://addons/gf/kernel/core/gf_variant_access.gd")


# --- 公共方法 ---

## 获取对象属性信息列表。
## [br]
## @api public
## [br]
## @param object: 目标对象。
## [br]
## @param usage_filter: 属性 usage 过滤掩码；小于 0 时不过滤。
## [br]
## @return 属性信息字典列表副本。
## [br]
## @schema return: Array of Godot property info Dictionary values.
static func get_property_infos(object: Object, usage_filter: int = -1) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	if not is_instance_valid(object):
		return result

	for property_info: Dictionary in object.get_property_list():
		if not _is_concrete_property_info(property_info):
			continue
		if (
			usage_filter >= 0
			and (
				_GF_VARIANT_ACCESS_SCRIPT.get_option_int(
					property_info,
					"usage",
					0
				) & usage_filter
			) == 0
		):
			continue
		result.append(property_info.duplicate(true))
	return result


## 获取对象属性信息映射。
## [br]
## @api public
## [br]
## @param object: 目标对象。
## [br]
## @param usage_filter: 属性 usage 过滤掩码；小于 0 时不过滤。
## [br]
## @return 以属性名为键的属性信息字典。
## [br]
## @schema return: Dictionary[StringName, Dictionary]
static func get_property_info_map(object: Object, usage_filter: int = -1) -> Dictionary:
	var result: Dictionary = {}
	for property_info: Dictionary in get_property_infos(object, usage_filter):
		var property_name: StringName = _GF_VARIANT_ACCESS_SCRIPT.get_option_string_name(
			property_info,
			"name",
			&""
		)
		if property_name != &"":
			result[property_name] = property_info
	return result


## 获取对象属性名列表。
## [br]
## @api public
## [br]
## @param object: 目标对象。
## [br]
## @param usage_filter: 属性 usage 过滤掩码；小于 0 时不过滤。
## [br]
## @return 属性名列表。
static func get_property_names(object: Object, usage_filter: int = -1) -> PackedStringArray:
	var result: PackedStringArray = PackedStringArray()
	for property_info: Dictionary in get_property_infos(object, usage_filter):
		var property_name: String = _GF_VARIANT_ACCESS_SCRIPT.get_option_string(
			property_info,
			"name",
			""
		)
		if not property_name.is_empty():
			var _append_result_81: Variant = result.append(property_name)
	return result


## 获取单个属性信息。
## [br]
## @api public
## [br]
## @param object: 目标对象。
## [br]
## @param property_name: 属性名。
## [br]
## @return 属性信息字典副本；不存在时返回空字典。
## [br]
## @schema return: Godot property info dictionary.
static func get_property_info(object: Object, property_name: StringName) -> Dictionary:
	if property_name == &"" or not is_instance_valid(object):
		return {}
	for property_info: Dictionary in get_property_infos(object):
		if _GF_VARIANT_ACCESS_SCRIPT.get_option_string_name(
			property_info,
			"name",
			&""
		) == property_name:
			return property_info.duplicate(true)
	return {}


## 检查对象是否声明了指定属性。
## [br]
## @api public
## [br]
## @param object: 目标对象。
## [br]
## @param property_name: 属性名。
## [br]
## @return 属性存在时返回 true。
static func has_property(object: Object, property_name: StringName) -> bool:
	return not get_property_info(object, property_name).is_empty()


## 检查对象是否声明了属性路径的根属性。
## [br]
## @api public
## [br]
## @param object: 目标对象。
## [br]
## @param property_path: 属性路径。
## [br]
## @return 根属性存在时返回 true。
static func has_property_path(object: Object, property_path: NodePath) -> bool:
	return has_property(
		object,
		get_root_property_name(property_path)
	)


## 判断属性信息是否可写。
## [br]
## @api public
## [br]
## @param property_info: Godot 属性信息字典。
## [br]
## @schema property_info: Godot property info dictionary.
## [br]
## @return 未标记为只读时返回 true。
static func is_property_writable(property_info: Dictionary) -> bool:
	if property_info.is_empty():
		return false
	var usage: int = _GF_VARIANT_ACCESS_SCRIPT.get_option_int(
		property_info,
		"usage",
		0
	)
	return (usage & PROPERTY_USAGE_READ_ONLY) == 0


## 检查对象属性路径是否可写。
## [br]
## @api public
## [br]
## @param object: 目标对象。
## [br]
## @param property_path: 属性路径。
## [br]
## @return 根属性存在且未标记为只读时返回 true。
static func can_write_property(object: Object, property_path: NodePath) -> bool:
	return is_property_writable(
		get_property_info(
			object,
			get_root_property_name(property_path)
		)
	)


## 读取对象属性路径。
## [br]
## @api public
## [br]
## @param object: 目标对象。
## [br]
## @param property_path: 属性路径。
## [br]
## @param default_value: 对象、路径或根属性无效时返回的默认值。
## [br]
## @schema default_value: Variant fallback returned unchanged when the property cannot be read.
## [br]
## @return 属性值或默认值。
## [br]
## @schema return: Variant property value or the supplied default value.
static func read_property(
	object: Object,
	property_path: NodePath,
	default_value: Variant = null
) -> Variant:
	if not is_instance_valid(object) or property_path.is_empty():
		return default_value
	if not has_property_path(object, property_path):
		return default_value
	if not _property_path_can_resolve(object, property_path):
		return default_value
	return object.get_indexed(property_path)


## 写入对象属性路径。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @param object: 目标对象。
## [br]
## @param property_path: 属性路径。
## [br]
## @param value: 请求写入的值。
## [br]
## @param options: 可选项，支持 check_writable、check_type、coerce_value。
## [br]
## @schema value: Variant value requested for assignment.
## [br]
## @schema options: Dictionary with optional bool keys check_writable, check_type, and coerce_value.
## [br]
## @return 写入结果字典，包含 ok、error、property_name、old_value 与 new_value。
## [br]
## @schema return: Dictionary { ok: bool, error: String, property_name: StringName, old_value: Variant, new_value: Variant }.
static func write_property(
	object: Object,
	property_path: NodePath,
	value: Variant,
	options: Dictionary = {}
) -> Dictionary:
	var preparation: Dictionary = prepare_property_write(
		object,
		property_path,
		value,
		options
	)
	if not _GF_VARIANT_ACCESS_SCRIPT.get_option_bool(preparation, "ok"):
		return preparation

	var root_property: StringName = _GF_VARIANT_ACCESS_SCRIPT.get_option_string_name(
		preparation,
		"property_name",
		get_root_property_name(property_path)
	)
	var old_value: Variant = _GF_VARIANT_ACCESS_SCRIPT.get_option_value(preparation, "old_value")
	var value_to_write: Variant = _GF_VARIANT_ACCESS_SCRIPT.get_option_value(preparation, "new_value")
	return apply_prepared_write(
		object,
		root_property,
		property_path,
		old_value,
		value_to_write
	)


## 按精确 StringName 写入对象的直接属性，不把 `/` 或 `:` 解释为 NodePath 分隔符。
## 写入后会读取属性并验证请求值确实落地；动态 `_set()` 拒绝或静默忽略时返回失败。
## [br]
## @api public
## [br]
## @since 10.0.0
## [br]
## @param object: 目标对象。
## [br]
## @param property_name: 精确直接属性名。
## [br]
## @param value: 请求写入的值。
## [br]
## @schema value: Variant value requested for direct property assignment.
## [br]
## @param options: 与 write_property() 相同的校验和转换选项。
## [br]
## @schema options: Dictionary with optional bool keys check_writable, check_type, and coerce_value.
## [br]
## @return 写入结果字典。
## [br]
## @schema return: Dictionary { ok: bool, error: String, property_name: StringName, old_value: Variant, new_value: Variant }.
static func write_direct_property(
	object: Object,
	property_name: StringName,
	value: Variant,
	options: Dictionary = {}
) -> Dictionary:
	var preparation: Dictionary = prepare_direct_property_write(
		object,
		property_name,
		value,
		options
	)
	if not _GF_VARIANT_ACCESS_SCRIPT.get_option_bool(preparation, "ok"):
		return preparation

	var old_value: Variant = _GF_VARIANT_ACCESS_SCRIPT.get_option_value(preparation, "old_value")
	var value_to_write: Variant = _GF_VARIANT_ACCESS_SCRIPT.get_option_value(preparation, "new_value")
	return apply_prepared_write(
		object,
		property_name,
		NodePath(""),
		old_value,
		value_to_write
	)


## 检查值是否可写入指定 Variant 类型。
## [br]
## @api public
## [br]
## @param value: 输入值。
## [br]
## @schema value: Variant value to compare against the requested Variant.Type.
## [br]
## @param property_type: Variant.Type 常量。
## [br]
## @return 类型兼容时返回 true。
static func value_matches_property_type(value: Variant, property_type: int) -> bool:
	if value == null or property_type == TYPE_NIL:
		return true
	match property_type:
		TYPE_BOOL:
			return typeof(value) == TYPE_BOOL
		TYPE_INT:
			return typeof(value) == TYPE_INT
		TYPE_FLOAT:
			return typeof(value) == TYPE_FLOAT or typeof(value) == TYPE_INT
		TYPE_STRING:
			return typeof(value) == TYPE_STRING or typeof(value) == TYPE_STRING_NAME
		TYPE_STRING_NAME:
			return typeof(value) == TYPE_STRING_NAME or typeof(value) == TYPE_STRING
		TYPE_VECTOR2:
			return value is Vector2
		TYPE_VECTOR2I:
			return value is Vector2i
		TYPE_RECT2:
			return value is Rect2
		TYPE_RECT2I:
			return value is Rect2i
		TYPE_VECTOR3:
			return value is Vector3
		TYPE_VECTOR3I:
			return value is Vector3i
		TYPE_TRANSFORM2D:
			return value is Transform2D
		TYPE_VECTOR4:
			return value is Vector4
		TYPE_VECTOR4I:
			return value is Vector4i
		TYPE_PLANE:
			return value is Plane
		TYPE_QUATERNION:
			return value is Quaternion
		TYPE_AABB:
			return value is AABB
		TYPE_BASIS:
			return value is Basis
		TYPE_TRANSFORM3D:
			return value is Transform3D
		TYPE_PROJECTION:
			return value is Projection
		TYPE_COLOR:
			return value is Color
		TYPE_NODE_PATH:
			return value is NodePath or typeof(value) == TYPE_STRING
		TYPE_DICTIONARY:
			return value is Dictionary
		TYPE_ARRAY:
			return value is Array
		TYPE_PACKED_BYTE_ARRAY:
			return value is PackedByteArray
		TYPE_PACKED_INT32_ARRAY:
			return value is PackedInt32Array
		TYPE_PACKED_INT64_ARRAY:
			return value is PackedInt64Array
		TYPE_PACKED_FLOAT32_ARRAY:
			return value is PackedFloat32Array
		TYPE_PACKED_FLOAT64_ARRAY:
			return value is PackedFloat64Array
		TYPE_PACKED_STRING_ARRAY:
			return value is PackedStringArray
		TYPE_PACKED_VECTOR2_ARRAY:
			return value is PackedVector2Array
		TYPE_PACKED_VECTOR3_ARRAY:
			return value is PackedVector3Array
		TYPE_PACKED_COLOR_ARRAY:
			return value is PackedColorArray
		TYPE_OBJECT:
			return value is Object
		_:
			return typeof(value) == property_type


## 将值转换为指定 Variant 类型的基础兼容形式。
## [br]
## @api public
## [br]
## @param value: 输入值。
## [br]
## @schema value: Variant value to coerce.
## [br]
## @param property_type: Variant.Type 常量。
## [br]
## @return 转换后的值；不支持转换时返回原值。
## [br]
## @schema return: Variant coerced value or original value.
static func coerce_property_value(value: Variant, property_type: int) -> Variant:
	match property_type:
		TYPE_FLOAT:
			return _GF_VARIANT_ACCESS_SCRIPT.to_float(value)
		TYPE_STRING:
			return _GF_VARIANT_ACCESS_SCRIPT.to_text(value)
		TYPE_STRING_NAME:
			return _GF_VARIANT_ACCESS_SCRIPT.to_string_name(value)
		TYPE_NODE_PATH:
			if (
				value is String
				or value is StringName
				or value is NodePath
			):
				return NodePath(_GF_VARIANT_ACCESS_SCRIPT.to_text(value))
			return value
		_:
			return value


## 将对象声明的属性导出为 Dictionary。
## [br]
## @api public
## [br]
## @since 6.0.0
## [br]
## @param object: 目标对象。
## [br]
## @param options: 可选项，支持 usage_filter、include_properties、exclude_properties、include_null、copy_values、duplicate_resources、sort_keys。
## [br]
## @schema options: Dictionary with optional keys usage_filter: int, include_properties: Array[String] or PackedStringArray, exclude_properties: Array[String] or PackedStringArray, include_null: bool, copy_values: bool, duplicate_resources: bool, sort_keys: bool.
## [br]
## @return 以属性名 String 为键的属性值字典。
## [br]
## @schema return: Dictionary[String, Variant] containing direct declared object properties.
static func object_to_dictionary(object: Object, options: Dictionary = {}) -> Dictionary:
	var result: Dictionary = {}
	if not is_instance_valid(object):
		return result

	var usage_filter: int = _GF_VARIANT_ACCESS_SCRIPT.get_option_int(
		options,
		"usage_filter",
		PROPERTY_USAGE_STORAGE
	)
	var include_filter: Dictionary = _make_property_name_filter(_GF_VARIANT_ACCESS_SCRIPT.get_option_value(options, "include_properties"))
	var exclude_filter: Dictionary = _make_property_name_filter(_GF_VARIANT_ACCESS_SCRIPT.get_option_value(options, "exclude_properties"))
	var include_null: bool = _GF_VARIANT_ACCESS_SCRIPT.get_option_bool(
		options,
		"include_null",
		true
	)
	var copy_values: bool = _GF_VARIANT_ACCESS_SCRIPT.get_option_bool(
		options,
		"copy_values",
		true
	)
	var duplicate_resources: bool = _GF_VARIANT_ACCESS_SCRIPT.get_option_bool(
		options,
		"duplicate_resources",
		false
	)
	var sort_keys: bool = _GF_VARIANT_ACCESS_SCRIPT.get_option_bool(
		options,
		"sort_keys",
		true
	)
	var property_names: PackedStringArray = PackedStringArray()
	var property_values: Dictionary = {}

	for property_info: Dictionary in get_property_infos(object, usage_filter):
		var property_name: StringName = _GF_VARIANT_ACCESS_SCRIPT.get_option_string_name(
			property_info,
			"name",
			&""
		)
		if not _should_snapshot_property(
			property_name,
			include_filter,
			exclude_filter
		):
			continue
		var property_value: Variant = object.get(property_name)
		if property_value == null and not include_null:
			continue
		if copy_values:
			property_value = _GF_VARIANT_ACCESS_SCRIPT.duplicate_graph(
				property_value,
				true,
				duplicate_resources
			)
		var property_key: String = String(property_name)
		var _append_result_264: bool = property_names.append(property_key)
		property_values[property_key] = property_value

	if sort_keys:
		property_names.sort()
	for property_key: String in property_names:
		result[property_key] = property_values[property_key]
	return result


## 将 Dictionary 字段批量写回对象属性。
## [br]
## @api public
## [br]
## @since 6.0.0
## [br]
## @param object: 目标对象。
## [br]
## @param values: 以属性名为键的字段字典。
## [br]
## @param options: 可选项，支持 check_writable、check_type、coerce_value、ignore_unknown_properties、copy_values、duplicate_resources。
## [br]
## @schema values: Dictionary[String or StringName, Variant] containing direct property assignments.
## [br]
## @schema options: Dictionary with optional bool keys check_writable, check_type, coerce_value, ignore_unknown_properties, copy_values, and duplicate_resources.
## [br]
## @return 写入报告，包含 ok、applied_count、skipped_count 与 issues。
## [br]
## @schema return: Dictionary { ok: bool, applied_count: int, skipped_count: int, issues: Array[Dictionary] }.
static func apply_dictionary(
	object: Object,
	values: Dictionary,
	options: Dictionary = {}
) -> Dictionary:
	var issues: Array[Dictionary] = []
	var report: Dictionary = {
		"ok": true,
		"applied_count": 0,
		"skipped_count": 0,
		"issues": issues,
	}
	if not is_instance_valid(object):
		_append_apply_issue(
			issues,
			&"",
			"invalid_object",
			"Object is null."
		)
		report["ok"] = false
		report["skipped_count"] = values.size()
		return report

	var ignore_unknown: bool = _GF_VARIANT_ACCESS_SCRIPT.get_option_bool(
		options,
		"ignore_unknown_properties",
		false
	)
	var copy_values: bool = _GF_VARIANT_ACCESS_SCRIPT.get_option_bool(
		options,
		"copy_values",
		true
	)
	var duplicate_resources: bool = _GF_VARIANT_ACCESS_SCRIPT.get_option_bool(
		options,
		"duplicate_resources",
		false
	)
	var write_options: Dictionary = {
		"check_writable": _GF_VARIANT_ACCESS_SCRIPT.get_option_bool(
			options,
			"check_writable",
			true
		),
		"check_type": _GF_VARIANT_ACCESS_SCRIPT.get_option_bool(
			options,
			"check_type",
			true
		),
		"coerce_value": _GF_VARIANT_ACCESS_SCRIPT.get_option_bool(
			options,
			"coerce_value",
			true
		),
	}

	for key: Variant in values.keys():
		var property_name: StringName = _GF_VARIANT_ACCESS_SCRIPT.to_string_name(key)
		if property_name == &"":
			_append_apply_issue(
				issues,
				property_name,
				"invalid_property",
				"Property name is empty."
			)
			report["skipped_count"] += 1
			continue
		if not has_property(object, property_name):
			if not ignore_unknown:
				_append_apply_issue(
					issues,
					property_name,
					"unknown_property",
					"Missing property: %s" % String(property_name)
				)
			report["skipped_count"] += 1
			continue

		var value_to_write: Variant = values[key]
		if copy_values:
			value_to_write = _GF_VARIANT_ACCESS_SCRIPT.duplicate_graph(
				value_to_write,
				true,
				duplicate_resources
			)
		var write_result: Dictionary = write_direct_property(
			object,
			property_name,
			value_to_write,
			write_options
		)
		if _GF_VARIANT_ACCESS_SCRIPT.get_option_bool(
			write_result,
			"ok",
			false
		):
			report["applied_count"] += 1
		else:
			_append_apply_issue(
				issues,
				property_name,
				"write_failed",
				_GF_VARIANT_ACCESS_SCRIPT.get_option_string(
					write_result,
					"error",
					"Write failed."
				)
			)
			report["skipped_count"] += 1

	report["ok"] = issues.is_empty()
	return report


## 获取属性路径的根属性名。
## [br]
## @api public
## [br]
## @param property_path: 属性路径。
## [br]
## @return 根属性名；无效路径返回空 StringName。
static func get_root_property_name(property_path: NodePath) -> StringName:
	if property_path.is_empty():
		return &""
	if property_path.get_name_count() > 0:
		return StringName(property_path.get_name(0))
	if property_path.get_subname_count() > 0:
		return StringName(property_path.get_subname(0))
	return StringName(String(property_path))


# --- 框架内部方法 ---

## 收集索引属性逐层写回所需的父值。授权前完成所有读取，引用类型保留原身份。
## [br]
## @api framework_internal
## [br]
## @since unreleased
## [br]
## @param object: 已通过属性预检的目标。
## [br]
## @param components: 从根属性到叶属性的选择器分段，直接属性只有一段。
## [br]
## @param expected: 预检得到的叶属性值。
## [br]
## @schema expected: Variant，保留预检值的原类型，可为空。
## [br]
## @return 路径失效或索引值变化时返回空数组。
## [br]
## @schema return: Array[Dictionary]，每段包含 owner 和 key。仅限当前同步写入使用。
static func capture_write_path(
	object: Object,
	components: PackedStringArray,
	expected: Variant
) -> Array[Dictionary]:
	var steps: Array[Dictionary] = []
	var owner: Variant = object
	for component: String in components:
		var key: StringName = StringName(component)
		if owner is Dictionary:
			var properties: Dictionary = owner
			if properties.is_read_only():
				return []
		steps.append({ "owner": owner, "key": key })
		if components.size() == 1:
			return steps
		var child: Dictionary = _get_supported_subproperty_value(owner, key)
		if not child.ok:
			return []
		owner = child.value
	if not _GF_VARIANT_ACCESS_SCRIPT.values_equal(owner, expected):
		return []
	return steps


## 应用预检值。提供写回路径后，直接沿已捕获的父值逆序写回，避免 set_indexed 再次读取根属性。
## [br]
## @api framework_internal
## [br]
## @since unreleased
## [br]
## @param object: 已验证的目标。
## [br]
## @param root_property: 属性名称。
## [br]
## @param property_path: 索引路径，直接属性使用空路径。
## [br]
## @param old_value: 预检读取的原值。
## [br]
## @schema old_value: Variant，待写入属性的原始值，允许为空。
## [br]
## @param value_to_write: 预检已转换的新值。
## [br]
## @schema value_to_write: Variant，已按目标属性类型转换的值。
## [br]
## @param steps: 可选的已捕获路径。不提供时使用普通写入逻辑。
## [br]
## @schema steps: Array[Dictionary]，由 capture_write_path 返回，包含 owner 和 key。
## [br]
## @return 既有属性写入报告。
## [br]
## @schema return: Dictionary，包含 ok、error、property_name、old_value 和 new_value。
static func apply_prepared_write(
	object: Object,
	root_property: StringName,
	property_path: NodePath,
	old_value: Variant,
	value_to_write: Variant,
	steps: Array[Dictionary] = []
) -> Dictionary:
	if not steps.is_empty():
		var updated: Variant = value_to_write
		for index: int in range(
			steps.size() - 1,
			-1,
			-1
		):
			var owner: Variant = steps[index].owner
			var key: StringName = steps[index].key
			if owner is Object:
				if not is_instance_valid(owner):
					return _make_write_result(
						false,
						"Property owner released during write.",
						root_property,
						old_value
					)
				var target: Object = owner
				target.set(key, updated)
			else:
				owner[key] = updated
			updated = owner
	elif property_path.is_empty():
		object.set(root_property, value_to_write)
	else:
		object.set_indexed(property_path, value_to_write)
	if not is_instance_valid(object):
		return _make_write_result(
			false,
			"Target released during property write",
			root_property,
			old_value,
			null
		)
	var applied_value: Variant = object.get(root_property) if property_path.is_empty() else object.get_indexed(property_path)
	if not _GF_VARIANT_ACCESS_SCRIPT.values_equal(applied_value, value_to_write):
		return _make_write_result(
			false,
			"Property write was rejected: %s" % String(root_property),
			root_property,
			old_value,
			applied_value
		)
	return _make_write_result(
		true,
		"",
		root_property,
		old_value,
		applied_value
	)


## 零写入验证对象属性路径，并计算真实写入会使用的规范化值。
##
## 该方法与 write_property() 共享路径、可写性、类型和转换规则，但不会调用
## Object.set_indexed()。事务或批处理可先准备全部条目，再决定是否开始写入。
## [br]
## @api framework_internal
## [br]
## @since 10.0.0
## [br]
## @param object: 目标对象。
## [br]
## @param property_path: 属性路径。
## [br]
## @param value: 请求写入的值。
## [br]
## @param options: 可选项，支持 check_writable、check_type、coerce_value。
## [br]
## @schema value: Variant value requested for assignment.
## [br]
## @schema options: Dictionary with optional bool keys check_writable, check_type, and coerce_value.
## [br]
## @return: 准备结果字典，包含 ok、error、property_name、old_value 与规范化 new_value。
## [br]
## @schema return: Dictionary { ok: bool, error: String, property_name: StringName, old_value: Variant, new_value: Variant }.
static func prepare_property_write(
	object: Object,
	property_path: NodePath,
	value: Variant,
	options: Dictionary = {}
) -> Dictionary:
	if not is_instance_valid(object):
		return _make_write_result(false, "Object is null.")
	if property_path.is_empty():
		return _make_write_result(false, "Property path is empty.")

	var root_property: StringName = get_root_property_name(property_path)
	var property_info: Dictionary = get_property_info(object, root_property)
	if property_info.is_empty():
		return _make_write_result(
			false,
			"Missing property: %s" % String(root_property),
			root_property
		)
	if (
		_GF_VARIANT_ACCESS_SCRIPT.get_option_bool(
			options,
			"check_writable",
			true
		)
		and not is_property_writable(property_info)
	):
		return _make_write_result(
			false,
			"Property is not writable: %s" % String(root_property),
			root_property
		)
	if not _property_path_can_resolve(object, property_path):
		return _make_write_result(
			false,
			"Property path cannot be resolved: %s" % String(property_path),
			root_property
		)

	var old_value: Variant = object.get_indexed(property_path)
	var property_type: int = _get_effective_property_type(
		property_path,
		property_info,
		old_value
	)
	if (
		_GF_VARIANT_ACCESS_SCRIPT.get_option_bool(
			options,
			"check_type",
			true
		)
		and not value_matches_property_type(value, property_type)
	):
		return _make_write_result(
			false,
			"Property type mismatch: %s" % String(root_property),
			root_property,
			old_value
		)
	var value_to_write: Variant = value
	if _GF_VARIANT_ACCESS_SCRIPT.get_option_bool(
		options,
		"coerce_value",
		true
	):
		value_to_write = coerce_property_value(value, property_type)
	return _make_write_result(
		true,
		"",
		root_property,
		old_value,
		value_to_write
	)


## 零写入验证对象的精确直接属性，并计算真实写入会使用的规范化值。
##
## 属性名不会被解释为 NodePath；包含 `/` 或 `:` 的动态属性名会保持原样。
## [br]
## @api framework_internal
## [br]
## @since 10.0.0
## [br]
## @param object: 目标对象。
## [br]
## @param property_name: 精确直接属性名。
## [br]
## @param value: 请求写入的值。
## [br]
## @schema value: Variant value requested for direct property assignment.
## [br]
## @param options: 与 write_direct_property() 相同的校验和转换选项。
## [br]
## @schema options: Dictionary with optional bool keys check_writable, check_type, and coerce_value.
## [br]
## @return: 准备结果字典。
## [br]
## @schema return: Dictionary { ok: bool, error: String, property_name: StringName, old_value: Variant, new_value: Variant }.
static func prepare_direct_property_write(
	object: Object,
	property_name: StringName,
	value: Variant,
	options: Dictionary = {}
) -> Dictionary:
	if not is_instance_valid(object):
		return _make_write_result(false, "Object is null.")
	if property_name == &"":
		return _make_write_result(false, "Property name is empty.")

	var property_info: Dictionary = get_property_info(object, property_name)
	if property_info.is_empty():
		return _make_write_result(
			false,
			"Missing property: %s" % String(property_name),
			property_name
		)
	if (
		_GF_VARIANT_ACCESS_SCRIPT.get_option_bool(
			options,
			"check_writable",
			true
		)
		and not is_property_writable(property_info)
	):
		return _make_write_result(
			false,
			"Property is not writable: %s" % String(property_name),
			property_name
		)

	var old_value: Variant = object.get(property_name)
	var property_type: int = _GF_VARIANT_ACCESS_SCRIPT.get_option_int(
		property_info,
		"type",
		TYPE_NIL
	)
	if (
		_GF_VARIANT_ACCESS_SCRIPT.get_option_bool(
			options,
			"check_type",
			true
		)
		and not value_matches_property_type(value, property_type)
	):
		return _make_write_result(
			false,
			"Property type mismatch: %s" % String(property_name),
			property_name,
			old_value
		)
	var value_to_write: Variant = value
	if _GF_VARIANT_ACCESS_SCRIPT.get_option_bool(
		options,
		"coerce_value",
		true
	):
		value_to_write = coerce_property_value(value, property_type)
	return _make_write_result(
		true,
		"",
		property_name,
		old_value,
		value_to_write
	)


# --- 私有/辅助方法 ---

## 仅接受具有非空名称且未标记为 group、subgroup 或 category 的属性描述。
## [br]
## @api private
static func _is_concrete_property_info(property_info: Dictionary) -> bool:
	var property_name: StringName = _GF_VARIANT_ACCESS_SCRIPT.get_option_string_name(
		property_info,
		"name",
		&""
	)
	if property_name == &"":
		return false
	var usage: int = _GF_VARIANT_ACCESS_SCRIPT.get_option_int(
		property_info,
		"usage",
		0
	)
	return (
		(usage & PROPERTY_USAGE_GROUP) == 0
		and (usage & PROPERTY_USAGE_SUBGROUP) == 0
		and (usage & PROPERTY_USAGE_CATEGORY) == 0
	)


## 直接属性使用属性描述中的类型；嵌套路径优先使用当前值的实际类型。
## [br]
## @api private
static func _get_effective_property_type(
	property_path: NodePath,
	property_info: Dictionary,
	current_value: Variant
) -> int:
	if _is_direct_property_path(property_path):
		return _GF_VARIANT_ACCESS_SCRIPT.get_option_int(
			property_info,
			"type",
			TYPE_NIL
		)
	if current_value != null:
		return typeof(current_value)
	return TYPE_NIL


## 判断路径是否至多包含一个属性名且没有 subname。
## [br]
## @api private
static func _is_direct_property_path(property_path: NodePath) -> bool:
	return property_path.get_name_count() <= 1 and property_path.get_subname_count() == 0


## 检查根属性存在，并逐段确认当前支持的嵌套子属性可读取。
## [br]
## @api private
static func _property_path_can_resolve(object: Object, property_path: NodePath) -> bool:
	if not is_instance_valid(object) or property_path.is_empty():
		return false
	var root_property: StringName = get_root_property_name(property_path)
	if root_property == &"" or not has_property(object, root_property):
		return false
	if _is_direct_property_path(property_path):
		return true
	if property_path.get_name_count() > 1:
		return false

	var current_value: Variant = object.get(root_property)
	var subname_start: int = 0
	if property_path.get_name_count() == 0 and property_path.get_subname_count() > 0:
		subname_start = 1
	for subname_index: int in range(
		subname_start,
		property_path.get_subname_count()
	):
		var subname: StringName = StringName(property_path.get_subname(subname_index))
		var subvalue: Dictionary = _get_supported_subproperty_value(current_value, subname)
		if not _GF_VARIANT_ACCESS_SCRIPT.get_option_bool(
			subvalue,
			"ok",
			false
		):
			return false
		current_value = _GF_VARIANT_ACCESS_SCRIPT.get_option_value(subvalue, "value")
	return true


## 读取 Object、Dictionary 或受支持数学类型的直接子属性，结果以 ok/value 字段表示。
## [br]
## @api private
static func _get_supported_subproperty_value(value: Variant, subname: StringName) -> Dictionary:
	if subname == &"":
		return { "ok": false }
	if value is Object:
		var object_value: Object = value
		if not is_instance_valid(object_value) or not has_property(object_value, subname):
			return { "ok": false }
		return { "ok": true, "value": object_value.get(subname) }
	if value is Dictionary:
		var dictionary_value: Dictionary = value
		if dictionary_value.has(subname):
			return { "ok": true, "value": dictionary_value[subname] }
		var string_key: String = String(subname)
		if dictionary_value.has(string_key):
			return { "ok": true, "value": dictionary_value[string_key] }
		return { "ok": false }

	match typeof(value):
		TYPE_VECTOR2:
			var vector2_value: Vector2 = value
			match subname:
				&"x":
					return { "ok": true, "value": vector2_value.x }
				&"y":
					return { "ok": true, "value": vector2_value.y }
		TYPE_VECTOR2I:
			var vector2i_value: Vector2i = value
			match subname:
				&"x":
					return { "ok": true, "value": vector2i_value.x }
				&"y":
					return { "ok": true, "value": vector2i_value.y }
		TYPE_VECTOR3:
			var vector3_value: Vector3 = value
			match subname:
				&"x":
					return { "ok": true, "value": vector3_value.x }
				&"y":
					return { "ok": true, "value": vector3_value.y }
				&"z":
					return { "ok": true, "value": vector3_value.z }
		TYPE_VECTOR3I:
			var vector3i_value: Vector3i = value
			match subname:
				&"x":
					return { "ok": true, "value": vector3i_value.x }
				&"y":
					return { "ok": true, "value": vector3i_value.y }
				&"z":
					return { "ok": true, "value": vector3i_value.z }
		TYPE_VECTOR4:
			var vector4_value: Vector4 = value
			match subname:
				&"x":
					return { "ok": true, "value": vector4_value.x }
				&"y":
					return { "ok": true, "value": vector4_value.y }
				&"z":
					return { "ok": true, "value": vector4_value.z }
				&"w":
					return { "ok": true, "value": vector4_value.w }
		TYPE_VECTOR4I:
			var vector4i_value: Vector4i = value
			match subname:
				&"x":
					return { "ok": true, "value": vector4i_value.x }
				&"y":
					return { "ok": true, "value": vector4i_value.y }
				&"z":
					return { "ok": true, "value": vector4i_value.z }
				&"w":
					return { "ok": true, "value": vector4i_value.w }
		TYPE_COLOR:
			var color_value: Color = value
			match subname:
				&"r":
					return { "ok": true, "value": color_value.r }
				&"g":
					return { "ok": true, "value": color_value.g }
				&"b":
					return { "ok": true, "value": color_value.b }
				&"a":
					return { "ok": true, "value": color_value.a }
				&"h":
					return { "ok": true, "value": color_value.h }
				&"s":
					return { "ok": true, "value": color_value.s }
				&"v":
					return { "ok": true, "value": color_value.v }
				&"r8":
					return { "ok": true, "value": color_value.r8 }
				&"g8":
					return { "ok": true, "value": color_value.g8 }
				&"b8":
					return { "ok": true, "value": color_value.b8 }
				&"a8":
					return { "ok": true, "value": color_value.a8 }
				&"ok_hsl_h":
					return { "ok": true, "value": color_value.ok_hsl_h }
				&"ok_hsl_s":
					return { "ok": true, "value": color_value.ok_hsl_s }
				&"ok_hsl_l":
					return { "ok": true, "value": color_value.ok_hsl_l }
		TYPE_QUATERNION:
			var quaternion_value: Quaternion = value
			match subname:
				&"x":
					return { "ok": true, "value": quaternion_value.x }
				&"y":
					return { "ok": true, "value": quaternion_value.y }
				&"z":
					return { "ok": true, "value": quaternion_value.z }
				&"w":
					return { "ok": true, "value": quaternion_value.w }
		TYPE_PLANE:
			var plane_value: Plane = value
			match subname:
				&"normal":
					return { "ok": true, "value": plane_value.normal }
				&"x":
					return { "ok": true, "value": plane_value.x }
				&"y":
					return { "ok": true, "value": plane_value.y }
				&"z":
					return { "ok": true, "value": plane_value.z }
				&"d":
					return { "ok": true, "value": plane_value.d }
		TYPE_RECT2:
			var rect2_value: Rect2 = value
			match subname:
				&"position":
					return { "ok": true, "value": rect2_value.position }
				&"size":
					return { "ok": true, "value": rect2_value.size }
				&"end":
					return { "ok": true, "value": rect2_value.end }
		TYPE_RECT2I:
			var rect2i_value: Rect2i = value
			match subname:
				&"position":
					return { "ok": true, "value": rect2i_value.position }
				&"size":
					return { "ok": true, "value": rect2i_value.size }
				&"end":
					return { "ok": true, "value": rect2i_value.end }
		TYPE_AABB:
			var aabb_value: AABB = value
			match subname:
				&"position":
					return { "ok": true, "value": aabb_value.position }
				&"size":
					return { "ok": true, "value": aabb_value.size }
				&"end":
					return { "ok": true, "value": aabb_value.end }
		TYPE_TRANSFORM2D:
			var transform2d_value: Transform2D = value
			match subname:
				&"x":
					return { "ok": true, "value": transform2d_value.x }
				&"y":
					return { "ok": true, "value": transform2d_value.y }
				&"origin":
					return { "ok": true, "value": transform2d_value.origin }
		TYPE_BASIS:
			var basis_value: Basis = value
			match subname:
				&"x":
					return { "ok": true, "value": basis_value.x }
				&"y":
					return { "ok": true, "value": basis_value.y }
				&"z":
					return { "ok": true, "value": basis_value.z }
		TYPE_TRANSFORM3D:
			var transform3d_value: Transform3D = value
			match subname:
				&"basis":
					return { "ok": true, "value": transform3d_value.basis }
				&"origin":
					return { "ok": true, "value": transform3d_value.origin }
		TYPE_PROJECTION:
			var projection_value: Projection = value
			match subname:
				&"x":
					return { "ok": true, "value": projection_value.x }
				&"y":
					return { "ok": true, "value": projection_value.y }
				&"z":
					return { "ok": true, "value": projection_value.z }
				&"w":
					return { "ok": true, "value": projection_value.w }
		_:
			pass
	return { "ok": false }


## 将字符串、StringName、PackedStringArray 或 Array 转成按名称查找的集合。
## [br]
## @api private
static func _make_property_name_filter(value: Variant) -> Dictionary:
	var result: Dictionary = {}
	if value is PackedStringArray:
		var packed_names: PackedStringArray = value
		for property_name: String in packed_names:
			if not property_name.is_empty():
				result[StringName(property_name)] = true
	elif value is Array:
		var names: Array = value
		for item: Variant in names:
			var item_name: StringName = _GF_VARIANT_ACCESS_SCRIPT.to_string_name(item)
			if item_name != &"":
				result[item_name] = true
	elif value is String or value is StringName:
		var single_name: StringName = _GF_VARIANT_ACCESS_SCRIPT.to_string_name(value)
		if single_name != &"":
			result[single_name] = true
	return result


## 应用 include/exclude 集合判断属性名是否进入对象快照。
## [br]
## @api private
static func _should_snapshot_property(
	property_name: StringName,
	include_filter: Dictionary,
	exclude_filter: Dictionary
) -> bool:
	if property_name == &"":
		return false
	if not include_filter.is_empty() and not include_filter.has(property_name):
		return false
	if exclude_filter.has(property_name):
		return false
	return true


## 将属性名、问题类型与消息追加为一条应用结果问题。
## [br]
## @api private
static func _append_apply_issue(
	issues: Array[Dictionary],
	property_name: StringName,
	kind: String,
	message: String
) -> void:
	issues.append(
		{
			"property_name": property_name,
			"kind": kind,
			"message": message,
		}
	)


## 构造包含成功标志、错误文本、属性名及旧新值的统一写入结果。
## [br]
## @api private
static func _make_write_result(
	ok: bool,
	error_message: String = "",
	property_name: StringName = &"",
	old_value: Variant = null,
	new_value: Variant = null
) -> Dictionary:
	return {
		"ok": ok,
		"error": error_message,
		"property_name": property_name,
		"old_value": old_value,
		"new_value": new_value,
	}
