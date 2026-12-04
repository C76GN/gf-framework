@tool

# GF Network 扩展编辑器菜单动作。
extends RefCounted


# --- 常量 ---

## 编辑器菜单中生成网络契约访问器的动作标识。
## [br]
## @api private
## [br]
const _MENU_ACTION_GENERATE_CONTRACTS: StringName = &"generate_network_contracts"

## 编辑器菜单中审计网络契约的动作标识。
## [br]
## @api private
## [br]
const _MENU_ACTION_AUDIT_CONTRACTS: StringName = &"audit_network_contracts"

## 保存网络契约资源路径列表的项目设置键。
## [br]
## @api private
## [br]
const _SETTING_CONTRACT_PATHS: String = "gf/network/contract_paths"

## 保存网络契约生成输出目录的项目设置键。
## [br]
## @api private
## [br]
const _SETTING_CONTRACT_OUTPUT_DIR: String = "gf/network/contract_output_dir"

## 解析框架生成产物路径规则的脚本资源。
## [br]
## @api private
## [br]
const _GF_PROJECT_ARTIFACT_PATHS_SCRIPT = preload("res://addons/gf/kernel/core/gf_project_artifact_paths.gd")

## 网络契约访问器生成的默认输出目录。
## [br]
## @api private
## [br]
const _DEFAULT_OUTPUT_DIR: String = _GF_PROJECT_ARTIFACT_PATHS_SCRIPT.NETWORK_OUTPUT_ROOT

## 诊断对话框使用的最小和弹出尺寸。
## [br]
## @api private
## [br]
const _DIAGNOSTIC_DIALOG_MIN_SIZE: Vector2 = Vector2(720.0, 460.0)

## 生成资源路径设置提示的脚本资源。
## [br]
## @api private
## [br]
const _GF_RESOURCE_PATH_HINT_SCRIPT = preload("res://addons/gf/kernel/editor/gf_resource_path_hint.gd")

## 生成网络契约访问器的生成器脚本资源。
## [br]
## @api private
## [br]
const _GF_NETWORK_CONTRACT_GENERATOR_SCRIPT = preload("res://addons/gf/extensions/network/editor/gf_network_contract_generator.gd")

## 执行网络契约审计的审计器脚本资源。
## [br]
## @api private
## [br]
const _GF_NETWORK_CONTRACT_AUDIT_SCRIPT = preload("res://addons/gf/extensions/network/editor/gf_network_contract_audit.gd")


# --- 私有变量 ---

## 当前复用的编辑器诊断对话框。
## [br]
## @api private
## [br]
var _diagnostic_dialog: AcceptDialog = null

## 显示诊断结果的只读文本控件。
## [br]
## @api private
## [br]
var _diagnostic_output: TextEdit = null


# --- 框架内部方法 ---

## 获取 Network 编辑器工具拥有的项目设置声明。
## [br]
## @api framework_internal
## [br]
## @return 项目设置注册与多语言展示记录。
## [br]
## @schema return: Array[Dictionary]，每项包含 name、default_value、type、编辑器 hint 与展示映射。
func get_project_setting_records() -> Array[Dictionary]:
	return [
		{
			"owner_package_id": "gf.tool.network.editor",
			"source_id": "network.project_setting.contract_paths",
			"name": _SETTING_CONTRACT_PATHS,
			"default_value": PackedStringArray(),
			"type": TYPE_PACKED_STRING_ARRAY,
			"hint": _GF_RESOURCE_PATH_HINT_SCRIPT.RESOURCE_PATH_ARRAY,
			"hint_string": "GFNetworkContract",
			"basic": true,
			"editor_labels": { "en": "@gf:network.network_contract_paths", },
			"editor_descriptions": { "en": "@gf:network.settings.contracts.description", },
		},
		{
			"owner_package_id": "gf.tool.network.editor",
			"source_id": "network.project_setting.contract_output_dir",
			"name": _SETTING_CONTRACT_OUTPUT_DIR,
			"default_value": _DEFAULT_OUTPUT_DIR,
			"type": TYPE_STRING,
			"hint": PROPERTY_HINT_DIR,
			"basic": true,
			"editor_labels": { "en": "@gf:network.contract_output_directory", },
			"editor_descriptions": { "en": "@gf:network.project_directory_where_generated_network_contract_accessor", },
		},
	]


## 获取 Network 编辑器工具拥有的项目设置分区声明。
## [br]
## @api framework_internal
## [br]
## @return 项目设置分区的多语言展示记录。
## [br]
## @schema return: Array[Dictionary]，每项包含 path、editor_labels 与 editor_descriptions。
func get_project_setting_section_records() -> Array[Dictionary]:
	return [
		{
			"owner_package_id": "gf.tool.network.editor",
			"source_id": "network.project_setting_section.network",
			"path": "gf/network",
			"editor_labels": { "en": "@gf:network.network", },
			"editor_descriptions": { "en": "@gf:network.editor_tooling_for_gf_network_contracts_and_generated", },
		},
	]


## 获取 Network 扩展贡献的 GF 工具菜单项。
## [br]
## @api framework_internal
## [br]
## @return 菜单项记录列表。
## [br]
## @schema return: Array[Dictionary]，每个值包含 id、label、section。
func get_menu_entries() -> Array[Dictionary]:
	return [
		{
			"id": _MENU_ACTION_GENERATE_CONTRACTS,
			"label": "@gf:network.generate_network_contract_accessors",
			"section": "@gf:network.code_generation",
		},
		{
			"id": _MENU_ACTION_AUDIT_CONTRACTS,
			"label": "@gf:network.audit_network_contracts",
			"section": "@gf:editor.common.diagnostics",
		},
	]


## 执行 Network 扩展菜单动作。
## [br]
## @api framework_internal
## [br]
## @param action_id: 菜单动作 ID。
func handle_menu_action(action_id: StringName) -> void:
	match action_id:
		_MENU_ACTION_GENERATE_CONTRACTS:
			_generate_contract_accessors()
		_MENU_ACTION_AUDIT_CONTRACTS:
			_audit_contracts()


## 清理菜单动作持有的 UI。
## [br]
## @api framework_internal
func cleanup() -> void:
	_cleanup_diagnostic_dialog()


# --- 私有/辅助方法 ---

## 读取项目契约路径和输出目录，生成访问器并汇总产物与问题到诊断窗口。
## [br]
## @api private
## [br]
func _generate_contract_accessors() -> void:
	var contract_paths: PackedStringArray = _read_contract_paths()
	if contract_paths.is_empty():
		_show_diagnostic_dialog(
			GFEditorText.text("network.gf_network_contracts"),
			GFEditorText.text("network.no_contract_resources_are_configured_add_paths_to") % _SETTING_CONTRACT_PATHS
		)
		return

	var output_dir: String = (GFVariantData.to_text(ProjectSettings.get_setting(_SETTING_CONTRACT_OUTPUT_DIR, _DEFAULT_OUTPUT_DIR)).strip_edges())
	if output_dir.is_empty():
		output_dir = _DEFAULT_OUTPUT_DIR

	var generator: GFNetworkContractGenerator = _GF_NETWORK_CONTRACT_GENERATOR_SCRIPT.new()
	var report: Dictionary = generator.generate_many(contract_paths, output_dir)
	_show_diagnostic_dialog(
		GFEditorText.text("network.gf_network_contracts"),
		_format_generation_report(report, output_dir)
	)


## 展示生成来源、字段问题和每项实际写入事实，保留提交后失败的区别。
## [br]
## @api private
func _format_generation_report(report: Dictionary, output_dir: String) -> String:
	var artifact_summary: Dictionary = GFVariantData.get_option_dictionary(report, "artifact_summary")
	var lines: PackedStringArray = PackedStringArray()
	var _append_result_88: Variant = lines.append(GFEditorText.text("network.output") % output_dir)
	var _append_result_89: Variant = lines.append(GFEditorText.text("network.written") % GFVariantData.get_option_int(artifact_summary, "written_count"))
	var _append_result_90: Variant = lines.append(GFEditorText.text("network.skipped") % GFVariantData.get_option_int(artifact_summary, "skipped_count"))
	var _append_result_91: Variant = lines.append(GFEditorText.text("network.failed") % GFVariantData.get_option_int(artifact_summary, "failed_count"))
	var _append_result_92: Variant = lines.append("")
	for item_variant: Variant in GFVariantData.get_option_array(report, "generated"):
		if not (item_variant is Dictionary):
			continue
		var item: Dictionary = GFVariantData.as_dictionary(item_variant)
		var _append_result_98: Variant = lines.append(
			GFEditorText.text("network.written_changed")
			% [
				GFVariantData.get_option_string(item, "contract_path"),
				GFVariantData.get_option_string(item, "output_path"),
				GFVariantData.get_option_string(item, "status"),
				GFVariantData.get_option_string(item, "error_name"),
				str(GFVariantData.get_option_bool(item, "written")),
				str(GFVariantData.get_option_bool(item, "changed")),
			]
		)
	for issue_variant: Variant in GFVariantData.get_option_array(report, "issues"):
		if not (issue_variant is Dictionary):
			continue
		var issue: Dictionary = GFVariantData.as_dictionary(issue_variant)
		var resource_path: String = GFVariantData.get_option_string(issue, "resource_path")
		var location: String = GFVariantData.get_option_string(issue, "path")
		if not resource_path.is_empty() and resource_path != location:
			location = resource_path if location.is_empty() else (
				"%s :: %s"
				% [resource_path, location]
			)
		var _append_result_108: Variant = lines.append(
			"! %s %s: %s"
			% [
				GFVariantData.get_option_string(issue, "kind"),
				location,
				GFEditorText.report(
					"network",
					GFVariantData.get_option_string(issue, "message")
				),
			]
		)
	var next_action: String = GFEditorText.report(
		"network",
		GFVariantData.get_option_string(report, "next_action")
	)
	if not next_action.is_empty():
		var _action_appended: bool = lines.append(GFEditorText.text("network.next") % next_action)
	return "\n".join(lines)


## 审计项目设置的契约路径并将审计结果显示在诊断窗口。
## [br]
## @api private
## [br]
func _audit_contracts() -> void:
	var contract_paths: PackedStringArray = _read_contract_paths()
	if contract_paths.is_empty():
		_show_diagnostic_dialog(
			GFEditorText.text("network.gf_network_contract_audit"),
			GFEditorText.text("network.no_contract_resources_are_configured_add_paths_to") % _SETTING_CONTRACT_PATHS
		)
		return

	var auditor: GFNetworkContractAudit = _GF_NETWORK_CONTRACT_AUDIT_SCRIPT.new()
	var report: Dictionary = auditor.audit_paths(contract_paths)
	var lines: PackedStringArray = PackedStringArray()
	var _append_summary_result: Variant = lines.append(GFEditorText.text("network.ok") % str(GFVariantData.get_option_bool(report, "ok")))
	var _append_count_result: Variant = lines.append(GFEditorText.text("network.issues") % GFVariantData.get_option_int(report, "issue_count"))
	var _append_contract_count_result: Variant = lines.append(GFEditorText.text("network.contracts") % GFVariantData.get_option_int(report, "contract_count"))
	var _append_blank_result: Variant = lines.append("")
	for issue_variant: Variant in GFVariantData.get_option_array(report, "issues"):
		if not (issue_variant is Dictionary):
			continue
		var issue: Dictionary = GFVariantData.as_dictionary(issue_variant)
		var resource_path: String = GFVariantData.get_option_string(issue, "resource_path")
		var issue_path: String = GFVariantData.get_option_string(issue, "path")
		var location: String = issue_path
		if not resource_path.is_empty():
			location = (
				resource_path
				if issue_path.is_empty() or issue_path == resource_path
				else "%s :: %s"
				% [resource_path, issue_path]
			)
		var _append_issue_result: Variant = lines.append(
			"! %s %s: %s"
			% [
				GFVariantData.get_option_string(issue, "kind"),
				location,
				GFEditorText.report(
					"network",
					GFVariantData.get_option_string(issue, "message")
				),
			]
		)
	_show_diagnostic_dialog(
		GFEditorText.text("network.gf_network_contract_audit"),
		"\n".join(lines)
	)


## 读取项目设置并将数组、PackedStringArray 或逗号分隔字符串规范为唯一路径列表。
## [br]
## @api private
## [br]
func _read_contract_paths() -> PackedStringArray:
	var value: Variant = ProjectSettings.get_setting(
		_SETTING_CONTRACT_PATHS,
		PackedStringArray()
	)
	var result: PackedStringArray = PackedStringArray()
	if value is PackedStringArray:
		for path: String in value:
			_append_contract_path(result, path)
	elif value is Array:
		for path_variant: Variant in value:
			_append_contract_path(
				result,
				GFVariantData.to_text(path_variant)
			)
	elif value is String:
		for path: String in GFVariantData.to_text(value).split(",", false):
			_append_contract_path(result, path)
	return result


## 去除路径首尾空白并将非空且不重复的路径加入列表。
## [br]
## @api private
## [br]
func _append_contract_path(result: PackedStringArray, path: String) -> void:
	var normalized_path: String = path.strip_edges()
	if normalized_path.is_empty() or result.has(normalized_path):
		return
	var _append_result_131: Variant = result.append(normalized_path)


## 创建或复用只读诊断对话框，更新标题和文本后居中弹出。
## [br]
## @api private
## [br]
func _show_diagnostic_dialog(title: String, text: String) -> void:
	if not is_instance_valid(_diagnostic_dialog):
		_diagnostic_dialog = AcceptDialog.new()
		var dialog_min_size: Vector2i = Vector2i(
			int(_DIAGNOSTIC_DIALOG_MIN_SIZE.x),
			int(_DIAGNOSTIC_DIALOG_MIN_SIZE.y)
		)
		_diagnostic_dialog.min_size = dialog_min_size
		_diagnostic_output = TextEdit.new()
		_diagnostic_output.editable = false
		_diagnostic_output.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_diagnostic_output.size_flags_vertical = Control.SIZE_EXPAND_FILL
		_diagnostic_dialog.add_child(_diagnostic_output)
		EditorInterface.get_base_control().add_child(_diagnostic_dialog)

	_diagnostic_dialog.title = title
	if is_instance_valid(_diagnostic_output):
		_diagnostic_output.text = text
	_diagnostic_dialog.popup_centered(
		Vector2i(
			int(_DIAGNOSTIC_DIALOG_MIN_SIZE.x),
			int(_DIAGNOSTIC_DIALOG_MIN_SIZE.y)
		)
	)


## 释放诊断对话框并清空对话框与文本控件引用。
## [br]
## @api private
## [br]
func _cleanup_diagnostic_dialog() -> void:
	if is_instance_valid(_diagnostic_dialog):
		_diagnostic_dialog.queue_free()
	_diagnostic_dialog = null
	_diagnostic_output = null
