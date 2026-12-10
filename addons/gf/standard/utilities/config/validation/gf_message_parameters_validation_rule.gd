@tool
## 逐行校验多语言消息声明，可挂在配置表 Schema 的 record_validation_rules。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @category resource_definition
class_name GFMessageParametersValidationRule
extends GFConfigValidationRule


# --- 常量 ---

## 编译代次标记。每次 GDScript 重编译都会创建新的只读数组。
## [br]
## @api private
const _MESSAGE_PARAMETERS_VALIDATION_RULE_UNIT: Array[StringName] = []


# --- 导出变量 ---

## 用于取得消息名称的列。
## [br]
## @api public
## [br]
## @since unreleased
@export var key_field: StringName = &"id"

## 存放每种语言译文的列名。
## [br]
## @api public
## [br]
## @since unreleased
@export var locales: PackedStringArray = PackedStringArray()

## 每个词条的参数及允许缺译的语言。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @schema contracts: 词条映射到 required、optional、allow_missing_locales 三组名称。
@export var contracts: Dictionary = {}

## 与显示端一致的起始分隔符。
## [br]
## @api public
## [br]
## @since unreleased
@export var variable_prefix: String = "{{"

## 与显示端一致的结束分隔符。
## [br]
## @api public
## [br]
## @since unreleased
@export var variable_suffix: String = "}}"

## 与显示端一致的标记起始分隔符。
## [br]
## @api public
## [br]
## @since unreleased
@export var token_prefix: String = ":"

## 与显示端一致的标记结束分隔符。
## [br]
## @api public
## [br]
## @since unreleased
@export var token_suffix: String = ":"

## 与显示端 escape_policy 相同的语法策略。
## [br]
## @api public
## [br]
## @since unreleased
@export var escape_policy: GFTextPlaceholders.EscapePolicy = GFTextPlaceholders.EscapePolicy.NONE


# --- Godot 生命周期方法 ---

## 记录本编译单元的执行来源，供制作工具按需核验。
## [br]
## @api private
static func _static_init() -> void:
	GFCompiledScriptSource.capture(_static_init, &"_MESSAGE_PARAMETERS_VALIDATION_RULE_UNIT")


# --- 公共方法 ---

## 为此具体规则声明可复用的配置和文件依赖。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @return 本实现的缓存证据。
## [br]
## @schema return: GFConfigValidationRule.get_cache_evidence() 声明的 Dictionary。
func get_cache_evidence() -> Dictionary:
	return {
		"implementation": GFMessageParametersValidationRule,
		"configuration_key": "",
		"files": PackedStringArray(["res://addons/gf/standard/foundation/text/gf_text_placeholders.gd"]),
	}


## 返回使当前消息契约能够参与输入摘要的完整声明。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @return: 规则描述。
## [br]
## @schema return: 基础规则字段以及 key_field、locales、contracts、variable_prefix、variable_suffix、token_prefix、token_suffix 和 escape_policy。
func describe() -> Dictionary:
	var result: Dictionary = super.describe()
	result.merge(
		{
			"key_field": key_field,
			"locales": locales.duplicate(),
			"contracts": contracts.duplicate(true),
			"variable_prefix": variable_prefix,
			"variable_suffix": variable_suffix,
			"token_prefix": token_prefix,
			"token_suffix": token_suffix,
			"escape_policy": escape_policy,
		}
	)
	return result


# --- 可重写钩子 / 虚方法 ---

## 给消息参数规则分配固定标识。
## [br]
## @api protected
## [br]
## @since unreleased
## [br]
## @return: 规则标识。
func _get_default_rule_id() -> StringName:
	return &"message_parameters"


## 按词条声明核对每种语言的译文，并将缺失或未知参数写入对应单元格的问题列表。
## [br]
## @api protected
## [br]
## @since unreleased
## [br]
## @param record: 包含词条和译文的作者记录。
## [br]
## @schema record: 词条列和 locales 指定的译文列。
## [br]
## @param context: 当前表行的来源位置。
## [br]
## @schema context: 可包含表名、行号、来源文件及工作表。
## [br]
## @param report: 收集本条记录问题的验证报告。
## [br]
## @schema report: GFConfigValidationReport 的 issues、错误和警告计数。
func _validate_record(
	record: Dictionary,
	context: Dictionary,
	report: Dictionary
) -> void:
	var key: String = str(record.get(key_field, ""))
	var declaration: Variant = contracts.get(key)
	if (
		not declaration is Dictionary
		or locales.is_empty()
		or variable_prefix.is_empty()
		or variable_suffix.is_empty()
	):
		_add_issue(
			report,
			context,
			"message_contract_missing",
			"词条 %s 缺少有效参数契约或语言设置。" % key
		)
		return
	var contract: Dictionary = declaration
	var allowed: Dictionary = {}
	var required: Dictionary = {}
	var absent_locales: Dictionary = {}
	for entry: String in [
		"required",
		"optional",
		"allow_missing_locales",
	]:
		var names: Variant = contract.get(entry, [])
		if not (names is Array or names is PackedStringArray):
			_add_issue(
				report,
				context,
				"message_contract_invalid",
				"词条 %s 的 %s 应为名称数组。"
				% [key, entry]
			)
			return
		for name: Variant in names:
			if (
				not (
					name is String
					or name is StringName
				)
				or str(name).is_empty()
			):
				_add_issue(
					report,
					context,
					"message_contract_invalid",
					"参数或语言名称必须为非空文本。"
				)
				return
			if entry == "allow_missing_locales":
				absent_locales[str(name)] = true
			else:
				allowed[str(name)] = true
				if entry == "required":
					required[str(name)] = true
	for locale: String in locales:
		var value: Variant = record.get(locale)
		var location: Dictionary = context.duplicate()
		location.merge(
			{
				"field": StringName(locale),
				"locale": locale,
				"message_key": key,
			},
			true
		)
		if value != null and not value is String:
			_add_issue(
				report,
				location,
				"message_translation_invalid",
				"译文必须为文本。"
			)
			continue
		var message: String = value if value != null else ""
		if message.is_empty():
			if not absent_locales.has(locale):
				_add_issue(
					report,
					location,
					"message_translation_missing",
					"词条 %s 缺少 %s 译文。"
					% [key, locale]
				)
			continue
		var seen: Dictionary = {}
		var parameters: Array[Dictionary] = []
		for node: Dictionary in GFTextPlaceholders.parse(
			message,
			{
				"variable_prefix": variable_prefix,
				"variable_suffix": variable_suffix,
				"token_prefix": token_prefix,
				"token_suffix": token_suffix,
				"escape_policy": escape_policy,
			}
		):
			if node.kind == "variable":
				parameters.append(node)
			elif node.kind == "token":
				for part: Dictionary in GFVariantData.get_option_array(node, "parts"):
					if part.kind == "variable":
						parameters.append(part)
		for parameter: Dictionary in parameters:
			var name: String = parameter.text
			seen[name] = true
			if not allowed.has(name):
				location.merge(
					{ "parameter": name, "offset": parameter.offset },
					true
				)
				_add_issue(
					report,
					location,
					"message_parameter_unknown",
					"%s / %s 使用了未知参数 %s。"
					% [
						locale,
						key,
						name,
					]
				)
		for name: String in required:
			if not seen.has(name):
				location.merge(
					{ "parameter": name, "offset": -1 },
					true
				)
				_add_issue(
					report,
					location,
					"message_parameter_missing",
					"%s / %s 缺少参数 %s。"
					% [
						locale,
						key,
						name,
					]
				)
