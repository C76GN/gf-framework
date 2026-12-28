@tool
extends GFConfigPipelineProfile


var server_setting: Gradient


func make_build_options(overrides: Dictionary = {}) -> Dictionary:
	var options: Dictionary = super.make_build_options(overrides)
	if server_setting != null and overrides.get("target") == "server":
		options["project_setting"] = server_setting
	return options
