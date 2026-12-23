@tool

# 只从本工具和已安装的 GF 内核复制基础文件，不读取项目业务目录。
extends RefCounted


# --- 常量 ---

## 角色到目录的固定映射。
## [br]
## @api framework_internal
## [br]
## @schema ROLES: Dictionary，键为角色名 String，值为模块内目录 String。
const ROLES: Dictionary = {
	"model": "models",
	"system": "systems",
	"command": "commands",
}

## GF 的安装根。
## [br]
## @api private
const _GF: String = "addons/gf"

## 固定的编辑器插件入口。发行清单与启动核验使用同一相对路径。
## [br]
## @api private
const _PLUGIN_ENTRY: String = "plugin.gd"

## 随包发行的相对路径。每份脚本同时携带其 UID，不从安装目录发现额外文件。
## [br]
## @api private
const _RELEASE: PackedStringArray = [
	"plugin.cfg",
	_PLUGIN_ENTRY,
	"LICENSE.md",
	"icon.png",
	"editor_text_catalogs.json",
	"editor_extension_text.json",
	"gf_builtin_tool_contributions.json",
	"kernel/base/gf_clock.gd",
	"kernel/base/gf_command.gd",
	"kernel/base/gf_config.gd",
	"kernel/base/gf_controller.gd",
	"kernel/base/gf_dependency_scope_support.gd",
	"kernel/base/gf_model.gd",
	"kernel/base/gf_payload.gd",
	"kernel/base/gf_query.gd",
	"kernel/base/gf_rule.gd",
	"kernel/base/gf_system.gd",
	"kernel/base/gf_time_provider.gd",
	"kernel/base/gf_utility.gd",
	"kernel/core/gf.gd",
	"kernel/core/gf_architecture.gd",
	"kernel/core/gf_architecture_dependency_diagnostics.gd",
	"kernel/core/gf_architecture_lifecycle_plan.gd",
	"kernel/core/gf_architecture_shutdown_result.gd",
	"kernel/core/gf_architecture_snapshot_coordinator.gd",
	"kernel/core/gf_architecture_tick_record.gd",
	"kernel/core/gf_architecture_tick_scheduler.gd",
	"kernel/core/gf_artifact_write_transaction.gd",
	"kernel/core/gf_async_call.gd",
	"kernel/core/gf_async_completion.gd",
	"kernel/core/gf_async_scope.gd",
	"kernel/core/gf_autoload.gd",
	"kernel/core/gf_bind_builder.gd",
	"kernel/core/gf_bindable_property.gd",
	"kernel/core/gf_binder.gd",
	"kernel/core/gf_binding.gd",
	"kernel/core/gf_binding_lifetimes.gd",
	"kernel/core/gf_binding_plan.gd",
	"kernel/core/gf_binding_plan_result.gd",
	"kernel/core/gf_cancellation_source.gd",
	"kernel/core/gf_cancellation_token.gd",
	"kernel/core/gf_cancellation_view.gd",
	"kernel/core/gf_computed_property.gd",
	"kernel/core/gf_context_close_result.gd",
	"kernel/core/gf_data_value_capture.gd",
	"kernel/core/gf_dependency_graph_tools.gd",
	"kernel/core/gf_diagnostic_message.gd",
	"kernel/core/gf_event_listener.gd",
	"kernel/core/gf_file_commit.gd",
	"kernel/core/gf_file_operations.gd",
	"kernel/core/gf_file_version.gd",
	"kernel/core/gf_installer.gd",
	"kernel/core/gf_instance_guard.gd",
	"kernel/core/gf_json_document_reader.gd",
	"kernel/core/gf_json_source_parser.gd",
	"kernel/core/gf_kernel_runtime.gd",
	"kernel/core/gf_lifetime_subscription.gd",
	"kernel/core/gf_node_context.gd",
	"kernel/core/gf_object_property_tools.gd",
	"kernel/core/gf_path_tools.gd",
	"kernel/core/gf_project_artifact_paths.gd",
	"kernel/core/gf_project_reference_scanner.gd",
	"kernel/core/gf_project_settings_tools.gd",
	"kernel/core/gf_reactive_effect.gd",
	"kernel/core/gf_read_only_bindable_property.gd",
	"kernel/core/gf_report_delivery_grant.gd",
	"kernel/core/gf_report_schema_projection.gd",
	"kernel/core/gf_report_value_codec.gd",
	"kernel/core/gf_resource_text_reader.gd",
	"kernel/core/gf_script_type_inspector.gd",
	"kernel/core/gf_signal_subscription_token.gd",
	"kernel/core/gf_subscription_token.gd",
	"kernel/core/gf_type_event_system.gd",
	"kernel/core/gf_utf8.gd",
	"kernel/core/gf_variant_access.gd",
	"kernel/core/gf_weak_method_invocation.gd",
	"kernel/core/project_artifact_policy.json",
	"kernel/editor/editor_text.json",
	"kernel/editor/extension/gf_extension_export_plugin.gd",
	"kernel/editor/extension/gf_extension_manager_dock.gd",
	"kernel/editor/gf_access_generator.gd",
	"kernel/editor/gf_bake_dependency_report.gd",
	"kernel/editor/gf_editor_action_definition.gd",
	"kernel/editor/gf_editor_background_request_task.gd",
	"kernel/editor/gf_editor_command.gd",
	"kernel/editor/gf_editor_command_registry.gd",
	"kernel/editor/gf_editor_command_session.gd",
	"kernel/editor/gf_editor_contribution_catalog.gd",
	"kernel/editor/gf_editor_contribution_registry.gd",
	"kernel/editor/gf_editor_flags_menu.gd",
	"kernel/editor/gf_editor_multi_property_field.gd",
	"kernel/editor/gf_editor_operation_plan.gd",
	"kernel/editor/gf_editor_pick_operation.gd",
	"kernel/editor/gf_editor_property_batch_command.gd",
	"kernel/editor/gf_editor_property_plain_tooltip.gd",
	"kernel/editor/gf_editor_scene_metadata_patch.gd",
	"kernel/editor/gf_editor_text.gd",
	"kernel/editor/gf_editor_tool.gd",
	"kernel/editor/gf_editor_tool_context.gd",
	"kernel/editor/gf_editor_tool_option.gd",
	"kernel/editor/gf_editor_tool_option_schema.gd",
	"kernel/editor/gf_editor_type_index.gd",
	"kernel/editor/gf_editor_value_field.gd",
	"kernel/editor/gf_editor_workspace_dock.gd",
	"kernel/editor/gf_editor_workspace_ui.gd",
	"kernel/editor/gf_editor_workspace_window.gd",
	"kernel/editor/gf_generated_artifact_report.gd",
	"kernel/editor/gf_plugin_action_dependencies.gd",
	"kernel/editor/gf_plugin_actions.gd",
	"kernel/editor/gf_plugin_apply_report.gd",
	"kernel/editor/gf_plugin_autoload.gd",
	"kernel/editor/gf_plugin_debugger_tools.gd",
	"kernel/editor/gf_plugin_dock_tools.gd",
	"kernel/editor/gf_plugin_gltf_document_tools.gd",
	"kernel/editor/gf_plugin_import_tools.gd",
	"kernel/editor/gf_plugin_inspector_tools.gd",
	"kernel/editor/gf_plugin_menu.gd",
	"kernel/editor/gf_plugin_preview_tools.gd",
	"kernel/editor/gf_plugin_project_settings.gd",
	"kernel/editor/gf_plugin_refresh_state.gd",
	"kernel/editor/gf_project_setting_presentation_catalog.gd",
	"kernel/editor/gf_project_settings_inspector_plugin.gd",
	"kernel/editor/gf_project_settings_section_presenter.gd",
	"kernel/editor/gf_resource_column_paste.gd",
	"kernel/editor/gf_resource_path_array_editor_property.gd",
	"kernel/editor/gf_resource_path_editor_property.gd",
	"kernel/editor/gf_resource_path_hint.gd",
	"kernel/editor/gf_resource_path_inspector_plugin.gd",
	"kernel/editor/gf_resource_path_picker_control.gd",
	"kernel/editor/gf_resource_preview_generator.gd",
	"kernel/editor/gf_resource_preview_source_registry.gd",
	"kernel/editor/gf_resource_table_editor.gd",
	"kernel/editor/gf_scene_signal_audit.gd",
	"kernel/editor/gf_script_patch_utility.gd",
	"kernel/editor/gf_source_builder.gd",
	"kernel/editor/gf_template_generation_manifest.gd",
	"kernel/editor/gf_thumbnail_preview_copy.gd",
	"kernel/editor/gf_thumbnail_render_request.gd",
	"kernel/editor/gf_thumbnail_render_task.gd",
	"kernel/editor/gf_thumbnail_renderer.gd",
	"kernel/editor/state/gf_editor_preferences.gd",
	"kernel/editor/workspace/gf_binary_resource_script.gd",
	"kernel/editor/workspace/gf_gdscript_resource_hierarchy.gd",
	"kernel/editor/workspace/gf_resource_script_identity.gd",
	"kernel/editor/workspace/gf_tool_context_menu.gd",
	"kernel/editor/workspace/gf_tool_entry_points.gd",
	"kernel/editor/workspace/gf_workspace_home.gd",
	"kernel/editor/workspace/gf_workspace_route_command.gd",
	"kernel/editor/workspace/gf_workspace_task_host.gd",
	"kernel/extension/gf_extension_catalog.gd",
	"kernel/extension/gf_extension_id_validator.gd",
	"kernel/extension/gf_extension_json_file_reader.gd",
	"kernel/extension/gf_extension_manifest.gd",
	"kernel/extension/gf_extension_manifest_discovery.gd",
	"kernel/extension/gf_extension_preset.gd",
	"kernel/extension/gf_extension_preset_discovery.gd",
	"kernel/extension/gf_extension_selection_discovery.gd",
	"kernel/extension/gf_extension_settings.gd",
	"kernel/extension/gf_extension_tool_contribution.gd",
	"kernel/extension/gf_extension_usage_audit.gd",
	"kernel/extension/gf_workspace_contribution_records.gd",
	"tools/project_bootstrap/editor/editor_text.json",
	"tools/project_bootstrap/editor/gf_editor_contributions.json",
	"tools/project_bootstrap/editor/gf_project_bootstrap_dock.gd",
	"tools/project_bootstrap/editor/gf_project_creation_job.gd",
	"tools/project_bootstrap/gf_project_bootstrap_generator.gd",
	"tools/project_bootstrap/gf_project_bootstrap_templates.gd",
	"tools/project_bootstrap/gf_scaffold_publisher.gd",
]

## 仅支持随本版本发布的模板，允许检出时的 CRLF 换行差异。
## [br]
## @api private
## [br]
## @schema _TEMPLATE_DIGESTS: Dictionary，键是模板名 String，值是 LF 文本的 SHA-256 十六进制 String。
const _TEMPLATE_DIGESTS: Dictionary = {
	"command.gd": "6bd26b32d61b252d7b85668b3f020575e672902b858c4ebcbe1eeee5d3eb986d",
	"empty.gd": "f9e64b11c8f8625744832d13db9d919a324932f8b03af14692a2b06c690eadf0",
	"empty.tscn": "1e7ea75a7f03303c6101ce1f173a9fb66cacf207d8888e2575317571d7f3df61",
	"entry.gd": "e91b8f7208accbfc1f669678f0615fdf14e38e8685a31132d30df57ac22322f7",
	"main.gd": "6aab9e2b533535720e9b8e455629d88b37eb6a07f02793b8daacc92c317e0c85",
	"main.tscn": "e100d91b7c9edd8804d06b3ef84e172d78975a1a8399573902eeaddf4aa7ca04",
	"model.gd": "042eca2a28dc8447e3c1515d69c9783a09ea3166cd7741e8364e7108710a9b17",
	"project.godot": "fc0670ce7936076ea70bfc4e14430c9fd1686b05460cf40b10ba16d23272711a",
	"README.md": "8d1a82ae939843b11bd802a5f692fe561c793cc178af657d87e468d539648ec5",
	"system.gd": "7a432319dc95bc27f0a8b0de16869977954d910bf790de113cde8018fc50202a",
}

## 模板在工程内的相对位置。
## [br]
## @api private
const _DIRECTORY: String = "addons/gf/tools/project_bootstrap/templates"


# --- 框架内部方法 ---

## 读取本次所需的发行文件。独立工程保留缺失位置，交给 startup_issue 在发布前统一诊断。
## [br]
## @api framework_internal
## [br]
## @param kind: project、module 或一种脚本角色。
## [br]
## @param name: 模块或功能的本地名称。
## [br]
## @param starter: 新工程的启动模板，counter 或 empty。
## [br]
## @return 以创建目录为基准的文件内容。
## [br]
## @schema return: Dictionary，键是相对路径 String，值是 PackedByteArray，工程输入中空内容表示缺失，角色或模块模板不完整时返回空字典。
static func files(
	kind: String,
	name: String,
	starter: String = "counter"
) -> Dictionary:
	var result: Dictionary = {}
	var templates: Dictionary = {}
	if kind == "project":
		if starter not in ["counter", "empty"]:
			return {}
		var main: String = "main" if starter == "counter" else "empty"
		for file: String in _RELEASE:
			var path: String = _GF.path_join(file)
			result[path] = _read_source(path)
			if file.ends_with(".gd"):
				result[path + ".uid"] = _read_source(path + ".uid")
		for file: String in _TEMPLATE_DIGESTS:
			var path: String = _DIRECTORY.path_join(file + ".txt")
			result[path] = _read_template(file)
		templates = {
			"app/main.gd": main + ".gd",
			"app/main.tscn": main + ".tscn",
			"README.md": "README.md",
			"project.godot": "project.godot",
		}
		result["modules/.gitkeep"] = PackedByteArray()
		result["shared/.gitkeep"] = PackedByteArray()
	elif kind == "module":
		templates[name.path_join("entry.gd")] = "entry.gd"
		for folder: String in ROLES.values():
			result[name.path_join(folder).path_join(".gitkeep")] = PackedByteArray()
	elif ROLES.has(kind):
		var script_path: String = str(ROLES[kind]).path_join(name + "_" + kind + ".gd")
		templates[script_path] = kind + ".gd"
	for target: String in templates:
		var template: String = templates[target]
		if kind == "project":
			result[target] = result[_DIRECTORY.path_join(template + ".txt")]
		else:
			var content: PackedByteArray = _read_template(template)
			if content.is_empty():
				return {}
			result[target] = content
	return result


## 已有项目可直接查看独立工程的空启动示例，不生成任何文件。
## [br]
## @api framework_internal
## [br]
## @return 已核对的启动脚本文本，缺失或被修改时为空。
static func integration_example() -> String:
	return _read_template("empty.gd").get_string_from_utf8()


## 在发布清单里逐项核对新工程自身的启动设置。不能通过宿主缓存或磁盘中的其他文件补齐。
## [br]
## @api framework_internal
## [br]
## @param payload: 即将发布的工程文件。
## [br]
## @schema payload: Dictionary，键是相对路径 String，值是 PackedByteArray。
## [br]
## @return 缺失的资源路径或配置项，全部就绪时为空。
static func startup_issue(payload: Dictionary) -> String:
	var config: ConfigFile = ConfigFile.new()
	var raw: PackedByteArray = payload.get(
		"project.godot",
		PackedByteArray()
	)
	if raw.is_empty() or config.parse(raw.get_string_from_utf8()) != OK:
		return "project.godot"
	var main: Variant = config.get_value(
		"application",
		"run/main_scene",
		""
	)
	if not main is String or str(main).is_empty():
		return "application/run/main_scene"
	var required: PackedStringArray = [str(main)]
	if not config.has_section_key("autoload", "Gf"):
		return "autoload/Gf"
	for key: String in config.get_section_keys("autoload"):
		var entry: Variant = config.get_value("autoload", key)
		if not entry is String:
			return "autoload/" + key
		var autoload: String = entry
		if key == "Gf" and not autoload.begins_with("*"):
			return "autoload/Gf"
		var _added: bool = required.append(autoload.trim_prefix("*"))
	var plugins: Variant = config.get_value(
		"editor_plugins",
		"enabled",
		PackedStringArray()
	)
	if not plugins is PackedStringArray or "res://addons/gf/plugin.cfg" not in plugins:
		return "editor_plugins/enabled"
	var enabled: PackedStringArray = plugins
	for descriptor: String in enabled:
		var issue: String = _plugin_issue(payload, descriptor)
		if not issue.is_empty():
			return issue
	for resource_path: String in required:
		var path: String = resource_path.trim_prefix("res://")
		var content: PackedByteArray = payload.get(
			path,
			PackedByteArray()
		)
		if not resource_path.begins_with("res://") or content.is_empty():
			return resource_path if not resource_path.is_empty() else "project.godot"
	if not _matches_template("project.godot", raw):
		return "project.godot"
	for path: String in payload:
		var content: PackedByteArray = payload[path]
		if content.is_empty() and not path.ends_with("/.gitkeep"):
			return "res://" + path
	return ""


# --- 私有/辅助方法 ---

## 插件描述文件与其脚本属于同一份发布快照，不向宿主查找替代入口。
## [br]
## @api private
static func _plugin_issue(payload: Dictionary, descriptor: String) -> String:
	var config: ConfigFile = ConfigFile.new()
	var bytes: PackedByteArray = payload.get(
		descriptor.trim_prefix("res://"),
		PackedByteArray()
	)
	if (
		not descriptor.begins_with("res://")
		or bytes.is_empty()
		or config.parse(bytes.get_string_from_utf8()) != OK
	):
		return descriptor if not descriptor.is_empty() else "editor_plugins/enabled"
	var entry: Variant = config.get_value(
		"plugin",
		"script",
		""
	)
	if not entry is String or str(entry).is_empty():
		return descriptor
	var script_path: String = descriptor.get_base_dir().path_join(str(entry))
	var script: PackedByteArray = payload.get(
		script_path.trim_prefix("res://"),
		PackedByteArray()
	)
	if entry != _PLUGIN_ENTRY or script.is_empty():
		return script_path
	return ""


## 模板按完整字节核对，避免引入未知的启动覆盖。核对与写入使用同一份快照。
## [br]
## @api private
static func _matches_template(file: String, content: PackedByteArray) -> bool:
	var text: String = content.get_string_from_utf8()
	return text.to_utf8_buffer() == content and text.replace("\r\n", "\n").sha256_text() == _TEMPLATE_DIGESTS[file]


## 模块和脚本创建也只读取所选的发行模板。
## [br]
## @api private
static func _read_template(file: String) -> PackedByteArray:
	var content: PackedByteArray = _read_source(_DIRECTORY.path_join(file + ".txt"))
	return content if _matches_template(file, content) else PackedByteArray()


## 逐级确认发行文件没有被链接、忽略标志或嵌套工程替换。
## [br]
## @api private
static func _read_source(path: String) -> PackedByteArray:
	var current: String = "res://"
	for part: String in path.split("/"):
		var directory: DirAccess = DirAccess.open(current)
		if directory == null or directory.is_link(part):
			return PackedByteArray()
		if directory.file_exists(".gdignore"):
			return PackedByteArray()
		if current != "res://" and directory.file_exists("project.godot"):
			return PackedByteArray()
		current = current.path_join(part)
	if not FileAccess.file_exists(current):
		return PackedByteArray()
	return FileAccess.get_file_as_bytes(current)
