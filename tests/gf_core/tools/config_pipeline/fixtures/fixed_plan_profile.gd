@tool
extends GFConfigPipelineProfile

@export var trim_client: bool = false
var calls: Dictionary = {}


func resolve_consumer(options: Dictionary = {}) -> Dictionary:
	var result: Dictionary = super.resolve_consumer(options)
	if result.success:
		var id: String = result.options.target
		calls[id] = GFVariantData.get_option_int(calls, id) + 1
		# A second resolution changes the contract and is observable in the actual file.
		var trim: bool = (
			(
				trim_client
				or GFVariantData.get_option_int(calls, id) > 1
			)
			and id == "client"
		)
		result.target.visible_fields = {
			"items": ["id"] if trim else ["id", "power"],
		}
	return result


func make_build_options(overrides: Dictionary = {}) -> Dictionary:
	var key: String = "build_" + str(overrides.get("target", ""))
	calls[key] = GFVariantData.get_option_int(calls, key) + 1
	return super.make_build_options(overrides)


func make_save_options(overrides: Dictionary = {}) -> Dictionary:
	var key: String = "save_" + str(overrides.get("target", ""))
	calls[key] = GFVariantData.get_option_int(calls, key) + 1
	return super.make_save_options(overrides)
