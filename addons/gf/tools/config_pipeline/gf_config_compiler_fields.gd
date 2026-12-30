@tool
# 一次扩展绑定的字段图。跨字段保留共享容器，脚本和其他 Object 仍代表原对象。
extends RefCounted


# --- 常量 ---

## Packed 数组沿用内核的分类型复制。
## [br]
## @api private
const _VARIANT_ACCESS = preload("res://addons/gf/kernel/core/gf_variant_access.gd")


# --- 私有变量 ---

## 同一遍历中记录每个容器和对应容器。先登记再下降，也适用于回边。
## [br]
## @api private
var _links: CandidateIndex = CandidateIndex.new()

## 合成过程遇到的首个失败会传递到最外层，禁止交付部分结果。
## [br]
## @api private
var _failed: bool = false

## 按声明层的身份组合索引已生成的字典。
## [br]
## @api private
var _compositions: CandidateIndex = CandidateIndex.new(true)

## 当前合成路径。未覆盖的子项可能指回正在构建的父字典。
## [br]
## @api private
var _ancestors: Array[Array] = []

## 快照时只有直接引用的 Resource 会换成引擎复制并验证的节点。
## [br]
## @api private
var _resources: Dictionary = {}

## 目标持有完整参数图时，各回调之间不能靠可变内容的指纹重新寻找同一容器。
## [br]
## @api private
var _owned: bool = false

## Profile 在调用项目代码前取得的声明。与合成期间的引用映射同生共灭。
## [br]
## @api framework_internal
var declarations: Dictionary[String, Dictionary] = {}

## 本次隔离的文件副本到原声明的对应关系。项目可改写副本，不能替换发布时的核验依据。
## [br]
## @api framework_internal
var file_origins: Dictionary[Resource, Resource] = {}


# --- Godot 生命周期方法 ---

func _init(resources: Dictionary = {}) -> void:
	_resources = resources


# --- 框架内部方法 ---

## 所有引用容器都要核对共享关系，包括可原地写入的 Packed 数组。
## [br]
## @api framework_internal
static func is_container(value: Variant) -> bool:
	return CandidateIndex.is_container(value)


## 框架附加路径、预算和运行标志的外层命名空间需要容纳异构字段。
## 嵌套业务值仍借用原声明，直到所有层都参与了合成。
## [br]
## @api framework_internal
static func envelope(values: Dictionary) -> Dictionary:
	var result: Dictionary = {}
	result.merge(values)
	return result


## 缺省层不参与合成。已提供的层必须符合选项字典契约。
## [br]
## @api framework_internal
static func option_layer(values: Dictionary, key: String) -> GFConfigOptionsResult:
	var value: Variant = values.get(key, {})
	if not value is Dictionary:
		return GFConfigOptionsResult.rejected()
	var layer: Dictionary = value
	return GFConfigOptionsResult.accepted(layer)


## 按引用读取一个声明层，交给参数图一次性复制。一般选项读取器会逐层深复制。
## [br]
## @api framework_internal
static func declared_options(
	values: Dictionary,
	key: String,
	fallback: Dictionary = {}
) -> Dictionary:
	return GFVariantData.as_dictionary(
		GFVariantData.get_option_value(values, key),
		fallback
	)


## 布局、校验和编辑器预览均在本来源的解析默认值上合成公共参数。
## [br]
## @api framework_internal
static func parse_settings(defaults: Dictionary, settings: Dictionary) -> GFConfigOptionsResult:
	var result: GFConfigOptionsResult = new().compose(
		defaults,
		settings,
		"parse_options"
	)
	if not result.success:
		return result
	var parsed: Dictionary = result.options
	return GFConfigOptionsResult.accepted(envelope(parsed))


## 按一次参数图复制所有字段。外层选项供框架合成，参数内部保持别名和只读约束。
## [br]
## @api framework_internal
static func options(
	values: Dictionary,
	resources: Dictionary = {},
	mutable_root: bool = true
) -> Dictionary:
	return new(resources)._copy_options(values, mutable_root)


## 和资源一同使用的容器必须先登记，遍历字段的顺序不能改变复制结果。
## [br]
## @api private
func _copy_options(values: Dictionary, mutable_root: bool) -> Dictionary:
	prepare(values)
	var result: Dictionary = copy(values)
	return result.duplicate(false) if mutable_root and result.is_read_only() else result


## 接管已经无损隔离的目标声明。此后只分配实际叠加的字典和阶段外层命名空间。
## [br]
## @api framework_internal
func own_declarations(values: Dictionary[String, Dictionary]) -> void:
	declarations = values
	_owned = true


## 每条路径只覆盖明确提供的字段。顶层由调用方继续设置运行参数。
## [br]
## @api framework_internal
func compose(
	defaults: Dictionary,
	overrides: Dictionary,
	key: String,
	profile_layer: Dictionary = {},
	replacements: Dictionary = {}
) -> GFConfigOptionsResult:
	var layer: GFConfigOptionsResult = option_layer(overrides, key)
	if not layer.success:
		_failed = true
		return layer
	var applied: Dictionary = layer.options
	return overlay(
		defaults,
		applied,
		profile_layer,
		replacements
	)


## 在同一张参数图中合成已确认的层。不能向扩展暴露部分结果。
## [br]
## @api framework_internal
func overlay(
	defaults: Dictionary,
	layer: Dictionary,
	profile_layer: Dictionary = {},
	replacements: Dictionary = {}
) -> GFConfigOptionsResult:
	var layers: Array[Dictionary] = [defaults]
	for extra: Dictionary in [profile_layer, layer]:
		if not extra.is_empty():
			layers.append(extra)
	if not _owned:
		# 单独合成借用的声明时，先登记资源持有的容器，避免拆散同一来源。
		var seen: CandidateIndex = CandidateIndex.new()
		_collect_resources(layers, seen)
		_collect_resources(replacements, seen)
	var result: Dictionary = _compose(layers)
	if _failed:
		return GFConfigOptionsResult.rejected()
	# 每个阶段拥有自己的外层选项。同一声明可以供多个阶段使用，顶层覆盖不得写回共享的合成结果。
	result = result.duplicate(false)
	for key: Variant in replacements:
		if not _assign(
			result,
			key,
			_selected_value(replacements[key])
		):
			_failed = true
			return GFConfigOptionsResult.rejected()
	return GFConfigOptionsResult.accepted(result)


## 借用资源时它的存储字段也必须留在原图中，不能只复制另一条路径下的同一容器。
## [br]
## @api framework_internal
func retain_resource(resource: Resource) -> void:
	if _resources.has(resource) or resource is Script:
		return
	_resources[resource] = resource
	for key: StringName in stored_fields(resource):
		_collect_resources(
			resource.get(key),
			_links
		)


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
		result.append(key)
	return result


## 在复制任何字段前登记所有声明根共享的资源和容器，后续覆盖层按同一映射合成。
## [br]
## @api framework_internal
func prepare(roots: Variant) -> void:
	_collect_resources(
		roots,
		CandidateIndex.new()
	)


## 判断合成器能否独立复制全部参数，资源还需要独立的存储字段快照。
## [br]
## @api framework_internal
func has_resources() -> bool:
	return not _resources.is_empty()


## 外部依赖及其持有的容器按引用交付，不能要求这些容器与调用方隔离。
## [br]
## @api framework_internal
func retains(value: Variant) -> bool:
	for pair: Array in _links.bucket(value, false):
		if is_same(
			pair[0],
			value
		):
			return true
	return false


## 以原有的元素类型、键顺序和只读约束构造独立的配置图。
## [br]
## @api framework_internal
func copy(value: Variant) -> Variant:
	if value is Resource:
		return _resources.get(value, value)
	if not is_container(value):
		return value
	if not _ancestors.is_empty() and value is Dictionary:
		for i: int in range(
			_ancestors.size() - 1,
			-1,
			-1
		):
			var parent: Array = _ancestors[i]
			for layer: Dictionary in parent[0]:
				if is_same(value, layer):
					return parent[1]
	var pairs: Array = _links.bucket(value)
	for pair: Array in pairs:
		if is_same(
			pair[0],
			value
		):
			return pair[1]
	if value is Dictionary:
		var source: Dictionary = value
		var fields: Dictionary = source.duplicate(false)
		fields.clear()
		pairs.append([source, fields])
		for key: Variant in source:
			fields[copy(key)] = copy(source[key])
		if source.is_read_only():
			fields.make_read_only()
		return fields
	if value is Array:
		var source: Array = value
		var items: Array = source.duplicate(false)
		pairs.append([source, items])
		for i: int in source.size():
			items[i] = copy(source[i])
		if source.is_read_only():
			items.make_read_only()
		return items
	var packed: Variant = _VARIANT_ACCESS.duplicate_graph(value)
	pairs.append([value, packed])
	return packed


## 按实际迭代次序同时遍历两张图。绑定时要求两侧容器集合不相交，统计同步只判断语义变化。
## [br]
## @api framework_internal
func matches(
	expected: Variant,
	actual: Variant,
	detached: bool = false
) -> bool:
	if typeof(expected) != typeof(actual):
		return false
	if not is_container(expected):
		return same_leaf(expected, actual)
	if detached and is_same(expected, actual):
		return false
	var pairs: Array = _links.bucket(expected)
	for pair: Array in pairs:
		if is_same(
			pair[0],
			expected
		):
			return is_same(
				pair[1],
				actual
			)
		if is_same(
			pair[1],
			actual
		):
			return false
		if (
			detached
			and (
				is_same(
					pair[0],
					actual
				)
				or is_same(
					pair[1],
					expected
				)
			)
		):
			return false
	pairs.append([expected, actual])
	if expected is Dictionary:
		var source: Dictionary = expected
		var fields: Dictionary = actual
		if (
			not source.is_same_typed(fields)
			or source.is_read_only() != fields.is_read_only()
			or source.size() != fields.size()
		):
			return false
		var keys: Array = fields.keys()
		var index: int = 0
		for key: Variant in source:
			var other: Variant = keys[index]
			if not matches(
				key,
				other,
				detached
			) or not matches(
				source[key],
				fields[other],
				detached
			):
				return false
			index += 1
		return true
	if expected is Array:
		var source: Array = expected
		var items: Array = actual
		if (
			not source.is_same_typed(items)
			or source.is_read_only() != items.is_read_only()
			or source.size() != items.size()
		):
			return false
		for index: int in source.size():
			if not matches(
				source[index],
				items[index],
				detached
			):
				return false
		return true
	return same_leaf(expected, actual)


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


# --- 私有/辅助方法 ---

## 先登记后下降。普通字段只查找资源；进入借用资源后，把其所有存储容器都绑定到原对象。
## [br]
## @api private
func _collect_resources(value: Variant, visited: CandidateIndex) -> void:
	if value is Resource:
		var resource: Resource = value
		retain_resource(resource)
		return
	if not is_container(value):
		return
	var pairs: Array = visited.bucket(value)
	for pair: Array in pairs:
		if is_same(
			pair[0],
			value
		):
			return
	pairs.append([value, value])
	if value is Array:
		var items: Array = value
		for item: Variant in items:
			_collect_resources(item, visited)
	elif value is Dictionary:
		var fields: Dictionary = value
		for name: Variant in fields:
			_collect_resources(name, visited)
			_collect_resources(
				fields[name],
				visited
			)


## 对已经隔离的值保留现有引用。只有借用调用方声明时才在合成过程中复制。
## [br]
## @api private
func _selected_value(value: Variant) -> Variant:
	return value if _owned else copy(value)


## 先按各层声明确定每个字段的最终来源，再复制到同一张图。中间层不创建执行副本。
## [br]
## @api private
func _compose(layers: Array[Dictionary]) -> Dictionary:
	var defaults: Dictionary = layers[0]
	if layers.size() == 1:
		return _selected_value(defaults)
	var candidates: Array = _compositions.bucket(layers)
	for pair: Array in candidates:
		var previous: Array[Dictionary] = pair[0]
		if _same_layers(layers, previous):
			return pair[1]

	var result: Dictionary = defaults.duplicate(false)
	result.clear()
	var binding: Array = [layers, result]
	candidates.append(binding)
	_ancestors.append(binding)
	var fields: Dictionary = {}
	for layer: Dictionary in layers:
		# Dictionary 合并时同名 String 和 StringName 会复用旧键。先校验每一层原始键。
		for key: Variant in layer:
			if not _accepts_key(defaults, key):
				_failed = true
				_ancestors.remove_at(_ancestors.size() - 1)
				return {}
		fields.merge(layer, true)
	for field: Variant in fields:
		var value: Variant = fields[field]
		var selected: Variant
		if value is Dictionary:
			var nested: Array[Dictionary] = []
			for layer: Dictionary in layers:
				if not layer.has(field):
					continue
				var part: Variant = layer[field]
				if not part is Dictionary:
					nested.clear()
				elif nested.is_empty() or not GFVariantData.as_dictionary(part).is_empty():
					nested.append(part)
			selected = _compose(nested)
		else:
			selected = _selected_value(value)
		if _failed or not _assign(
			result,
			_selected_value(field),
			selected
		):
			_failed = true
			break
	_ancestors.remove_at(_ancestors.size() - 1)
	if defaults.is_read_only():
		result.make_read_only()
	return result


## [br]
## @api private
static func _same_layers(left: Array[Dictionary], right: Array[Dictionary]) -> bool:
	if left.size() != right.size():
		return false
	for index: int in left.size():
		if not is_same(
			left[index],
			right[index]
		):
			return false
	return true


## 合并前和最终赋值使用同一键类型判据。
## [br]
## @api private
static func _accepts_key(target: Dictionary, key: Variant) -> bool:
	return not target.is_typed() or _accepts(
		key,
		target.get_typed_key_builtin(),
		target.get_typed_key_class_name(),
		target.get_typed_key_script()
	)


## Godot 的类型赋值错误会中止当前函数，调用方却可能拿到空字典。先验证两侧，禁止隐式转换。
## [br]
## @api private
func _assign(
	target: Dictionary,
	key: Variant,
	value: Variant
) -> bool:
	if target.is_typed():
		if not _accepts_key(target, key):
			return false
		if not _accepts(
			value,
			target.get_typed_value_builtin(),
			target.get_typed_value_class_name(),
			target.get_typed_value_script()
		):
			return false
	target[key] = value
	return true


## [br]
## @api private
static func _accepts(
	value: Variant,
	builtin: int,
	native_class: StringName,
	script: Variant
) -> bool:
	if builtin == TYPE_NIL:
		return true
	if builtin != TYPE_OBJECT:
		return typeof(value) == builtin
	if value == null:
		return true
	if not value is Object:
		return false
	var object: Object = value
	if native_class != &"" and not object.is_class(native_class):
		return false
	return script == null or is_instance_of(object, script)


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
		if width <= _SAMPLE_COUNT or width > entries.size():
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


	# 只细分发生拥挤的前缀。扫描当前层的标量，容器只记类型，禁止递归哈希和沿回边展开。
	static func _fingerprint(value: Variant, full: bool) -> int:
		if full and typeof(value) >= TYPE_PACKED_BYTE_ARRAY:
			return hash(value)
		var sample: Array = [typeof(value), len(value)]
		if value is Dictionary:
			var mapping: Dictionary = value
			for key: Variant in mapping:
				var item: Variant = mapping[key]
				sample.append(typeof(key) if is_container(key) else key)
				sample.append(typeof(item) if is_container(item) else item)
				if not full and sample.size() >= 2 + _SAMPLE_COUNT * 2:
					break
		else:
			for item: Variant in value:
				sample.append(typeof(item) if is_container(item) else item)
				if not full and sample.size() >= 2 + _SAMPLE_COUNT:
					break
		return hash(sample)
