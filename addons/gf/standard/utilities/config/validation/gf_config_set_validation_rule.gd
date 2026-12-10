@tool

## GFConfigSetValidationRule: 值集合校验规则。
##
## 用于限制字段值必须出现在一个显式白名单中，不解释白名单背后的业务含义。
## [br]
## @api public
## [br]
## @category resource_definition
## [br]
## @since 3.17.0
class_name GFConfigSetValidationRule
extends GFConfigValidationRule


# --- 常量 ---

## 编译代次标记。每次 GDScript 重编译都会创建新的只读数组。
## [br]
## @api private
const _CONFIG_SET_VALIDATION_RULE_UNIT: Array[StringName] = []

## 验证报告可直接包含的允许值数量上限。
## [br]
## @api private
## [br]
const _SUPPORTED_VALUES_INLINE_LIMIT: int = 32


# --- 导出变量 ---

## 允许出现的值列表。
## [br]
## @api public
## [br]
## @schema allowed_values: Array，包含当前规则允许的 Variant 值。
@export var allowed_values: Array = []

## 字符串比较是否区分大小写。
## [br]
## @api public
@export var case_sensitive: bool = true


# --- 私有变量 ---

## 缓存允许值对应的比较键查找表。
## [br]
## @api private
## [br]
var _lookup_cache: Dictionary = {}

## 记录允许值及大小写设置的签名，用于检测缓存是否过期。
## [br]
## @api private
## [br]
var _lookup_signature: String = ""


# --- Godot 生命周期方法 ---

## 记录本编译单元的执行来源，供制作工具按需核验。
## [br]
## @api private
static func _static_init() -> void:
	GFCompiledScriptSource.capture(_static_init, &"_CONFIG_SET_VALIDATION_RULE_UNIT")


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
		"implementation": GFConfigSetValidationRule,
		"configuration_key": "",
		"files": PackedStringArray(),
	}


## 导出规则摘要。
## [br]
## @api public
## [br]
## @return 规则摘要字典。
## [br]
## @schema return: Dictionary，包含基础规则字段、allowed_values 和 case_sensitive。
func describe() -> Dictionary:
	var result: Dictionary = super.describe()
	result["allowed_values"] = GFVariantData.duplicate_graph(allowed_values)
	result["case_sensitive"] = case_sensitive
	return result


# --- 可重写钩子 / 虚方法 ---

## 返回集合规则的默认稳定标识。
## [br]
## @api protected
## [br]
## @return 默认规则标识。
func _get_default_rule_id() -> StringName:
	return &"set"


## 校验单个字段值是否属于允许集合。
## [br]
## @api protected
## [br]
## @since 3.17.0
## [br]
## @param value: 待校验值。
## [br]
## @param context: 校验上下文。
## [br]
## @param report: 当前校验报告。
## [br]
## @schema value: Variant，与 allowed_values 比较的字段值。
## [br]
## @schema context: Dictionary，可包含 table_name、row_key、field、source、line 和 column 字段。
## [br]
## @schema report: GFConfigValidationReport 兼容 Dictionary，会被当前规则修改。
func _validate_value(
	value: Variant,
	context: Dictionary,
	report: Dictionary
) -> void:
	var lookup: Dictionary = _build_lookup()
	if not lookup.has(_make_comparison_key(value)):
		_add_issue(
			report,
			_make_issue_context(context, value),
			"set_value_not_allowed",
			GFDiagnosticMessage.create("config_pipeline.the_value_is_not_in_the_allowed_set", "值不在允许集合中。")
		)


# --- 私有/辅助方法 ---

## 在签名变化时重建允许值查找表，否则复用缓存。
## [br]
## @api private
## [br]
func _build_lookup() -> Dictionary:
	var signature: String = _make_lookup_signature()
	if signature == _lookup_signature:
		return _lookup_cache

	var lookup: Dictionary = {}
	for value: Variant in allowed_values:
		lookup[_make_comparison_key(value)] = true
	_lookup_cache = lookup
	_lookup_signature = signature
	return lookup


## 按大小写设置规范化字符串值，否则使用带类型的 Variant 键。
## [br]
## @api private
## [br]
func _make_comparison_key(value: Variant) -> String:
	if (
		not case_sensitive
		and (
			typeof(value) == TYPE_STRING
			or typeof(value) == TYPE_STRING_NAME
		)
	):
		return "string:%s" % GFVariantData.to_text(value).to_lower()
	return _make_variant_key(value)


## 复制诊断上下文并按数量限制内联展示允许值。
## [br]
## @api private
## [br]
func _make_issue_context(context: Dictionary, value: Variant) -> Dictionary:
	var issue_context: Dictionary = context.duplicate(true)
	issue_context["value"] = GFVariantData.duplicate_graph(value)
	issue_context["actual_value"] = GFVariantData.duplicate_graph(value)
	if allowed_values.size() <= _SUPPORTED_VALUES_INLINE_LIMIT:
		issue_context["supported_values"] = GFVariantData.duplicate_graph(allowed_values)
	else:
		var summary: Dictionary = GFReportValueCodec.make_collection_summary(
			allowed_values,
			{ "sample_count": _SUPPORTED_VALUES_INLINE_LIMIT, "encode_dictionary_keys": true, }
		)
		issue_context["supported_values_count"] = GFVariantData.get_option_int(summary, "count")
		issue_context["supported_values_sample"] = GFVariantData.get_option_array(summary, "sample")
		issue_context["supported_values_preview_hash"] = GFVariantData.get_option_string(summary, "encoded_preview_hash")
		issue_context["supported_values_truncated"] = true
	return issue_context


## 根据大小写设置和允许值构造缓存有效性签名。
## [br]
## @api private
## [br]
func _make_lookup_signature() -> String:
	var parts: PackedStringArray = PackedStringArray()
	var _case_sensitive_appended: bool = parts.append("case:%s" % str(case_sensitive))
	for value: Variant in allowed_values:
		var _value_appended: bool = parts.append(var_to_str(value))
	return "|".join(parts)
