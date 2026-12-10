@tool
extends GFConfigValidationRule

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
