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
var _links: Dictionary[int, Array] = {}

## 每张参数图内的编号，不使用对象 ID 作为可持久化内容。
## [br]
## @api private
var _count: int = 0

## 快照时只有直接引用的 Resource 会换成引擎复制并验证的节点。
## [br]
## @api private
var _resources: Dictionary = {}


# --- Godot 生命周期方法 ---

func _init(resources: Dictionary = {}) -> void:
	_resources = resources


# --- 框架内部方法 ---

## 按引用读取一个声明层，交给参数图一次性复制。一般选项读取器会逐层深复制。
## [br]
## @api framework_internal
static func declared_options(values: Dictionary, key: String) -> Dictionary:
	return GFVariantData.as_dictionary(GFVariantData.get_option_value(values, key))


## 按一次参数图复制所有字段。外层选项供框架合成，参数内部保持别名和只读约束。
## [br]
## @api framework_internal
static func options(
	values: Dictionary,
	resources: Dictionary = {},
	mutable_root: bool = true
) -> Dictionary:
	var result: Dictionary = new(resources).copy(values)
	return result.duplicate(false) if mutable_root and result.is_read_only() else result


## 在同一张图中处理整层覆盖。逐键独立深复制会拆开两个字段共同引用的容器。
## 只有两侧均为字典的参数才递归合成，其他值由覆盖层完整决定。
## [br]
## @api framework_internal
func overlay(target: Dictionary, layer: Dictionary) -> Dictionary:
	if layer.is_empty():
		return target
	var pairs: Array = _bucket(layer)
	for pair: Array in pairs:
		if is_same(
			pair[0],
			layer
		):
			return pair[1]
	var result: Dictionary = target.duplicate(false) if target.is_read_only() else target
	pairs.append([layer, result])
	for key: Variant in layer:
		var value: Variant = layer[key]
		var base: Variant = result.get(key)
		if base is Dictionary and value is Dictionary:
			var nested: Dictionary = base
			var overrides: Dictionary = value
			result[key] = overlay(nested, overrides)
		else:
			result[copy(key)] = copy(value)
	if target.is_read_only():
		result.make_read_only()
	return result


## 独立遍历中按首次遇到的顺序编号。值相同的不同容器各有自己的编号。
## [br]
## @api framework_internal
func container_index(value: Variant) -> int:
	var bucket: Array = _bucket(value)
	for pair: Array in bucket:
		if is_same(
			pair[0],
			value
		):
			return pair[1]
	var index: int = _count
	_count += 1
	bucket.append([value, index])
	return index


## 以原有的元素类型、键顺序和只读约束构造独立的配置图。
## [br]
## @api framework_internal
func copy(value: Variant) -> Variant:
	if value is Resource:
		return _resources.get(value, value)
	if not _is_container(value):
		return value
	var pairs: Array = _bucket(value)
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
	if not _is_container(expected):
		return is_same(expected, actual)
	if detached and is_same(expected, actual):
		return false
	var pairs: Array = _bucket(expected)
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
	return expected == actual


# --- 私有/辅助方法 ---

## 所有引用容器都要核对共享关系，包括可原地写入的 Packed 数组。
## [br]
## @api private
func _is_container(value: Variant) -> bool:
	return (
		value is Array
		or value is Dictionary
		or typeof(value) >= TYPE_PACKED_BYTE_ARRAY
	)


## 只用浅层信息缩小候选范围，避免对可能含环的配置求递归哈希。最终身份始终用 is_same 核对。
## [br]
## @api private
func _bucket(value: Variant) -> Array:
	var first: Variant = null
	for item: Variant in value:
		if not _is_container(item):
			first = item
		break
	var key: int = hash(
		[
			typeof(value),
			len(value),
			first,
		]
	)
	if not _links.has(key):
		_links[key] = []
	return _links[key]
