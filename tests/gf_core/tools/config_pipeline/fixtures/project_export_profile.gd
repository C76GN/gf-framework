@tool
extends GFConfigPipelineProfile

const Reader = preload("project_export_reader.gd")
const Generator = preload("project_export_generator.gd")
const Writer = preload("project_export_writer.gd")

func create_pipeline() -> GFConfigPipeline:
	return GFConfigPipeline.new().confirm_source_keys([Reader]).configure_stages(
		Reader.new(),
		null,
		null,
		Writer.new(),
		preload("project_export_commit.gd").new(),
		Generator.new()
	)
