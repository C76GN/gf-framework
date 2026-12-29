@tool
extends GFConfigPipelineReaderStage

# 不同编译会话有各自的脚本静态状态，通过独立观察者统计真实调用次数。
const Observer = preload("project_export_observer.gd")
static var reads: int:
	get:
		return Observer.reads
	set(value):
		Observer.reads = value

func get_stage_descriptor() -> Dictionary:
	var descriptor: Dictionary = super.get_stage_descriptor()
	descriptor["implementation_variant"] = "project_reader"
	descriptor["configuration_key"] = ""
	return descriptor


func read_source(source: GFConfigPipelineTableSource, options: Dictionary = {}) -> Dictionary:
	reads += 1
	var result: Dictionary = super.read_source(source, options)
	var translation: Resource = options.get("translation")
	var languages: Array = GFVariantData.get_option_array(options, "languages")
	if options.has("heading"):
		var heading: Vector2 = options.heading
		languages = [
			{ "en": 1 },
		] if heading.angle() > 0.0 else [
			{ "fr": 2 },
		]
	if options.has("base_columns"):
		var base: PackedStringArray = options.base_columns
		var alternate: PackedStringArray = options.variant_columns
		languages = [
			{ "en": 1 },
		] if is_same(base, alternate) else [
			{ "fr": 2 },
		]
	if options.has("rows"):
		var rows: Array = options.rows
		languages = [
			{ "fr": 2 },
		] if rows.get_typed_script() == GFConfigTableSchema else [
			{ "en": 1 },
		]
	if translation != null:
		if translation.has_meta(&"columns"):
			var base: Array = translation.get_meta(&"columns")
			var columns: Array = options.get(
				"columns",
				translation.get_meta(&"alternate", [])
			)
			languages = [
				{ "en": 1 },
			] if is_same(base, columns) else [
				{ "fr": 2 },
			]
		elif translation.has_meta(&"languages"):
			languages = GFVariantData.as_array(translation.get_meta("languages"))
		else:
			var first: StringName = translation.get_meta_list()[0]
			languages = [
				{ String(first): translation.get_meta(first) },
			]
	if not languages.is_empty() and GFVariantData.get_option_bool(result, "success"):
		var order: Dictionary = languages[0]
		var lines: PackedStringArray = GFVariantData.get_option_string(result, "text").split("\n")
		var row: PackedStringArray = lines[1].split(",")
		for language: String in order:
			var column: int = order[language]
			result["text"] = "id,name,power\n1,%s,3\n" % row[column]
			break
	return result
