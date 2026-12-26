@tool
extends GFConfigAccessGenerator


var template_path: String = ""
var extra_path: String = ""


func get_stage_descriptor() -> Dictionary:
	return {
		"implementation_path": "res://tests/gf_core/tools/config_pipeline/fixtures/compiler_template_generator.gd",
		"implementation_variant": "template",
		"implementation_version": 1,
		"configuration_key": template_path,
		"implementation_dependencies": [template_path, extra_path] if not extra_path.is_empty() else [template_path],
		"required_implementation_dependencies": [template_path],
	}


func build_source_with_report(
	schemas: Array,
	access_class_name: String = DEFAULT_CLASS_NAME,
	provider_accessor: String = DEFAULT_PROVIDER_ACCESSOR,
	options: Dictionary = {}
) -> Dictionary:
	var value: String = FileAccess.get_file_as_string(template_path)
	if not GFVariantData.get_option_bool(options, "dry_run") and FileAccess.file_exists(template_path + ".wait"):
		var marker: FileAccess = FileAccess.open(
			template_path + ".read",
			FileAccess.WRITE
		)
		marker.close()
		var deadline: int = Time.get_ticks_msec() + 30000
		while FileAccess.file_exists(template_path + ".wait") and Time.get_ticks_msec() < deadline:
			OS.delay_msec(20)
	var result: Dictionary = super.build_source_with_report(
		schemas,
		access_class_name,
		provider_accessor,
		options
	)
	result["source"] = GFVariantData.get_option_string(result, "source") + "\nconst TEMPLATE_VALUE = " + JSON.stringify(value) + "\n"
	return result
