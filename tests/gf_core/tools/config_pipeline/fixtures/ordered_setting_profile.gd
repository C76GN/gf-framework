@tool
extends GFConfigPipelineProfile


var client_french: bool
var plain_options: bool


func make_build_options(overrides: Dictionary = {}) -> Dictionary:
	var settings: Dictionary = super.make_build_options(overrides)
	var french: bool = client_french or overrides.get("target") == "server"
	var columns: Dictionary = { "fr": 2, "en": 1 } if french else { "en": 1, "fr": 2 }
	if plain_options:
		settings["languages"] = [columns]
	else:
		var translation: Resource = Resource.new()
		translation.set_meta(
			"languages",
			[columns]
		)
		settings["translation"] = translation
	return settings
