@tool
extends GFConfigPipelineProfile


func create_pipeline() -> GFConfigPipeline:
	return GFConfigPipeline.new().configure_stages(
		null,
		null,
		null,
		Target.new()
	)


class Target extends GFConfigPipelineTargetStage:
	const Artifact = preload("res://addons/gf/kernel/editor/gf_generated_artifact_report.gd")


	func get_stage_descriptor() -> Dictionary:
		var descriptor: Dictionary = super.get_stage_descriptor()
		descriptor["implementation_variant"] = "palette_writer"
		descriptor["configuration_key"] = ""
		return descriptor


	func write_custom_format(
		database: GFConfigDatabaseResource,
		output_path: String,
		_format: StringName,
		options: Dictionary
	) -> Dictionary:
		var palette: Gradient = database.tables[0].metadata.palette
		return Artifact.save_text(
			output_path,
			palette.get_color(0).to_html(false) + "\n",
			options
		)
