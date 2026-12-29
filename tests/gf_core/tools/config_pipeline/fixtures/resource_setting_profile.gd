@tool
extends GFConfigPipelineProfile


var server_setting: Gradient


func make_build_options(overrides: Dictionary = {}) -> GFConfigOptionsResult:
	var outcome: GFConfigOptionsResult = super.make_build_options(overrides)
	if not outcome.success:
		return outcome
	var options: Dictionary = outcome.options
	if server_setting != null and overrides.get("target") == "server":
		options["project_setting"] = server_setting
	return outcome
