@tool
extends GFConfigPipelineProfile


var client_french: bool
var plain_options: bool
var typed_rows: bool
var packed_columns: bool
var signed_direction: bool
var metadata_order: bool


func make_build_options(overrides: Dictionary = {}) -> GFConfigOptionsResult:
	var outcome: GFConfigOptionsResult = super.make_build_options(overrides)
	if not outcome.success:
		return outcome
	var settings: Dictionary = outcome.options
	var french: bool = client_french or overrides.get("target") == "server"
	if signed_direction:
		var ordinate: float = GFVariantData.get_option_float(overrides, "ordinate")
		settings["heading"] = Vector2(
			-1.0,
			-ordinate if french else ordinate
		)
		return outcome
	if packed_columns:
		var names: PackedStringArray = ["id", "name"]
		settings["language"] = "fr" if french else "en"
		settings["base_columns"] = names
		settings["variant_columns"] = names.duplicate() if french else names
		return outcome
	if typed_rows:
		var english_rows: Array[GFConfigTableColumn] = []
		var french_rows: Array[GFConfigTableSchema] = []
		if french:
			settings["rows"] = french_rows
		else:
			settings["rows"] = english_rows
		return outcome
	var columns: Dictionary = { "fr": 2, "en": 1 } if french else { "en": 1, "fr": 2 }
	if plain_options:
		settings["languages"] = [columns]
	else:
		var translation: Resource = Resource.new()
		if metadata_order:
			for language: String in columns:
				translation.set_meta(
					language,
					columns[language]
				)
		else:
			translation.set_meta(
				"languages",
				[columns]
			)
		settings["translation"] = translation
	return outcome
