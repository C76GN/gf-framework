@tool

## GFConfigRuleDeclaration: 编译后保存在表结构中的校验声明。
##
## 读取声明只需要程序标识和参数。执行校验时才从受信任的注册表创建独立规则。
## [br]
## @api public
## [br]
## @category resource_definition
## [br]
## @since unreleased
class_name GFConfigRuleDeclaration
extends GFConfigValidationRule


# --- 常量 ---

## 规则执行、编辑摘要与 IR 共用同一声明物化器。
## [br]
## @api private
const _SNAPSHOT = preload("../gf_config_value_snapshot.gd")

## 存储字段和构造条件与编译时一致。
## [br]
## @api private
const _TYPES = preload("../gf_config_value_types.gd")

## 仅转换声明参数。实际程序由注册表绑定。
## [br]
## @api private
const _VALUES = preload("../gf_config_rule_values.gd")


# --- 静态变量 ---

## 项目在执行已编译的规则之前登记实际脚本，卸载时解除登记。
## [br]
## @api private
static var _programs: Dictionary[StringName, GDScript] = {}


# --- 导出变量 ---

## 自定义规则的存储属性。通用字段由规则基类提供。
## [br]
## @api public
var parameters: Dictionary = {}

## 无法读取的声明不能变成空参程序。
## [br]
## @api private
var _decoded: bool = true

## 仅作者校验期间绑定，声明快照、IR 和落盘数据均不带程序对象。
## [br]
## @api private
var _validation_program: GDScript

## 以参数声明替代原生泛型的隐式序列化。显式空映射也有自己的根节点。
## [br]
## @api private
@export_storage var _parameter_values: Array:
	get:
		return _VALUES.encode({ "fields": parameters, "metadata": metadata }) if _decoded else []
	set(rows):
		var decoded: Variant = _VALUES.decode(rows)
		_decoded = decoded is Dictionary
		if _decoded:
			var arguments: Dictionary = decoded
			_decoded = (
				arguments.size() == 2
				and arguments.get("fields") is Dictionary
				and arguments.get("metadata") is Dictionary
			)
			if _decoded:
				parameters = arguments.fields
				metadata = arguments.metadata
				return
		parameters = {}
		metadata = {}


# --- Godot 生命周期方法 ---

## 参数和规则元数据可以使用同一个局部声明。不能再让引擎独立写入一份无类型的副本。
## [br]
## @api private
func _validate_property(property: Dictionary) -> void:
	if property.name == &"metadata":
		var usage: int = property.usage
		property.usage = usage & ~PROPERTY_USAGE_STORAGE


# --- 公共方法 ---

## 提取作者规则。纯内存副本可直接使用当前脚本，交付必须有稳定标识。
## [br]
## @api framework_internal
static func capture(source: GFConfigValidationRule, require_id: bool = true) -> GFConfigRuleDeclaration:
	var script: GDScript = source.get_script()
	if script == GFConfigRuleDeclaration:
		var saved: GFConfigRuleDeclaration = source as GFConfigRuleDeclaration
		return saved if saved.is_well_formed() else null
	if script == null or not _TYPES.can_construct(script):
		return null
	var rule: GFConfigRuleDeclaration = GFConfigRuleDeclaration.new()
	rule.program_id = _program_key(source)
	if require_id and not _matches_program(rule.program_id, script):
		return null
	rule.rule_id = source.get_rule_id()
	rule.severity = source.severity
	rule.enabled = source.enabled
	rule.allow_null = source.allow_null
	rule.metadata = source.metadata
	rule.resource_name = source.resource_name
	rule.resource_local_to_scene = source.resource_local_to_scene
	for name: StringName in source.get_meta_list():
		rule.set_meta(
			name,
			source.get_meta(name)
		)
	for info: Dictionary in GFConfigRuleDeclaration.parameter_definitions(source):
		var key: StringName = info.name
		rule.parameters[key] = source.get(key)
	return rule


## 缺少程序标识或参数损坏时禁止执行和再次封存。
## [br]
## @api framework_internal
func is_well_formed() -> bool:
	return program_id != &"" and _decoded


## 在保存前确认能生成声明。空参数表本身也占一个节点。
## [br]
## @api framework_internal
func has_storable_parameters() -> bool:
	return is_well_formed() and not _parameter_values.is_empty()


## 程序名称只来自作者声明、内置类型或独立脚本路径。进程登记仅在绑定时核对。
## [br]
## @api framework_internal
static func _program_key(source: GFConfigValidationRule) -> StringName:
	if source is GFConfigRuleDeclaration:
		return source.program_id
	var script: GDScript = source.get_script()
	if script == null:
		return &""
	if script in _builtins():
		var name: StringName = script.get_global_name()
		return name if source.program_id in [&"", name] else &""
	if source.program_id == &"":
		return StringName(script.resource_path)
	return source.program_id if _builtin(source.program_id) == null else &""


## 同一作者程序不能由宿主和执行端解释为不同标识。无登记的编译端可使用声明的脚本。
## [br]
## @api framework_internal
static func _matches_program(key: StringName, program: GDScript) -> bool:
	if (
		key == &""
		or program == null
		or _programs.get(key, program) != program
	):
		return false
	var registered: Variant = _programs.find_key(program)
	return registered == null or registered == key


## 固定校验声明与本次已确定的程序。执行状态不进入声明。
## [br]
## @api private
static func _freeze_rule(source: GFConfigValidationRule) -> GFConfigRuleDeclaration:
	var declaration: GFConfigRuleDeclaration = capture(source)
	if declaration == null:
		return null
	var program: GDScript
	if source is GFConfigRuleDeclaration:
		program = declaration._validation_program
		if program == null:
			program = _programs.get(
				declaration.program_id,
				_builtin(declaration.program_id)
			)
	else:
		program = source.get_script()
	if not _matches_program(declaration.program_id, program):
		return null
	var frozen: GFConfigRuleDeclaration = copy_rule(declaration) as GFConfigRuleDeclaration
	# 空表也要完成一次绑定验证。此处只保留程序入口，不复用可变实例。
	if frozen == null or frozen._bind(program) == null:
		return null
	frozen._validation_program = program
	return frozen


## 作者规则沿用完整绑定，编译后的声明只复制数据，不构造业务程序。
## [br]
## @api framework_internal
static func copy_rule(source: GFConfigValidationRule) -> GFConfigValidationRule:
	var declaration: GFConfigRuleDeclaration = capture(source, false)
	if declaration == null:
		return null
	if not source is GFConfigRuleDeclaration:
		var script: GDScript = source.get_script()
		# 独立编辑副本应保留作者是否指定标识的选择。
		declaration.program_id = source.program_id
		return declaration._bind(script)
	var binding: _SNAPSHOT.Binding = _SNAPSHOT.Binding.new()
	var copy: Variant = binding.materialize(_arguments(source, declaration.parameters))
	if not copy is Dictionary:
		return null
	var arguments: Dictionary = copy
	var result: GFConfigRuleDeclaration = GFConfigRuleDeclaration.new()
	result._validation_program = declaration._validation_program
	result.parameters = arguments.fields
	declaration._apply_common(result, arguments)
	return result if binding.matches(_arguments(result, result.parameters)) else null


## 登记可用于执行声明的项目规则。同名不同实现不能覆盖已有登记。
## [br]
## @api public
## [br]
## @param program: 支持无参数构造的校验脚本。
## @param identifier: 默认使用脚本路径。内部类需在编译和运行时使用相同的显式标识。
## @return 实现与标识可用时返回 true。
static func register_program(program: GDScript, identifier: StringName = &"") -> bool:
	if (
		program == null
		or not program.can_instantiate()
		or not _TYPES.can_construct(program)
	):
		return false
	var key: StringName = identifier if identifier != &"" else StringName(program.resource_path)
	if (
		key == &""
		or _builtin(key) != null
		or _programs.get(key, program) != program
	):
		return false
	var base: Script = program
	while base != GFConfigValidationRule:
		if base == null or base == GFConfigRuleDeclaration:
			return false
		base = base.get_base_script()
	if _programs.has(key):
		return true
	if _programs.find_key(program) != null:
		return false
	_programs[key] = program
	return true


## 仅注销项目本次登记的实现。
## [br]
## @api public
## [br]
## @param program: 已登记的校验脚本。
static func unregister_program(program: GDScript) -> void:
	var key: Variant = _programs.find_key(program)
	if key != null:
		var _removed: bool = _programs.erase(key)


## 生成项目或内置程序的标识。读取声明不会自动加载项目脚本。
## [br]
## @api framework_internal
static func identify(program: GDScript) -> StringName:
	if program in _builtins():
		return program.get_global_name()
	var key: Variant = _programs.find_key(program)
	if key != null:
		return StringName(str(key))
	return StringName(program.resource_path)


## 返回与内置程序登记相同的实现清单，供编译阶段复核。
## [br]
## @api framework_internal
static func program_dependencies() -> Array:
	var paths: Array = [
		(GFConfigRuleDeclaration as GDScript).resource_path,
		(_SNAPSHOT as GDScript).resource_path,
		(_VALUES as GDScript).resource_path,
		(_TYPES as GDScript).resource_path,
	]
	for program: GDScript in _builtins():
		paths.append(program.resource_path)
	return paths


## 编译和执行共用参数定义。字段顺序来自已登记的程序，文件中的参数按名称查找。
## [br]
## @api framework_internal
static func parameter_definitions(rule: GFConfigValidationRule) -> Array[Dictionary]:
	var fields: Array[Dictionary] = []
	for info: Dictionary in rule.get_property_list():
		if not (GFVariantData.get_option_int(info, "usage") & PROPERTY_USAGE_STORAGE):
			continue
		var key: StringName = GFVariantData.get_option_string_name(info, "name")
		if key in [
			&"script",
			&"resource_local_to_scene",
			&"resource_name",
			&"program_id",
			&"rule_id",
			&"severity",
			&"enabled",
			&"allow_null",
			&"metadata",
		] or str(key).begins_with("metadata/"):
			continue
		fields.append(info)
	return fields


## 获取内置规则的编辑提示。项目实现不会通过此入口实例化。
## [br]
## @api framework_internal
func builtin_constraints() -> GFConfigValidationRule:
	return _bind(_builtin(program_id))


## 仅描述声明，不执行校验代码。
## [br]
## @api public
## [br]
## @return 声明摘要。
## @schema return: Dictionary，包含基础规则字段、program_id 和 parameters。
func describe() -> Dictionary:
	var result: Dictionary = super.describe()
	var _removed: bool = result.erase("script_path")
	result["program_id"] = program_id
	var binding: _SNAPSHOT.Binding = _SNAPSHOT.Binding.new()
	var copy: Variant = binding.materialize({ "fields": parameters, "metadata": metadata })
	var fields: Dictionary = copy if copy is Dictionary else {}
	if copy is Dictionary and binding.matches(fields):
		result["parameters"] = fields.fields
		result["metadata"] = fields.metadata
	else:
		result["parameters"] = null
		result["metadata"] = null
	return result


## 使用单独的规则实例校验字段。
## [br]
## @api public
## [br]
## @param value: 字段值。
## @param context: 校验上下文。
## @return 规则报告。程序不可用时返回错误。
## @schema context: Dictionary，沿用 GFConfigValidationRule 的校验上下文。
## @schema return: Dictionary，包含 ok、issues 等校验报告字段。
func validate_value(value: Variant, context: Dictionary = {}) -> Dictionary:
	if not enabled:
		return _make_report(context)
	var rule: GFConfigValidationRule = _resolve()
	return rule.validate_value(value, context) if rule != null else _unbound(context)


## 使用单独的规则实例校验记录。
## [br]
## @api public
## [br]
## @param record: 数据记录。
## @param context: 校验上下文。
## @return 校验报告。
## @schema record: Dictionary，字段名映射到业务值。
## @schema context: Dictionary，沿用 GFConfigValidationRule 的校验上下文。
## @schema return: Dictionary，包含 ok、issues 等校验报告字段。
func validate_record(record: Dictionary, context: Dictionary = {}) -> Dictionary:
	if not enabled:
		return _make_report(context)
	var rule: GFConfigValidationRule = _resolve()
	return rule.validate_record(record, context) if rule != null else _unbound(context)


## 使用单独的规则实例校验整表。
## [br]
## @api public
## [br]
## @param rows: 表记录列表。
## @param context: 校验上下文。
## @return 校验报告。
## @schema rows: Array[Dictionary]，每项为一条记录。
## @schema context: Dictionary，沿用 GFConfigValidationRule 的校验上下文。
## @schema return: Dictionary，包含 ok、issues 等校验报告字段。
func validate_table(rows: Array[Dictionary], context: Dictionary = {}) -> Dictionary:
	if not enabled:
		return _make_report(context)
	var rule: GFConfigValidationRule = _resolve()
	return rule.validate_table(rows, context) if rule != null else _unbound(context)


# --- 私有方法 ---

## 内置程序由框架登记，数据文件不能指定要加载的脚本。
## [br]
## @api private
static func _builtins() -> Array[GDScript]:
	return [
		GFConfigValidationRule,
		GFConfigRangeValidationRule,
		GFConfigSetValidationRule,
		GFConfigSizeValidationRule,
		GFConfigRegexValidationRule,
		GFConfigNotDefaultValidationRule,
		GFConfigResourcePathValidationRule,
		GFConfigLocalizationKeyValidationRule,
		GFMessageParametersValidationRule,
	]


## 仅从框架固定的程序集中查找。
## [br]
## @api private
static func _builtin(key: StringName) -> GDScript:
	for program: GDScript in _builtins():
		if program.get_global_name() == key:
			return program
	return null


## 只从已经验证的参数副本设置规则通用字段。
## [br]
## @api private
func _apply_common(rule: GFConfigValidationRule, arguments: Dictionary) -> void:
	rule.resource_name = resource_name
	rule.resource_local_to_scene = resource_local_to_scene
	for name: StringName in arguments.attributes:
		rule.set_meta(
			name,
			arguments.attributes[name]
		)
	rule.program_id = program_id
	rule.rule_id = rule_id
	rule.enabled = enabled
	rule.severity = severity
	rule.allow_null = allow_null
	rule.metadata = arguments.metadata


## 仅在执行校验时解析程序。
## [br]
## @api private
func _resolve() -> GFConfigValidationRule:
	if _validation_program != null:
		return _bind(_validation_program)
	var program: GDScript = _programs.get(program_id)
	return _bind(program if program != null else _builtin(program_id))


## 在任何项目赋值前确认参数完整性。只有独立物化且与原声明一致的实例可以执行。
## [br]
## @api private
func _bind(program: GDScript) -> GFConfigValidationRule:
	if not _decoded:
		return null
	if (
		program == null
		or not program.can_instantiate()
		or not _TYPES.can_construct(program)
	):
		return null
	var rule: GFConfigValidationRule = program.new()
	if rule == null:
		return null
	var definitions: Array[Dictionary] = parameter_definitions(rule)
	if definitions.size() != parameters.size():
		return null
	var ordered: Dictionary = {}
	for info: Dictionary in definitions:
		var key: StringName = info.name
		if not parameters.has(key) or not _accepts_parameter(
			info,
			parameters[key],
			rule.get(key)
		):
			return null
		ordered[key] = parameters[key]
	var binding: _SNAPSHOT.Binding = _SNAPSHOT.Binding.new()
	var copy: Variant = binding.materialize(_arguments(self, ordered))
	if not copy is Dictionary:
		return null
	var arguments: Dictionary = copy
	_apply_common(rule, arguments)
	var inputs: Dictionary = arguments.fields
	if not rule._bind_parameters(inputs):
		return null
	var actual: Dictionary = {}
	for info: Dictionary in parameter_definitions(rule):
		var key: StringName = info.name
		actual[key] = rule.get(key)
	if not binding.matches(_arguments(rule, actual)):
		return null
	return rule


## 绑定前后用同一形状核对业务参数、通用字段和资源元数据。
## [br]
## @api private
static func _arguments(rule: GFConfigValidationRule, fields: Dictionary) -> Dictionary:
	var attributes: Dictionary = {}
	for name: StringName in rule.get_meta_list():
		attributes[name] = rule.get_meta(name)
	return {
		"fields": fields,
		"attributes": attributes,
		"metadata": rule.metadata,
		"program_id": rule.program_id,
		"rule_id": rule.rule_id,
		"enabled": rule.enabled,
		"severity": rule.severity,
		"allow_null": rule.allow_null,
		"resource_name": rule.resource_name,
		"local": rule.resource_local_to_scene,
	}


## 不允许赋值时隐式转换、错误的资源子类或不匹配的强类型容器。
## [br]
## @api private
static func _accepts_parameter(
	info: Dictionary,
	value: Variant,
	current: Variant
) -> bool:
	var kind: int = info.type
	if kind == TYPE_NIL:
		return true
	if kind == TYPE_OBJECT:
		if value == null:
			return true
		if not value is Resource:
			return false
		var resource: Resource = value
		var expected: StringName = info.class_name
		return expected == &"" or resource.is_class(expected)
	if typeof(value) != kind:
		return false
	if current is Array and value is Array:
		var items: Array = current
		var elements: Array = value
		return not items.is_typed() or items.is_same_typed(elements)
	if current is Dictionary and value is Dictionary:
		var mapping: Dictionary = current
		var fields: Dictionary = value
		return not mapping.is_typed() or mapping.is_same_typed(fields)
	return true


## 缺少程序和绑定失败各自给出错误。业务规则的警告级别不能放宽该检查。
## [br]
## @api private
func _unbound(context: Dictionary) -> Dictionary:
	var missing: bool = (
		_validation_program == null
		and not _programs.has(program_id)
		and _builtin(program_id) == null
	)
	var message: String = "Rule program unavailable: %s" if missing else "Rule parameter binding failed: %s"
	var report: Dictionary = _make_report(context)
	_CONFIG_VALIDATION_REPORT.new().add_issue(
		report,
		"error",
		"rule_program_unavailable" if missing else "rule_parameter_mismatch",
		GFVariantData.get_option_string_name(context, "table_name"),
		context.get("row_key"),
		GFVariantData.get_option_string_name(context, "field"),
		message % program_id,
		{ "program_id": program_id, "rule_id": rule_id }
	)
	_finalize_report(report, context)
	return report
