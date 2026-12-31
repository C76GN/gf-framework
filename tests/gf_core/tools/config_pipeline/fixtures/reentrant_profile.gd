@tool
extends GFConfigPipelineProfile


var mode: String
var nested_rejection: bool


func make_save_options(overrides: Dictionary = {}) -> GFConfigOptionsResult:
	match mode:
		"null":
			return null
		"reject":
			return GFConfigOptionsResult.rejected("blocked")
		"recover":
			var _ignored: GFConfigOptionsResult = super.make_save_options({ "save_options": 17 })
		"nested":
			var inner: GFConfigOptionsResult = _resolve_options(
				null,
				"build_options",
				{
					"build_options": { "bad": 17 },
				}
			)
			nested_rejection = not inner.success and inner.options == null
			var result: GFConfigOptionsResult = super.make_save_options(overrides)
			if not result.success:
				return result
			var effective: Dictionary = result.options
			var values: Dictionary = effective.duplicate()
			values.make_read_only()
			return GFConfigOptionsResult.accepted(values)
	return GFConfigOptionsResult.accepted({})
