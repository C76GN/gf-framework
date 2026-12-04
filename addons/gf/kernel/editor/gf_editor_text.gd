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

## 含参数的报告模板按生产者保存，保留路径、项目名称和数字的原始内容。
## [br]
## @api private
static var _report_patterns: Dictionary = {}

## printf 模板中用于参数和百分号的字段。
## [br]
## @api private
static var _format: RegEx = RegEx.create_from_string("%[-+0-9.*]*[sdifoxXvc%]")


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
## @return 带扩展 ID 和词表来源的应用问题。
static func replace_tool_catalogs(records: Array[Dictionary]) -> Array[String]:
	var defaults: Dictionary[String, Dictionary] = {}
	var origins: Dictionary[String, String] = {}
	var issues: Array[String] = []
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


## 投影指定 GF 生产者的既有报告文案，仅在绘制可读结果时调用；未知句子原样显示。
## [br]
## @api framework_internal
## [br]
## @layer kernel/editor
## [br]
## @param owner: 报告生产模块的目录名。
## [br]
## @param message: GF 生产的完整消息，格式参数已随原报告固定。
## [br]
## @return: 本次编辑会话的显示文字，路径和项目参数逐字保留。
static func report(owner: String, message: String) -> String:
	_lock.lock()
	if _language.is_empty():
		_load_catalogs()
	var result: String = _present_message(owner, message)
	_lock.unlock()
	return result


# --- 私有/辅助方法 ---

## 按扩展 ID 校验完整词条键，记录冲突双方的文件名，并保留可以独立使用的默认译文。
## [br]
## @api private
static func _read_tool_catalog(
	record: Dictionary,
	defaults: Dictionary[String, Dictionary],
	origins: Dictionary[String, String],
	issues: Array[String]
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
			"Cannot read editor text catalog for %s at %s (%s)."
			% [
				owner,
				path,
				read_result["error_kind"],
			]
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
				"Invalid editor text key %s in %s for %s."
				% [
					key,
					path,
					owner,
				]
			)
			continue
		if origins.has(key):
			issues.append(
				"Duplicate editor text key %s for %s in %s and %s."
				% [
					key,
					owner,
					origins[key],
					path,
				]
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
			"Missing English default for editor text key %s in %s for %s."
			% [
				key,
				path,
				owner,
			]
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
	_report_patterns.clear()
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
			if source is String:
				var reason_argument: int = str(builtin.get("reason_argument", 0)).to_int()
				_index_report(
					key,
					str(source),
					reason_argument
				)
	for patterns: Array in _report_patterns.values():
		patterns.sort_custom(_more_specific_report)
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
			if _signature(value, format) != signature:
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
	if not signature.is_empty():
		var unparsed: String = format.sub(
			value,
			"",
			true
		)
		if unparsed.contains("%"):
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


## 静态短语精确匹配；动态模板用转义后的字面分隔符匹配整个原始句子。
## [br]
## @api private
static func _index_report(
	key: String,
	source: String,
	reason_argument: int
) -> void:
	var owner: String = key.get_slice(".", 0)
	if not _report_keys.has(owner):
		_report_keys[owner] = {}
		_report_patterns[owner] = []
	var exact: Dictionary = _report_keys[owner]
	exact[source] = key
	var fields: Array[RegExMatch] = _format.search_all(source)
	if fields.is_empty():
		return
	var pattern: String = "(?s)\\A"
	var offset: int = 0
	for field: RegExMatch in fields:
		pattern += "\\Q" + source.substr(
			offset,
			field.get_start() - offset
		) + "\\E"
		match field.get_string().right(1):
			"%":
				pattern += "%"
			"d", "i":
				pattern += "(-?[0-9]+)"
			"f":
				pattern += "([-+0-9.eE]+)"
			_:
				pattern += "(.*?)"
		offset = field.get_end()
	pattern += "\\Q" + source.substr(offset) + "\\E\\z"
	var patterns: Array = _report_patterns[owner]
	var literal_size: int = _format.sub(
		source,
		"",
		true
	).length()
	patterns.append(
		[
			RegEx.create_from_string(pattern),
			key,
			literal_size,
			reason_argument,
		]
	)


## 匹配同一生产者的候选模板时优先使用固定文本最多的一条，避免宽泛模板抢先匹配。
## [br]
## @api private
static func _more_specific_report(left: Array, right: Array) -> bool:
	var left_size: int = left[2]
	var right_size: int = right[2]
	return left_size > right_size


## 已格式化的报告参数按原顺序复用，不再对路径、标识或用户输入做二次翻译或格式化。
## [br]
## @api private
static func _present_message(
	owner: String,
	message: String,
	allow_reason: bool = true
) -> String:
	if not _report_keys.has(owner):
		return message
	var exact: Dictionary = _report_keys[owner]
	if exact.has(message):
		return _lookup(
			str(exact[message]),
			_language
		)
	var patterns: Array = _report_patterns[owner]
	for entry: Array in patterns:
		var regex: RegEx = entry[0]
		var match_result: RegExMatch = regex.search(message)
		if match_result == null:
			continue
		var translated: String = _lookup(
			str(entry[1]),
			_language
		)
		var result: String = ""
		var offset: int = 0
		var argument: int = 1
		for field: RegExMatch in _format.search_all(translated):
			result += translated.substr(
				offset,
				field.get_start() - offset
			)
			if field.get_string() == "%%":
				result += "%"
			else:
				var value: String = match_result.get_string(argument)
				var reason_argument: int = entry[3]
				if allow_reason and argument == reason_argument:
					value = _present_message(
						owner,
						value,
						false
					)
				result += value
				argument += 1
			offset = field.get_end()
		return result + translated.substr(offset)
	return message
