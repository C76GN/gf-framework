@tool
## 规则参数的持久化声明。数组、字典用有序成员和局部编号表示，叶值交给 Godot。
## 不存储脚本、构造器或任意对象的字段。读取声明不执行校验程序。
## [br]
## @api framework_internal
extends "gf_config_value_snapshot.gd"


## 每个编号只引用已经完成的行，最后一行是具名参数。空块表示无法编码。
## [br]
## @api framework_internal
static func encode(parameters: Dictionary) -> Array:
	var compiler: _Compiler = _Compiler.new()
	var root: Variant = compiler.declare(parameters, 0)
	if compiler.failed:
		return []
	var writer: _Writer = _Writer.new()
	for source: Resource in compiler.bindings:
		writer.resources[compiler.bindings[source]] = source
	var _root: int = writer.emit(root)
	return writer.rows


## 缺失声明、非法类型、前向引用、元素类型冲突均不能回退为默认参数。
## [br]
## @api framework_internal
static func decode(rows: Array) -> Variant:
	if rows.is_empty():
		return null
	var values: Array = []
	var depths: Array[int] = []
	for entry: Variant in rows:
		if not entry is Array:
			return null
		var row: Array = entry
		if row.is_empty() or not row[0] is int:
			return null
		var kind: int = row[0]
		if kind != TYPE_ARRAY and kind != TYPE_DICTIONARY:
			if not _valid_leaf(row, kind):
				return null
			values.append(row[1])
			depths.append(0)
			continue
		if not _valid_shape(row, kind):
			return null
		var refs: Array = row[6]
		var depth: int = 1
		for id: Variant in refs:
			if (
				not id is int
				or id < 0
				or id >= values.size()
			):
				return null
			depth = maxi(
				depth,
				depths[id] + 1
			)
		if depth > 257:
			return null
		var value: Variant = _container(
			row,
			refs,
			values
		)
		if value == null:
			return null
		values.append(value)
		depths.append(depth)
	return values.back() if values.back() is Dictionary else null


## @api private
static func _valid_leaf(row: Array, kind: int) -> bool:
	if row.size() != 2 or typeof(row[1]) != kind:
		return false
	if kind == TYPE_OBJECT:
		if not row[1] is Resource:
			return false
		var resource: Resource = row[1]
		return resource != null and _Compiler.new()._accepts(resource, _Slot.DATA)
	return kind not in [
		TYPE_RID,
		TYPE_CALLABLE,
		TYPE_SIGNAL,
	]


## @api private
static func _valid_shape(row: Array, kind: int) -> bool:
	if (
		row.size() != 7
		or not row[1] is bool
		or not row[6] is Array
	):
		return false
	for offset: int in [2, 4]:
		if not row[offset] is int or not row[offset + 1] is StringName:
			return false
		var type: int = row[offset]
		var native: StringName = row[offset + 1]
		if type < TYPE_NIL or type >= TYPE_MAX:
			return false
		if type in [
			TYPE_RID,
			TYPE_CALLABLE,
			TYPE_SIGNAL,
		]:
			return false
		if native != &"":
			if type != TYPE_OBJECT or not ClassDB.class_exists(native):
				return false
	return row[2] == TYPE_NIL if kind == TYPE_ARRAY else len(row[6]) % 2 == 0


## @api private
static func _accepts_item(
	value: Variant,
	kind: int,
	native: StringName
) -> bool:
	if kind == TYPE_NIL:
		return true
	if kind != TYPE_OBJECT:
		return typeof(value) == kind
	if value == null:
		return true
	if not value is Resource:
		return false
	var resource: Resource = value
	return native == &"" or resource.is_class(native)


## @api private
static func _container(
	row: Array,
	refs: Array,
	values: Array
) -> Variant:
	var key_type: int = row[2]
	var key_class: StringName = row[3]
	var item_type: int = row[4]
	var item_class: StringName = row[5]
	if row[0] == TYPE_ARRAY:
		var items: Array = Array(
			[],
			item_type,
			item_class,
			null
		)
		for id: int in refs:
			if not _accepts_item(
				values[id],
				item_type,
				item_class
			):
				return null
			items.append(values[id])
		if row[1]:
			items.make_read_only()
		return items
	var fields: Dictionary = Dictionary(
		{},
		key_type,
		key_class,
		null,
		item_type,
		item_class,
		null
	)
	for index: int in range(
		0,
		refs.size(),
		2
	):
		var key: Variant = values[refs[index]]
		var item: Variant = values[refs[index + 1]]
		if not _accepts_item(
			key,
			key_type,
			key_class
		) or not _accepts_item(
			item,
			item_type,
			item_class
		):
			return null
		if fields.has(key):
			return null
		fields[key] = item
	if row[1]:
		fields.make_read_only()
	return fields


## 只对本条声明里的容器复用编号。业务之间的关联仍由表键表达。
## [br]
## @api private
class _Writer extends RefCounted:
	var rows: Array = []
	var resources: Dictionary[_Value, Resource] = {}
	var indices: Dictionary[_Value, int] = {}


	func emit(value: Variant) -> int:
		if not value is _Value:
			rows.append([typeof(value), value])
			return rows.size() - 1
		var node: _Value = value
		if indices.has(node):
			return indices[node]
		var refs: Array = []
		if node.template is _ResourceType:
			rows.append([TYPE_OBJECT, resources[node]])
		elif node.template is Array or node.template is Dictionary:
			for member: Variant in node.members:
				refs.append(emit(member))
			if node.template is Array:
				var items: Array = node.template
				rows.append(
					[
						TYPE_ARRAY,
						node.read_only,
						TYPE_NIL,
						&"",
						items.get_typed_builtin(),
						items.get_typed_class_name(),
						refs,
					]
				)
			else:
				var fields: Dictionary = node.template
				rows.append(
					[
						TYPE_DICTIONARY,
						node.read_only,
						fields.get_typed_key_builtin(),
						fields.get_typed_key_class_name(),
						fields.get_typed_value_builtin(),
						fields.get_typed_value_class_name(),
						refs,
					]
				)
		else:
			rows.append([typeof(node.template), node.template])
		indices[node] = rows.size() - 1
		return indices[node]
