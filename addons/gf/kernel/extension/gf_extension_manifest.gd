## GFExtensionManifest: GF 扩展元数据描述。
##
## 用于描述 GF 扩展的稳定 ID、版本、依赖、运行时安装入口和编辑器展示元数据。
## [br]
## @api public
## [br]
## @category resource_definition
## [br]
## @since 3.17.0
## [br]
## @layer kernel/extension
class_name GFExtensionManifest
extends RefCounted


# --- 常量 ---

## 直接读取内核诊断协议，支持工作区启动时生成报告。
## [br]
## @api private
const _DIAGNOSTIC_MESSAGE_SCRIPT = preload("res://addons/gf/kernel/core/gf_diagnostic_message.gd")

## GF 扩展 manifest 文件名。
## [br]
## @api public
const FILE_NAME: String = "gf_extension.json"

## 扩展类型：GF 标准库内置能力。
## [br]
## @api public
const KIND_STANDARD: String = "standard"

## 扩展类型：GF 可选扩展。
## [br]
## @api public
const KIND_EXTENSION: String = "extension"

## 读取 manifest 字典中 Variant 字段的辅助脚本。
## [br]
## @api private
const _GF_VARIANT_ACCESS_SCRIPT = preload("res://addons/gf/kernel/core/gf_variant_access.gd")

## 规范化资源路径并判断扩展根目录边界的辅助脚本。
## [br]
## @api private
const _GF_PATH_TOOLS = preload("res://addons/gf/kernel/core/gf_path_tools.gd")

## 校验扩展 ID 的辅助脚本。
## [br]
## @api private
const _GF_EXTENSION_ID_VALIDATOR_SCRIPT = preload("res://addons/gf/kernel/extension/gf_extension_id_validator.gd")

## 读取 JSON object 文件报告的辅助脚本。
## [br]
## @api private
const _GF_EXTENSION_JSON_FILE_READER_SCRIPT = preload("res://addons/gf/kernel/extension/gf_extension_json_file_reader.gd")

## manifest 当前支持的字段名称。
## [br]
## @api private
const _SUPPORTED_FIELDS: Array[String] = [
	"dependencies",
	"description",
	"display_name",
	"editor_dock_order",
	"editor_dock_short_label",
	"enabled_by_default",
	"extension_version",
	"id",
	"installer_paths",
	"kind",
	"tags",
	"version",
]

## 已迁移到 editor/gf_tool_contribution.json 的旧 manifest 字段名称。
## [br]
## @api private
const _MOVED_TO_TOOL_CONTRIBUTION_FIELDS: Array[String] = [
	"access_generator_extension_paths",
	"editor_action_paths",
	"editor_dock_paths",
	"editor_window_paths",
	"editor_receiver_paths",
	"editor_inspector_paths",
	"editor_text_catalog_paths",
	"export_plugin_paths",
	"gltf_document_extension_paths",
	"import_plugin_paths",
]

## manifest 中禁止声明的扩展关系字段名称。
## [br]
## @api private
const _FORBIDDEN_RELATION_FIELDS: Array[String] = [
	"after",
	"before",
	"bundle",
	"bundles",
	"conflicts",
	"extension_dependencies",
	"extension_pack",
	"extension_preset",
	"integrates_with",
	"load_after",
	"load_before",
	"optional_dependencies",
	"peer_dependencies",
	"preset",
	"presets",
	"recommends",
	"soft_dependencies",
	"suggests",
]

## 按字符串类型检查的 manifest 字段名称。
## [br]
## @api private
const _STRING_FIELDS: Array[String] = [
	"description",
	"display_name",
	"editor_dock_short_label",
	"extension_version",
	"id",
	"kind",
	"version",
]

## 按字符串数组类型检查的 manifest 字段名称。
## [br]
## @api private
const _STRING_ARRAY_FIELDS: Array[String] = [
	"dependencies",
	"installer_paths",
	"tags",
]


# --- 公共变量 ---

## 稳定扩展 ID，推荐格式为反向域名或作者命名空间，例如 `author.extension_name`。
## [br]
## @api public
var id: String = ""

## 面向用户显示的扩展名。
## [br]
## @api public
var display_name: String = ""

## 扩展发行版本号。GF 内置扩展必须与当前 GF 发行版本一致。
## [br]
## @api public
var version: String = ""

## 扩展自身版本号。GF 内置扩展按扩展内公开行为变化独立递增；未声明时回退到 version。
## [br]
## @api public
var extension_version: String = ""

## 扩展类型，应为 `standard` 或 `extension`。
## [br]
## @api public
var kind: String = KIND_EXTENSION

## 扩展根目录。
## [br]
## @api public
var root_path: String = ""

## 简短说明。
## [br]
## @api public
var description: String = ""

## 依赖的扩展 ID 列表。
## [br]
## @api public
var dependencies: Array[String] = []

## 可选 GFInstaller 路径列表。需要自动装配运行时模块时使用。
## [br]
## @api public
var installer_paths: Array[String] = []

## 编辑器工作区页面排序。数值越小越靠前。
## [br]
## @api public
var editor_dock_order: int = 1000

## 编辑器工作区页面短标签。为空时使用扩展显示名。
## [br]
## @api public
var editor_dock_short_label: String = ""

## 便于工具筛选的标签。
## [br]
## @api public
var tags: Array[String] = []

## 是否在项目首次启用 GF 时进入默认扩展选择。
## [br]
## @api public
## [br]
## @since 3.17.0
var enabled_by_default: bool = false

## manifest 文件路径。
## [br]
## @api public
var source_path: String = ""


# --- 私有变量 ---

## 从源字典键名规范化得到、供后续检查未知字段使用的列表。
## [br]
## @api private
var _source_field_names: Array[String] = []

## 从源字典值类型检查收集的 schema 错误。
## [br]
## @api private
var _source_schema_errors: Array[Dictionary] = []

## 数据副本保留发布时的项目约束结果，供发现缓存和启用快照读取。
## [br]
## @api private
var _captured_project_diagnostics: Array[Dictionary] = []


# --- 公共方法 ---

## 从字典创建扩展 manifest。
## [br]
## @api public
## [br]
## @param data: manifest 字典。
## [br]
## @schema data: Dictionary decoded from gf_extension.json.
## [br]
## @param extension_root_path: 扩展根目录。
## [br]
## @param manifest_source_path: manifest 文件路径。
## [br]
## @return 扩展 manifest 实例。
static func from_dictionary(
	data: Dictionary,
	extension_root_path: String = "",
	manifest_source_path: String = ""
) -> GFExtensionManifest:
	var manifest: GFExtensionManifest = GFExtensionManifest.new()
	manifest._source_field_names = _normalize_field_name_list(data.keys())
	manifest._source_schema_errors = _get_source_schema_errors(data)
	manifest.id = _normalize_manifest_text(_GF_VARIANT_ACCESS_SCRIPT.get_option_string(data, "id"))
	manifest.display_name = _normalize_manifest_text(_GF_VARIANT_ACCESS_SCRIPT.get_option_string(data, "display_name"))
	manifest.version = _normalize_manifest_text(_GF_VARIANT_ACCESS_SCRIPT.get_option_string(data, "version"))
	manifest.extension_version = _normalize_manifest_text(
		_GF_VARIANT_ACCESS_SCRIPT.get_option_string(
			data,
			"extension_version",
			manifest.version
		)
	)
	manifest.kind = _normalize_manifest_text(
		_GF_VARIANT_ACCESS_SCRIPT.get_option_string(
			data,
			"kind",
			KIND_EXTENSION
		)
	)
	if manifest.kind.is_empty():
		manifest.kind = KIND_EXTENSION
	manifest.root_path = _GF_PATH_TOOLS.normalize_root_path(extension_root_path)
	manifest.description = _normalize_manifest_text(_GF_VARIANT_ACCESS_SCRIPT.get_option_string(data, "description"))
	manifest.dependencies = _normalize_identifier_list(_GF_VARIANT_ACCESS_SCRIPT.get_option_string_array(data, "dependencies"))
	manifest.installer_paths = _normalize_resource_path_list(_GF_VARIANT_ACCESS_SCRIPT.get_option_string_array(data, "installer_paths"))
	manifest.editor_dock_order = _GF_VARIANT_ACCESS_SCRIPT.get_option_int(
		data,
		"editor_dock_order",
		manifest.editor_dock_order
	)
	manifest.editor_dock_short_label = _normalize_manifest_text(_GF_VARIANT_ACCESS_SCRIPT.get_option_string(data, "editor_dock_short_label"))
	manifest.tags = _normalize_identifier_list(_GF_VARIANT_ACCESS_SCRIPT.get_option_string_array(data, "tags"))
	manifest.enabled_by_default = _GF_VARIANT_ACCESS_SCRIPT.get_option_bool(
		data,
		"enabled_by_default",
		manifest.kind == KIND_STANDARD
	)
	manifest.source_path = _GF_PATH_TOOLS.normalize_resource_path(manifest_source_path)
	return manifest


## 从 JSON 文件读取扩展 manifest。
## [br]
## @api public
## [br]
## @param path: `gf_extension.json` 文件路径。
## [br]
## @return 读取成功时返回 manifest；失败时返回 null。
static func from_json_file(path: String) -> GFExtensionManifest:
	var report: Dictionary = _from_json_file_object_report(path)
	if not _GF_VARIANT_ACCESS_SCRIPT.get_option_bool(
		report,
		"ok",
		false
	):
		return null
	var manifest_value: Variant = _GF_VARIANT_ACCESS_SCRIPT.get_option_value(report, "manifest")
	if manifest_value is GFExtensionManifest:
		var manifest: GFExtensionManifest = manifest_value
		return manifest
	return null


## 从 JSON 文件读取扩展 manifest 并返回诊断报告。
## [br]
## @api public
## [br]
## @since 6.0.0
## [br]
## @param path: `gf_extension.json` 文件路径。
## [br]
## @return 读取诊断，包含 ok、source_path、manifest_data 和 errors。
## [br]
## @schema return: Dictionary { ok: bool, source_path: String, manifest_data: Dictionary, errors: Array[String] }.
static func from_json_file_report(path: String) -> Dictionary:
	var report: Dictionary = _from_json_file_object_report(path)
	var manifest_value: Variant = _GF_VARIANT_ACCESS_SCRIPT.get_option_value(report, "manifest")
	var manifest_data: Dictionary = {}
	if manifest_value is GFExtensionManifest:
		var manifest: GFExtensionManifest = manifest_value
		manifest_data = manifest.to_dictionary()
	return {
		"ok": _GF_VARIANT_ACCESS_SCRIPT.get_option_bool(
			report,
			"ok",
			false
		),
		"source_path": _GF_VARIANT_ACCESS_SCRIPT.get_option_string(report, "source_path"),
		"manifest_data": manifest_data,
		"errors": _GF_VARIANT_ACCESS_SCRIPT.get_option_array(report, "errors").duplicate(true),
	}


## 判断文本是否是合法 GF 扩展 ID。
##
## 合法 ID 使用小写 dotted identifier segments，例如 `vendor.feature` 或
## `author.feature_name`。它是机器稳定 ID，不承载显示名、路径或加载顺序。
## [br]
## @api public
## [br]
## @since 6.0.0
## [br]
## @param extension_id: 要检查的扩展 ID。
## [br]
## @return 满足扩展 ID 语法时返回 true。
static func is_valid_extension_id(extension_id: String) -> bool:
	return _GF_EXTENSION_ID_VALIDATOR_SCRIPT.is_valid_extension_id(extension_id)


## 获取扩展 ID 语法错误。
## [br]
## @api public
## [br]
## @since 6.0.0
## [br]
## @param extension_id: 要检查的扩展 ID。
## [br]
## @param field_name: 报错中使用的字段名。
## [br]
## @return ID 合法时返回空字符串，否则返回错误说明。
static func get_extension_id_validation_error(extension_id: String, field_name: String = "id") -> String:
	return _GF_EXTENSION_ID_VALIDATOR_SCRIPT.get_extension_id_validation_error(extension_id, field_name)


## 转换为字典。
## [br]
## @api public
## [br]
## @return manifest 字典副本。
## [br]
## @schema return: Dictionary matching the gf_extension.json manifest shape.
func to_dictionary() -> Dictionary:
	return {
		"id": id,
		"display_name": display_name,
		"version": version,
		"extension_version": extension_version,
		"kind": kind,
		"description": description,
		"dependencies": dependencies.duplicate(),
		"installer_paths": installer_paths.duplicate(),
		"editor_dock_order": editor_dock_order,
		"editor_dock_short_label": editor_dock_short_label,
		"tags": tags.duplicate(),
		"enabled_by_default": enabled_by_default,
	}


## 创建 manifest 副本。
## [br]
## @api public
## [br]
## @since 8.0.0
## [br]
## @return 与当前 manifest 内容一致的新实例。
func duplicate_manifest() -> GFExtensionManifest:
	var manifest: GFExtensionManifest = GFExtensionManifest.new()
	manifest.id = id
	manifest.display_name = display_name
	manifest.version = version
	manifest.extension_version = extension_version
	manifest.kind = kind
	manifest.root_path = root_path
	manifest.description = description
	manifest.dependencies = dependencies.duplicate()
	manifest.installer_paths = installer_paths.duplicate()
	manifest.editor_dock_order = editor_dock_order
	manifest.editor_dock_short_label = editor_dock_short_label
	manifest.tags = tags.duplicate()
	manifest.enabled_by_default = enabled_by_default
	manifest.source_path = source_path
	manifest._source_field_names = _source_field_names.duplicate()
	manifest._source_schema_errors = _source_schema_errors.duplicate(true)
	manifest._captured_project_diagnostics = _get_project_validation_diagnostics().duplicate(true)
	return manifest


## 检查 manifest 的基础字段与项目追加的启用约束。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @return 满足规范时返回 true。
func is_valid() -> bool:
	return GFExtensionManifest.validate(self).is_empty()


## 获取基础校验和项目约束的原文，供日志展示。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @return 错误消息列表。
func get_validation_errors() -> Array[String]:
	return _DIAGNOSTIC_MESSAGE_SCRIPT.messages(GFExtensionManifest.validate(self))


## 先检查 GF 字段和来源 schema，再合并项目返回的独立诊断。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param manifest: 要检查的清单或项目子类实例。
## [br]
## @return 可用于日志和本地化展示的独立记录。
## [br]
## @schema return: Array of GFDiagnosticMessage records.
static func validate(manifest: GFExtensionManifest) -> Array[Dictionary]:
	var errors: Array[Dictionary] = manifest._source_schema_errors.duplicate(true)
	_append_unsupported_field_errors(errors, manifest._source_field_names)
	var id_error: Dictionary = _GF_EXTENSION_ID_VALIDATOR_SCRIPT.get_id_diagnostic(manifest.id)
	if not id_error.is_empty():
		errors.append(id_error)
	if manifest.display_name.strip_edges().is_empty():
		errors.append(
			_DIAGNOSTIC_MESSAGE_SCRIPT.create(
				"editor.manifest.required",
				"%s is required",
				["display_name"]
			)
		)
	if manifest.version.strip_edges().is_empty():
		errors.append(
			_DIAGNOSTIC_MESSAGE_SCRIPT.create(
				"editor.manifest.required",
				"%s is required",
				["version"]
			)
		)
	if not [KIND_STANDARD, KIND_EXTENSION].has(manifest.kind):
		errors.append(_DIAGNOSTIC_MESSAGE_SCRIPT.create("editor.manifest.kind", "kind must be standard or extension"))
	if manifest.root_path.strip_edges().is_empty():
		errors.append(
			_DIAGNOSTIC_MESSAGE_SCRIPT.create(
				"editor.manifest.required",
				"%s is required",
				["root_path"]
			)
		)
	_append_identifier_errors(
		errors,
		"dependencies",
		manifest.dependencies
	)
	_append_installer_path_errors(errors, manifest)
	for record: Dictionary in manifest._get_project_validation_diagnostics():
		if _DIAGNOSTIC_MESSAGE_SCRIPT.is_record(record):
			errors.append(record.duplicate(true))
		else:
			errors.append(_DIAGNOSTIC_MESSAGE_SCRIPT.create("editor.manifest.project_diagnostic", "Project validation returned an invalid diagnostic record."))
	return errors


# --- 可重写钩子 / 虚方法 ---

## 返回项目追加的启用约束。每条诊断都会阻止启用，返回空数组表示项目检查通过。
## [br]
## @api protected
## [br]
## @since unreleased
## [br]
## @return 供 GF 合并的项目诊断。
## [br]
## @schema return: Array of GFDiagnosticMessage records.
func _get_project_validation_diagnostics() -> Array[Dictionary]:
	return _captured_project_diagnostics


# --- 私有/辅助方法 ---

## 读取 JSON object 报告，构造 manifest 并将字段校验错误合并到读取报告中。
## [br]
## @api private
static func _from_json_file_object_report(path: String) -> Dictionary:
	var json_report: Dictionary = _GF_EXTENSION_JSON_FILE_READER_SCRIPT.read_object_report(
		path,
		{
			"empty_path_error": "manifest path is empty",
			"open_error_prefix": "could not open manifest",
			"read_error_prefix": "could not read manifest",
			"parse_error_prefix": "could not parse JSON manifest",
			"root_type_error": "manifest JSON root must be an object",
		}
	)
	var normalized_path: String = _GF_VARIANT_ACCESS_SCRIPT.get_option_string(json_report, "source_path")
	var errors: Array[String] = _GF_VARIANT_ACCESS_SCRIPT.get_option_string_array(json_report, "errors")
	if not _GF_VARIANT_ACCESS_SCRIPT.get_option_bool(
		json_report,
		"ok",
		false
	):
		return _make_json_file_report(
			false,
			normalized_path,
			null,
			errors
		)

	var parsed_dictionary: Dictionary = _GF_VARIANT_ACCESS_SCRIPT.get_option_dictionary(json_report, "data")
	var manifest: GFExtensionManifest = from_dictionary(
		parsed_dictionary,
		normalized_path.get_base_dir(),
		normalized_path
	)
	errors.append_array(_DIAGNOSTIC_MESSAGE_SCRIPT.messages(validate(manifest)))
	return _make_json_file_report(
		errors.is_empty(),
		normalized_path,
		manifest,
		errors
	)


## 去除 manifest 文本首尾空白。
## [br]
## @api private
static func _normalize_manifest_text(value: String) -> String:
	return value.strip_edges()


## 按字段清单检查源字典的字符串、字符串数组、整数和布尔值类型。
## [br]
## @api private
static func _get_source_schema_errors(data: Dictionary) -> Array[Dictionary]:
	var errors: Array[Dictionary] = []
	for field_name: String in _STRING_FIELDS:
		if not _has_dictionary_key(data, field_name):
			continue
		var raw_value: Variant = _GF_VARIANT_ACCESS_SCRIPT.get_option_value(data, field_name)
		if not (raw_value is String or raw_value is StringName):
			errors.append(
				_DIAGNOSTIC_MESSAGE_SCRIPT.create(
					"editor.manifest.string",
					"manifest %s must be a string",
					[field_name]
				)
			)
	for field_name: String in _STRING_ARRAY_FIELDS:
		if not _has_dictionary_key(data, field_name):
			continue
		var raw_value: Variant = _GF_VARIANT_ACCESS_SCRIPT.get_option_value(data, field_name)
		if not (raw_value is Array or raw_value is PackedStringArray):
			errors.append(
				_DIAGNOSTIC_MESSAGE_SCRIPT.create(
					"editor.manifest.strings",
					"manifest %s must be an array of strings",
					[field_name]
				)
			)
			continue
		if raw_value is Array:
			var raw_values: Array = raw_value
			if raw_values.any(
				func(item: Variant) -> bool:
					return not (item is String or item is StringName)
			):
				errors.append(
					_DIAGNOSTIC_MESSAGE_SCRIPT.create(
						"editor.manifest.only_strings",
						"manifest %s must contain only strings",
						[field_name]
					)
				)
	if _has_dictionary_key(data, "editor_dock_order"):
		var raw_order: Variant = _GF_VARIANT_ACCESS_SCRIPT.get_option_value(data, "editor_dock_order")
		if not _is_integer_value(raw_order):
			errors.append(_DIAGNOSTIC_MESSAGE_SCRIPT.create("editor.manifest.integer", "manifest editor_dock_order must be an integer"))
	if _has_dictionary_key(data, "enabled_by_default"):
		var raw_enabled: Variant = _GF_VARIANT_ACCESS_SCRIPT.get_option_value(data, "enabled_by_default")
		if not raw_enabled is bool:
			errors.append(_DIAGNOSTIC_MESSAGE_SCRIPT.create("editor.manifest.boolean", "manifest enabled_by_default must be a boolean"))
	return errors


## 检查字典中是否存在给定 String 或其 StringName 形式的键。
## [br]
## @api private
static func _has_dictionary_key(data: Dictionary, key: String) -> bool:
	return data.has(key) or data.has(StringName(key))


## 接受 int，或有限且等于其 floor 值的 float。
## [br]
## @api private
static func _is_integer_value(value: Variant) -> bool:
	if value is int:
		return true
	if value is float:
		var numeric_value: float = value
		return is_finite(numeric_value) and numeric_value == floor(numeric_value)
	return false


## 保留源字典键的原始拼写供白名单校验；空键和带空白的键也必须保留为错误证据。
## [br]
## @api private
static func _normalize_field_name_list(values: Array) -> Array[String]:
	var result: Array[String] = []
	for value: Variant in values:
		var field_name: String = _GF_VARIANT_ACCESS_SCRIPT.to_text(value)
		if result.has(field_name):
			continue
		result.append(field_name)
	return result


## 去除标识符首尾空白、空项和重复项，同时保留首次出现顺序。
## [br]
## @api private
static func _normalize_identifier_list(values: Array[String]) -> Array[String]:
	var result: Array[String] = []
	for value: String in values:
		var normalized_value: String = value.strip_edges()
		if normalized_value.is_empty() or result.has(normalized_value):
			continue
		result.append(normalized_value)
	return result


## 逐项规范化资源路径，并保留数组顺序与重复项。
## [br]
## @api private
static func _normalize_resource_path_list(values: Array[String]) -> Array[String]:
	var result: Array[String] = []
	for value: String in values:
		result.append(_GF_PATH_TOOLS.normalize_resource_path(value))
	return result


## 按字段列表将已迁移、禁止关系和其他未知字段分别追加为错误。
## [br]
## @api private
static func _append_unsupported_field_errors(errors: Array[Dictionary], field_names: Array[String]) -> void:
	for field_name: String in field_names:
		if _MOVED_TO_TOOL_CONTRIBUTION_FIELDS.has(field_name):
			errors.append(
				_DIAGNOSTIC_MESSAGE_SCRIPT.create(
					"editor.manifest.moved",
					"manifest field moved to editor/gf_tool_contribution.json: %s",
					[field_name]
				)
			)
		elif _FORBIDDEN_RELATION_FIELDS.has(field_name):
			errors.append(
				_DIAGNOSTIC_MESSAGE_SCRIPT.create(
					"editor.manifest.relation",
					"unsupported manifest relation field: %s",
					[field_name]
				)
			)
		elif not _SUPPORTED_FIELDS.has(field_name):
			errors.append(
				_DIAGNOSTIC_MESSAGE_SCRIPT.create(
					"editor.manifest.field",
					"unsupported manifest field: %s",
					[field_name]
				)
			)


## 组装 JSON 文件报告，并复制传入的 errors 数组。
## [br]
## @api private
static func _make_json_file_report(
	ok: bool,
	report_source_path: String,
	manifest: GFExtensionManifest,
	errors: Array[String]
) -> Dictionary:
	return {
		"ok": ok,
		"source_path": report_source_path,
		"manifest": manifest,
		"errors": errors.duplicate(),
	}


## 检查资源路径的非空、res:// 前缀、扩展根边界、gd 后缀及来源文件下的脚本存在性。
## [br]
## @api private
static func _append_installer_path_errors(errors: Array[Dictionary], manifest: GFExtensionManifest) -> void:
	const PROPERTY_NAME: String = "installer_paths"
	for path: String in manifest.installer_paths:
		var normalized_path: String = _GF_PATH_TOOLS.normalize_resource_path(path)
		if normalized_path.is_empty():
			errors.append(
				_DIAGNOSTIC_MESSAGE_SCRIPT.create(
					"editor.manifest.empty_path",
					"%s contains empty path",
					[PROPERTY_NAME]
				)
			)
			continue
		if not normalized_path.begins_with("res://"):
			errors.append(
				_DIAGNOSTIC_MESSAGE_SCRIPT.create(
					"editor.manifest.resource_path",
					"%s path must be res://: %s",
					[PROPERTY_NAME, normalized_path]
				)
			)
			continue
		if not _GF_PATH_TOOLS.is_path_under_root(
			normalized_path,
			manifest.root_path,
			true,
			true
		):
			errors.append(
				_DIAGNOSTIC_MESSAGE_SCRIPT.create(
					"editor.manifest.under_root",
					"%s path must stay under root_path: %s",
					[PROPERTY_NAME, normalized_path]
				)
			)
			continue
		if normalized_path.get_extension().to_lower() != "gd":
			errors.append(
				_DIAGNOSTIC_MESSAGE_SCRIPT.create(
					"editor.manifest.script",
					"%s path must point to a GDScript resource: %s",
					[PROPERTY_NAME, normalized_path]
				)
			)
			continue
		if not manifest.source_path.is_empty() and not ResourceLoader.exists(normalized_path, "Script"):
			errors.append(
				_DIAGNOSTIC_MESSAGE_SCRIPT.create(
					"editor.manifest.existing_script",
					"%s path must point to an existing script resource: %s",
					[PROPERTY_NAME, normalized_path]
				)
			)


## 校验每个标识符并将非空错误消息追加到 errors。
## [br]
## @api private
static func _append_identifier_errors(
	errors: Array[Dictionary],
	property_name: String,
	values: Array[String]
) -> void:
	for value: String in values:
		var id_error: Dictionary = _GF_EXTENSION_ID_VALIDATOR_SCRIPT.get_id_diagnostic(value, property_name)
		if not id_error.is_empty():
			errors.append(id_error)
