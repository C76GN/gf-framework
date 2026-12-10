@tool
extends GFConfigPipelineTargetStage

const Artifact = preload("res://addons/gf/kernel/editor/gf_generated_artifact_report.gd")


# --- 常量 ---

## 编译代次标记。每次 GDScript 重编译都会创建新的只读数组。
## [br]
## @api private
const _PROJECT_EXPORT_WRITER_UNIT: Array[StringName] = []


# --- Godot 生命周期方法 ---

## 记录本编译单元的执行来源，供制作工具按需核验。
## [br]
## @api private
static func _static_init() -> void:
	GFCompiledScriptSource.capture(_static_init, &"_PROJECT_EXPORT_WRITER_UNIT")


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
