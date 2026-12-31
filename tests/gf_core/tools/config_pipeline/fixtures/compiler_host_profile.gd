@tool
extends GFConfigPipelineProfile


class ProjectPipeline extends GFConfigPipeline:
	pass


class Reader extends GFConfigPipelineReaderStage:
	pass


class Layout extends GFConfigPipelineLayoutStage:
	pass


class Validation extends GFConfigPipelineValidationStage:
	pass


class ChildReader extends Reader:
	pass


class ChildLayout extends Layout:
	pass


class ChildValidation extends Validation:
	pass


class Target extends GFConfigPipelineTargetStage:
	pass


class Commit extends GFConfigPipelineCommitStage:
	pass


class Generator extends GFConfigAccessGenerator:
	pass


func create_pipeline() -> GFConfigPipeline:
	return ProjectPipeline.new().confirm_source_keys(
		[
			Reader,
			Layout,
			Validation,
		]
	).configure_stages(
		Reader.new(),
		Layout.new(),
		Validation.new(),
		Target.new(),
		Commit.new(),
		Generator.new()
	)
