@tool
extends GFConfigPipelineProfile


class ProjectPipeline extends GFConfigPipeline:
	pass


class Reader extends GFConfigPipelineReaderStage:
	const GF_CONFIG_SOURCE_KEYS: bool = true

	pass


class Layout extends GFConfigPipelineLayoutStage:
	const GF_CONFIG_SOURCE_KEYS: bool = true

	pass


class Validation extends GFConfigPipelineValidationStage:
	const GF_CONFIG_SOURCE_KEYS: bool = true

	pass


class Target extends GFConfigPipelineTargetStage:
	pass


class Commit extends GFConfigPipelineCommitStage:
	pass


class Generator extends GFConfigAccessGenerator:
	pass


func create_pipeline() -> GFConfigPipeline:
	return ProjectPipeline.new().configure_stages(
		Reader.new(),
		Layout.new(),
		Validation.new(),
		Target.new(),
		Commit.new(),
		Generator.new()
	)
