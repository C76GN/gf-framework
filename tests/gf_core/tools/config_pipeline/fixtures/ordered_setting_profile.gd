@tool
extends GFConfigPipelineProfile


var client_french: bool
var plain_options: bool
var typed_rows: bool
var packed_columns: bool


func make_build_options(overrides: Dictionary = {}) -> Dictionary:
	var settings: Dictionary = super.make_build_options(overrides)
	var french: bool = client_french or overrides.get("target") == "server"
	if packed_columns:
		var names: PackedStringArray = ["id", "name"]
		settings["base_columns"] = names
		settings["variant_columns"] = names.duplicate() if french else names
		return settings
	if typed_rows:
		var english_rows: Array[GFConfigTableColumn] = []
		var french_rows: Array[GFConfigTableSchema] = []
		if french:
			settings["rows"] = french_rows
		else:
			settings["rows"] = english_rows
		return settings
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
