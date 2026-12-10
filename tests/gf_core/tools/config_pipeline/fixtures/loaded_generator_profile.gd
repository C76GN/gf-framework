@tool
extends GFConfigPipelineProfile


@export var generator_path: String


func create_pipeline() -> GFConfigPipeline:
	var implementation: GDScript = load(generator_path) as GDScript
	var generator: Object = implementation.new()
	return GFConfigPipeline.new().configure_stages(
		null,
		null,
		null,
		null,
		null,
		generator as GFConfigAccessGenerator
	)
