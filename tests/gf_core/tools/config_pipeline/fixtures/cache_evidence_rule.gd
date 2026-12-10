@tool
extends GFConfigValidationRule


@export var policy_path: String = ""
static var policy_revision: String = "initial"


# --- 常量 ---

## 编译代次标记。每次 GDScript 重编译都会创建新的只读数组。
## [br]
## @api private
const _CACHE_EVIDENCE_RULE_UNIT: Array[StringName] = []


# --- Godot 生命周期方法 ---

## 记录本编译单元的执行来源，供制作工具按需核验。
## [br]
## @api private
static func _static_init() -> void:
	GFCompiledScriptSource.capture(_static_init, &"_CACHE_EVIDENCE_RULE_UNIT")


func get_cache_evidence() -> Dictionary:
	return {
		"implementation": ResourceLoader.get_cached_ref("res://tests/gf_core/tools/config_pipeline/fixtures/cache_evidence_rule.gd"),
		"configuration_key": policy_revision,
		"files": PackedStringArray([policy_path]),
	}


func _validate_value(
	_value: Variant,
	context: Dictionary,
	report: Dictionary
) -> void:
	if FileAccess.file_exists(policy_path) and FileAccess.get_file_as_string(policy_path) == "reject":
		_add_issue(
			report,
			context,
			"project_policy",
			"Rejected by project policy"
		)
