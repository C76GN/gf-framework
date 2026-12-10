@tool
extends GFConfigPipelineProfile


@export var generator_path: String


func create_pipeline() -> GFConfigPipeline:
	var implementation: GDScript = load(generator_path) as GDScript
	var instance: Object = implementation.new()
	if not instance is GFConfigAccessGenerator:
		return null
	var generator: GFConfigAccessGenerator = instance
	return GFConfigPipeline.new().configure_stages(
		null,
		null,
		null,
		null,
		null,
		generator
	)
