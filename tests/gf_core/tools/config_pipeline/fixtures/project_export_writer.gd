@tool
extends GFConfigPipelineTargetStage

const Artifact = preload("res://addons/gf/kernel/editor/gf_generated_artifact_report.gd")

func get_stage_descriptor() -> Dictionary:
	var descriptor: Dictionary = super.get_stage_descriptor()
	descriptor["implementation_variant"] = "project_writer"
	descriptor["configuration_key"] = ""
	return descriptor


func write_custom_format(
	database: GFConfigDatabaseResource,
	output_path: String,
	output_format: StringName,
	options: Dictionary
) -> Dictionary:
	if output_format != &"names":
		return super.write_custom_format(
			database,
			output_path,
			output_format,
			options
		)
	var text: String = "# project.names\n"
	if FileAccess.file_exists(output_path) and not FileAccess.get_file_as_string(output_path).begins_with(text):
		return { "error_code": ERR_UNAUTHORIZED, "error": "unowned names file" }
	for table: GFConfigTableResource in database.tables:
		for row: Dictionary in table.records:
			text += GFVariantData.get_option_string(row, "name") + "\n"
	return Artifact.save_text(
		output_path,
		text,
		options
	)
