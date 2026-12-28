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


# --- 框架内部方法 ---

## 以原有的元素类型、键顺序和只读约束构造独立的配置图。
## [br]
## @api framework_internal
func copy(value: Variant) -> Variant:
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
