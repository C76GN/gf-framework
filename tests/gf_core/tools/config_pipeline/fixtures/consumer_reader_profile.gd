@tool
extends GFConfigPipelineProfile


func make_build_options(overrides: Dictionary = {}) -> GFConfigOptionsResult:
	var outcome: GFConfigOptionsResult = super.make_build_options(overrides)
	if not outcome.success:
		return outcome
	var settings: Dictionary = outcome.options
	settings["language"] = "fr" if overrides.get("target") == "server" else "en"
	settings["delivery_manifest"] = overrides.get("manifest_path", "")
	return outcome


func create_pipeline() -> GFConfigPipeline:
	return GFConfigPipeline.new().configure_stages(Reader.new())


class Reader extends GFConfigPipelineReaderStage:
	const GF_CONFIG_SOURCE_KEYS: bool = true

	func get_stage_descriptor() -> Dictionary:
		var descriptor: Dictionary = super.get_stage_descriptor()
		descriptor["implementation_variant"] = "explicit_language_reader"
		descriptor["configuration_key"] = ""
		return descriptor


	func read_source(source: GFConfigPipelineTableSource, options: Dictionary = {}) -> Dictionary:
		var result: Dictionary = super.read_source(source, options)
		if not GFVariantData.get_option_bool(result, "success"):
			return result
		var lines: PackedStringArray = GFVariantData.get_option_string(result, "text").split("\n")
		var row: PackedStringArray = lines[1].split(",")
		var name: String = row[2] if options.get("language") == "fr" else row[1]
		# 让隐式注入直接体现在最终产品中，即使框架只传了一个空目标。
		if (
			options.has("consumer_target")
			or options.has("target")
			or options.has("targets")
		):
			name = "unexpected_target"
		# 读取阶段写回的同名字段也不得覆盖计划的投影。
		options["consumer_target"] = "stale"
		result["text"] = "id,name,secret\n1,%s,99\n" % name
		return result
