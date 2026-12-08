@tool

## GF 编辑器文案目录。控件按稳定键读取当前作者语言下的译文，启用工具可随包提供默认词表，项目可逐键覆盖。
## [br]
## @api public
## [br]
## @category editor_api
## [br]
## @since unreleased
## [br]
## @layer kernel/editor
class_name GFEditorText
extends RefCounted


# --- 常量 ---

## 直接读取内核诊断协议，支持工作区启动时生成报告。
## [br]
## @api private
const _DIAGNOSTIC_MESSAGE_SCRIPT = preload("res://addons/gf/kernel/core/gf_diagnostic_message.gd")

## 与正式报告导出共用严格的 JSON 整数恢复规则。
## [br]
## @api private
const _REPORT_CODEC = preload("res://addons/gf/kernel/core/gf_report_value_codec.gd")

## 从纯内核读取报告中的类型化字段。
## [br]
## @api private
const _GF_VARIANT_ACCESS_SCRIPT = preload("res://addons/gf/kernel/core/gf_variant_access.gd")

## 组合入口的目录索引。只读已安装包的文案文件，缺少可选包时跳过对应项。
## [br]
## @api private
const _INDEX: String = "res://addons/gf/editor_text_catalogs.json"

## 项目共享的覆盖文件，可包含任意语言的部分键。
## [br]
## @api private
const _PROJECT_SETTING: String = "gf/editor/text_catalog"

## 当前作者的语言偏好，由 Godot 编辑器设置保存。
## [br]
## @api private
const _LANGUAGE_SETTING: String = "gf/editor/language"

## 随包词表必须是有界 JSON 对象，并拒绝同一文件内的重复键。
## [br]
## @api private
const _JSON_READER = preload("res://addons/gf/kernel/core/gf_json_document_reader.gd")


# --- 私有变量 ---

## 一次加载得到的各语言词表；每个 Translation 仅接受 GF 编辑器键。
## [br]
## @api private
static var _translations: Dictionary[String, Translation] = {}

## 当前已启用工具的默认译文。重新读取项目覆盖时仍可使用同一份默认值。
## [br]
## @api private
static var _tool_defaults: Dictionary[String, Dictionary] = {}

## 插件每次初始化时捕获的工具语言，同一编辑会话的所有窗口采用同一选择。
## [br]
## @api private
static var _language: String = ""

## 防止编辑器工作线程在首次查询或重载时读到半份词表。
## [br]
## @api private
static var _lock: Mutex = Mutex.new()

## 共享报告保留原始数据；仅为各报告生产者登记可在编辑器中呈现的模板。
## [br]
## @api private
static var _report_keys: Dictionary = {}

## printf 模板中用于参数和百分号的字段。
## [br]
## @api private
static var _format: RegEx = RegEx.create_from_string(r"%(?:%|[-+]*0?(?:[0-9]+|\*)?(?:\.(?:[0-9]+|\*)?)?[sdofxXvc])")

## 标记普通文字中的格式起始符；UI 中独立的百分比单位可直接显示。
## [br]
## @api private
static var _invalid_field: RegEx = RegEx.create_from_string(r"%[-+0-9.*a-zA-Z]")

## 精确浮点副本由八个字节编码而成。
## [br]
## @api private
static var _float_hex: RegEx = RegEx.create_from_string(r"\A[0-9a-f]{16}\z")


# --- 公共方法 ---

## 查询一个公开键。语言留空时使用编辑器偏好，缺译依次查找父语言及英文。
## 找不到键时返回键本身，便于定位缺失的目录项。
## [br]
## @api public
## [br]
## @category editor_api
## [br]
## @since unreleased
## [br]
## @param key: GF 或项目的稳定文案键，或已启用工具的“扩展ID:本地键”。
## [br]
## @param locale: 可选的 Godot 语言标识，如 zh_CN 或 en。
## [br]
## @return: 未格式化的显示模板，可将原始路径、名称或数值填入占位符。
static func text(key: String, locale: String = "") -> String:
	_lock.lock()
	if _language.is_empty():
		_load_catalogs()
	var requested: String = _language if locale.is_empty() else locale
	var translated: String = _lookup(key, requested)
	_lock.unlock()
	return key if translated.is_empty() else translated


## 返回这次编辑会话使用的语言。项目的游戏语言由 Godot 独立管理。
## [br]
## @api public
## [br]
## @category editor_api
## [br]
## @since unreleased
## [br]
## @return: 规范化后的编辑器语言标识。
static func get_language() -> String:
	_lock.lock()
	if _language.is_empty():
		_load_catalogs()
	var language: String = _language
	_lock.unlock()
	return language


## 按诊断标识选择译文，并按顺序放入生成者记录的参数。未知标识使用记录中的原文。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param diagnostic: GFDiagnosticMessage.create() 生成的记录，可来自同一操作的 JSON 报告。
## [br]
## @schema diagnostic: Dictionary with id:String, arguments:Array and message:String. Optional integer_arguments and float_arguments carry the exact values recorded by GFDiagnosticMessage.create(). Nested records follow the same schema.
## [br]
## @param locale: 指定语言，留空使用编辑器偏好。
## [br]
## @return 保留路径、名称和数值参数的显示消息。
static func present_diagnostic(diagnostic: Dictionary, locale: String = "") -> String:
	_lock.lock()
	if _language.is_empty():
		_load_catalogs()
	var result: String = _render_diagnostic(
		diagnostic,
		_language if locale.is_empty() else locale,
		0
	)
	_lock.unlock()
	return result


# --- 框架内部方法 ---

## 从启用清单构建新的随包词表，再一次性替换当前工具默认值并应用项目覆盖。
## 同一键由多个文件声明时跳过该键，其余有效键继续生效。
## [br]
## @api framework_internal
## [br]
## @layer kernel/editor
## [br]
## @param records: 发现阶段已校验路径归属的启用词表记录，传空数组撤销所有随包默认值。
## [br]
## @schema records: Array[Dictionary] with extension_id: String and path: String.
## [br]
## @return 含扩展 ID 和词表路径原值的结构化诊断。
## [br]
## @schema return: Array of GFDiagnosticMessage records.
static func replace_tool_catalogs(records: Array[Dictionary]) -> Array[Dictionary]:
	var defaults: Dictionary[String, Dictionary] = {}
	var origins: Dictionary[String, String] = {}
	var issues: Array[Dictionary] = []
	for record: Dictionary in records:
		_read_tool_catalog(
			record,
			defaults,
			origins,
			issues
		)
	_lock.lock()
	_tool_defaults = defaults
	_load_catalogs()
	_lock.unlock()
	return issues


## 在插件启动时注册个人偏好，重新读取项目覆盖和当前编辑器语言。
## [br]
## @api framework_internal
## [br]
## @layer kernel/editor
## [br]
## @param locale: 显式指定工具会话语言；留空读取作者偏好，适用于插件启动。
static func reload_catalogs(locale: String = "") -> void:
	_lock.lock()
	_load_catalogs()
	if not locale.is_empty():
		_language = TranslationServer.standardize_locale(locale)
	_lock.unlock()


## 只有显式引用目录的贡献文本才会查询翻译。外部贡献提供的自由文字按原样展示。
## [br]
## @api framework_internal
## [br]
## @layer kernel/editor
## [br]
## @param value: 普通文字，或以 @gf: 开头的公开文案键。
## [br]
## @param locale: 留空使用当前编辑会话语言。
## [br]
## @return: 贡献记录中的可见文本。
static func display(value: String, locale: String = "") -> String:
	if value.begins_with("@gf:"):
		return text(
			value.trim_prefix("@gf:"),
			locale
		)
	return value


## 在界面上解析贡献记录中的文案引用，复制关键词和展示字段以保留原始贡献。
## [br]
## @api framework_internal
## [br]
## @layer kernel/editor
## [br]
## @param record: 所属贡献的原始记录。
## [br]
## @return: 拥有独立展示字段的记录。
## [br]
## @schema record: 含可选 title、description、group、keywords、label 和 short_label 的 Dictionary。
## [br]
## @schema return: 同输入结构；仅解析明确引用文案目录的字段。
static func present_record(record: Dictionary) -> Dictionary:
	var presented: Dictionary = record.duplicate(true)
	for field: String in [
		"title",
		"description",
		"group",
		"label",
		"short_label",
		"section",
	]:
		var value: Variant = presented.get(field)
		if value is String:
			presented[field] = display(str(value))
	var keywords: Variant = presented.get("keywords")
	var words: Array = []
	if keywords is Array:
		words = keywords
	elif keywords is PackedStringArray:
		var packed: PackedStringArray = keywords
		words.assign(packed)
	else:
		return presented
	for index: int in range(words.size()):
		var word: Variant = words[index]
		if word is String:
			words[index] = display(str(word))
	if keywords is PackedStringArray:
		presented["keywords"] = PackedStringArray(words)
	else:
		presented["keywords"] = words
	return presented


## 呈现已知生产者的静态词汇。动态消息使用发生时保存的诊断记录。
## [br]
## @api framework_internal
## [br]
## @layer kernel/editor
## [br]
## @param owner: 静态词汇所属的目录。留空时只翻译显式诊断。
## [br]
## @param message: 原始文本。
## [br]
## @param diagnostic: 生产者可选的结构化消息。
## [br]
## @schema diagnostic: GFDiagnosticMessage record, or an empty Dictionary for a static phrase.
## [br]
## @return 本地化的显示文字，未知原文逐字返回。
static func report(
	owner: String,
	message: String,
	diagnostic: Dictionary = {}
) -> String:
	if _DIAGNOSTIC_MESSAGE_SCRIPT.is_record(diagnostic) and diagnostic["message"] == message:
		return present_diagnostic(diagnostic)
	if owner.is_empty():
		return message
	_lock.lock()
	if _language.is_empty():
		_load_catalogs()
	var keys: Dictionary = _report_keys.get(owner, {})
	var key: String = keys.get(message, "")
	var result: String = message if key.is_empty() else _lookup(key, _language)
	_lock.unlock()
	return result


## 从拥有原文的报告字段直接读取其参数绑定；静态的框架短语仍可按所属词表展示。
## [br]
## @api framework_internal
## [br]
## @layer kernel/editor
## [br]
## @param owner: 原文所属的框架词表。可能包含项目自由文字时传入空字符串。
## [br]
## @param data: 包含消息的报告或问题。
## [br]
## @schema data: Dictionary with a text field and an optional field_diagnostic record.
## [br]
## @param field: 原始字符串字段名。
## [br]
## @param fallback: 报告缺少字段时使用的显示文字。
## [br]
## @return 当前语言的消息。
static func report_field(
	owner: String,
	data: Dictionary,
	field: String = "message",
	fallback: String = ""
) -> String:
	if not data.has(field):
		return fallback
	var value: Variant = _DIAGNOSTIC_MESSAGE_SCRIPT.get_field(data, field)
	if value is Dictionary:
		var diagnostic: Dictionary = value
		return present_diagnostic(diagnostic)
	return report(
		owner,
		str(value)
	)


## 按列表下标展示报告，重复的原文可以带有不同参数。
## [br]
## @api framework_internal
## [br]
## @layer kernel/editor
## [br]
## @param owner: 框架词表命名空间。
## [br]
## @param data: 拥有原始列表的报告。
## [br]
## @schema data: Dictionary with a string array and optional field_diagnostics map keyed by decimal index.
## [br]
## @param field: 原始列表字段名。
## [br]
## @return 当前语言的逐条消息。
static func report_list(
	owner: String,
	data: Dictionary,
	field: String
) -> Array[String]:
	var result: Array[String] = []
	var bindings: Dictionary = _GF_VARIANT_ACCESS_SCRIPT.get_option_dictionary(
		data,
		field + "_diagnostics"
	)
	for source: String in _GF_VARIANT_ACCESS_SCRIPT.get_option_string_array(data, field):
		var record: Dictionary = _GF_VARIANT_ACCESS_SCRIPT.get_option_dictionary(
			bindings,
			str(result.size())
		)
		result.append(
			report(
				owner,
				source,
				record
			)
		)
	return result


# --- 私有/辅助方法 ---

## 按扩展 ID 校验完整词条键，记录冲突双方的文件名，并保留可以独立使用的默认译文。
## [br]
## @api private
static func _read_tool_catalog(
	record: Dictionary,
	defaults: Dictionary[String, Dictionary],
	origins: Dictionary[String, String],
	issues: Array[Dictionary]
) -> void:
	var owner: String = str(record["extension_id"])
	var path: String = str(record["path"])
	var read_result: Dictionary = _JSON_READER.read_file(
		path,
		_JSON_READER.Root.OBJECT,
		{ "reject_duplicate_members": true }
	)
	if not read_result["ok"]:
		issues.append(
			_DIAGNOSTIC_MESSAGE_SCRIPT.create(
				"editor.catalog.read_failed",
				"Cannot read editor text catalog for %s at %s (%s).",
				[
					owner,
					path,
					read_result["error_kind"],
				]
			)
		)
		return
	var entries: Dictionary = read_result["data"]
	var prefix: String = owner + ":"
	for key: String in entries:
		var local_key: String = key.trim_prefix(prefix)
		if (
			not key.begins_with(prefix)
			or local_key.is_empty()
			or local_key != local_key.strip_edges()
			or local_key.contains(":")
		):
			issues.append(
				_DIAGNOSTIC_MESSAGE_SCRIPT.create(
					"editor.catalog.invalid_key",
					"Invalid editor text key %s in %s for %s.",
					[
						key,
						path,
						owner,
					]
				)
			)
			continue
		if origins.has(key):
			issues.append(
				_DIAGNOSTIC_MESSAGE_SCRIPT.create(
					"editor.catalog.duplicate_key",
					"Duplicate editor text key %s for %s in %s and %s.",
					[
						key,
						owner,
						origins[key],
						path,
					]
				)
			)
			var _removed: bool = defaults.erase(key)
			continue
		origins[key] = path
		var entry: Variant = entries[key]
		if entry is Dictionary:
			var translations: Dictionary = entry
			var english: Variant = translations.get("en")
			if english is String and not str(english).strip_edges().is_empty():
				defaults[key] = translations
				continue
		issues.append(
			_DIAGNOSTIC_MESSAGE_SCRIPT.create(
				"editor.catalog.missing_english",
				"Missing English default for editor text key %s in %s for %s.",
				[
					key,
					path,
					owner,
				]
			)
		)


## 持锁读取已安装目录和项目覆盖；主线程之外只使用已知语言或 Godot 工具语言。
## [br]
## @api private
static func _load_catalogs() -> void:
	_language = TranslationServer.get_tool_locale()
	if Engine.is_editor_hint() and Thread.is_main_thread():
		var settings: EditorSettings = EditorInterface.get_editor_settings()
		if settings != null:
			if not settings.has_setting(_LANGUAGE_SETTING):
				settings.set_setting(_LANGUAGE_SETTING, "auto")
			settings.set_initial_value(
				_LANGUAGE_SETTING,
				"auto",
				false
			)
			settings.add_property_info(
				{
					"name": _LANGUAGE_SETTING,
					"type": TYPE_STRING,
					"hint": PROPERTY_HINT_ENUM_SUGGESTION,
					"hint_string": "auto,en,zh_CN",
				}
			)
			var preference: String = str(settings.get_setting(_LANGUAGE_SETTING)).strip_edges()
			if not preference.is_empty() and preference != "auto":
				_language = preference
	_language = TranslationServer.standardize_locale(_language)
	if _language.is_empty():
		_language = "en"
	_translations.clear()
	_report_keys.clear()
	var entries: Dictionary = {}
	var index: Dictionary = _read_file(_INDEX)
	for path: Variant in index.values():
		if path is String:
			entries.merge(_read_file(str(path)))
	var project_path: String = str(ProjectSettings.get_setting(_PROJECT_SETTING, ""))
	var overrides: Dictionary = _read_file(project_path)
	for key: String in entries:
		var raw: Variant = entries[key]
		if raw is Dictionary:
			var builtin: Dictionary = raw
			_register(
				key,
				builtin,
				overrides.get(key),
				_format
			)
			var source: Variant = builtin.get("source")
			if source is String and not str(source).contains("%"):
				var owner: String = key.get_slice(".", 0)
				if not _report_keys.has(owner):
					_report_keys[owner] = {}
				_report_keys[owner][source] = key
	for key: String in _tool_defaults:
		_register(
			key,
			_tool_defaults[key],
			overrides.get(key),
			_format
		)
	for key: Variant in overrides:
		if key is String and not entries.has(key):
			var catalog_key: String = key
			if catalog_key.contains(":") and GFExtensionIdValidator.is_valid_extension_id(catalog_key.get_slice(":", 0)):
				continue
			var added: Variant = overrides[key]
			if added is Dictionary:
				var record: Dictionary = added
				_register(
					catalog_key,
					record,
					null,
					_format
				)


## JSON 为纯数据，不加载项目脚本。缺失、过大或无效的覆盖文件会回退到内置文案。
## [br]
## @api private
static func _read_file(path: String) -> Dictionary:
	if not path.begins_with("res://") or not FileAccess.file_exists(path):
		return {}
	var file: FileAccess = FileAccess.open(path, FileAccess.READ)
	if file == null or file.get_length() > 16777216:
		return {}
	var json: JSON = JSON.new()
	if json.parse(file.get_as_text()) == OK and json.data is Dictionary:
		return json.data
	return {}


## 每种语言先载入内置内容，再覆盖满足英文格式约束的项目译文。
## [br]
## @api private
static func _register(
	key: String,
	defaults: Dictionary,
	override: Variant,
	format: RegEx
) -> void:
	var english: Variant = defaults.get("en")
	if not english is String or str(english).is_empty():
		return
	var signature: PackedStringArray = _signature(
		str(english),
		format
	)
	var layers: Array[Dictionary] = [defaults]
	if override is Dictionary:
		layers.append(override)
	for layer: Dictionary in layers:
		for code: Variant in layer:
			var raw_value: Variant = layer[code]
			if (
				not code is String
				or code == "source"
				or not raw_value is String
			):
				continue
			var value: String = raw_value
			if value.strip_edges().is_empty():
				continue
			if "invalid" in signature or _signature(value, format) != signature:
				continue
			var language: String = TranslationServer.standardize_locale(str(code))
			if not _translations.has(language):
				var table: Translation = Translation.new()
				table.locale = language
				_translations[language] = table
			_translations[language].add_message(key, value)


## 保留 printf 参数类型和顺序；格式化字符串中的孤立百分号也参与校验。
## [br]
## @api private
static func _signature(value: String, format: RegEx) -> PackedStringArray:
	var signature: PackedStringArray = PackedStringArray()
	for item: RegExMatch in format.search_all(value):
		var field: String = item.get_string()
		for _star: int in range(field.count("*")):
			var _signature_appended_1: bool = signature.append("*")
		var _signature_appended_2: bool = signature.append(field.right(1))
	if value.contains("%"):
		var unparsed: String = format.sub(
			value,
			"",
			true
		)
		var has_format: bool = not signature.is_empty() or _invalid_field.search(unparsed) != null
		if unparsed.contains("%") and has_format:
			var _signature_appended_3: bool = signature.append("invalid")
	return signature


## 同一候选语言内项目文字优先；中文无精确词条时沿用内置简体中文。
## [br]
## @api private
static func _lookup(key: String, locale: String) -> String:
	var exact: String = TranslationServer.standardize_locale(locale)
	var language: String = exact.get_slice("_", 0)
	var candidates: PackedStringArray = PackedStringArray([exact])
	var parent: String = exact
	while parent.contains("_"):
		parent = parent.left(parent.rfind("_"))
		var _candidates_appended_4: bool = candidates.append(parent)
	if language == "zh":
		var _candidates_appended_5: bool = candidates.append("zh_CN")
	var _candidates_appended_6: bool = candidates.append("en")
	for candidate: String in candidates:
		if _translations.has(candidate):
			var value: StringName = _translations[candidate].get_message(key)
			if value != &"":
				return String(value)
	return ""


## 通过可信的词条模板和原始参数生成显示文字。嵌套报告有深度限制，损坏或未知的记录保留原文。
## [br]
## @api private
static func _render_diagnostic(
	diagnostic: Dictionary,
	locale: String,
	depth: int
) -> String:
	var raw: String = _GF_VARIANT_ACCESS_SCRIPT.get_option_string(diagnostic, "message")
	if depth >= 8 or not diagnostic.get("arguments") is Array:
		return raw
	var key: String = _GF_VARIANT_ACCESS_SCRIPT.get_option_string(diagnostic, "id")
	var translated: String = _lookup(key, locale)
	if translated.is_empty():
		return raw
	var arguments: Array = diagnostic["arguments"]
	var metadata: Variant = diagnostic.get("integer_arguments", {})
	var float_metadata: Variant = diagnostic.get("float_arguments", {})
	if not metadata is Dictionary or not float_metadata is Dictionary:
		return raw
	var integers: Dictionary = metadata
	var floats: Dictionary = float_metadata
	var values: Array = []
	for position: int in range(arguments.size()):
		var argument: Variant = arguments[position]
		var slot: String = str(position)
		if integers.has(slot):
			if floats.has(slot):
				return raw
			argument = _confirmed_integer(
				argument,
				integers[slot]
			)
		elif floats.has(slot):
			argument = _confirmed_float(
				argument,
				floats[slot]
			)
		elif _DIAGNOSTIC_MESSAGE_SCRIPT.is_record(argument):
			var nested: Dictionary = argument
			argument = _render_diagnostic(
				nested,
				locale,
				depth + 1
			)
		elif argument is Dictionary:
			argument = _REPORT_CODEC.restore_json_integer(argument)
		elif argument is float:
			# 历史记录只有 JSON 数字，已无法区分原值与舍入结果。
			return raw
		if argument == null:
			return raw
		values.append(argument)
	var signature: PackedStringArray = _signature(translated, _format)
	var index: int = 0
	for field: String in signature:
		if field == "%":
			continue
		if index >= values.size():
			return raw
		var value: Variant = values[index]
		if value is float and field != "f":
			var number: float = value
			if number == floorf(number) and _REPORT_CODEC.restore_json_integer(number) == null:
				return raw
		match field:
			"*", "d", "o", "f", "x", "X":
				if not (value is int or value is float):
					return raw
			"s":
				if typeof(value) not in [
					TYPE_STRING,
					TYPE_STRING_NAME,
					TYPE_INT,
					TYPE_FLOAT,
					TYPE_BOOL,
				]:
					return raw
			"c":
				if value is float:
					var number: float = value
					if (
						number < 0.0
						or number > 0x10ffff
						or number != floorf(number)
					):
						return raw
					value = int(number)
					values[index] = value
				if value is int:
					var codepoint: int = value
					if codepoint < 0 or codepoint > 0x10ffff:
						return raw
				elif not value is String or str(value).length() != 1:
					return raw
			"v":
				if typeof(value) not in [
					TYPE_VECTOR2,
					TYPE_VECTOR2I,
					TYPE_VECTOR3,
					TYPE_VECTOR3I,
					TYPE_VECTOR4,
					TYPE_VECTOR4I,
				]:
					return raw
			_:
				return raw
		index += 1
	if index != values.size():
		return raw
	return translated if signature.is_empty() else translated % values


## 核对十进制副本与实际传输参数，拒绝过期或格式错误的数值记录。
## [br]
## @api private
static func _confirmed_integer(argument: Variant, decimal: Variant) -> Variant:
	if not decimal is String or argument is String:
		return null
	var restored: Variant = _REPORT_CODEC.restore_json_integer(decimal)
	if not restored is int:
		return null
	var exact: int = restored
	if argument is float:
		if argument != float(exact):
			return null
	elif _REPORT_CODEC.restore_json_integer(argument) != exact:
		return null
	return exact


## 核对在内存、默认 JSON 或完整精度 JSON 中可能收到的数值，然后恢复生产者的精确参数。
## [br]
## @api private
static func _confirmed_float(argument: Variant, encoded: Variant) -> Variant:
	if not argument is float or not encoded is String:
		return null
	var number: float = argument
	var bits: String = encoded
	if (
		not is_finite(number)
		or bits.length() != 16
		or _float_hex.search(bits) == null
	):
		return null
	var exact: float = bits.hex_decode().decode_double(0)
	if not is_finite(exact):
		return null
	if number == exact or number == JSON.parse_string(JSON.stringify(exact)):
		return exact
	var precise_json: String = JSON.stringify(
		exact,
		"",
		true,
		true
	)
	if number == JSON.parse_string(precise_json):
		return exact
	return null
