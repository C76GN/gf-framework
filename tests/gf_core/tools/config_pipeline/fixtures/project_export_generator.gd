@tool
extends GFConfigAccessGenerator


# --- 常量 ---

## 编译代次标记。每次 GDScript 重编译都会创建新的只读数组。
## [br]
## @api private
const _PROJECT_EXPORT_GENERATOR_UNIT: Array[StringName] = []


# --- Godot 生命周期方法 ---

## 记录本编译单元的执行来源，供制作工具按需核验。
## [br]
## @api private
static func _static_init() -> void:
	GFCompiledScriptSource.capture(_static_init, &"_PROJECT_EXPORT_GENERATOR_UNIT")


func get_stage_descriptor() -> Dictionary:
	return {
		"implementation_path": "res://tests/gf_core/tools/config_pipeline/fixtures/project_export_generator.gd",
		"implementation_variant": "tables_js",
		"implementation_version": 1,
		"configuration_key": "",
	}


func get_artifact_marker(output_path: String) -> String:
	return "// @generated_by project.items " + output_path


func build_source_with_report(
	schemas: Array,
	access_class_name: String = DEFAULT_CLASS_NAME,
	_provider_accessor: String = DEFAULT_PROVIDER_ACCESSOR,
	options: Dictionary = {}
) -> Dictionary:
	var names: PackedStringArray = []
	for schema: GFConfigTableSchema in schemas:
		var _added: bool = names.append(JSON.stringify(String(schema.table_name)))
	return {
		"success": true,
		"source": "export const tables = [" + ", ".join(names) + "];\n// %s at %s\n" % [access_class_name, options.get("output_path", "")],
		"input_schema_count": schemas.size(),
		"emitted_schema_count": schemas.size(),
		"skipped_schema_count": 0,
		"issues": [],
	}
