@tool

## GFConfigRangeValidationRule: 数值范围校验规则。
##
## 用于声明字段数值上下限。上下限可以单独启用，比较方式可选择是否包含边界。
## [br]
## @api public
## [br]
## @category resource_definition
## [br]
## @since 3.17.0
class_name GFConfigRangeValidationRule
extends GFConfigValidationRule


# --- 常量 ---

## 编译代次标记。每次 GDScript 重编译都会创建新的只读数组。
## [br]
## @api private
const _CONFIG_RANGE_VALIDATION_RULE_UNIT: Array[StringName] = []


# --- 导出变量 ---

## 是否检查最小值。
## [br]
## @api public
@export var has_minimum: bool = false

## 最小值。
## [br]
## @api public
@export var minimum: float = 0.0

## 最小值是否包含边界。
## [br]
## @api public
@export var inclusive_minimum: bool = true

## 是否检查最大值。
## [br]
## @api public
@export var has_maximum: bool = false

## 最大值。
## [br]
## @api public
@export var maximum: float = 0.0

## 最大值是否包含边界。
## [br]
## @api public
@export var inclusive_maximum: bool = true


# --- Godot 生命周期方法 ---

## 记录本编译单元的执行来源，供制作工具按需核验。
## [br]
## @api private
static func _static_init() -> void:
	GFCompiledScriptSource.capture(_static_init, &"_CONFIG_RANGE_VALIDATION_RULE_UNIT")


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
		"implementation": GFConfigRangeValidationRule,
		"configuration_key": "",
		"files": PackedStringArray(),
	}


## 导出规则摘要。
## [br]
## @api public
## [br]
## @return 规则摘要字典。
## [br]
## @schema return: Dictionary，包含基础规则字段和数值范围设置。
func describe() -> Dictionary:
	var result: Dictionary = super.describe()
	result["has_minimum"] = has_minimum
	result["minimum"] = minimum
	result["inclusive_minimum"] = inclusive_minimum
	result["has_maximum"] = has_maximum
	result["maximum"] = maximum
	result["inclusive_maximum"] = inclusive_maximum
	return result


# --- 可重写钩子 / 虚方法 ---

## 返回数值范围规则的默认稳定标识。
## [br]
## @api protected
## [br]
## @return 默认规则标识。
func _get_default_rule_id() -> StringName:
	return &"range"


## 校验单个数值是否落在允许范围内。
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
## @schema value: Variant，期望为 int 或 float。
## [br]
## @schema context: Dictionary，可包含 table_name、row_key、field、source、line 和 column 字段。
## [br]
## @schema report: GFConfigValidationReport 兼容 Dictionary，会被当前规则修改。
func _validate_value(
	value: Variant,
	context: Dictionary,
	report: Dictionary
) -> void:
	if typeof(value) != TYPE_INT and typeof(value) != TYPE_FLOAT:
		_add_issue(
			report,
			_make_issue_context(
				context,
				value,
				"int or float"
			),
			"range_invalid_type",
			GFDiagnosticMessage.create("config_pipeline.range_validation_requires_an_int_or_float", "范围校验只支持 int 或 float。")
		)
		return

	var number: float = GFVariantData.to_float(value)
	if is_nan(number) or is_inf(number):
		_add_issue(
			report,
			_make_issue_context(
				context,
				value,
				"finite_number"
			),
			"range_invalid_number",
			GFDiagnosticMessage.create("config_pipeline.the_value_must_be_finite", "数值必须是有限数字。")
		)
		return
	if has_minimum and not _passes_minimum(number):
		_add_issue(
			report,
			_make_issue_context(
				context,
				value,
				_describe_range()
			),
			"range_below_minimum",
			GFDiagnosticMessage.create("config_pipeline.the_value_is_below_the_allowed_range", "数值小于允许范围。")
		)
	if has_maximum and not _passes_maximum(number):
		_add_issue(
			report,
			_make_issue_context(
				context,
				value,
				_describe_range()
			),
			"range_above_maximum",
			GFDiagnosticMessage.create("config_pipeline.the_value_is_above_the_allowed_range", "数值大于允许范围。")
		)


# --- 私有/辅助方法 ---

## 按 minimum 与 inclusive_minimum 判断数值是否通过下界。
## [br]
## @api private
## [br]
func _passes_minimum(value: float) -> bool:
	return value >= minimum if inclusive_minimum else value > minimum


## 按 maximum 与 inclusive_maximum 判断数值是否通过上界。
## [br]
## @api private
## [br]
func _passes_maximum(value: float) -> bool:
	return value <= maximum if inclusive_maximum else value < maximum


## 复制诊断上下文并附加实际值和期望范围。
## [br]
## @api private
## [br]
func _make_issue_context(
	context: Dictionary,
	value: Variant,
	expected_value: Variant
) -> Dictionary:
	var issue_context: Dictionary = context.duplicate(true)
	issue_context["value"] = GFVariantData.duplicate_graph(value)
	issue_context["actual_value"] = GFVariantData.duplicate_graph(value)
	issue_context["expected_value"] = GFVariantData.duplicate_graph(expected_value)
	return issue_context


## 将已配置的上下界及其包含关系格式化为范围描述。
## [br]
## @api private
## [br]
func _describe_range() -> String:
	var parts: PackedStringArray = PackedStringArray()
	if has_minimum:
		var minimum_prefix: String = ">=" if inclusive_minimum else ">"
		var _minimum_appended: bool = parts.append(
			"%s %s"
			% [minimum_prefix, str(minimum)]
		)
	if has_maximum:
		var maximum_prefix: String = "<=" if inclusive_maximum else "<"
		var _maximum_appended: bool = parts.append(
			"%s %s"
			% [maximum_prefix, str(maximum)]
		)
	return " and ".join(parts) if not parts.is_empty() else "number"
