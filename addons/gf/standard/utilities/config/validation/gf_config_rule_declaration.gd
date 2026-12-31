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
	if program == null or not program.can_instantiate():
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
	var paths: Array = [(GFConfigRuleDeclaration as GDScript).resource_path]
	for program: GDScript in _builtins():
		paths.append(program.resource_path)
	return paths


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
	result["parameters"] = parameters.duplicate_deep(Resource.DEEP_DUPLICATE_ALL)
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


## 校验程序可以修改本次执行参数，不能取得数据库的可写对象。
## [br]
## @api private
func _bind(program: GDScript) -> GFConfigValidationRule:
	if program == null or not program.can_instantiate():
		return null
	var rule: GFConfigValidationRule = program.new()
	if rule == null:
		return null
	var attributes: Dictionary = {}
	for name: StringName in get_meta_list():
		attributes[name] = get_meta(name)
	var arguments: Dictionary = {
		"fields": parameters,
		"metadata": metadata,
		"attributes": attributes,
	}.duplicate_deep(Resource.DEEP_DUPLICATE_ALL)
	rule.resource_name = resource_name
	rule.resource_local_to_scene = resource_local_to_scene
	for name: StringName in attributes:
		rule.set_meta(
			name,
			arguments.attributes[name]
		)
	rule.rule_id = rule_id
	rule.enabled = enabled
	rule.severity = severity
	rule.allow_null = allow_null
	rule.metadata = arguments.metadata
	var fields: Dictionary = arguments.fields
	for key: StringName in fields:
		if key == &"script" or not key in rule:
			return null
		rule.set(
			key,
			fields[key]
		)
	return rule


## 缺少程序是绑定错误，即使业务规则是警告级也不能当作校验通过。
## [br]
## @api private
func _unbound(context: Dictionary) -> Dictionary:
	var report: Dictionary = _make_report(context)
	_CONFIG_VALIDATION_REPORT.new().add_issue(
		report,
		"error",
		"rule_program_unavailable",
		GFVariantData.get_option_string_name(context, "table_name"),
		context.get("row_key"),
		GFVariantData.get_option_string_name(context, "field"),
		"Rule program unavailable: %s" % program_id,
		{ "program_id": program_id, "rule_id": rule_id }
	)
	_finalize_report(report, context)
	return report
