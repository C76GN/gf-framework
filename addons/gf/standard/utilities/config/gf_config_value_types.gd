@tool
## 编译入参与运行时规则共用的值类型、存储属性与身份查找规则。
## [br]
## @api framework_internal
extends RefCounted


## Resource.duplicate_deep 只能无参创建内嵌资源。逐层检查脚本构造函数的默认参数。
## [br]
## @api framework_internal
static func can_construct(script: Script) -> bool:
	while script != null:
		for method: Dictionary in script.get_script_method_list():
			if GFVariantData.get_option_string_name(method, "name") == &"_init":
				return GFVariantData.get_option_array(method, "args").size() <= GFVariantData.get_option_array(method, "default_args").size()
		script = script.get_base_script()
	return true


## 所有引用容器都要核对共享关系，包括可原地写入的 Packed 数组。
## [br]
## @api framework_internal
static func is_container(value: Variant) -> bool:
	return CandidateIndex.is_container(value)


## 采集、借用和重建资源属性时使用相同的字段集合和顺序。
## [br]
## @api framework_internal
static func stored_fields(resource: Resource) -> Array[StringName]:
	var result: Array[StringName] = []
	for property: Dictionary in resource.get_property_list():
		if not (GFVariantData.get_option_int(property, "usage") & PROPERTY_USAGE_STORAGE):
			continue
		var key: StringName = GFVariantData.get_option_string_name(property, "name")
		if resource is GDScript and key == &"script/source":
			continue
		# 持久化块只用于引擎存储。构建、取证与复制始终查看同一份有效声明。
		if resource is GFConfigRuleDeclaration and key == &"_parameter_values":
			result.append(&"metadata")
			key = &"parameters"
		result.append(key)
	return result


## 比较两个同类型叶节点。数值相等仍可能有不同的浮点符号，局部比较使用引擎表示，不写入清单。
## [br]
## @api framework_internal
static func same_leaf(left: Variant, right: Variant) -> bool:
	var kind: int = typeof(left)
	if kind != typeof(right):
		return false
	var geometric: bool = kind >= TYPE_VECTOR2 and kind <= TYPE_COLOR
	var packed_numeric: bool = kind >= TYPE_PACKED_FLOAT32_ARRAY and kind != TYPE_PACKED_STRING_ARRAY
	if (
		kind == TYPE_FLOAT
		or geometric
		or packed_numeric
	):
		return var_to_bytes(left) == var_to_bytes(right)
	return left == right if kind >= TYPE_PACKED_BYTE_ARRAY else is_same(left, right)


# --- 内部类 ---

## 复制、合成及声明取证共用的候选索引。每个条目的首项是原容器或原声明层序列。
## 分桶只影响查找成本，调用方仍用 is_same 逐一核对。指纹不进入清单。
## [br]
## @api framework_internal
class CandidateIndex extends RefCounted:
	const _SAMPLE_COUNT: int = 4
	const _LINEAR_LIMIT: int = 8
	var _layers: bool
	var _groups: Dictionary[int, Array] = {}
	var _split: Dictionary[int, Dictionary] = {}


	func _init(layers: bool = false) -> void:
		_layers = layers


	func bucket(value: Variant, create: bool = true) -> Array:
		var key: int = _key(value, false)
		if _split.has(key):
			return _refined(
				_split[key],
				value,
				create
			)
		if not _groups.has(key):
			if not create:
				return []
			_groups[key] = []
		var entries: Array = _groups[key]
		# 少量冲突或反复引用同一宽容器时，保持固定的取样成本。
		if not create or entries.size() < _LINEAR_LIMIT:
			return entries
		# 全层取样的成本与宽度相关。宽度超过候选数时继续精确查找，避免重复全扫少数共享宽表。
		var width: int = len(value)
		if _layers:
			var layers: Array[Dictionary] = value
			width = 0
			for layer: Dictionary in layers:
				width += layer.size()
		if width == 0 or width > entries.size():
			return entries
		var parts: Dictionary[int, Array] = {}
		_split[key] = parts
		var _removed: bool = _groups.erase(key)
		for pair: Array in entries:
			_refined(
				parts,
				pair[0],
				true
			).append(pair)
		return _refined(
			parts,
			value,
			true
		)


	func values() -> Array:
		var result: Array = _groups.values()
		for parts: Dictionary in _split.values():
			result.append_array(parts.values())
		return result


	func _refined(
		parts: Dictionary[int, Array],
		value: Variant,
		create: bool
	) -> Array:
		var key: int = _key(value, true)
		if not parts.has(key):
			if not create:
				return []
			parts[key] = []
		return parts[key]


	func _key(value: Variant, full: bool) -> int:
		if not _layers:
			return _fingerprint(value, full)
		var layers: Array[Dictionary] = value
		var samples: Array[int] = []
		for layer: Dictionary in layers:
			samples.append(_fingerprint(layer, full))
		return hash(samples)


	static func is_container(value: Variant) -> bool:
		return (
			value is Array
			or value is Dictionary
			or typeof(value) >= TYPE_PACKED_BYTE_ARRAY
		)


	# 拥挤时，即使是短容器也可能需要区分下一层的行号等标量。
	# 仅向下取一次有界样本。第二次进入时 full 为 false，遇到回边也不会无限展开。
	static func _sample(value: Variant, full: bool) -> Variant:
		if not is_container(value):
			return value
		return _fingerprint(value, false) if full else typeof(value)


	# 初筛最多取固定前缀。二次分桶才扫描整层，最终仍由调用方比较身份。
	static func _fingerprint(value: Variant, full: bool) -> int:
		if full and typeof(value) >= TYPE_PACKED_BYTE_ARRAY:
			return hash(value)
		var sample: Array = [typeof(value), len(value)]
		if value is Dictionary:
			var mapping: Dictionary = value
			for key: Variant in mapping:
				var item: Variant = mapping[key]
				sample.append(_sample(key, full))
				sample.append(_sample(item, full))
				if not full and sample.size() >= 2 + _SAMPLE_COUNT * 2:
					break
		else:
			for item: Variant in value:
				sample.append(_sample(item, full))
				if not full and sample.size() >= 2 + _SAMPLE_COUNT:
					break
		return hash(sample)
