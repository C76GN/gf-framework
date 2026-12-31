@tool
# 按持久化业务字段核对数据库。生成的资源路径、UID、子资源编号和引擎元数据不属于表数据。
extends RefCounted


## 规则参数与 IR 使用相同的引用判定和叶值比较。
## [br]
## @api private
const _TYPES = preload("res://addons/gf/standard/utilities/config/gf_config_value_types.gd")


# --- 私有变量 ---

## 与生成此目标的构建共享预算，独立保存时由保存入口创建。
## [br]
## @api private
var _budget: GFConfigWorkBudget

## 预检时仅审查源值，交付前同时核对暂存文件中的值。
## [br]
## @api private
var _reading_back: bool = false

## 只有原生文本及二进制资源应用已知的字符串限制。
## [br]
## @api private
var _native: bool = false

## 首个不匹配字段的位置。
## [br]
## @api private
var _failure: Variant = ""

## 仅在回读单个声明时核验该次绑定能观察到的局部引用关系。
## [br]
## @api private
var _rule: _RuleReferences


# --- 框架内部方法 ---

## 预检不访问文件。传入回读数据库时，按同一遍历顺序检查实际保存的内容。
## [br]
## @api framework_internal
## [br]
## @param source: 尚未复制或交给资源保存器的数据库。
## [br]
## @param budget: 本次目标的工作量和深度限额。
## [br]
## @param native: 是否检查 Godot 原生资源的编码限制。
## [br]
## @param loaded: 无缓存回读的暂存数据库，预检时省略。
## [br]
## @return: 可交付时为空字符串，否则为第一个错误。
## [br]
## @schema return: 空字符串或带字段路径的 GFDiagnosticMessage。
func check(
	source: GFConfigDatabaseResource,
	budget: GFConfigWorkBudget,
	native: bool,
	loaded: GFConfigDatabaseResource = null
) -> Variant:
	_budget = budget
	_native = native
	_reading_back = loaded != null
	_failure = ""
	if _visit(
		source,
		loaded if _reading_back else source,
		"database",
		0
	):
		return ""
	if not budget.is_ok():
		return GFDiagnosticMessage.get_field(
			budget.get_report(),
			"error"
		)
	return _failure


# --- 私有/辅助方法 ---

## 对空表、嵌套字段和索引使用同一比较规则。容器按值展开，限制循环和深度。
## [br]
## @api private
func _visit(
	source: Variant,
	actual: Variant,
	path: String,
	depth: int,
	named_fields: bool = false,
	native_field: bool = false
) -> bool:
	if not _budget.check_depth(depth, "resource") or not _budget.consume_work(1, "resource"):
		return false
	if typeof(source) != typeof(actual):
		return _mismatch(path)
	# Object 附加属性由引擎直接写入，文本库转二进制时无法保留裸容器的泛型。
	if (
		_native
		and _rule != null
		and native_field
	):
		if source is Array:
			var items: Array = source
			if items.is_typed():
				return _mismatch(path)
		if source is Dictionary:
			var fields: Dictionary = source
			if fields.is_typed():
				return _mismatch(path)
	if (
		_reading_back
		and _rule != null
		and not _rule.matches(source, actual)
	):
		return _mismatch(path)
	if source is Resource and actual is Resource:
		var input_resource: Resource = source
		var saved_resource: Resource = actual
		var previous: _RuleReferences = _rule
		if source is GFConfigRuleDeclaration:
			_rule = _RuleReferences.new()
		var matches: bool = _resource(
			input_resource,
			saved_resource,
			path,
			depth
		)
		_rule = previous
		return matches
	if source is Dictionary and actual is Dictionary:
		var input_map: Dictionary = source
		var saved_map: Dictionary = actual
		return _dictionary(
			input_map,
			saved_map,
			path,
			depth,
			named_fields,
			native_field
		)
	if source is Array and actual is Array:
		var source_array: Array = source
		var stored_array: Array = actual
		if source_array.size() != stored_array.size() or not source_array.is_same_typed(stored_array):
			return _mismatch(path)
		for index: int in source_array.size():
			if not _visit(
				source_array[index],
				stored_array[index],
				"%s[%d]"
				% [path, index],
				depth + 1,
				false,
				native_field
			):
				return false
		return true
	if not _budget.admit_value(source, "resource"):
		return false
	if _native:
		if (
			source is String
			or source is StringName
			or source is NodePath
		):
			if not _representable(
				str(source),
				path
			):
				return false
		elif source is PackedStringArray:
			var strings: PackedStringArray = source
			for index: int in strings.size():
				if not _representable(
					strings[index],
					"%s[%d]"
					% [path, index]
				):
					return false
	if _reading_back and not (_TYPES.same_leaf(source, actual) if _rule != null else _same_leaf(source, actual)):
		return _mismatch(path)
	return true


## 同类型值先按原生相等规则比较。is_same 对值类型逐分量识别同位置的 NaN，
## 对紧凑数组则比较存储身份，因此浮点数组需要分别核对长度和元素。
## [br]
## @api private
func _same_leaf(source: Variant, actual: Variant) -> bool:
	if source == actual:
		return true
	if typeof(source) not in [
		TYPE_PACKED_FLOAT32_ARRAY,
		TYPE_PACKED_FLOAT64_ARRAY,
		TYPE_PACKED_VECTOR2_ARRAY,
		TYPE_PACKED_VECTOR3_ARRAY,
		TYPE_PACKED_VECTOR4_ARRAY,
		TYPE_PACKED_COLOR_ARRAY,
	]:
		return is_same(source, actual)
	var count: int = len(source)
	if count != len(actual):
		return false
	for index: int in count:
		if not is_same(
			source[index],
			actual[index]
		):
			return false
	return true


## 逐项按键查找，允许保存器重新排序。映射键和映射值都需要可表示。
## [br]
## @api private
func _dictionary(
	source: Dictionary,
	actual: Dictionary,
	path: String,
	depth: int,
	named_fields: bool,
	native_field: bool
) -> bool:
	if source.size() != actual.size() or not source.is_same_typed(actual):
		return _mismatch(path)
	# 键相等并不一定同类型。保留回读键本身以核对强类型容器和 StringName。
	var saved_keys: Dictionary = {}
	if _reading_back:
		if not _budget.consume_work(
			actual.size(),
			"resource"
		):
			return false
		# 参数名由程序解释。业务嵌套映射发生重排时不能保证已有规则等价。
		if (
			_rule != null
			and not named_fields
			and source.keys() != actual.keys()
		):
			return _mismatch(path)
		for stored_key: Variant in actual:
			saved_keys[stored_key] = stored_key
	for key: Variant in source:
		var name: String = type_string(typeof(key))
		if typeof(key) in [
			TYPE_STRING,
			TYPE_STRING_NAME,
			TYPE_INT,
		]:
			name = str(key).left(96)
		var label: String = (
			"%s[%s]"
			% [path, name]
		)
		if _reading_back and not saved_keys.has(key):
			return _mismatch(label)
		if not _visit(
			key,
			saved_keys[key] if _reading_back else key,
			label,
			depth + 1,
			false,
			native_field
		):
			return false
		if not _visit(
			source[key],
			actual[key],
			label,
			depth + 1,
			false,
			native_field
		):
			return false
	return true


## 数据库、表、Schema 及列规则只比较存储字段，不要求重载后保留内存身份。
## [br]
## @api private
func _resource(
	source: Resource,
	actual: Resource,
	path: String,
	depth: int
) -> bool:
	var source_script: Script = source.get_script()
	var stored_script: Script = actual.get_script()
	if source.get_class() != actual.get_class() or not _same_script(source_script, stored_script):
		return _mismatch(path)
	# 根数据库由暂存路径加载；子资源必须保持内嵌语义或仍指向同一份外部文件。
	if _reading_back and depth > 0:
		if source.is_built_in() != actual.is_built_in():
			return _mismatch(path)
		if not source.is_built_in() and source.resource_path != actual.resource_path:
			return _mismatch(path)
	if source is GFConfigTableResource:
		var table: GFConfigTableResource = source
		path += "(%s)" % table.get_table_key()
	if _rule != null and source.get_meta_list() != actual.get_meta_list():
		return _mismatch(path)
	if source is GFConfigRuleDeclaration:
		var declaration: GFConfigRuleDeclaration = source
		var other: GFConfigRuleDeclaration = actual as GFConfigRuleDeclaration
		if (
			not declaration.has_storable_parameters()
			or other == null
			or not other.is_well_formed()
		):
			return _mismatch(path)
	for field: StringName in _TYPES.stored_fields(source):
		if (
			field == &"script"
			or field == &"resource_scene_unique_id"
			or (
				_rule == null
				and str(field).begins_with("metadata/")
			)
		):
			continue
		var value: Variant = source.get(field)
		var stored: Variant = actual.get(field) if _reading_back else value
		if not _visit(
			value,
			stored,
			path + "." + str(field),
			depth + 1,
			source is GFConfigRuleDeclaration and field == &"parameters",
			not source is GFConfigRuleDeclaration or str(field).begins_with("metadata/")
		):
			return false
	return true


## 外部脚本由加载器复用，内嵌脚本回读后以脚本语言和源文核对。
## [br]
## @api private
func _same_script(source: Script, actual: Script) -> bool:
	if source == actual:
		return true
	return (
		source != null
		and actual != null
		and source.is_built_in()
		and actual.is_built_in()
		and source.get_class() == actual.get_class()
		and source.has_source_code()
		and actual.has_source_code()
		and source.source_code == actual.source_code
	)


## Godot 读取资源字符串时会消费开头的 UTF-8 签名，正文中的同一字符可以保留。
## [br]
## @api private
func _representable(value: String, path: String) -> bool:
	if not value.begins_with("\uFEFF"):
		return true
	_failure = GFDiagnosticMessage.create(
		"config_pipeline.resource_leading_bom",
		"配置资源无法无损保存 %s 中以 U+FEFF 开头的字符串。",
		[path]
	)
	return false


## 只保留第一次差异所在的业务字段。
## [br]
## @api private
func _mismatch(path: String) -> bool:
	_failure = GFDiagnosticMessage.create(
		"config_pipeline.resource_readback_mismatch",
		"配置资源回读内容与原始数据不一致：%s。",
		[path]
	)
	return false


## 只在一条声明内建立双向对应。候选桶只用于加速，重复引用以实际身份判断。
class _RuleReferences extends RefCounted:
	var _inputs: _TYPES.CandidateIndex = _TYPES.CandidateIndex.new()
	var _outputs: _TYPES.CandidateIndex = _TYPES.CandidateIndex.new()
	var _resources: Dictionary[Resource, Resource] = {}
	var _owners: Dictionary[Resource, Resource] = {}


	func matches(source: Variant, actual: Variant) -> bool:
		if source is Resource and actual is Resource:
			var left: Resource = source
			var right: Resource = actual
			if _resources.has(left) or _owners.has(right):
				return _resources.get(left) == right and _owners.get(right) == left
			_resources[left] = right
			_owners[right] = left
			return true
		if not _TYPES.is_container(source):
			return true
		if source is Array and actual is Array:
			var items: Array = source
			var stored: Array = actual
			if items.is_read_only() != stored.is_read_only():
				return false
		if source is Dictionary and actual is Dictionary:
			var fields: Dictionary = source
			var saved: Dictionary = actual
			if fields.is_read_only() != saved.is_read_only():
				return false
		return _pair(
			_inputs,
			source,
			actual
		) and _pair(
			_outputs,
			actual,
			source
		)


	func _pair(
		index: _TYPES.CandidateIndex,
		source: Variant,
		target: Variant
	) -> bool:
		var bucket: Array = index.bucket(source)
		for pair: Array in bucket:
			if is_same(
				pair[0],
				source
			):
				return is_same(
					pair[1],
					target
				)
		bucket.append([source, target])
		return true
