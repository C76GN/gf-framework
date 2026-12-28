@tool
extends "project_export_writer.gd"


var paths: Array[String] = []
var after_preview: Callable


func write_custom_format(
	_database: GFConfigDatabaseResource,
	output_path: String,
	_output_format: StringName,
	options: Dictionary
) -> Dictionary:
	var palette: Gradient = options.project_setting
	paths.append(palette.resource_path)
	var result: Dictionary = Artifact.save_text(
		output_path,
		"palette=" + palette.resource_path + "\n",
		options
	)
	if GFVariantData.get_option_bool(options, "dry_run") and after_preview.is_valid():
		after_preview.call()
	return result
