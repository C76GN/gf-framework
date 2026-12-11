@tool
extends GFConfigPipelineReaderStage

static var reads: int = 0

func get_stage_descriptor() -> Dictionary:
	var descriptor: Dictionary = super.get_stage_descriptor()
	descriptor["implementation_variant"] = "project_reader"
	descriptor["configuration_key"] = ""
	return descriptor


func read_source(source: GFConfigPipelineTableSource, options: Dictionary = {}) -> Dictionary:
	reads += 1
	return super.read_source(source, options)
