@tool
extends RefCounted


class ColumnWriter extends GFConfigPipelineTargetStage:
	const Artifact = preload("res://addons/gf/kernel/editor/gf_generated_artifact_report.gd")
	var observed: Array[bool] = []


	func get_stage_descriptor() -> Dictionary:
		var descriptor: Dictionary = super.get_stage_descriptor()
		descriptor["implementation_path"] = "res://tests/gf_core/tools/config_pipeline/fixtures/author_setting_stages.gd"
		descriptor["implementation_variant"] = "column_writer"
		descriptor["configuration_key"] = ""
		return descriptor


	func materialize_database(compilation_ir: GFConfigPipelineIR, options: Dictionary = {}) -> Dictionary:
		var result: Dictionary = super.materialize_database(compilation_ir, options)
		if GFVariantData.get_option_bool(result, "success"):
			var database: GFConfigDatabaseResource = result.database
			database.metadata["source"] = compilation_ir.get_metadata().source
		return result


	func write_custom_format(
		database: GFConfigDatabaseResource,
		output_path: String,
		_format: StringName,
		options: Dictionary
	) -> Dictionary:
		var source: Resource = database.metadata.source
		var destination: Resource = options.dest
		var shared: bool = is_same(
			source.get_meta(&"columns"),
			destination.get_meta(&"columns")
		)
		observed.append(shared)
		return Artifact.save_text(
			output_path,
			"ref" if shared else "inline",
			options
		)


class SignedReader extends GFConfigPipelineReaderStage:
	var heading: Vector2 = Vector2(-1.0, 0.0)
	var elevation: float = 0.0


	func get_stage_descriptor() -> Dictionary:
		var descriptor: Dictionary = super.get_stage_descriptor()
		descriptor["implementation_path"] = "res://tests/gf_core/tools/config_pipeline/fixtures/author_setting_stages.gd"
		descriptor["implementation_variant"] = "signed_reader"
		descriptor["configuration_key"] = str(heading.angle()) + "/" + str(atan2(elevation, -1.0))
		return descriptor


	func read_source(source: GFConfigPipelineTableSource, options: Dictionary = {}) -> Dictionary:
		var result: Dictionary = super.read_source(source, options)
		if GFVariantData.get_option_bool(result, "success"):
			var lines: PackedStringArray = GFVariantData.get_option_string(result, "text").split("\n")
			var row: PackedStringArray = lines[1].split(",")
			var index: int = 2 if heading.angle() < 0.0 or atan2(elevation, -1.0) < 0.0 else 1
			result["text"] = "id,name,power\n1,%s,3\n" % row[index]
		return result
