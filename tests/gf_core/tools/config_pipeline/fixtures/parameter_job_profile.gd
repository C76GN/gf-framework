@tool
extends GFConfigPipelineProfile


func create_pipeline() -> GFConfigPipeline:
	return GFConfigPipeline.new().configure_stages(
		null,
		null,
		null,
		Target.new()
	)


func make_save_options(overrides: Dictionary = {}) -> GFConfigOptionsResult:
	var outcome: GFConfigOptionsResult = super.make_save_options(overrides)
	if not outcome.success:
		return outcome
	var result: Dictionary = outcome.options
	var columns: Array[String] = ["id", "name"]
	columns.make_read_only()
	result["left"] = columns
	result["right"] = columns
	return outcome


class Target extends GFConfigPipelineTargetStage:
	const Artifact = preload("res://addons/gf/kernel/editor/gf_generated_artifact_report.gd")

	func get_stage_descriptor() -> Dictionary:
		var descriptor: Dictionary = super.get_stage_descriptor()
		descriptor["implementation_variant"] = "parameter_writer"
		descriptor["configuration_key"] = ""
		return descriptor


	func write_custom_format(
		_database: GFConfigDatabaseResource,
		output_path: String,
		_format: StringName,
		options: Dictionary
	) -> Dictionary:
		var left: Array = options.left
		var right: Array = options.right
		var expected: Array[String] = ["id", "name"]
		if (
			not left.is_read_only()
			or left != right
			or not right.is_read_only()
			or not right.is_same_typed(expected)
			or not left.is_same_typed(expected)
			or left != expected
		):
			return { "success": false, "error": "changed_writer_settings" }
		return Artifact.save_text(
			output_path,
			",".join(left) + "\n",
			options
		)
