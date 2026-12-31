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


# --- 静态变量 ---

## 项目在执行已编译的规则之前登记实际脚本，卸载时解除登记。
## [br]
## @api private
static var _programs: Dictionary[StringName, GDScript] = {}


# --- 导出变量 ---

## 程序的稳定标识，和业务诊断所用的 rule_id 分开。
## [br]
## @api public
@export_storage var program_id: StringName

## 自定义规则的存储属性。通用字段由规则基类提供。
## [br]
## @api public
@export_storage var parameters: Dictionary = {}


# --- 公共方法 ---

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


## 只有执行入口可以查找已注册的项目程序。
## [br]
## @api private
func _resolve() -> GFConfigValidationRule:
	var program: GDScript = _programs.get(program_id)
	return _bind(program if program != null else _builtin(program_id))


## 在任何项目赋值前确认参数完整性。只有独立物化且与原声明一致的实例可以执行。
## [br]
## @api private
func _bind(program: GDScript) -> GFConfigValidationRule:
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
	rule.resource_name = resource_name
	rule.resource_local_to_scene = resource_local_to_scene
	for name: StringName in arguments.attributes:
		rule.set_meta(
			name,
			arguments.attributes[name]
		)
	rule.rule_id = rule_id
	rule.enabled = enabled
	rule.severity = severity
	rule.allow_null = allow_null
	rule.metadata = arguments.metadata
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
	var missing: bool = not _programs.has(program_id) and _builtin(program_id) == null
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
