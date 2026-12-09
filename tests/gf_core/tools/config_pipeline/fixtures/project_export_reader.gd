@tool
extends GFConfigPipelineReaderStage

static var reads: int = 0

func read_source(source: GFConfigPipelineTableSource, options: Dictionary = {}) -> Dictionary:
	reads += 1
	return super.read_source(source, options)
