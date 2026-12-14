@tool
extends GFConfigAccessGenerator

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
		"source_map": [],
		"error": "",
		"emitted_schema_count": schemas.size(),
		"skipped_schema_count": 0,
		"issues": [],
	}
