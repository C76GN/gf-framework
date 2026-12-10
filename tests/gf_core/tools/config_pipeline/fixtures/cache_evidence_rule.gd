@tool
extends GFConfigValidationRule


@export var policy_path: String = ""
static var policy_revision: String = "initial"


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
