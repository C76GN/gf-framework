@tool
extends GFConfigPipelineProfile

@export var trim_client: bool = false
var calls: Dictionary = {}
var expand_on_repeat: bool = false
var previous_target: GFConfigPipelineConsumerTarget
var previous_options: Dictionary = {}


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
		if expand_on_repeat:
			# Resolving another target can mutate a value retained by the extension.
			if previous_target != null:
				var fields: Array = previous_target.visible_fields.items
				fields.append("secret")
				previous_options["dry_run"] = true
			previous_target = result.target
			if id == "client":
				result.target.visible_fields = {
					"items": ["id"] if calls[id] == 1 else ["id", "secret"],
				}
	return result


func make_build_options(overrides: Dictionary = {}) -> GFConfigOptionsResult:
	previous_options = overrides
	var key: String = "build_" + str(overrides.get("target", ""))
	calls[key] = GFVariantData.get_option_int(calls, key) + 1
	return super.make_build_options(overrides)


func make_save_options(overrides: Dictionary = {}) -> GFConfigOptionsResult:
	var key: String = "save_" + str(overrides.get("target", ""))
	calls[key] = GFVariantData.get_option_int(calls, key) + 1
	return super.make_save_options(overrides)
