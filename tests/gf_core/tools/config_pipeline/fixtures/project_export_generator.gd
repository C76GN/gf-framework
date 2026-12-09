@tool
extends GFConfigAccessGenerator

func get_artifact_marker(_output_path: String) -> String:
	return "// @generated_by project.items"


func build_source_with_report(
	schemas: Array,
	_access_class_name: String = DEFAULT_CLASS_NAME,
	_provider_accessor: String = DEFAULT_PROVIDER_ACCESSOR,
	_options: Dictionary = {}
) -> Dictionary:
	var names: PackedStringArray = []
	for schema: GFConfigTableSchema in schemas:
		var _added: bool = names.append(JSON.stringify(String(schema.table_name)))
	return {
		"success": true,
		"source": "export const tables = [" + ", ".join(names) + "];\n",
		"input_schema_count": schemas.size(),
		"emitted_schema_count": schemas.size(),
		"skipped_schema_count": 0,
		"issues": [],
	}
