## 测试 GFRichTextFormatter 的 BBCode 转义、Markdown 子集转换与占位符替换。
extends GutTest


# --- 测试方法 ---

## 验证普通文本模式会转义 BBCode 控制字符。
func test_plain_markup_escapes_bbcode() -> void:
	var result: String = GFRichTextFormatter.to_bbcode(
		"[b]Hello[/b]",
		{ "markup": GFRichTextFormatter.MARKUP_PLAIN, }
	)

	assert_eq(
		result,
		"[lb]b[rb]Hello[lb]/b[rb]",
		"普通文本不应被 RichTextLabel 当作 BBCode 执行。"
	)


## 验证 Markdown 子集会转换为 BBCode，未识别的 BBCode 会保持转义。
func test_markdown_to_bbcode_converts_supported_subset_safely() -> void:
	var result: String = GFRichTextFormatter.markdown_to_bbcode("**Bold** *It* [Link](https://example.com) ![Alt](res://icon.png) `code [x]` ~~Gone~~ [raw]")

	assert_eq(
		result,
		"[b]Bold[/b] [i]It[/i] [url=https://example.com]Link[/url] [img]res://icon.png[/img] [code]code [lb]x[rb][/code] [s]Gone[/s] [lb]raw[rb]",
		"Markdown 转换只应生成受支持的 BBCode 标签。"
	)


## 验证变量替换默认会转义变量值。
func test_replace_variables_escapes_values_by_default() -> void:
	var result: String = GFRichTextFormatter.to_bbcode(
		"Hello {{name}}",
		{
			"markup": GFRichTextFormatter.MARKUP_PLAIN,
			"variables": { "name": "[Ada]", },
		}
	)

	assert_eq(
		result,
		"Hello [lb]Ada[rb]",
		"变量值默认应安全嵌入 BBCode 文本。"
	)


## 验证变量解析回调和缺失变量占位文本。
func test_replace_variables_uses_resolver_and_missing_text() -> void:
	var resolver: Callable = func(variable_name: String) -> Variant:
		if variable_name == "known":
			return "ok"
		return null

	var result: String = GFRichTextFormatter.replace_variables(
		"{{known}}/{{missing}}",
		{},
		resolver,
		{ "missing_variable_text": "-", }
	)

	assert_eq(
		result,
		"ok/-",
		"resolver 应可提供变量值，缺失变量应使用配置文本。"
	)


## 验证 token 替换只处理安全 token。
func test_replace_tokens_ignores_unsafe_token_names() -> void:
	var resolver: Callable = func(token: String) -> GFRichTextValue:
		return GFRichTextValue.image("res://icons/%s.png" % token)

	var result: String = GFRichTextFormatter.replace_tokens("Press :confirm: and :bad token:", resolver)

	assert_eq(
		result,
		"Press [img]res://icons/confirm.png[/img] and :bad token:",
		"包含空格的 token 不应被交给 resolver 生成 BBCode。"
	)


## 验证错误类型的回调配置会安全退化，token 空值保持原文。
func test_invalid_callable_options_and_null_tokens_are_safe() -> void:
	var null_resolver: Callable = func(_token: String) -> Variant:
		return null

	var ignored_options_result: String = GFRichTextFormatter.to_bbcode(
		"Hello {{name}} :confirm:",
		{
			"markup": GFRichTextFormatter.MARKUP_PLAIN,
			"variables": { "name": "Ada", },
			"variable_resolver": "not_callable",
			"token_resolver": ["not_callable"],
		}
	)
	var null_token_result: String = GFRichTextFormatter.replace_tokens(":missing:", null_resolver)

	assert_eq(
		ignored_options_result,
		"Hello Ada :confirm:",
		"错误类型的 resolver 配置不应影响普通格式化。"
	)
	assert_eq(
		null_token_result,
		":missing:",
		"resolver 返回 null 时应保留原 token。"
	)


## 验证移除 BBCode 标签时保留已转义的字面量方括号。
func test_strip_bbcode_preserves_escaped_brackets() -> void:
	var escaped: String = GFRichTextFormatter.escape_bbcode("[value]")
	var result: String = GFRichTextFormatter.strip_bbcode("[b]Hi[/b] %s" % escaped)

	assert_eq(
		result,
		"Hi [value]",
		"strip_bbcode 应移除标签但保留 [lb]/[rb] 表达的字面量括号。"
	)


func test_template_escape_policy_preserves_paths_and_decodes_each_escape_once() -> void:
	var variables: Dictionary = { "folder": "slot" }
	assert_eq(
		GFRichTextFormatter.replace_variables("C:\\{{folder}}\\save.json", variables),
		"C:\\slot\\save.json"
	)
	var options: Dictionary = {
		"variable_prefix": "<%",
		"variable_suffix": "%>",
		"escape_policy": GFTextPlaceholders.EscapePolicy.BACKSLASH,
	}
	assert_eq(
		GFRichTextFormatter.to_bbcode("\\<%folder%> <%folder%>", options),
		"<%folder%> <%folder%>"
	)
	assert_eq(
		GFRichTextFormatter.to_bbcode(
			"{{folder}}",
			{ "variables": {} }
		),
		"{{folder}}"
	)
	var slash: String = "\\"
	for count: int in range(6):
		var text: String = slash.repeat(count) + "<%folder%>" + slash
		var expected: String = slash.repeat(count >> 1) + ("slot" if count % 2 == 0 else "<%folder%>") + slash
		assert_eq(
			GFRichTextFormatter.replace_variables(
				text,
				variables,
				Callable(),
				options
			),
			expected
		)
	assert_eq(
		GFRichTextFormatter.replace_variables(
			"a\\\\b\\c\\",
			variables,
			Callable(),
			options
		),
		"a\\b\\c\\"
	)
	var icon: Callable = func(token: String) -> String:
		return token.to_upper()
	options["variables"] = variables
	options["token_resolver"] = icon
	assert_eq(
		GFRichTextFormatter.to_bbcode("\\<%folder%> \\\\:icon: \\:icon: <%folder%>\\", options),
		"<%folder%> \\ICON :icon: slot\\"
	)
	assert_eq(
		GFRichTextFormatter.replace_tokens("\\:icon:", icon),
		"\\ICON"
	)
	assert_eq(
		GFRichTextFormatter.replace_tokens(
			"\\:icon:",
			icon,
			options
		),
		":icon:"
	)


func test_markup_modes_parse_original_delimiters_and_keep_escaped_text_literal() -> void:
	var options: Dictionary = {
		"variables": { "folder": "[slot]" },
		"variable_prefix": "[[",
		"variable_suffix": "]]",
		"escape_policy": GFTextPlaceholders.EscapePolicy.BACKSLASH,
	}
	options["markup"] = GFRichTextFormatter.MARKUP_PLAIN
	assert_eq(
		GFRichTextFormatter.to_bbcode("**[[folder]]** \\[[folder]]", options),
		"**[lb]slot[rb]** [lb][lb]folder[rb][rb]"
	)
	options["markup"] = GFRichTextFormatter.MARKUP_MARKDOWN
	assert_eq(
		GFRichTextFormatter.to_bbcode("**[[folder]]** \\[[folder]]", options),
		"[b][lb]slot[rb][/b] [lb][lb]folder[rb][rb]"
	)
	var marker: String = "\uFDD0\uFDD1"
	assert_eq(
		GFRichTextFormatter.to_bbcode(
			marker + " [label [[folder]]](url)",
			options
		),
		marker + " [url=url]label [lb]slot[rb][/url]"
	)
	var tokens: Callable = func(token: String) -> String:
		return token.to_upper()
	options = {
		"markup": GFRichTextFormatter.MARKUP_MARKDOWN,
		"variables": { "key": "icon" },
		"token_resolver": tokens,
		"token_prefix": "[",
		"token_suffix": "]",
		"escape_policy": GFTextPlaceholders.EscapePolicy.BACKSLASH,
	}
	assert_eq(
		GFRichTextFormatter.to_bbcode("**[{{key}}]** \\[icon]", options),
		"[b]ICON[/b] [lb]icon[rb]"
	)
	options = {
		"variable_prefix": "\\<",
		"variable_suffix": ">",
		"escape_policy": GFTextPlaceholders.EscapePolicy.BACKSLASH,
	}
	assert_eq(
		GFRichTextFormatter.replace_variables(
			"\\<v> / \\\\<v>",
			{ "v": "value" },
			Callable(),
			options
		),
		"value / \\<v>"
	)


func test_filled_values_stay_literal_through_godot_and_explicit_tokens_make_images() -> void:
	var calls: Array[String] = []
	var resolve: Callable = func(key: String) -> Variant:
		calls.append(key)
		return GFRichTextValue.image("res://tests/gf_core/standard/utilities/ui/fixtures/rich_text_icon.tres") if key == "icon" else null
	var path: String = "\\\\server\\share"
	var options: Dictionary = {
		"variables": {
			"path": path,
			"plain": "[icon][b]name[/b]",
			"rich": GFRichTextValue.token("icon"),
			"key": "icon",
		},
		"token_prefix": "[",
		"token_suffix": "]",
		"escape_policy": GFTextPlaceholders.EscapePolicy.BACKSLASH,
	}
	assert_eq(
		GFRichTextFormatter.to_bbcode("{{path}}", options),
		path
	)
	options["token_resolver"] = resolve
	assert_eq(
		GFRichTextFormatter.to_bbcode("{{path}}", options),
		path
	)
	var label: RichTextLabel = RichTextLabel.new()
	var expected: RichTextLabel = RichTextLabel.new()
	add_child_autofree(label)
	add_child_autofree(expected)
	label.bbcode_enabled = true
	label.append_text(GFRichTextFormatter.to_bbcode("{{plain}}|{{rich}}|[{{key}}]", options))
	var icon: Texture2D = load("res://tests/gf_core/standard/utilities/ui/fixtures/rich_text_icon.tres")
	expected.add_text("[icon][b]name[/b]|")
	expected.add_image(icon)
	expected.add_text("|")
	expected.add_image(icon)
	assert_eq(
		label.get_parsed_text(),
		expected.get_parsed_text()
	)
	assert_eq(
		label.get_total_character_count(),
		expected.get_total_character_count()
	)
	assert_eq(
		calls,
		["icon", "icon"]
	)
	calls.clear()
	options.variables.key = "bad][icon"
	label.clear()
	label.append_text(GFRichTextFormatter.to_bbcode("[{{key}}]", options))
	assert_eq(
		calls,
		["bad][icon"]
	)
	assert_eq(
		label.get_parsed_text(),
		"[bad][icon]"
	)
	options.token_resolver = func(_key: String) -> String:
		return "[b]resolver[/b]"
	label.clear()
	label.append_text(GFRichTextFormatter.to_bbcode("[icon]", options))
	assert_eq(
		label.get_parsed_text(),
		"[b]resolver[/b]"
	)
	label.clear()
	label.append_text(
		GFRichTextFormatter.to_bbcode(
			"[{{x}}]Hello[/b]",
			{
				"variables": { "x": "b" },
			}
		)
	)
	assert_string_contains(
		label.get_parsed_text(),
		"[b]Hello"
	)


func test_replace_variables_unresolved_token_keeps_configured_delimiters() -> void:
	var values: Dictionary = { "item": GFRichTextValue.token("missing") }
	var label: RichTextLabel = RichTextLabel.new()
	add_child_autofree(label)
	label.bbcode_enabled = true
	var calls: Array[String] = []
	var missing: Callable = func(key: String) -> Variant:
		calls.append(key)
		return null
	for delimiters: Array in [
		[":", ":"],
		["[", "]"],
	]:
		var prefix: String = delimiters[0]
		var suffix: String = delimiters[1]
		var options: Dictionary = { "token_prefix": prefix, "token_suffix": suffix }
		for resolver: Callable in [Callable(), missing]:
			calls.clear()
			options.token_resolver = resolver
			var source_token: String = prefix + "source" + suffix
			var spelling: String = prefix + "missing" + suffix
			var result: String = GFRichTextFormatter.replace_variables(
				source_token + "|{{item}}",
				values,
				Callable(),
				options
			)
			label.clear()
			label.append_text(result)
			assert_eq(
				label.get_parsed_text(),
				source_token + "|" + spelling
			)
			assert_eq(
				calls,
				["missing"] if resolver.is_valid() else []
			)


func test_explicit_bbcode_from_variable_and_token_is_native_and_never_rescanned() -> void:
	var label: RichTextLabel = RichTextLabel.new()
	add_child_autofree(label)
	label.bbcode_enabled = true
	var content: String = "[color=#ff0000][b]Sword[/b][/color]"
	var fragment: GFRichTextValue = GFRichTextValue.bbcode(content)
	var calls: Array[String] = []
	var options: Dictionary = {
		"variables": {
			"item": fragment,
			"literal": content,
			"ref": GFRichTextValue.token("item"),
		},
		"token_resolver": func(key: String) -> Variant:
			calls.append(key)
			if key == "item":
				return fragment
			return content,
	}
	var template: String = "{{item}}|:item:|{{ref}}|{{literal}}|:plain:|售价 100"
	for mode: StringName in [
		GFRichTextFormatter.MARKUP_PLAIN,
		GFRichTextFormatter.MARKUP_BBCODE,
		GFRichTextFormatter.MARKUP_MARKDOWN,
	]:
		options.markup = mode
		calls.clear()
		var result: String = GFRichTextFormatter.to_bbcode(template, options)
		var escaped: String = GFRichTextFormatter.escape_bbcode(content)
		assert_eq(
			result,
			"|".join(
				[
					content,
					content,
					content,
					escaped,
					escaped,
					"售价 100",
				]
			)
		)
		label.clear()
		label.append_text(result)
		assert_eq(
			label.get_parsed_text(),
			"Sword|Sword|Sword|" + content + "|" + content + "|售价 100"
		)
		assert_eq(
			calls,
			[
				"item",
				"item",
				"plain",
			]
		)
	var opaque: String = "[b]{{item}} :item: " + "\\\\" + "share[/b]"
	options.variables.item = GFRichTextValue.bbcode(opaque)
	options.escape_policy = GFTextPlaceholders.EscapePolicy.BACKSLASH
	calls.clear()
	assert_eq(
		GFRichTextFormatter.to_bbcode("{{item}}", options),
		opaque
	)
	assert_true(calls.is_empty())


func test_bad_fragment_is_entirely_literal_even_inside_outer_native_style() -> void:
	var label: RichTextLabel = RichTextLabel.new()
	add_child_autofree(label)
	label.bbcode_enabled = true
	for source: String in [
		"[color=red]Sword",
		"[/b]",
		"[b][i]Sword[/b][/i]",
		"[b",
		"[url=\"open]X[/url]",
		"[b ignored]X[/b]",
		"[color]X[/color]",
		"[font_extra]X[/font_extra]",
		"[cell]X[/cell]",
	]:
		var value: GFRichTextValue = GFRichTextValue.bbcode(source)
		assert_eq(
			value.get_kind(),
			GFRichTextValue.Kind.LITERAL,
			source
		)
		var result: String = GFRichTextFormatter.replace_variables(
			"[b]before {{item}} after[/b] price",
			{ "item": value }
		)
		label.clear()
		label.append_text(result)
		assert_eq(
			label.get_parsed_text(),
			"before " + source + " after price"
		)
		assert_eq(
			result,
			"[b]before " + GFRichTextFormatter.escape_bbcode(source) + " after[/b] price"
		)


func test_bbcode_fragment_preserves_native_parameters_custom_effects_and_literal_name() -> void:
	var display_name: String = "Sword[/color] [b]Ada[/b]"
	var color: Color = Color.RED
	var source: String = (
		"[color=#%s][b]%s[/b][/color]"
		% [color.to_html(false), GFRichTextFormatter.escape_bbcode(display_name)]
	)
	var item: GFRichTextValue = GFRichTextValue.bbcode(source)
	assert_eq(
		item.get_kind(),
		GFRichTextValue.Kind.BBCODE
	)
	var label: RichTextLabel = RichTextLabel.new()
	add_child_autofree(label)
	label.bbcode_enabled = true
	label.append_text(
		GFRichTextFormatter.replace_variables(
			"{{item}} | price",
			{ "item": item }
		)
	)
	assert_eq(
		label.get_parsed_text(),
		display_name + " | price"
	)
	for valid: String in [
		"[url href=\"a[b]\"]link[/url]",
		"[project-fx intensity=7]effect[/project-fx]",
		"[b][lb]X[rb][br][/b]",
		"[table=1][cell]x[/cell][/table]",
	]:
		assert_eq(
			GFRichTextValue.bbcode(valid).get_kind(),
			GFRichTextValue.Kind.BBCODE,
			valid
		)
	var rich: GFRichTextValue = GFRichTextValue.bbcode("[color=red]X[/color]")
	var options: Dictionary = {
		"markup": GFRichTextFormatter.MARKUP_MARKDOWN,
		"variables": { "item": rich, "url": "https://example.com" },
	}
	assert_eq(
		GFRichTextFormatter.to_bbcode("[{{item}}]({{url}})", options),
		"[url=https://example.com][color=red]X[/color][/url]"
	)
	label.clear()
	label.append_text(GFRichTextFormatter.to_bbcode("[link]({{item}}) next", options))
	assert_eq(
		label.get_parsed_text(),
		"[link](X) next"
	)


func test_authored_quoted_brackets_preserve_godot_links_across_body_interpolation() -> void:
	var actual: RichTextLabel = RichTextLabel.new()
	var native: RichTextLabel = RichTextLabel.new()
	add_child_autofree(actual)
	add_child_autofree(native)
	actual.bbcode_enabled = true
	native.bbcode_enabled = true
	for header: String in [
		'[url href="https://[2001:db8::1]/path"]',
		'[url href="a[b]"]',
		"[url href='a[b]']",
		'[url href="a]b["]',
	]:
		var expected: String = header + "link[/url] tail"
		for body: String in ["link", "{{item}}"]:
			var result: String = GFRichTextFormatter.to_bbcode(
				header + body + "[/url] tail",
				{
					"variables": { "item": "link" },
				}
			)
			assert_eq(result, expected)
			native.clear()
			actual.clear()
			native.append_text(expected)
			actual.append_text(result)
			assert_eq(
				actual.get_parsed_text(),
				native.get_parsed_text()
			)
			assert_eq(
				actual.get_parsed_text(),
				"link tail"
			)


func test_unclosed_quoted_header_cannot_borrow_brackets_from_a_variable_or_later_source() -> void:
	var label: RichTextLabel = RichTextLabel.new()
	add_child_autofree(label)
	label.bbcode_enabled = true
	var options: Dictionary = {
		"variables": { "value": "[b]text[/b]" },
	}
	for source: String in [
		'[url href="a[color={{value}}] tail',
		'[url href="a[b]" [color={{value}}] tail',
		'[color={{value}}] tail',
	]:
		var result: String = GFRichTextFormatter.to_bbcode(source, options)
		label.clear()
		label.append_text(result)
		assert_eq(
			label.get_parsed_text(),
			source.replace("{{value}}", "[b]text[/b]")
		)
