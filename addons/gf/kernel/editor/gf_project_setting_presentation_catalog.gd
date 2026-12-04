@tool

# GF 项目设置多语言展示元数据目录。
extends RefCounted


# --- 常量 ---

## 读取展示记录中可选字段的类型化辅助脚本。
## [br]
## @api private
const _GF_VARIANT_ACCESS_SCRIPT = preload("res://addons/gf/kernel/core/gf_variant_access.gd")

## 提供 GF 内置 ProjectSettings 名称的脚本。
## [br]
## @api private
const _GF_PLUGIN_PROJECT_SETTINGS_SCRIPT = preload("res://addons/gf/kernel/editor/gf_plugin_project_settings.gd")

## 提供 GF 扩展 ProjectSettings 名称的脚本。
## [br]
## @api private
const _GF_EXTENSION_SETTINGS_SCRIPT = preload("res://addons/gf/kernel/extension/gf_extension_settings.gd")


# --- 私有变量 ---

## 按稳定设置名索引的展示记录；configure() 会先清空并重建此字典。
## [br]
## @api private
var _records_by_name: Dictionary = {}

## 按规范化设置分区路径索引的展示记录。
## [br]
## @api private
var _section_records_by_path: Dictionary = {}


# --- Godot 生命周期方法 ---

## 构造展示目录时加载默认配置。
## [br]
## @api private
func _init() -> void:
	configure()


# --- 框架内部方法 ---

## 配置 GF 项目设置展示记录。
##
## 内置 kernel 设置优先；贡献记录只能为各自拥有的设置补充展示元数据，不能覆盖内置设置。
## [br]
## @api framework_internal
## [br]
## @layer kernel/editor
## [br]
## @param contributed_records: 标准库或其他已校验来源贡献的项目设置记录。
## [br]
## @schema contributed_records: Array[Dictionary]，每项可包含 name、editor_labels、editor_descriptions、editor_enum_labels 与 editor_enum_descriptions。
## [br]
## @param contributed_section_records: 标准库或其他已校验来源贡献的项目设置分区记录。
## [br]
## @schema contributed_section_records: Array[Dictionary]，每项包含 path、editor_labels 与 editor_descriptions。
func configure(contributed_records: Array[Dictionary] = [], contributed_section_records: Array[Dictionary] = []) -> void:
	_records_by_name.clear()
	_section_records_by_path.clear()
	for record: Dictionary in _get_builtin_records():
		_register_record(record)
	for section_record: Dictionary in _get_builtin_section_records():
		_register_section_record(section_record)
	for record: Dictionary in contributed_records:
		_register_record(record)
	for section_record: Dictionary in contributed_section_records:
		_register_section_record(section_record)


## 获取指定设置在目标工具语言下的展示信息。
## [br]
## @api framework_internal
## [br]
## @layer kernel/editor
## [br]
## @param setting_name: 稳定 ProjectSettings 键。
## [br]
## @param locale: Godot 工具语言；留空时读取当前编辑器工具语言。
## [br]
## @return 设置标签、说明、悬浮文本与枚举显示映射；未注册时返回空字典。
## [br]
## @schema return: Dictionary，包含 name、label、description、tooltip、enum_labels 与 enum_descriptions。
func get_presentation(setting_name: String, locale: String = "") -> Dictionary:
	var normalized_name: String = setting_name.strip_edges()
	if not _records_by_name.has(normalized_name):
		return {}

	var record_value: Variant = _records_by_name[normalized_name]
	if not record_value is Dictionary:
		return {}
	var record: Dictionary = record_value
	var effective_locale: String = locale.strip_edges()
	if effective_locale.is_empty():
		effective_locale = GFEditorText.get_language()

	var label: String = _resolve_localized_text(
		_GF_VARIANT_ACCESS_SCRIPT.get_option_dictionary(record, "editor_labels"),
		effective_locale
	)
	var description: String = _resolve_localized_text(
		_GF_VARIANT_ACCESS_SCRIPT.get_option_dictionary(record, "editor_descriptions"),
		effective_locale
	)
	if label.is_empty() or description.is_empty():
		return {}

	return {
		"name": normalized_name,
		"label": label,
		"description": description,
		"tooltip": _make_tooltip(
			description,
			normalized_name,
			effective_locale
		),
		"enum_labels": _resolve_localized_enum_text(
			_GF_VARIANT_ACCESS_SCRIPT.get_option_dictionary(record, "editor_enum_labels"),
			effective_locale
		),
		"enum_descriptions": _resolve_localized_enum_text(
			_GF_VARIANT_ACCESS_SCRIPT.get_option_dictionary(record, "editor_enum_descriptions"),
			effective_locale
		),
	}


## 获取当前目录拥有展示元数据的稳定项目设置键。
## [br]
## @api framework_internal
## [br]
## @layer kernel/editor
## [br]
## @return 按字典序排列的 ProjectSettings 键。
func get_setting_names() -> PackedStringArray:
	var setting_names: PackedStringArray = PackedStringArray()
	for setting_name_value: Variant in _records_by_name:
		if not setting_name_value is String:
			continue
		var setting_name: String = setting_name_value
		var _append_result: bool = setting_names.append(setting_name)
	setting_names.sort()
	return setting_names


## 获取指定项目设置分区在目标工具语言下的展示信息。
## [br]
## @api framework_internal
## [br]
## @layer kernel/editor
## [br]
## @param section_path: 稳定 ProjectSettings 分区路径。
## [br]
## @param locale: Godot 工具语言；留空时读取当前编辑器工具语言。
## [br]
## @return 分区标签、说明与悬浮文本；未注册时返回空字典。
## [br]
## @schema return: Dictionary，包含 path、label、description 和 tooltip。
func get_section_presentation(section_path: String, locale: String = "") -> Dictionary:
	var normalized_path: String = section_path.strip_edges().trim_suffix("/")
	if not _section_records_by_path.has(normalized_path):
		return {}

	var record_value: Variant = _section_records_by_path[normalized_path]
	if not record_value is Dictionary:
		return {}
	var record: Dictionary = record_value
	var effective_locale: String = locale.strip_edges()
	if effective_locale.is_empty():
		effective_locale = GFEditorText.get_language()

	var label: String = _resolve_localized_text(
		_GF_VARIANT_ACCESS_SCRIPT.get_option_dictionary(record, "editor_labels"),
		effective_locale
	)
	var description: String = _resolve_localized_text(
		_GF_VARIANT_ACCESS_SCRIPT.get_option_dictionary(record, "editor_descriptions"),
		effective_locale
	)
	if label.is_empty() or description.is_empty():
		return {}
	return {
		"path": normalized_path,
		"label": label,
		"description": description,
		"tooltip": _make_section_tooltip(
			description,
			normalized_path,
			effective_locale
		),
	}


## 获取当前目录拥有展示元数据的稳定项目设置分区路径。
## [br]
## @api framework_internal
## [br]
## @layer kernel/editor
## [br]
## @return 按字典序排列的分区路径。
func get_section_paths() -> PackedStringArray:
	var section_paths: PackedStringArray = PackedStringArray()
	for section_path_value: Variant in _section_records_by_path:
		if not section_path_value is String:
			continue
		var section_path: String = section_path_value
		var _append_result: bool = section_paths.append(section_path)
	section_paths.sort()
	return section_paths


# --- 私有/辅助方法 ---

## 规范化设置名，跳过空名、重复项和缺少标签/说明的记录，再深复制保存。
## [br]
## @api private
func _register_record(record: Dictionary) -> void:
	var setting_name: String = _GF_VARIANT_ACCESS_SCRIPT.get_option_string(record, "name").strip_edges()
	if setting_name.is_empty() or _records_by_name.has(setting_name):
		return
	if not _has_complete_presentation(record):
		return
	_records_by_name[setting_name] = record.duplicate(true)


## 修剪分区路径并去除一个末尾斜线，跳过空值、重复项和不完整展示记录后深复制保存。
## [br]
## @api private
func _register_section_record(record: Dictionary) -> void:
	var section_path: String = (_GF_VARIANT_ACCESS_SCRIPT.get_option_string(record, "path").strip_edges().trim_suffix("/"))
	if section_path.is_empty() or _section_records_by_path.has(section_path):
		return
	if not _has_complete_presentation(record):
		return
	_section_records_by_path[section_path] = record.duplicate(true)


## 仅当 editor_labels 与 editor_descriptions 都是非空字典时返回 true。
## [br]
## @api private
func _has_complete_presentation(record: Dictionary) -> bool:
	var labels: Dictionary = _GF_VARIANT_ACCESS_SCRIPT.get_option_dictionary(record, "editor_labels")
	var descriptions: Dictionary = _GF_VARIANT_ACCESS_SCRIPT.get_option_dictionary(record, "editor_descriptions")
	return not labels.is_empty() and not descriptions.is_empty()


## 按当前语言候选顺序查找非空文本；精确匹配优先于语言变体匹配。
## [br]
## @api private
func _resolve_localized_text(localized_text: Dictionary, locale: String) -> String:
	var locale_candidates: PackedStringArray = _get_locale_candidates(locale)
	for candidate: String in locale_candidates:
		var exact_text: String = _find_localized_text(
			localized_text,
			candidate,
			false
		)
		if not exact_text.is_empty():
			return GFEditorText.display(exact_text, locale)
		if candidate.contains("_"):
			continue
		var language_text: String = _find_localized_text(
			localized_text,
			candidate,
			true
		)
		if not language_text.is_empty():
			return GFEditorText.display(language_text, locale)
	return ""


## 按排序后的字符串语言键查找规范化精确项，或在允许时查找 locale_ 前缀项。
## 命中后将值转为文本并修剪首尾空白。
## [br]
## @api private
func _find_localized_text(
	localized_text: Dictionary,
	locale: String,
	allow_language_variant: bool
) -> String:
	var locale_keys: PackedStringArray = PackedStringArray()
	for locale_value: Variant in localized_text:
		if not locale_value is String:
			continue
		var locale_key: String = locale_value
		var _append_result: bool = locale_keys.append(locale_key)
	locale_keys.sort()
	for locale_key: String in locale_keys:
		var normalized_key: String = _normalize_locale(locale_key)
		var matches: bool = normalized_key == locale
		if allow_language_variant:
			matches = normalized_key.begins_with(locale + "_")
		if not matches:
			continue
		return _GF_VARIANT_ACCESS_SCRIPT.to_text(localized_text[locale_key]).strip_edges()
	return ""


## 逐个处理字符串枚举键，只解析字典值中的非空本地化文本。
## [br]
## @api private
func _resolve_localized_enum_text(localized_values: Dictionary, locale: String) -> Dictionary:
	var resolved: Dictionary = {}
	for value_key: Variant in localized_values:
		if not value_key is String:
			continue
		var localized_value: Variant = localized_values[value_key]
		if not localized_value is Dictionary:
			continue
		var localized_text: Dictionary = localized_value
		var text: String = _resolve_localized_text(localized_text, locale)
		if not text.is_empty():
			resolved[value_key] = text
	return resolved


## 生成规范化 locale、可用的父语言和 en 候选，并通过辅助方法去重。
## [br]
## @api private
func _get_locale_candidates(locale: String) -> PackedStringArray:
	var candidates: PackedStringArray = PackedStringArray()
	var normalized_locale: String = _normalize_locale(locale)
	_append_unique_text(candidates, normalized_locale)
	var parent: String = normalized_locale
	while parent.contains("_"):
		parent = parent.left(parent.rfind("_"))
		_append_unique_text(candidates, parent)
	_append_unique_text(candidates, "en")
	return candidates


## 修剪语言标识两端空白，将连字符替换为下划线并转为小写。
## [br]
## @api private
func _normalize_locale(locale: String) -> String:
	return locale.strip_edges().replace("-", "_").to_lower()


## 不追加空字符串或已存在的值，否则将值追加到候选列表。
## [br]
## @api private
func _append_unique_text(values: PackedStringArray, value: String) -> void:
	if value.is_empty() or values.has(value):
		return
	var _append_result: bool = values.append(value)


## 在当前显示语言中附上稳定的设置键。
## [br]
## @api private
func _make_tooltip(
	description: String,
	setting_name: String,
	locale: String
) -> String:
	return (
		GFEditorText.text("editor.settings.tooltip", locale)
		% [description, setting_name]
	)


## 在当前显示语言中附上稳定的分区路径。
## [br]
## @api private
func _make_section_tooltip(
	description: String,
	section_path: String,
	locale: String
) -> String:
	return (
		GFEditorText.text("editor.settings.section_tooltip", locale)
		% [description, section_path]
	)


## 返回 GF 内置的四个设置分区展示记录。
## [br]
## @api private
func _get_builtin_section_records() -> Array[Dictionary]:
	return [
		{
			"path": "gf/editor",
			"editor_labels": { "en": "@gf:editor.settings.editor", },
			"editor_descriptions": { "en": "@gf:editor.settings.editor_description", },
		},
		{
			"path": "gf",
			"editor_labels": { "en": "@gf:editor.settings.gf.label", },
			"editor_descriptions": { "en": "@gf:editor.settings.gf.description", },
		},
		{
			"path": "gf/project",
			"editor_labels": { "en": "@gf:editor.settings.project.label", },
			"editor_descriptions": { "en": "@gf:editor.settings.project.description", },
		},
		{
			"path": "gf/codegen",
			"editor_labels": { "en": "@gf:editor.settings.code_generation.label", },
			"editor_descriptions": { "en": "@gf:editor.settings.code_generation.description", },
		},
		{
			"path": "gf/extensions",
			"editor_labels": { "en": "@gf:editor.common.extension", },
			"editor_descriptions": { "en": "@gf:editor.settings.extensions.description", },
		},
	]


## 返回 GF 内置项目设置的标签、说明及可选枚举展示记录。
## [br]
## @api private
func _get_builtin_records() -> Array[Dictionary]:
	return [
		{
			"name": "gf/editor/text_catalog",
			"editor_labels": { "en": "@gf:editor.settings.text_catalog", },
			"editor_descriptions": { "en": "@gf:editor.settings.text_catalog_description", },
		},
		{
			"name": _GF_PLUGIN_PROJECT_SETTINGS_SCRIPT.INSTALLERS_SETTING,
			"editor_labels": { "en": "@gf:editor.settings.startup_installers.label", },
			"editor_descriptions": { "en": "@gf:editor.settings.startup_installers.description", },
		},
		{
			"name": _GF_PLUGIN_PROJECT_SETTINGS_SCRIPT.FAIL_ON_INSTALLER_ERROR_SETTING,
			"editor_labels": { "en": "@gf:editor.settings.abort_on_installer_error.label", },
			"editor_descriptions": { "en": "@gf:editor.settings.abort_on_installer_error.description", },
		},
		{
			"name": _GF_PLUGIN_PROJECT_SETTINGS_SCRIPT.INSTALLER_TIMEOUT_SETTING,
			"editor_labels": { "en": "@gf:editor.settings.installer_timeout.label", },
			"editor_descriptions": { "en": "@gf:editor.settings.installer_timeout.description", },
		},
		{
			"name": _GF_PLUGIN_PROJECT_SETTINGS_SCRIPT.ACCESS_OUTPUT_SETTING,
			"editor_labels": { "en": "@gf:editor.settings.framework_accessor.label", },
			"editor_descriptions": { "en": "@gf:editor.settings.framework_accessor.description", },
		},
		{
			"name": _GF_PLUGIN_PROJECT_SETTINGS_SCRIPT.ACCESS_POLICIES_SETTING,
			"editor_labels": { "en": "@gf:editor.settings.access_policies.label", },
			"editor_descriptions": { "en": "@gf:editor.settings.access_policies.description", },
		},
		{
			"name": _GF_PLUGIN_PROJECT_SETTINGS_SCRIPT.PROJECT_ACCESS_OUTPUT_SETTING,
			"editor_labels": { "en": "@gf:editor.settings.project_accessor.label", },
			"editor_descriptions": { "en": "@gf:editor.settings.project_accessor.description", },
		},
		{
			"name": _GF_EXTENSION_SETTINGS_SCRIPT.ENABLED_EXTENSIONS_SETTING,
			"editor_labels": { "en": "@gf:editor.settings.enabled_extensions.label", },
			"editor_descriptions": { "en": "@gf:editor.settings.enabled_extensions.description", },
		},
		{
			"name": _GF_EXTENSION_SETTINGS_SCRIPT.EXTENSION_SELECTION_MODE_SETTING,
			"editor_labels": { "en": "@gf:editor.settings.extension_selection.label", },
			"editor_descriptions": { "en": "@gf:editor.settings.extension_selection.description", },
			"editor_enum_labels": {
				"default": { "en": "@gf:editor.settings.manifest_defaults.label", },
				"explicit": { "en": "@gf:editor.settings.explicit_selection.label", },
			},
			"editor_enum_descriptions": {
				"default": { "en": "@gf:editor.settings.manifest_defaults.description", },
				"explicit": { "en": "@gf:editor.settings.explicit_selection.description", },
			},
		},
		{
			"name": _GF_EXTENSION_SETTINGS_SCRIPT.EXPORT_FAIL_ON_DISABLED_REFERENCES_SETTING,
			"editor_labels": { "en": "@gf:editor.settings.strict_export_references.label", },
			"editor_descriptions": { "en": "@gf:editor.settings.strict_export_references.description", },
		},
		{
			"name": _GF_EXTENSION_SETTINGS_SCRIPT.AUTO_INSTALL_ENABLED_INSTALLERS_SETTING,
			"editor_labels": { "en": "@gf:editor.settings.run_extension_installers.label", },
			"editor_descriptions": { "en": "@gf:editor.settings.run_extension_installers.description", },
		},
		{
			"name": _GF_EXTENSION_SETTINGS_SCRIPT.EXTERNAL_EXTENSION_ROOTS_SETTING,
			"editor_labels": { "en": "@gf:editor.settings.extension_roots.label", },
			"editor_descriptions": { "en": "@gf:editor.settings.extension_roots.description", },
		},
		{
			"name": _GF_EXTENSION_SETTINGS_SCRIPT.EXTENSION_PRESET_PATHS_SETTING,
			"editor_labels": { "en": "@gf:editor.settings.extension_presets.label", },
			"editor_descriptions": { "en": "@gf:editor.settings.extension_presets.description", },
		},
		{
			"name": _GF_EXTENSION_SETTINGS_SCRIPT.EXPORT_EXCLUDE_DISABLED_SETTING,
			"editor_labels": { "en": "@gf:editor.settings.exclude_disabled.label", },
			"editor_descriptions": { "en": "@gf:editor.settings.exclude_disabled.description", },
		},
	]
