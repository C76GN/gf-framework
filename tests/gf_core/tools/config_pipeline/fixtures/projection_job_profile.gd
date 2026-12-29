@tool
extends GFConfigPipelineProfile


@export var trace_path: String = ""


func create_pipeline() -> GFConfigPipeline:
	return GFConfigPipeline.new().configure_stages(
		null,
		null,
		Validation.new(),
		Target.new()
	)


func resolve_consumer(options: Dictionary = {}) -> Dictionary:
	var result: Dictionary = super.resolve_consumer(options)
	if not GFVariantData.get_option_bool(result, "success"):
		return result
	var trace: FileAccess = FileAccess.open(trace_path, FileAccess.READ_WRITE)
	trace.seek_end()
	var _logged: bool = trace.store_line(str(OS.get_process_id()))
	trace.close()
	var build: Dictionary = GFVariantData.get_option_dictionary(options, "build_options")
	var debug_fields: bool = (
		GFVariantData.get_option_bool(build, "include_rule_source")
		or options.has("job_directory")
		or options.has("expected_input_digest")
		or options.has("targets")
	)
	var target: GFConfigPipelineConsumerTarget = result.target
	target.visible_fields = {
		"items": ["id", "name"] if debug_fields else ["id"],
	}
	return result


class Validation extends GFConfigPipelineValidationStage:
	const GF_CONFIG_SOURCE_KEYS: bool = true

	func compile_table(
		source: GFConfigPipelineTableSource,
		layout_result: Dictionary,
		options: Dictionary = {}
	) -> Dictionary:
		if options.has("include_rule_source") or options.has("export_progress"):
			return { "success": false, "error": "unexpected_job_options" }
		return super.compile_table(
			source,
			layout_result,
			options
		)


class Target extends GFConfigPipelineTargetStage:
	func materialize_database(compilation_ir: GFConfigPipelineIR, options: Dictionary = {}) -> Dictionary:
		if options.has("include_rule_source") or options.has("export_progress"):
			return { "success": false, "error": "unexpected_job_options" }
		return super.materialize_database(compilation_ir, options)
