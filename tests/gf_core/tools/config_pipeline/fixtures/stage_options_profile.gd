@tool
extends GFConfigPipelineProfile


@export var link: GFConfigPipelineProfile
var seen: Dictionary
var late_limit: bool = false


func make_build_options(overrides: Dictionary = {}) -> GFConfigOptionsResult:
	seen = overrides
	var result: GFConfigOptionsResult = super.make_build_options(overrides)
	if late_limit and result.success:
		result.options["work_limits"] = { "max_input_bytes": 4 }
	return result
