@tool
extends RefCounted


class ColumnWriter extends GFConfigPipelineTargetStage:
	const Artifact = preload("res://addons/gf/kernel/editor/gf_generated_artifact_report.gd")
	const Observer = preload("project_export_observer.gd")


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
			var read: GFConfigIRReadResult = compilation_ir.get_metadata()
			if not read.success:
				return { "success": false, "error": read.error }
			database.metadata["column_key"] = read.value.column_key
		return result


	func write_custom_format(
		database: GFConfigDatabaseResource,
		output_path: String,
		_format: StringName,
		options: Dictionary
	) -> Dictionary:
		var shared: bool = options.get("column_key") == database.metadata.column_key
		Observer.column_writes.append(shared)
		return Artifact.save_text(
			output_path,
			"ref" if shared else "inline",
			options
		)


class ColumnReader extends GFConfigPipelineReaderStage:
	var language: String = ""
	var translation: Resource
	var columns: Variant


	func get_stage_descriptor() -> Dictionary:
		var descriptor: Dictionary = super.get_stage_descriptor()
		descriptor["implementation_path"] = "res://tests/gf_core/tools/config_pipeline/fixtures/author_setting_stages.gd"
		descriptor["implementation_variant"] = "column_reader"
		descriptor["configuration_key"] = language
		return descriptor


	func read_source(source: GFConfigPipelineTableSource, options: Dictionary = {}) -> Dictionary:
		var result: Dictionary = super.read_source(source, options)
		if not GFVariantData.get_option_bool(result, "success"):
			return result
		var selected: String = GFVariantData.get_option_string(
			source.metadata,
			"language",
			language
		)
		var english: bool = selected == "en"
		var lines: PackedStringArray = GFVariantData.get_option_string(result, "text").split("\n")
		var row: PackedStringArray = lines[1].split(",")
		result["text"] = "id,name,power\n1,%s,3\n" % row[1 if english else 2]
		return result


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


# 迁移前的自定义入口。导出器必须在执行它之前给出稳定键迁移诊断。
class LegacyReader extends GFConfigPipelineReaderStage:
	var english_sources: Array = []


	func get_stage_descriptor() -> Dictionary:
		var descriptor: Dictionary = super.get_stage_descriptor()
		descriptor["implementation_path"] = "res://tests/gf_core/tools/config_pipeline/fixtures/author_setting_stages.gd"
		return descriptor


	func read_source(source: GFConfigPipelineTableSource, options: Dictionary = {}) -> Dictionary:
		var result: Dictionary = super.read_source(source, options)
		result["text"] = "id,name,power\n1,%s,3\n" % ("Apple" if english_sources.has(source) else "Pomme")
		return result


class KeyReader extends GFConfigPipelineReaderStage:
	const Observer = preload("project_export_observer.gd")
	var languages: Dictionary = {}
	var reads: int = 0


	func get_stage_descriptor() -> Dictionary:
		var descriptor: Dictionary = super.get_stage_descriptor()
		descriptor["implementation_path"] = "res://tests/gf_core/tools/config_pipeline/fixtures/author_setting_stages.gd"
		descriptor["configuration_key"] = JSON.stringify(languages)
		return descriptor


	func read_source(source: GFConfigPipelineTableSource, options: Dictionary = {}) -> Dictionary:
		Observer.reads += 1
		reads += 1
		if reads != 1:
			return { "success": false, "error": "reused_compiler_instance" }
		var result: Dictionary = super.read_source(source, options)
		var key: String = source.metadata.key
		var selected: Dictionary = options.get("languages", languages)
		var row: PackedStringArray = GFVariantData.get_option_string(result, "text").split("\n")[1].split(",")
		result["text"] = "id,name,power\n1,%s,3\n" % row[1 if selected[key] == "en" else 2]
		return result


class LabelTarget extends GFConfigPipelineTargetStage:
	func get_stage_descriptor() -> Dictionary:
		var descriptor: Dictionary = super.get_stage_descriptor()
		descriptor["implementation_path"] = "res://tests/gf_core/tools/config_pipeline/fixtures/author_setting_stages.gd"
		descriptor["implementation_variant"] = "label_target"
		descriptor["configuration_key"] = ""
		return descriptor


	func materialize_database(compilation_ir: GFConfigPipelineIR, options: Dictionary = {}) -> Dictionary:
		var result: Dictionary = super.materialize_database(compilation_ir, options)
		var target: GFConfigPipelineConsumerTarget = options.get("consumer_target")
		if target != null and GFVariantData.get_option_bool(result, "success"):
			var read: GFConfigIRReadResult = compilation_ir.get_metadata()
			if not read.success:
				return { "success": false, "error": read.error }
			var labels: Array = read.value.labels
			labels.append(String(target.target_id))
			var database: GFConfigDatabaseResource = result.database
			database.metadata["labels"] = labels
		return result
