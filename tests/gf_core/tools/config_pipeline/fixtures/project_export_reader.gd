@tool
extends GFConfigPipelineReaderStage

# 不同编译会话有各自的脚本静态状态，通过独立观察者统计真实调用次数。
const Observer = preload("project_export_observer.gd")
static var reads: int:
	get:
		return Observer.reads
	set(value):
		Observer.reads = value

func get_stage_descriptor() -> Dictionary:
	var descriptor: Dictionary = super.get_stage_descriptor()
	descriptor["implementation_variant"] = "project_reader"
	descriptor["configuration_key"] = ""
	return descriptor


func read_source(source: GFConfigPipelineTableSource, options: Dictionary = {}) -> Dictionary:
	reads += 1
	return super.read_source(source, options)
