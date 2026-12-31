@tool
extends "project_export_profile.gd"


@export var template_path: String = ""
@export var extra_path: String = ""
var factory_calls: int = 0
var redirect_on_write: String = ""


func resolve_output_path(overrides: Dictionary = {}) -> String:
	if not redirect_on_write.is_empty() and not GFVariantData.get_option_bool(overrides, "dry_run"):
		return redirect_on_write
	return super.resolve_output_path(overrides)


func create_pipeline() -> GFConfigPipeline:
	factory_calls += 1
	if template_path.is_empty():
		return super.create_pipeline()
	var generator: GFConfigAccessGenerator = preload("compiler_template_generator.gd").new()
	generator.set("template_path", template_path)
	generator.set("extra_path", extra_path)
	return GFConfigPipeline.new().configure_stages(
		null,
		null,
		null,
		null,
		null,
		generator
	)
