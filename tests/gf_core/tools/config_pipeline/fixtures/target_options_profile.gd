@tool
extends GFConfigPipelineProfile


var shared_within_target: bool = true


func resolve_consumer(options: Dictionary = {}) -> Dictionary:
	var selected: Dictionary = super.resolve_consumer(options)
	if selected.success and selected.target.target_id == &"client":
		var columns: Array = options.build_options.fields
		selected.target.visible_fields = { "items": columns.duplicate() }
	return selected


func make_build_options(overrides: Dictionary = {}) -> GFConfigOptionsResult:
	var result: GFConfigOptionsResult = super.make_build_options(overrides)
	var server: bool = overrides.get("target") == "server" or overrides.get("targets") == ["server"]
	if result.success and server:
		var fields: Array = result.options.fields
		fields.append("power")
	return result


func make_save_options(overrides: Dictionary = {}) -> GFConfigOptionsResult:
	var result: GFConfigOptionsResult = super.make_save_options(overrides)
	if result.success:
		var context: Resource = result.options.context
		shared_within_target = shared_within_target and is_same(
			overrides.build_options.fields,
			context.get_meta(&"columns")
		)
	return result
