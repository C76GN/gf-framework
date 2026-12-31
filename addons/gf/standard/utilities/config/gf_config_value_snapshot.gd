@tool
## 受限值声明与独立物化。默认仅允许数据和无业务脚本的原生资源。
## [br]
## @api framework_internal
extends RefCounted


# --- 枚举 ---

enum _Slot {
	DATA,
	SCHEMA,
	RULES,
}


# --- 常量 ---

## 复用选项的类型、存储字段及精确叶值规则。
## [br]
## @api private
const _FIELDS = preload("gf_config_value_types.gd")

## 一个执行入口共享一份参数快照。还原和绑定核对均以未交给程序的声明为准。
class Binding extends RefCounted:
	var _reader: _Reader = _Reader.new()
	var _expected: _Value


	func materialize(arguments: Dictionary) -> Variant:
		var compiler: _Compiler = _Compiler.new()
		_expected = compiler.declare(arguments, 0)
		if compiler.failed or _expected == null:
			return null
		_reader.inputs = compiler.containers
		var result: Variant = _reader.materialize(_expected)
		return null if _reader.failed else result


	func matches(actual: Dictionary) -> bool:
		return (
			_expected != null
			and _reader._matches(_expected, actual)
			and _reader.verify()
		)


# --- 内部类型 ---

## 标量直接按值存储。复合值只持有空的类型模板和有序子声明，字典按键、值交替记录。
class _Value extends RefCounted:
	var template: Variant
	var slot: _Slot = _Slot.DATA
	var members: Array = []
	var read_only: bool = false
	var derived: bool = false
	var shared: bool = false
	var complete: bool = false


## Godot 资源适配器。只接受可逐字段恢复的存储声明，独立文件保留来源路径。
class _ResourceType extends RefCounted:
	var native_type: StringName
	var resource_script: Script
	var path: String
	var fields: Array[StringName]


	func _init(source: Resource) -> void:
		native_type = source.get_class()
		resource_script = source.get_script()
		path = source.resource_path
		fields = _FIELDS.stored_fields(source)
		fields.erase(&"script")


	func create() -> Resource:
		if not ClassDB.can_instantiate(native_type):
			return null
		var instance: Resource = ClassDB.instantiate(native_type)
		if instance == null:
			return null
		if resource_script != null:
			if not resource_script.can_instantiate() or not _FIELDS.can_construct(resource_script):
				return null
			instance.set_script(resource_script)
			if instance.get_script() != resource_script:
				return null
		if not path.is_empty():
			instance.set_path_cache(path)
		return instance


	func matches(instance: Resource) -> bool:
		var stored: Array[StringName] = _FIELDS.stored_fields(instance)
		stored.erase(&"script")
		return (
			instance.get_class() == native_type
			and instance.get_script() == resource_script
			and instance.resource_path == path
			and stored == fields
		)


## 引用登记只存在于导入阶段。回边、运行时句柄和无法重建的对象不进入声明。
class _Compiler extends RefCounted:
	var bindings: Dictionary[Resource, _Value] = {}
	var error: String = "invalid_ir_metadata"
	var failed: bool = false
	var containers: _FIELDS.CandidateIndex = _FIELDS.CandidateIndex.new()


	func _accepts(source: Resource, _slot_kind: _Slot) -> bool:
		return (
			source.get_script() == null
			and not source is Script
			and ClassDB.class_get_api_type(source.get_class()) == ClassDB.API_CORE
		)


	func _slot(_source: Resource, _key: StringName) -> _Slot:
		return _Slot.DATA


	func _rule(_source: Resource) -> Resource:
		return null


	func declare(
		source: Variant,
		depth: int,
		slot: _Slot = _Slot.DATA
	) -> Variant:
		if failed or depth > 256:
			failed = true
			return null
		if source is Resource:
			var resource: Resource = source
			if not _accepts(resource, slot):
				error = "ir_resource_adapter_required"
				failed = true
				return null
			if bindings.has(resource):
				return _link(bindings[resource])
			var binding: _Value = _Value.new()
			bindings[resource] = binding
			if slot == _Slot.RULES:
				resource = _rule(resource)
				if resource == null:
					failed = true
					error = "invalid_rule_declaration"
					return null
			var adapter: _ResourceType = _ResourceType.new(resource)
			binding.template = adapter
			binding.derived = slot == _Slot.RULES
			for key: StringName in adapter.fields:
				var member: Variant = declare(
					resource.get(key),
					depth + 1,
					_slot(resource, key)
				)
				if failed:
					return null
				if member is _Value and member.derived:
					binding.derived = true
				binding.members.append(member)
			if binding.derived:
				adapter.path = ""
			binding.complete = true
			return binding
		if not _FIELDS.is_container(source):
			if typeof(source) in [
				TYPE_OBJECT,
				TYPE_CALLABLE,
				TYPE_SIGNAL,
				TYPE_RID,
			]:
				failed = true
				return null
			return source
		# 泛型本身可以引用脚本，即使集合为空也会被资源保存器收集。
		if slot == _Slot.DATA and _uses_script_type(source):
			error = "ir_resource_adapter_required"
			failed = true
			return null
		var bucket: Array = containers.bucket(source)
		for entry: Array in bucket:
			if is_same(
				entry[0],
				source
			):
				var previous: _Value = entry[1]
				# 共享数组不能将校验器或 Schema 间接带入业务数据。
				if previous.slot != slot and not previous.members.is_empty():
					error = "ir_resource_adapter_required"
					failed = true
					return null
				return _link(previous)
		var value: _Value = _Value.new()
		value.slot = slot
		bucket.append([source, value])
		if source is Dictionary:
			var mapping: Dictionary = source
			var shape: Dictionary = mapping.duplicate(false)
			shape.clear()
			value.template = shape
			value.read_only = mapping.is_read_only()
			for key: Variant in mapping:
				value.members.append(
					declare(
						key,
						depth + 1
					)
				)
				value.members.append(
					declare(
						mapping[key],
						depth + 1
					)
				)
				if failed:
					return null
		elif source is Array:
			var items: Array = source
			value.template = items.slice(0, 0)
			value.read_only = items.is_read_only()
			for item: Variant in items:
				var child: Variant = declare(
					item,
					depth + 1,
					slot
				)
				if failed:
					return null
				if child is _Value and child.derived:
					value.derived = true
				value.members.append(child)
		else:
			value.template = GFVariantData.duplicate_graph(source)
		value.complete = true
		return value


	func _uses_script_type(source: Variant) -> bool:
		if source is Array:
			var items: Array = source
			return items.get_typed_script() != null
		if source is Dictionary:
			var fields: Dictionary = source
			return fields.get_typed_key_script() != null or fields.get_typed_value_script() != null
		return false


	func _link(value: _Value) -> _Value:
		if not value.complete:
			failed = true
			return null
		value.shared = true
		return value


## 每次读出使用独立会话。只有真正被复用的容器需要相同身份。临时 getter 按声明值核验。
class _Reader extends RefCounted:
	var failed: bool = false
	var _values: Dictionary[_Value, Variant] = {}
	var _resources: Dictionary[_Value, Resource] = {}
	var inputs: _FIELDS.CandidateIndex
	var _storage: _FIELDS.CandidateIndex = _FIELDS.CandidateIndex.new()


	func materialize(declaration: Variant) -> Variant:
		if not declaration is _Value:
			return declaration
		var value: _Value = declaration
		if _values.has(value):
			return _values[value]
		var result: Variant
		if value.template is _ResourceType:
			var adapter: _ResourceType = value.template
			var target: Resource = adapter.create()
			if target == null:
				failed = true
				return null
			for index: int in adapter.fields.size():
				var field: Variant = materialize(value.members[index])
				if failed:
					return null
				target.set(
					adapter.fields[index],
					field
				)
			_resources[value] = target
			result = target
		elif value.template is Dictionary:
			var shape: Dictionary = value.template
			var mapping: Dictionary = shape.duplicate(false)
			for index: int in range(
				0,
				value.members.size(),
				2
			):
				var key: Variant = materialize(value.members[index])
				var field: Variant = materialize(value.members[index + 1])
				if failed or mapping.has(key):
					failed = true
					return null
				mapping[key] = field
			if value.read_only:
				mapping.make_read_only()
			result = mapping
		elif value.template is Array:
			var shape: Array = value.template
			var items: Array = shape.duplicate(false)
			for item: Variant in value.members:
				var field: Variant = materialize(item)
				if failed:
					return null
				items.append(field)
			if value.read_only:
				items.make_read_only()
			result = items
		else:
			result = GFVariantData.duplicate_graph(value.template)
		if value.shared or value.template is _ResourceType:
			_values[value] = result
		return result


	# 所有 setter 完成后，按封存值检查最终内容，不能与可能已被原地修改的入参比较。
	func verify() -> bool:
		if failed:
			return false
		for value: _Value in _resources:
			var target: Resource = _resources[value]
			var adapter: _ResourceType = value.template
			if not adapter.matches(target):
				return false
			for index: int in adapter.fields.size():
				if not _matches(
					value.members[index],
					target.get(adapter.fields[index])
				):
					return false
		return true


	func _matches(declaration: Variant, actual: Variant) -> bool:
		if not declaration is _Value:
			return _FIELDS.same_leaf(declaration, actual)
		var value: _Value = declaration
		if value.template is _ResourceType:
			return is_same(
				_resources[value],
				actual
			)
		if typeof(actual) != typeof(value.template):
			return false
		if value.shared and not is_same(
			_values[value],
			actual
		):
			return false
		# 存储适配必须一一对应。禁止借出作者容器，或将两个独立声明还原到同一槽位。
		if inputs != null:
			for source: Array in inputs.bucket(actual, false):
				if is_same(
					source[0],
					actual
				):
					return false
		var bucket: Array = _storage.bucket(actual)
		for entry: Array in bucket:
			if is_same(
				entry[0],
				actual
			):
				return is_same(
					entry[1],
					value
				)
		bucket.append([actual, value])
		if actual is Dictionary:
			var shape: Dictionary = value.template
			var fields: Dictionary = actual
			if (
				fields.size() * 2 != value.members.size()
				or not fields.is_same_typed(shape)
				or fields.is_read_only() != value.read_only
			):
				return false
			var index: int = 0
			for key: Variant in fields:
				if not _matches(
					value.members[index],
					key
				) or not _matches(
					value.members[index + 1],
					fields[key]
				):
					return false
				index += 2
			return true
		if actual is Array:
			var shape: Array = value.template
			var items: Array = actual
			if (
				items.size() != value.members.size()
				or not items.is_same_typed(shape)
				or items.is_read_only() != value.read_only
			):
				return false
			for index: int in items.size():
				if not _matches(
					value.members[index],
					items[index]
				):
					return false
			return true
		return _FIELDS.same_leaf(value.template, actual)
