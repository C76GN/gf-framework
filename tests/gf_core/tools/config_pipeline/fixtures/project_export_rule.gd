@tool
extends GFConfigValidationRule


# --- 常量 ---

## 编译代次标记。每次 GDScript 重编译都会创建新的只读数组。
## [br]
## @api private
const _PROJECT_EXPORT_RULE_UNIT: Array[StringName] = []


# --- Godot 生命周期方法 ---

## 记录本编译单元的执行来源，供制作工具按需核验。
## [br]
## @api private
static func _static_init() -> void:
	GFCompiledScriptSource.capture(_static_init, &"_PROJECT_EXPORT_RULE_UNIT")


func get_cache_evidence() -> Dictionary:
	return {
		"implementation": ResourceLoader.get_cached_ref("res://tests/gf_core/tools/config_pipeline/fixtures/project_export_rule.gd"),
		"configuration_key": "",
		"files": PackedStringArray(),
	}


func _validate_record(
	record: Dictionary,
	context: Dictionary,
	report: Dictionary
) -> void:
	if record.get("name") == "Retired":
		_add_issue(
			report,
			context,
			"project_retired_item",
			"The project retired this item."
		)
