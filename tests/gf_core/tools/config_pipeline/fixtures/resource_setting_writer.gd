@tool
extends "project_export_writer.gd"


var paths: Array[String] = []
var colors: Array[Color] = []
var names: Array[String] = []
var after_preview: Callable
var aliases: Array[bool] = []
var indexed: Array[bool] = []


func write_custom_format(
	database: GFConfigDatabaseResource,
	output_path: String,
	_output_format: StringName,
	options: Dictionary
) -> Dictionary:
	var palette: Gradient = options.project_setting
	paths.append(palette.resource_path)
	if options.has("compare_palette"):
		var cached: bool = options.get("palette_key") == database.metadata.palette_key
		aliases.append(cached)
		var table: GFConfigTableResource = database.tables[0]
		indexed.append(
			is_same(
				table.records[0],
				table.records_by_id[1]
			)
		)
		return Artifact.save_text(
			output_path,
			"ref=palette" if cached else "inline=ff0000",
			options
		)
	if GFVariantData.get_option_bool(options, "reverse"):
		colors.append(palette.get_color(0))
		var row: Dictionary = database.tables[0].records[0]
		names.append(GFVariantData.get_option_string(row, "name"))
		row["name"] = "changed"
		palette.reverse()
		return Artifact.save_text(
			output_path,
			palette.get_color(0).to_html(false) + "\n",
			options
		)
	var result: Dictionary = Artifact.save_text(
		output_path,
		"palette=" + palette.resource_path + "\n",
		options
	)
	if GFVariantData.get_option_bool(options, "dry_run") and after_preview.is_valid():
		after_preview.call()
	return result
