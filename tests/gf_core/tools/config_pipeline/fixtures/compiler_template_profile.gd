@tool
extends GFConfigPipelineProfile


func create_pipeline() -> GFConfigPipeline:
	var generator: GFConfigAccessGenerator = preload("compiler_template_generator.gd").new()
	generator.set(
		"template_path",
		sources[0].source_path + ".template"
	)
	return GFConfigPipeline.new().configure_stages(
		null,
		null,
		null,
		null,
		null,
		generator
	)
