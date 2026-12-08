## GFExtensionSelectionDiscovery: GF 扩展启用选择与贡献路径快照缓存。
##
## 基于 manifest 集合、当前启用 ID 和扩展工具贡献文件，生成启用选择、依赖图、
## enabled/disabled manifest 与各类贡献路径的稳定 snapshot。
## [br]
## @api public
## [br]
## @category runtime_service
## [br]
## @since 8.0.0
## [br]
## @layer kernel/extension
class_name GFExtensionSelectionDiscovery
extends RefCounted


# --- 常量 ---

## 直接读取内核诊断协议，支持工作区启动时生成报告。
## [br]
## @api private
const _DIAGNOSTIC_MESSAGE_SCRIPT = preload("res://addons/gf/kernel/core/gf_diagnostic_message.gd")

## 启用选择完整有效。
## [br]
## @api public
## [br]
## @since 11.0.0
const STATUS_VALID: StringName = &"valid"

## 启用选择包含可隔离的问题，但已验证的已知扩展路径仍可使用。
## [br]
## @api public
## [br]
## @since 11.0.0
const STATUS_PARTIAL: StringName = &"partial"

## Manifest 图无效，任何扩展路径都不得使用。
## [br]
## @api public
## [br]
## @since 11.0.0
const STATUS_INVALID: StringName = &"invalid"

## 扩展编辑器工具贡献清单的文件名。
## [br]
## @api private
const _TOOL_CONTRIBUTION_FILE_NAME: String = "gf_tool_contribution.json"

## 从 manifest 汇总的路径字段名称。
## [br]
## @api private
const _MANIFEST_PATH_FIELDS: Array[String] = ["installer_paths",]

## 快照内部贡献归属记录字典使用的键名。
## [br]
## @api private
const _INTERNAL_TOOL_CONTRIBUTION_RECORDS_KEY: String = "_tool_contribution_records"

## 排序 manifest 依赖图的辅助脚本。
## [br]
## @api private
const _GF_DEPENDENCY_GRAPH_TOOLS = preload("res://addons/gf/kernel/core/gf_dependency_graph_tools.gd")

## 解析 editor/gf_tool_contribution.json 的辅助脚本。
## [br]
## @api private
const _GF_EXTENSION_TOOL_CONTRIBUTION_SCRIPT = preload("res://addons/gf/kernel/extension/gf_extension_tool_contribution.gd")

## 规范化资源路径并检查扩展根目录边界的辅助脚本。
## [br]
## @api private
const _GF_PATH_TOOLS = preload("res://addons/gf/kernel/core/gf_path_tools.gd")

## 读取快照、选项与审计结果字段的 Variant 访问辅助脚本。
## [br]
## @api private
const _GF_VARIANT_ACCESS_SCRIPT = preload("res://addons/gf/kernel/core/gf_variant_access.gd")

## 创建共享 JSON 预算并读取贡献文件签名的辅助脚本。
## [br]
## @api private
const _GF_EXTENSION_JSON_FILE_READER_SCRIPT = preload("res://addons/gf/kernel/extension/gf_extension_json_file_reader.gd")


# --- 私有变量 ---

## 最近一次写入的扩展启用选择快照。
## [br]
## @api private
static var _snapshot_cache: Dictionary = {}

## 最近一次快照对应的工具贡献路径归属记录。
## [br]
## @api private
static var _tool_contribution_records_cache: Dictionary = {}

## 标记当前是否有可读取的启用选择快照。
## [br]
## @api private
static var _has_snapshot_cache: bool = false

## 每次写入快照时递增的缓存修订号。
## [br]
## @api private
static var _cache_revision: int = 0


# --- 公共方法 ---

## 获取当前扩展启用选择快照。
##
## 默认会复用仍然有效的快照；当 manifest、启用 ID、manifest load errors
## 或当前解析出的启用扩展工具贡献文件变化时，自动重新派生并替换缓存。
## [br]
## @api public
## [br]
## @since 8.0.0
## [br]
## @param manifests: 当前可发现的扩展 manifest 列表。
## [br]
## @param configured_ids: 项目配置中的启用扩展 ID。
## [br]
## @param options: 发现选项。
## [br]
## @schema options: Dictionary，支持 force_refresh、builtin_extension_ids、manifest_load_errors、max_json_file_bytes、max_json_total_bytes 和 max_json_depth；JSON 预算只能收紧框架硬上限。
## [br]
## @return 扩展启用选择快照。
## [br]
## @schema return: Dictionary，包含 ok、status、partial、paths_allowed、configured_ids、resolved_ids、unknown_enabled_ids、enabled_manifests、disabled_manifests、graph_report、manifest_paths、contribution_paths、paths、tool_contribution_errors、signature、signature_hash 和 revision；manifest_paths 只包含 installer_paths，contribution_paths 包含 access_generator_extension_paths、debugger_plugin_paths、editor_action_paths、editor_dock_paths、editor_window_paths、editor_receiver_paths、editor_inspector_paths、editor_text_catalog_paths、export_plugin_paths、gltf_document_extension_paths 和 import_plugin_paths，paths 为前两者的同字段稳定合并视图。
static func get_snapshot(
	manifests: Array[GFExtensionManifest] = [],
	configured_ids: Array[String] = [],
	options: Dictionary = {}
) -> Dictionary:
	var budget_state: Dictionary = _GF_EXTENSION_JSON_FILE_READER_SCRIPT.make_budget_state(options)
	var source_manifests: Array[GFExtensionManifest] = _duplicate_manifest_array(manifests)
	var validation: Dictionary[GFExtensionManifest, Array] = _validate_manifests(source_manifests)
	var signature: Dictionary = _make_discovery_signature(
		source_manifests,
		configured_ids,
		options,
		budget_state,
		validation
	)
	var force_refresh: bool = _GF_VARIANT_ACCESS_SCRIPT.get_option_bool(
		options,
		"force_refresh",
		false
	)
	if (
		not force_refresh
		and _has_snapshot_cache
		and _snapshot_matches_signature(signature)
	):
		return _duplicate_snapshot(_snapshot_cache)

	_store_snapshot(
		_make_snapshot(
			source_manifests,
			configured_ids,
			options,
			signature,
			budget_state,
			validation
		)
	)
	return _duplicate_snapshot(_snapshot_cache)


## 清空启用选择快照缓存。
## [br]
## @api public
## [br]
## @since 8.0.0
static func clear_cache() -> void:
	_snapshot_cache.clear()
	_tool_contribution_records_cache.clear()
	_has_snapshot_cache = false


# --- 框架内部方法 ---

## 获取经同一次 Tool Contribution 读取与校验确认的路径归属记录。
## [br]
## @api framework_internal
## [br]
## @layer kernel/extension
## [br]
## @param property_name: Tool Contribution 路径字段名。
## [br]
## @param manifests: 当前可发现的扩展 manifest 列表。
## [br]
## @param configured_ids: 项目配置中的启用扩展 ID。
## [br]
## @param options: 发现选项，与 get_snapshot() 一致。
## [br]
## @schema options: Dictionary，支持 force_refresh、builtin_extension_ids、manifest_load_errors、max_json_file_bytes、max_json_total_bytes 和 max_json_depth；JSON 预算只能收紧框架硬上限。
## [br]
## @return 路径与扩展 ID 记录的副本。
## [br]
## @schema return: Array[Dictionary] containing path and extension_id.
static func get_tool_contribution_records(
	property_name: String,
	manifests: Array[GFExtensionManifest] = [],
	configured_ids: Array[String] = [],
	options: Dictionary = {}
) -> Array[Dictionary]:
	if not _GF_EXTENSION_TOOL_CONTRIBUTION_SCRIPT.PATH_FIELDS.has(property_name):
		return []
	var _snapshot: Dictionary = get_snapshot(
		manifests,
		configured_ids,
		options
	)
	return _get_tool_contribution_record_array(
		_GF_VARIANT_ACCESS_SCRIPT.get_option_value(
			_tool_contribution_records_cache,
			property_name,
			[]
		)
	)


## 根据 manifest 依赖关系补齐启用扩展。
## [br]
## @api framework_internal
## [br]
## @layer kernel/extension
## [br]
## @param extension_ids: 原始启用扩展 ID。
## [br]
## @param manifests: 当前可发现的扩展 manifest 列表。
## [br]
## @param options: 依赖解析选项。
## [br]
## @schema options: Dictionary，支持 builtin_extension_ids。
## [br]
## @return 补齐依赖后的扩展 ID。
static func resolve_extension_dependencies(
	extension_ids: Array[String],
	manifests: Array[GFExtensionManifest] = [],
	options: Dictionary = {}
) -> Array[String]:
	return _resolve_extension_dependencies(
		extension_ids,
		manifests,
		options,
		true
	)


## 获取启用 ID 中无法匹配当前 manifest 的项目扩展 ID。
## [br]
## @api framework_internal
## [br]
## @layer kernel/extension
## [br]
## @param extension_ids: 待检查的扩展 ID。
## [br]
## @param manifests: 当前可发现的扩展 manifest 列表。
## [br]
## @param options: 检查选项。
## [br]
## @schema options: Dictionary，支持 builtin_extension_ids。
## [br]
## @return 未知扩展 ID 列表。
static func get_unknown_enabled_ids(
	extension_ids: Array[String],
	manifests: Array[GFExtensionManifest] = [],
	options: Dictionary = {}
) -> Array[String]:
	return _get_unknown_enabled_ids(
		_sorted_unique(extension_ids),
		_build_manifest_map(manifests),
		_get_builtin_extension_ids(options)
	)


## 生成 manifest 依赖图诊断报告。
## [br]
## @api framework_internal
## [br]
## @layer kernel/extension
## [br]
## @param manifests: 当前可发现的扩展 manifest 列表。
## [br]
## @param options: 图诊断选项。
## [br]
## @schema options: Dictionary，支持 builtin_extension_ids 和 manifest_load_errors。
## [br]
## @return manifest 图诊断报告。
## [br]
## @schema return: Dictionary containing ok, extension_count, issue_count, duplicate_ids, invalid_manifests, manifest_load_errors, missing_dependencies, and dependency_cycles.
static func make_manifest_graph_report(manifests: Array[GFExtensionManifest] = [], options: Dictionary = {}) -> Dictionary:
	return _make_manifest_graph_report(
		manifests,
		options,
		_validate_manifests(manifests)
	)


## 生成当前启用选择发现签名。
## [br]
## @api framework_internal
## [br]
## @layer kernel/extension
## [br]
## @param manifests: 当前可发现的扩展 manifest 列表。
## [br]
## @param configured_ids: 项目配置中的启用扩展 ID。
## [br]
## @param options: 签名选项。
## [br]
## @schema options: Dictionary，支持 builtin_extension_ids、manifest_load_errors、max_json_file_bytes、max_json_total_bytes 和 max_json_depth。
## [br]
## @param budget_state: 同一次发现操作共享的累计 JSON 预算。
## [br]
## @schema budget_state: Dictionary，由 GFExtensionJsonFileReader.make_budget_state() 创建并在签名与解析时原地更新。
## [br]
## @return 发现签名。
## [br]
## @schema return: Dictionary containing manifest_tokens, configured_ids, builtin_extension_ids, tool_contribution_files, manifest_load_errors, json_limits, and hash.
static func make_discovery_signature(
	manifests: Array[GFExtensionManifest] = [],
	configured_ids: Array[String] = [],
	options: Dictionary = {},
	budget_state: Dictionary = {}
) -> Dictionary:
	return _make_discovery_signature(
		manifests,
		configured_ids,
		options,
		budget_state,
		_validate_manifests(manifests)
	)


# --- 私有/辅助方法 ---

## 对本次查询的每份清单只校验一次，签名和图报告共用同一组记录。
## [br]
## @api private
static func _validate_manifests(manifests: Array[GFExtensionManifest]) -> Dictionary[GFExtensionManifest, Array]:
	var result: Dictionary[GFExtensionManifest, Array] = {}
	for manifest: GFExtensionManifest in manifests:
		if manifest != null and not result.has(manifest):
			result[manifest] = GFExtensionManifest.validate(manifest)
	return result


## 按同一份校验结果报告无效清单，并检查重复 ID、缺失依赖和依赖环。
## [br]
## @api private
static func _make_manifest_graph_report(
	manifests: Array[GFExtensionManifest],
	options: Dictionary,
	validation: Dictionary[GFExtensionManifest, Array]
) -> Dictionary:
	var builtin_ids: Array[String] = _get_builtin_extension_ids(options)
	var manifest_by_id: Dictionary = {}
	var seen_ids: Dictionary = {}
	var duplicate_ids: PackedStringArray = PackedStringArray()
	var invalid_manifests: Array[Dictionary] = []
	var manifest_load_errors: Array[Dictionary] = _get_issue_records_from_value(
		_GF_VARIANT_ACCESS_SCRIPT.get_option_value(
			options,
			"manifest_load_errors",
			[]
		)
	)
	var missing_dependencies: Array[Dictionary] = []
	var dependency_cycles: Array[PackedStringArray] = []
	for load_error: Dictionary in manifest_load_errors:
		invalid_manifests.append(_manifest_load_error_to_invalid_manifest(load_error))

	for manifest: GFExtensionManifest in manifests:
		if manifest == null:
			continue

		var diagnostics: Array[Dictionary] = validation[manifest]
		if not diagnostics.is_empty():
			invalid_manifests.append(
				_make_issue_record(
					"validation",
					manifest.id,
					manifest.source_path,
					[],
					diagnostics
				)
			)

		if manifest.id.strip_edges().is_empty():
			continue
		if seen_ids.has(manifest.id):
			if not duplicate_ids.has(manifest.id):
				var _append_duplicate_id: bool = duplicate_ids.append(manifest.id)
			continue

		seen_ids[manifest.id] = true
		manifest_by_id[manifest.id] = manifest

	for manifest: GFExtensionManifest in manifests:
		if manifest == null:
			continue
		for dependency_id: String in manifest.dependencies:
			if not GFExtensionManifest.is_valid_extension_id(dependency_id):
				continue
			if builtin_ids.has(dependency_id):
				continue
			if not manifest_by_id.has(dependency_id):
				missing_dependencies.append({ "extension_id": manifest.id, "dependency_id": dependency_id, })

	var dependency_graph_report: Dictionary = _GF_DEPENDENCY_GRAPH_TOOLS.sort_dependency_first(
		_dictionary_keys_to_packed_string_array(manifest_by_id),
		_build_dependency_map(manifest_by_id, builtin_ids)
	)
	dependency_cycles = _get_graph_cycles(dependency_graph_report)

	var issue_count: int = (duplicate_ids.size() + invalid_manifests.size() + missing_dependencies.size() + dependency_cycles.size())
	return {
		"ok": issue_count == 0,
		"extension_count": manifest_by_id.size(),
		"issue_count": issue_count,
		"duplicate_ids": duplicate_ids,
		"invalid_manifests": invalid_manifests,
		"manifest_load_errors": manifest_load_errors,
		"missing_dependencies": missing_dependencies,
		"dependency_cycles": dependency_cycles,
	}


## 将声明、校验记录和贡献文件内容写入本次启用选择的签名。
## [br]
## @api private
static func _make_discovery_signature(
	manifests: Array[GFExtensionManifest],
	configured_ids: Array[String],
	options: Dictionary,
	budget_state: Dictionary,
	validation: Dictionary[GFExtensionManifest, Array]
) -> Dictionary:
	if budget_state.is_empty():
		budget_state.merge(
			_GF_EXTENSION_JSON_FILE_READER_SCRIPT.make_budget_state(options),
			true
		)
	var builtin_extension_ids: Array[String] = _get_builtin_extension_ids(options)
	var resolved_ids: Array[String] = _resolve_extension_dependencies(
		_sorted_unique(configured_ids),
		manifests,
		{ "builtin_extension_ids": builtin_extension_ids },
		false
	)
	var enabled_manifests: Array[GFExtensionManifest] = _get_manifests_for_ids(
		resolved_ids,
		_build_manifest_map(manifests)
	)
	var tool_contribution_files: Array[Dictionary] = _make_tool_contribution_file_signatures(
		enabled_manifests,
		options,
		budget_state
	)
	var manifest_load_errors: Array[Dictionary] = _get_issue_records_from_value(
		_GF_VARIANT_ACCESS_SCRIPT.get_option_value(
			options,
			"manifest_load_errors",
			[]
		)
	)
	var json_limits: Dictionary = _GF_EXTENSION_JSON_FILE_READER_SCRIPT.get_limit_policy(options)
	var signature_payload: Dictionary = {
		"manifest_tokens": _make_manifest_tokens(manifests, validation),
		"configured_ids": _sorted_unique(configured_ids),
		"builtin_extension_ids": builtin_extension_ids,
		"tool_contribution_files": tool_contribution_files,
		"manifest_load_errors": manifest_load_errors,
		"json_limits": json_limits,
	}
	signature_payload["hash"] = JSON.stringify(signature_payload).sha256_text()
	return signature_payload


## 按依赖优先解析请求 ID；无环时使用图排序，有环时可发警告并按 manifest 原顺序筛选已解析集合。
## [br]
## @api private
static func _resolve_extension_dependencies(
	extension_ids: Array[String],
	manifests: Array[GFExtensionManifest],
	options: Dictionary,
	report_cycle_warnings: bool
) -> Array[String]:
	var builtin_ids: Array[String] = _get_builtin_extension_ids(options)
	var manifest_by_id: Dictionary = _build_manifest_map(manifests)
	var requested_ids: Array[String] = _sorted_unique(extension_ids)
	var graph_report: Dictionary = _GF_DEPENDENCY_GRAPH_TOOLS.sort_dependency_first(
		_array_to_packed_string_array(requested_ids),
		_build_dependency_map(manifest_by_id, builtin_ids)
	)
	var resolved_order: PackedStringArray = _get_graph_ordered_ids(graph_report)
	var cycles: Array[PackedStringArray] = _get_graph_cycles(graph_report)
	if report_cycle_warnings:
		for cycle: PackedStringArray in cycles:
			push_warning("[GFExtensionSelectionDiscovery][extension_selection_discovery.dependency_cycle] An extension dependency cycle was detected: %s." % " -> ".join(Array(cycle)))

	var ordered: Array[String] = []
	if cycles.is_empty():
		for resolved_id: String in resolved_order:
			ordered.append(resolved_id)
		return ordered

	var resolved: Dictionary = _make_lookup_from_packed_string_array(resolved_order)
	for manifest: GFExtensionManifest in manifests:
		if manifest != null and resolved.has(manifest.id):
			ordered.append(manifest.id)
	return ordered


## 汇总依赖图、配置 ID 和工具贡献路径；图无效时不放行启用路径，未知 ID 或贡献错误形成部分结果，并保留供缓存提取的内部贡献来源记录。
## [br]
## @api private
static func _make_snapshot(
	source_manifests: Array[GFExtensionManifest],
	configured_ids: Array[String],
	options: Dictionary,
	signature: Dictionary,
	budget_state: Dictionary,
	validation: Dictionary[GFExtensionManifest, Array]
) -> Dictionary:
	var builtin_ids: Array[String] = _get_builtin_extension_ids(options)
	var manifest_load_errors: Array[Dictionary] = _get_issue_records_from_value(
		_GF_VARIANT_ACCESS_SCRIPT.get_option_value(
			options,
			"manifest_load_errors",
			[]
		)
	)
	var graph_report: Dictionary = _make_manifest_graph_report(
		source_manifests,
		{ "builtin_extension_ids": builtin_ids, "manifest_load_errors": manifest_load_errors, },
		validation
	)
	var manifest_by_id: Dictionary = _build_manifest_map(source_manifests)
	var normalized_configured_ids: Array[String] = _sorted_unique(configured_ids)
	var resolved_ids: Array[String] = resolve_extension_dependencies(
		normalized_configured_ids,
		source_manifests,
		{ "builtin_extension_ids": builtin_ids, }
	)
	var unknown_enabled_ids: Array[String] = _get_unknown_enabled_ids(
		normalized_configured_ids,
		manifest_by_id,
		builtin_ids
	)
	var graph_ok: bool = _GF_VARIANT_ACCESS_SCRIPT.get_option_bool(
		graph_report,
		"ok",
		true
	)
	var enabled_manifests: Array[GFExtensionManifest] = []
	var disabled_manifests: Array[GFExtensionManifest] = []
	if graph_ok:
		enabled_manifests = _get_manifests_for_ids(resolved_ids, manifest_by_id)
		disabled_manifests = _get_disabled_manifests(source_manifests, resolved_ids)

	var tool_contribution_errors: Array[Dictionary] = []
	var manifest_paths: Dictionary = _collect_manifest_path_dictionary(enabled_manifests)
	var tool_contribution_records: Dictionary = _make_empty_path_dictionary(_GF_EXTENSION_TOOL_CONTRIBUTION_SCRIPT.PATH_FIELDS)
	var contribution_paths: Dictionary = _collect_tool_contribution_path_dictionary(
		enabled_manifests,
		tool_contribution_errors,
		tool_contribution_records,
		options,
		budget_state
	)
	var paths: Dictionary = _merge_path_dictionaries(manifest_paths, contribution_paths)
	var status: StringName = STATUS_VALID
	if not graph_ok:
		status = STATUS_INVALID
	elif not unknown_enabled_ids.is_empty() or not tool_contribution_errors.is_empty():
		status = STATUS_PARTIAL
	return {
		"ok": status == STATUS_VALID,
		"status": status,
		"partial": status == STATUS_PARTIAL,
		"paths_allowed": graph_ok,
		"configured_ids": normalized_configured_ids,
		"resolved_ids": resolved_ids,
		"unknown_enabled_ids": unknown_enabled_ids,
		"enabled_manifests": _duplicate_manifest_array(enabled_manifests),
		"disabled_manifests": _duplicate_manifest_array(disabled_manifests),
		"graph_report": graph_report,
		"graph_ok": graph_ok,
		"manifest_paths": manifest_paths,
		"contribution_paths": contribution_paths,
		"paths": paths,
		"tool_contribution_errors": tool_contribution_errors,
		_INTERNAL_TOOL_CONTRIBUTION_RECORDS_KEY: tool_contribution_records,
		"signature": signature.duplicate(true),
		"signature_hash": _GF_VARIANT_ACCESS_SCRIPT.get_option_string(signature, "hash"),
		"revision": 0,
	}


## 递增缓存版本并单独保存内部工具贡献来源记录，再存储去除内部记录的快照副本。
## [br]
## @api private
static func _store_snapshot(snapshot: Dictionary) -> void:
	_cache_revision += 1
	_tool_contribution_records_cache = _get_tool_contribution_record_dictionary(
		_GF_VARIANT_ACCESS_SCRIPT.get_option_value(
			snapshot,
			_INTERNAL_TOOL_CONTRIBUTION_RECORDS_KEY,
			{}
		)
	)
	var stored_snapshot: Dictionary = _duplicate_snapshot(snapshot)
	stored_snapshot["revision"] = _cache_revision
	_snapshot_cache = stored_snapshot
	_has_snapshot_cache = true


## 仅当当前 hash 非空且与缓存中的 signature_hash 相同时返回 true。
## [br]
## @api private
static func _snapshot_matches_signature(signature: Dictionary) -> bool:
	var current_hash: String = _GF_VARIANT_ACCESS_SCRIPT.get_option_string(signature, "hash")
	var cached_hash: String = _GF_VARIANT_ACCESS_SCRIPT.get_option_string(_snapshot_cache, "signature_hash")
	return not current_hash.is_empty() and current_hash == cached_hash


## 复制选择快照并去掉内部贡献记录键，重建 manifest 副本及路径、问题集合；部分字典字段通过共享访问器取出，不承诺全部深层引用隔离。
## [br]
## @api private
static func _duplicate_snapshot(snapshot: Dictionary) -> Dictionary:
	var result: Dictionary = snapshot.duplicate(true)
	var _internal_records_removed: bool = result.erase(_INTERNAL_TOOL_CONTRIBUTION_RECORDS_KEY)
	result["configured_ids"] = _GF_VARIANT_ACCESS_SCRIPT.get_option_string_array(snapshot, "configured_ids")
	result["resolved_ids"] = _GF_VARIANT_ACCESS_SCRIPT.get_option_string_array(snapshot, "resolved_ids")
	result["unknown_enabled_ids"] = _GF_VARIANT_ACCESS_SCRIPT.get_option_string_array(snapshot, "unknown_enabled_ids")
	result["enabled_manifests"] = _duplicate_manifest_array(
		_get_manifest_array_from_value(
			_GF_VARIANT_ACCESS_SCRIPT.get_option_value(
				snapshot,
				"enabled_manifests",
				[]
			)
		)
	)
	result["disabled_manifests"] = _duplicate_manifest_array(
		_get_manifest_array_from_value(
			_GF_VARIANT_ACCESS_SCRIPT.get_option_value(
				snapshot,
				"disabled_manifests",
				[]
			)
		)
	)
	result["graph_report"] = _GF_VARIANT_ACCESS_SCRIPT.get_option_dictionary(snapshot, "graph_report")
	result["manifest_paths"] = _get_path_dictionary_from_value(
		_GF_VARIANT_ACCESS_SCRIPT.get_option_value(
			snapshot,
			"manifest_paths",
			{}
		)
	)
	result["contribution_paths"] = _get_path_dictionary_from_value(
		_GF_VARIANT_ACCESS_SCRIPT.get_option_value(
			snapshot,
			"contribution_paths",
			{}
		)
	)
	result["paths"] = _get_path_dictionary_from_value(
		_GF_VARIANT_ACCESS_SCRIPT.get_option_value(
			snapshot,
			"paths",
			{}
		)
	)
	result["signature"] = _GF_VARIANT_ACCESS_SCRIPT.get_option_dictionary(snapshot, "signature")
	return result


## 按 manifest 路径字段收集去重后的路径字典。
## [br]
## @api private
static func _collect_manifest_path_dictionary(manifests: Array[GFExtensionManifest]) -> Dictionary:
	var result: Dictionary = _make_empty_path_dictionary(_MANIFEST_PATH_FIELDS)
	for manifest: GFExtensionManifest in manifests:
		for property_name: String in _MANIFEST_PATH_FIELDS:
			var raw_paths: Variant = _get_manifest_property(manifest, property_name)
			var target_paths: Array = _GF_VARIANT_ACCESS_SCRIPT.get_option_array(result, property_name)
			_append_unique_paths(
				target_paths,
				_GF_VARIANT_ACCESS_SCRIPT.to_string_array(raw_paths)
			)
			result[property_name] = target_paths
	return result


## 按启用 manifest 读取可选工具贡献 JSON，校验 schema 和路径后按字段去重收集；错误追加到传入列表，成功项同时写入扩展来源记录。
## [br]
## @api private
static func _collect_tool_contribution_path_dictionary(
	manifests: Array[GFExtensionManifest],
	errors: Array[Dictionary],
	records: Dictionary,
	options: Dictionary,
	budget_state: Dictionary
) -> Dictionary:
	var result: Dictionary = _make_empty_path_dictionary(_GF_EXTENSION_TOOL_CONTRIBUTION_SCRIPT.PATH_FIELDS)
	for manifest: GFExtensionManifest in manifests:
		var contribution_path: String = _get_tool_contribution_path(manifest)
		if contribution_path.is_empty() or not FileAccess.file_exists(contribution_path):
			continue

		var json_report: Dictionary = _GF_EXTENSION_JSON_FILE_READER_SCRIPT.read_object_report(
			contribution_path,
			_make_tool_contribution_json_reader_options(options),
			budget_state
		)
		if not _GF_VARIANT_ACCESS_SCRIPT.get_option_bool(
			json_report,
			"ok",
			false
		):
			errors.append(
				_make_tool_contribution_error_record(
					manifest.id,
					contribution_path,
					_GF_VARIANT_ACCESS_SCRIPT.get_option_string_array(json_report, "errors")
				)
			)
			continue

		var raw_data: Dictionary = _GF_VARIANT_ACCESS_SCRIPT.get_option_dictionary(json_report, "data")
		var schema_report: Dictionary = _GF_EXTENSION_TOOL_CONTRIBUTION_SCRIPT.parse_dictionary(
			raw_data,
			manifest.id,
			manifest.root_path
		)
		if not _GF_VARIANT_ACCESS_SCRIPT.get_option_bool(
			schema_report,
			"ok",
			false
		):
			errors.append(
				_make_tool_contribution_error_record(
					manifest.id,
					contribution_path,
					_GF_VARIANT_ACCESS_SCRIPT.get_option_string_array(schema_report, "errors")
				)
			)
			continue
		var data: Dictionary = _GF_VARIANT_ACCESS_SCRIPT.get_option_dictionary(schema_report, "data")

		for property_name: String in _GF_EXTENSION_TOOL_CONTRIBUTION_SCRIPT.PATH_FIELDS:
			for raw_path: String in _GF_VARIANT_ACCESS_SCRIPT.get_option_string_array(data, property_name):
				var normalized_path: String = _normalize_tool_contribution_resource_path(
					raw_path,
					manifest.root_path,
					manifest.id,
					contribution_path,
					errors,
					property_name
				)
				if normalized_path.is_empty():
					continue
				var target_paths: Array = _GF_VARIANT_ACCESS_SCRIPT.get_option_array(result, property_name)
				var target_records: Array = _GF_VARIANT_ACCESS_SCRIPT.get_option_array(records, property_name)
				var source: Dictionary = { "path": normalized_path, "extension_id": manifest.id, }
				if not target_paths.has(normalized_path):
					target_paths.append(normalized_path)
					result[property_name] = target_paths
				elif property_name != "editor_text_catalog_paths" or target_records.has(source):
					continue
				target_records.append(source)
				records[property_name] = target_records
	return result


## 合并两个路径字典，并按字段顺序追加去重后的路径。
## [br]
## @api private
static func _merge_path_dictionaries(first_paths: Dictionary, second_paths: Dictionary) -> Dictionary:
	var field_names: Array[String] = _get_all_path_fields()
	var result: Dictionary = _make_empty_path_dictionary(field_names)
	for property_name: String in field_names:
		var target_paths: Array = _GF_VARIANT_ACCESS_SCRIPT.get_option_array(result, property_name)
		_append_unique_paths(
			target_paths,
			_GF_VARIANT_ACCESS_SCRIPT.get_option_string_array(first_paths, property_name)
		)
		_append_unique_paths(
			target_paths,
			_GF_VARIANT_ACCESS_SCRIPT.get_option_string_array(second_paths, property_name)
		)
		result[property_name] = target_paths
	return result


## 返回 manifest 路径字段与工具贡献路径字段的去重合并列表。
## [br]
## @api private
static func _get_all_path_fields() -> Array[String]:
	var field_names: Array[String] = _MANIFEST_PATH_FIELDS.duplicate()
	for property_name: String in _GF_EXTENSION_TOOL_CONTRIBUTION_SCRIPT.PATH_FIELDS:
		if not field_names.has(property_name):
			field_names.append(property_name)
	return field_names


## 为每个字段创建空数组值的字典。
## [br]
## @api private
static func _make_empty_path_dictionary(field_names: Array[String]) -> Dictionary:
	var result: Dictionary = {}
	for field_name: String in field_names:
		result[field_name] = []
	return result


## 从 Variant 读取工具贡献记录字典，并为每个路径字段规范化记录数组。
## [br]
## @api private
static func _get_tool_contribution_record_dictionary(value: Variant) -> Dictionary:
	var source: Dictionary = _GF_VARIANT_ACCESS_SCRIPT.as_dictionary(value)
	var result: Dictionary = _make_empty_path_dictionary(_GF_EXTENSION_TOOL_CONTRIBUTION_SCRIPT.PATH_FIELDS)
	for property_name: String in _GF_EXTENSION_TOOL_CONTRIBUTION_SCRIPT.PATH_FIELDS:
		result[property_name] = _get_tool_contribution_record_array(
			_GF_VARIANT_ACCESS_SCRIPT.get_option_value(
				source,
				property_name,
				[]
			)
		)
	return result


## 筛选包含非空 path 和 extension_id 字符串的工具贡献记录。
## [br]
## @api private
static func _get_tool_contribution_record_array(value: Variant) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	if not value is Array:
		return result
	var records: Array = value
	for record_value: Variant in records:
		if not record_value is Dictionary:
			continue
		var record: Dictionary = record_value
		var path: String = _GF_VARIANT_ACCESS_SCRIPT.get_option_string(record, "path")
		var extension_id: String = _GF_VARIANT_ACCESS_SCRIPT.get_option_string(record, "extension_id")
		if path.is_empty() or extension_id.is_empty():
			continue
		result.append({ "path": path, "extension_id": extension_id, })
	return result


## 逐项调用路径追加辅助方法，把来源路径合并到目标数组。
## [br]
## @api private
static func _append_unique_paths(target_paths: Array, source_paths: Array[String]) -> void:
	for source_path: String in source_paths:
		_append_unique_path(target_paths, source_path)


## 去除路径首尾空白，并仅在非空且目标数组尚无该值时追加。
## [br]
## @api private
static func _append_unique_path(target_paths: Array, raw_path: String) -> void:
	var normalized_path: String = raw_path.strip_edges()
	if normalized_path.is_empty() or target_paths.has(normalized_path):
		return
	target_paths.append(normalized_path)


## 按 ID 顺序从映射中取回有效 manifest，跳过未找到的 ID。
## [br]
## @api private
static func _get_manifests_for_ids(extension_ids: Array[String], manifest_by_id: Dictionary) -> Array[GFExtensionManifest]:
	var result: Array[GFExtensionManifest] = []
	for extension_id: String in extension_ids:
		var manifest: GFExtensionManifest = _get_manifest_from_map_or_null(manifest_by_id, extension_id)
		if manifest != null:
			result.append(manifest)
	return result


## 返回 ID 不在启用列表中的非 null manifest。
## [br]
## @api private
static func _get_disabled_manifests(manifests: Array[GFExtensionManifest], enabled_ids: Array[String]) -> Array[GFExtensionManifest]:
	var result: Array[GFExtensionManifest] = []
	for manifest: GFExtensionManifest in manifests:
		if manifest == null:
			continue
		if not enabled_ids.has(manifest.id):
			result.append(manifest)
	return result


## 返回扩展根目录下 editor/gf_tool_contribution.json 的规范化资源路径。
## [br]
## @api private
static func _get_tool_contribution_path(manifest: GFExtensionManifest) -> String:
	if manifest == null or manifest.root_path.is_empty():
		return ""
	return _GF_PATH_TOOLS.normalize_resource_path(manifest.root_path.path_join("editor").path_join(_TOOL_CONTRIBUTION_FILE_NAME))


## 将相对路径锚定扩展根，按字段验证 JSON 词表或 GDScript 入口的类型和存在性。
## [br]
## @api private
static func _normalize_tool_contribution_resource_path(
	raw_path: String,
	root_path: String,
	extension_id: String,
	source_path: String,
	errors: Array[Dictionary],
	property_name: String
) -> String:
	var normalized_path: String = _GF_PATH_TOOLS.normalize_resource_path(raw_path.strip_edges())
	if normalized_path.is_empty():
		return ""
	if not normalized_path.begins_with("res://"):
		normalized_path = _GF_PATH_TOOLS.normalize_resource_path(root_path.path_join(normalized_path.trim_prefix("/")))
	if not _GF_PATH_TOOLS.is_path_under_root(
		normalized_path,
		root_path,
		true,
		false
	):
		errors.append(
			_make_tool_contribution_error_record(
				extension_id,
				source_path,
				["tool contribution path escaped extension root: %s" % normalized_path]
			)
		)
		return ""
	var is_catalog: bool = property_name == "editor_text_catalog_paths"
	var suffix: String = normalized_path.get_extension().to_lower()
	if is_catalog and suffix != "json":
		errors.append(
			_make_tool_contribution_error_record(
				extension_id,
				source_path,
				[],
				[
					_DIAGNOSTIC_MESSAGE_SCRIPT.create(
						"editor.catalog.json_path",
						"editor text catalog path must point to a JSON file: %s",
						[normalized_path]
					),
				]
			)
		)
		return ""
	if not is_catalog and suffix != "gd":
		errors.append(
			_make_tool_contribution_error_record(
				extension_id,
				source_path,
				["tool contribution path must point to a GDScript resource: %s" % normalized_path]
			)
		)
		return ""
	var exists: bool = FileAccess.file_exists(normalized_path) if is_catalog else ResourceLoader.exists(normalized_path, "Script")
	if not exists:
		errors.append(
			_make_tool_contribution_error_record(
				extension_id,
				source_path,
				["tool contribution path does not exist: %s" % normalized_path]
			)
		)
		return ""
	return normalized_path


## 组装 stage 为 tool_contribution 的扩展 ID、来源路径和错误记录。
## [br]
## @api private
static func _make_tool_contribution_error_record(
	extension_id: String,
	source_path: String,
	errors: Array[String],
	diagnostics: Array[Dictionary] = []
) -> Dictionary:
	return _make_issue_record(
		"tool_contribution",
		extension_id,
		source_path,
		errors,
		diagnostics
	)


## 深复制 JSON 读取选项，再以工具贡献文件专用错误文案覆盖读取器选项。
## [br]
## @api private
static func _make_tool_contribution_json_reader_options(options: Dictionary = {}) -> Dictionary:
	var reader_options: Dictionary = options.duplicate(true)
	reader_options.merge(
		{
			"empty_path_error": "tool contribution path is empty",
			"open_error_prefix": "could not open tool contribution",
			"read_error_prefix": "could not read tool contribution",
			"parse_error_prefix": "could not parse tool contribution",
			"root_type_error": "tool contribution must be a JSON object",
		},
		true
	)
	return reader_options


## 收集启用扩展的贡献文件路径、去重排序后逐项生成文件签名。
## [br]
## @api private
static func _make_tool_contribution_file_signatures(
	manifests: Array[GFExtensionManifest],
	options: Dictionary,
	budget_state: Dictionary
) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var paths: Array[String] = []
	for manifest: GFExtensionManifest in manifests:
		var contribution_path: String = _get_tool_contribution_path(manifest)
		if contribution_path.is_empty() or paths.has(contribution_path):
			continue
		paths.append(contribution_path)
	paths.sort()
	for contribution_path: String in paths:
		result.append(
			_GF_EXTENSION_JSON_FILE_READER_SCRIPT.make_file_signature(
				contribution_path,
				options,
				budget_state
			)
		)
	return result


## 将非 null manifest 的字典、根路径、来源路径及校验错误序列化为排序后的 token。
## [br]
## @api private
static func _make_manifest_tokens(manifests: Array[GFExtensionManifest], validation: Dictionary[GFExtensionManifest, Array]) -> Array[String]:
	var tokens: Array[String] = []
	for manifest: GFExtensionManifest in manifests:
		if manifest == null:
			continue
		tokens.append(
			JSON.stringify(
				{
					"data": manifest.to_dictionary(),
					"root_path": manifest.root_path,
					"source_path": manifest.source_path,
					"validation_diagnostics": validation[manifest],
				}
			)
		)
	tokens.sort()
	return tokens


## 读取 builtin_extension_ids 选项，缺省为 gf.kernel 与 gf.standard，并排序去重。
## [br]
## @api private
static func _get_builtin_extension_ids(options: Dictionary) -> Array[String]:
	return _sorted_unique(
		_GF_VARIANT_ACCESS_SCRIPT.get_option_string_array(
			options,
			"builtin_extension_ids",
			["gf.kernel", "gf.standard"]
		)
	)


## 去空格后排除内置 ID 与 manifest 映射已知 ID，排序返回其余唯一 ID。
## [br]
## @api private
static func _get_unknown_enabled_ids(
	extension_ids: Array[String],
	manifest_by_id: Dictionary,
	builtin_ids: Array[String]
) -> Array[String]:
	var result: Array[String] = []
	for extension_id: String in extension_ids:
		var normalized_id: String = extension_id.strip_edges()
		if builtin_ids.has(normalized_id):
			continue
		if not manifest_by_id.has(normalized_id) and not result.has(normalized_id):
			result.append(normalized_id)
	result.sort()
	return result


## 将 manifest 加载错误转换为 invalid manifest 记录，stage 缺省为 load。
## [br]
## @api private
static func _manifest_load_error_to_invalid_manifest(load_error: Dictionary) -> Dictionary:
	return {
		"stage": _GF_VARIANT_ACCESS_SCRIPT.get_option_string(
			load_error,
			"stage",
			"load"
		),
		"extension_id": _GF_VARIANT_ACCESS_SCRIPT.get_option_string(load_error, "extension_id"),
		"source_path": _GF_VARIANT_ACCESS_SCRIPT.get_option_string(load_error, "source_path"),
		"errors": _GF_VARIANT_ACCESS_SCRIPT.get_option_array(load_error, "errors"),
	}


## 仅将 Variant Array 中的 Dictionary 项转换为标准 issue record。
## [br]
## @api private
static func _get_issue_records_from_value(value: Variant) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	if not (value is Array):
		return result

	var values: Array = value
	for item: Variant in values:
		if item is Dictionary:
			var issue: Dictionary = item
			result.append(
				_make_issue_record(
					_GF_VARIANT_ACCESS_SCRIPT.get_option_string(issue, "stage"),
					_GF_VARIANT_ACCESS_SCRIPT.get_option_string(issue, "extension_id"),
					_GF_VARIANT_ACCESS_SCRIPT.get_option_string(issue, "source_path"),
					_GF_VARIANT_ACCESS_SCRIPT.get_option_string_array(issue, "errors")
				)
			)
	return result


## 组装 stage、扩展 ID、来源路径和错误数组副本。
## [br]
## @api private
static func _make_issue_record(
	stage: String,
	extension_id: String,
	source_path: String,
	errors: Array[String],
	diagnostics: Array[Dictionary] = []
) -> Dictionary:
	var result: Dictionary = {
		"stage": stage,
		"extension_id": extension_id,
		"source_path": source_path,
		"errors": errors.duplicate(),
	}
	if not diagnostics.is_empty():
		var values: Array[String] = result["errors"]
		var bindings: Dictionary = {}
		for record: Dictionary in diagnostics:
			_DIAGNOSTIC_MESSAGE_SCRIPT.append_record(
				values,
				bindings,
				record
			)
		result["errors_diagnostics"] = bindings
	return result


## 将 Variant 字典的键转为非空字符串，并读取对应的字符串数组值。
## [br]
## @api private
static func _get_path_dictionary_from_value(value: Variant) -> Dictionary:
	var result: Dictionary = {}
	if not (value is Dictionary):
		return result

	var dictionary: Dictionary = value
	for key: Variant in dictionary.keys():
		var property_name: String = _GF_VARIANT_ACCESS_SCRIPT.to_text(key).strip_edges()
		if property_name.is_empty():
			continue
		result[property_name] = _GF_VARIANT_ACCESS_SCRIPT.get_option_string_array(dictionary, property_name)
	return result


## 跳过 null 项，并为其余 manifest 调用 duplicate_manifest() 后返回新数组。
## [br]
## @api private
static func _duplicate_manifest_array(manifests: Array[GFExtensionManifest]) -> Array[GFExtensionManifest]:
	var result: Array[GFExtensionManifest] = []
	for manifest: GFExtensionManifest in manifests:
		if manifest == null:
			continue
		result.append(manifest.duplicate_manifest())
	return result


## 仅当 Variant 是 Array 时筛选并返回其中的 GFExtensionManifest 项。
## [br]
## @api private
static func _get_manifest_array_from_value(value: Variant) -> Array[GFExtensionManifest]:
	var result: Array[GFExtensionManifest] = []
	if not (value is Array):
		return result

	var values: Array = value
	for item: Variant in values:
		if item is GFExtensionManifest:
			var manifest: GFExtensionManifest = item
			result.append(manifest)
	return result


## 按非空 manifest ID 建立映射；相同 ID 只保留首次遇到的实例。
## [br]
## @api private
static func _build_manifest_map(manifests: Array[GFExtensionManifest]) -> Dictionary:
	var result: Dictionary = {}
	for manifest: GFExtensionManifest in manifests:
		if (
			manifest == null
			or manifest.id.strip_edges().is_empty()
			or result.has(manifest.id)
		):
			continue
		result[manifest.id] = manifest
	return result


## 从映射中读取值，仅当值为 GFExtensionManifest 时返回该实例。
## [br]
## @api private
static func _get_manifest_from_map_or_null(manifest_by_id: Dictionary, extension_id: String) -> GFExtensionManifest:
	var raw_manifest: Variant = _GF_VARIANT_ACCESS_SCRIPT.get_option_value(manifest_by_id, extension_id)
	if raw_manifest is GFExtensionManifest:
		return raw_manifest
	return null


## 为每个有效 manifest 建立依赖数组，过滤空 ID、非法 ID、内置 ID 和未知 ID。
## [br]
## @api private
static func _build_dependency_map(manifest_by_id: Dictionary, builtin_ids: Array[String]) -> Dictionary:
	var result: Dictionary = {}
	for extension_id_variant: Variant in manifest_by_id.keys():
		var extension_id: String = _GF_VARIANT_ACCESS_SCRIPT.to_text(extension_id_variant).strip_edges()
		if extension_id.is_empty():
			continue
		var manifest: GFExtensionManifest = _get_manifest_from_map_or_null(manifest_by_id, extension_id)
		if manifest == null:
			continue
		var dependencies: PackedStringArray = PackedStringArray()
		for dependency_id: String in manifest.dependencies:
			var normalized_dependency_id: String = dependency_id.strip_edges()
			if (
				normalized_dependency_id.is_empty()
				or not GFExtensionManifest.is_valid_extension_id(normalized_dependency_id)
				or builtin_ids.has(normalized_dependency_id)
				or not manifest_by_id.has(normalized_dependency_id)
			):
				continue
			var _dependency_appended: bool = dependencies.append(normalized_dependency_id)
		result[extension_id] = dependencies
	return result


## 去空格、空值和重复项后按输入顺序复制为 PackedStringArray。
## [br]
## @api private
static func _array_to_packed_string_array(values: Array[String]) -> PackedStringArray:
	var result: PackedStringArray = PackedStringArray()
	for value: String in values:
		var normalized_value: String = value.strip_edges()
		if normalized_value.is_empty() or result.has(normalized_value):
			continue
		var _appended: bool = result.append(normalized_value)
	return result


## 将字典键转为非空、去重的字符串并按遇到顺序追加为 PackedStringArray。
## [br]
## @api private
static func _dictionary_keys_to_packed_string_array(values: Dictionary) -> PackedStringArray:
	var result: PackedStringArray = PackedStringArray()
	for key: Variant in values.keys():
		var normalized_key: String = _GF_VARIANT_ACCESS_SCRIPT.to_text(key).strip_edges()
		if normalized_key.is_empty() or result.has(normalized_key):
			continue
		var _appended: bool = result.append(normalized_key)
	return result


## 将字符串数组中的每个值映射到 true。
## [br]
## @api private
static func _make_lookup_from_packed_string_array(values: PackedStringArray) -> Dictionary:
	var result: Dictionary = {}
	for value: String in values:
		result[value] = true
	return result


## 从图报告读取 ordered_ids；缺失或类型不符时返回空 PackedStringArray。
## [br]
## @api private
static func _get_graph_ordered_ids(report: Dictionary) -> PackedStringArray:
	return _GF_VARIANT_ACCESS_SCRIPT.get_option_packed_string_array(
		report,
		"ordered_ids",
		PackedStringArray()
	)


## 将图报告中的依赖环转换为 PackedStringArray 列表。
## [br]
## @api private
static func _get_graph_cycles(report: Dictionary) -> Array[PackedStringArray]:
	var result: Array[PackedStringArray] = []
	var cycles: Array = _GF_VARIANT_ACCESS_SCRIPT.get_option_array(
		report,
		"dependency_cycles",
		[]
	)
	for cycle_variant: Variant in cycles:
		if cycle_variant is PackedStringArray:
			var packed_cycle: PackedStringArray = cycle_variant
			result.append(packed_cycle.duplicate())
		elif cycle_variant is Array:
			var cycle_items: Array = cycle_variant
			result.append(
				_GF_VARIANT_ACCESS_SCRIPT.get_option_packed_string_array(
					{ "cycle": cycle_items },
					"cycle",
					PackedStringArray()
				)
			)
	return result


## manifest 为 null 或没有该属性时返回 null，否则通过 NodePath 读取属性值。
## [br]
## @api private
static func _get_manifest_property(manifest: GFExtensionManifest, property_name: String) -> Variant:
	if manifest == null or not property_name in manifest:
		return null
	return manifest.get_indexed(NodePath(property_name))


## 去除字符串首尾空白、空项和重复项，再对结果排序。
## [br]
## @api private
static func _sorted_unique(values: Array[String]) -> Array[String]:
	var result: Array[String] = []
	for value: String in values:
		var normalized_value: String = value.strip_edges()
		if normalized_value.is_empty() or result.has(normalized_value):
			continue
		result.append(normalized_value)
	result.sort()
	return result
