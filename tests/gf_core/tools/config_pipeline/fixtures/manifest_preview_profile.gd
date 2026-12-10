@tool
extends GFConfigPipelineProfile


func resolve_consumer(options: Dictionary = {}) -> Dictionary:
	var result: Dictionary = super.resolve_consumer(options)
	if GFVariantData.get_option_bool(result, "success") and GFVariantData.get_option_string(options, "target") == "client":
		var effective: Dictionary = result.options
		effective["manifest_options"] = { "dry_run": true }
	return result
