@tool
extends GFConfigValidationRule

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
