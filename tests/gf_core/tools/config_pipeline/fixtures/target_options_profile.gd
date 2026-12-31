@tool
extends GFConfigPipelineProfile


var shared_within_target: bool = true
var write_in_save: bool = false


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
		if write_in_save:
			var settings: Dictionary = overrides.save_options
			var context: Resource = settings.context
			shared_within_target = (
				shared_within_target
				and fields.has("power")
				and is_same(
					fields,
					context.get_meta(&"columns")
				)
			)
		else:
			fields.append("power")
	return result


func make_save_options(overrides: Dictionary = {}) -> GFConfigOptionsResult:
	var result: GFConfigOptionsResult = super.make_save_options(overrides)
	if result.success:
		var context: Resource = result.options.context
		if write_in_save and overrides.get("target") == "server":
			var columns: Array = context.get_meta(&"columns")
			columns.append("power")
		shared_within_target = shared_within_target and is_same(
			overrides.build_options.fields,
			context.get_meta(&"columns")
		)
	return result
