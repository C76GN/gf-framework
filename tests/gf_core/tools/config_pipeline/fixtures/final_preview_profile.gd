@tool
extends GFConfigPipelineProfile


var after_preview: Callable


func create_pipeline() -> GFConfigPipeline:
	var pipeline: FinalPreviewPipeline = FinalPreviewPipeline.new()
	pipeline.after_preview = after_preview
	return pipeline


class FinalPreviewPipeline extends GFConfigPipeline:
	var after_preview: Callable


	func _execute_export_plan(
		profile: GFConfigPipelineProfile,
		job: Dictionary,
		admission: _ADMISSION,
		preview: bool
	) -> Dictionary:
		var result: Dictionary = super._execute_export_plan(
			profile,
			job,
			admission,
			preview
		)
		if preview and result.success:
			after_preview.call()
		return result
