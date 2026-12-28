@tool
# 制作宿主保留目标准入和文件事务。工作进程只能提交自己作业目录中的文件。
extends RefCounted


# --- 常量 ---

## 直接保存和后台导出共用的资源身份检查。
## [br]
## @api private
const _DATABASE_UID = preload("../gf_config_resource_uid.gd")

## 宿主在首次安装前独立核对所有作者输入与实际编译依赖。
## [br]
## @api private
const _ADMISSION = preload("../gf_config_export_admission.gd")

## 导出与后台交付共享的目标路径计划。
## [br]
## @api private
const _EXPORT_PATHS = preload("../gf_config_export_paths.gd")

## 同一制作宿主保留未终结的配置文件事务。
## [br]
## @api private
const _RECOVERY = preload("../gf_config_export_recovery.gd")

## 制作作业的独立文件交接协议。
## [br]
## @api private
const _STAGING = preload("../gf_config_export_staging.gd")


# --- 公共变量 ---

## 当前宿主实际使用的提交阶段。
## [br]
## @api framework_internal
var owner: GFConfigPipelineCommitStage

## 命令启动时对已保存 Profile 和作者来源的精确读取凭据。
## [br]
## @api framework_internal
## [br]
## @schema input_receipt: files 包含作者文件的路径和 SHA-256，limits 保留本次核验使用的读取上限。
var input_receipt: Dictionary = {}


# --- 私有变量 ---

## 与工作进程交接时核验实际入口和宿主编译版本。
## [br]
## @api private
var _commit_binding: Dictionary = {}

## 各产物在最终路径上声明的写入约束。
## [br]
## @api private
var _destination_guards: Dictionary = {}

## 编辑器从最终资源读取的 UID，以 Godot 文本形式跨进程传递。
## [br]
## @api private
var _resource_uids: Dictionary = {}

## 导出开始时按项目声明固定的写入范围和文件身份。
## [br]
## @api private
var _targets: Dictionary = {}

## 本次各目标的产物类型及其最终路径。
## [br]
## @api private
var _artifact_paths: Dictionary[String, Dictionary] = {}

## 单目标命令将产物放在 runner_result，批量命令放在各目标结果中。
## [br]
## @api private
var _single: bool = false

## 已保存的项目导表声明。
## [br]
## @api private
var _profile: GFConfigPipelineProfile

## 预览时固定的生成目录，用于提交前复核。
## [br]
## @api private
var _generated_root: String

## 用于核对作者文件的共同输入凭据。
## [br]
## @api private
var _digest: String = ""

## 暂存文件的受限定位器。
## [br]
## @api private
var _staging: _STAGING

## 启动作业时固定的预算及命令参数。
## [br]
## @api private
var _options: Dictionary = {}

## 本次终态中已有已提交且实际变化的 res:// 文件。
## [br]
## @api private
var _scan_after_delivery: bool = false

## 当前目标只待完成事务清理时，恢复后才请求资源发现。
## [br]
## @api private
var _scan_after_recovery: bool = false


# --- 框架内部方法 ---

## 在启动工作进程前，独立从命令和 Profile 固定可写路径。
## [br]
## @api framework_internal
## [br]
## @param arguments: 工作台组装的导出命令。
## [br]
## @param directory: 当前作业目录。
func prepare(arguments: PackedStringArray, directory: String) -> void:
	_staging = _STAGING.new(directory)
	var request: Dictionary = GFConfigPipelineCommand.new()._parse_arguments(arguments, {})
	if not GFVariantData.get_option_bool(request, "success") or request.operation != &"export":
		return
	_options = GFVariantData.get_option_dictionary(request, "options")
	var runner: GFConfigPipelineRunner = GFConfigPipelineRunner.new()
	runner._staging = _staging
	var loaded: Dictionary = runner.load_profile(GFVariantData.get_option_string(request, "profile_path"))
	_profile = loaded.get("profile")
	if _profile == null:
		return
	var profile_script: Script = _profile.get_script()
	if not Engine.is_editor_hint() or profile_script.is_tool():
		var pipeline: GFConfigPipeline = _profile.create_pipeline()
		if pipeline == null:
			return
		_commit_binding = pipeline._delivery_commit(_profile)
		owner = _commit_binding.get("owner")
		if owner == null:
			return
	var helper: GFConfigPipelineArtifactManifest = GFConfigPipelineArtifactManifest.new()
	var captured: Dictionary = helper.capture_inputs(_profile, _options)
	var admission: _ADMISSION = _ADMISSION.new()
	if not admission.admit(_profile, captured).is_empty():
		return
	_digest = GFVariantData.get_option_string(captured, "digest")
	var limits: Dictionary = {}
	for key: String in [
		"max_freshness_file_bytes",
		"max_freshness_total_bytes",
		"max_freshness_entries",
	]:
		if _options.has(key):
			limits[key] = _options[key]
	input_receipt = { "files": GFVariantData.get_option_dictionary(captured, "files"), "limits": limits }
	_single = (
		_options.has("target")
		or (
			not _options.has("targets")
			and _profile.consumer_targets.is_empty()
		)
	)
	var ids: PackedStringArray = []
	if _options.has("targets"):
		ids = GFVariantData.get_option_string(_options, "targets").split(",")
	elif _options.has("target") or _profile.consumer_targets.is_empty():
		var _added: bool = ids.append(GFVariantData.get_option_string(_options, "target"))
	else:
		for declaration: GFConfigPipelineConsumerTarget in _profile.consumer_targets:
			if declaration == null:
				return
			var _added: bool = ids.append(String(declaration.target_id))
	# 宿主只固定命令和已保存声明授权的目标与路径。使用基础路径规则，不实例化业务投影。
	var scope: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	scope.generated_root = _profile.generated_root
	scope.output_path = _profile.output_path
	scope.access_output_path = _profile.access_output_path
	scope.save_options = _profile.save_options
	scope.access_options = _profile.access_options
	var declared: Dictionary[String, GFConfigPipelineConsumerTarget] = {}
	for target: GFConfigPipelineConsumerTarget in _profile.consumer_targets:
		if (
			target == null
			or target.target_id == &""
			or declared.has(String(target.target_id))
		):
			return
		declared[String(target.target_id)] = target
	for raw: String in ids:
		var id: String = raw.strip_edges()
		var known: bool = declared.is_empty() if id.is_empty() else declared.has(id)
		if _targets.has(id) or not known:
			_digest = ""
			return
		var authorization: Dictionary = _options if id.is_empty() else GFConfigPipelineProfile._target_options(
			declared[id],
			_options
		)
		var plan: Dictionary = _EXPORT_PATHS.resolve(
			scope,
			authorization,
			helper
		)
		if not GFVariantData.get_option_bool(plan, "success"):
			return
		_generated_root = plan.generated_root
		var artifacts: Dictionary = plan.artifacts
		if not admission.admit_destinations(
			_generated_root,
			StringName(id),
			artifacts
		).is_empty():
			_digest = ""
			return
		var database_path: String = plan.output_path
		var database_options: Dictionary = plan.save_options
		var access_path: String = plan.access_output_path
		var access_options: Dictionary = plan.access_options
		var effective: Dictionary = plan.options
		var manifest_path: String = GFVariantData.get_option_string(effective, "manifest_path")
		var format: StringName = _EXPORT_PATHS.database_format(database_path, database_options)
		_pin_destination_guard(
			database_path,
			database_options,
			format == &"json"
		)
		if not access_path.is_empty():
			_pin_destination_guard(access_path, access_options)
		if not manifest_path.is_empty():
			_pin_destination_guard(
				manifest_path,
				GFVariantData.get_option_dictionary(effective, "manifest_options")
			)
		var paths: PackedStringArray = plan.paths
		var prior: Dictionary = {}
		for path: String in paths:
			prior[path] = _identity(path) if _accepts_destination(path) else ""
		if format == &"resource" and database_path.get_extension().to_lower() in ["tres", "res"]:
			var uid: int = _DATABASE_UID.for_output(database_path)
			if uid != ResourceUID.INVALID_ID:
				_resource_uids[database_path] = ResourceUID.id_to_text(uid)
			elif database_path.begins_with("res://"):
				prior[database_path] = ""
		_targets[id] = prior
		_artifact_paths[id] = artifacts


## 在启动 worker 前保存本次各路径的资源身份。
## [br]
## @api framework_internal
## [br]
## @param directory: 此作业的私有目录。
## [br]
## @return: 身份已完整写入，或本次没有资源 UID 时返回 true。
func write_resource_uids(directory: String) -> bool:
	if _resource_uids.is_empty():
		return true
	var file: FileAccess = FileAccess.open(
		directory.path_join("resource-uids.json"),
		FileAccess.WRITE
	)
	return file != null and file.store_string(JSON.stringify(_resource_uids))


## 对与未终结事务重叠的输出返回原拥有者及动作，不启动另一次写入。
## [br]
## @api framework_internal
## [br]
## @return: 可用于工作台恢复的命令报告，空表示无冲突。
## [br]
## @schema return: success、exit_code、error 和 runner_result.export_result。
func pending_result() -> Dictionary:
	for id: String in _targets:
		var prior: Dictionary = _targets[id]
		var held: Dictionary = _RECOVERY.find(PackedStringArray(prior.keys()))
		if not held.is_empty():
			owner = held.owner
			return {
				"success": false,
				"exit_code": 1,
				"error": "export_recovery_required",
				"runner_result": { "failed_target": id, "export_result": GFVariantData.get_option_dictionary(held, "report").duplicate(true) },
			}
	return {}


## 在宿主执行最终写入。待恢复时返回本进程拥有的句柄。
## [br]
## @api framework_internal
## [br]
## @param terminal: 已核对作业身份的终态。
## [br]
## @schema terminal: success、dry_run、runner_result 和 prepared_targets。
## [br]
## @return: 包含实际交付状态和恢复信息的命令报告。
## [br]
## @schema return: success、exit_code、error 和 runner_result。
func finish(terminal: Dictionary) -> Dictionary:
	var result: Dictionary = _deliver(terminal)
	if _scan_after_delivery:
		_scan_after_delivery = false
		_request_resource_scan()
	return result


# --- 私有/辅助方法 ---

## 核对整组暂存结果，依次提交每个选中的目标。
## [br]
## @api private
func _deliver(terminal: Dictionary) -> Dictionary:
	var groups: Array = GFVariantData.get_option_array(terminal, "prepared_targets")
	var _removed: bool = terminal.erase("prepared_targets")
	var runner: Dictionary = terminal.runner_result
	var deliveries: Dictionary = runner.targets
	if _single:
		for id: String in _artifact_paths:
			if not GFVariantData.get_option_bool(runner, "dry_run"):
				_describe_artifacts(
					runner,
					id,
					false,
					[]
				)
	else:
		for id: String in deliveries:
			var report: Dictionary = deliveries[id]
			if not GFVariantData.get_option_bool(report, "dry_run"):
				report["success"] = false
				_describe_artifacts(
					report,
					id,
					false,
					[]
				)
	if not GFVariantData.get_option_bool(terminal, "success"):
		return terminal
	if GFVariantData.get_option_bool(terminal, "dry_run"):
		return terminal if groups.is_empty() else _fail(terminal, "unexpected_preview_staging")
	var conflict: Dictionary = pending_result()
	if not conflict.is_empty():
		runner.merge(
			GFVariantData.get_option_dictionary(conflict, "runner_result"),
			true
		)
		return _fail(terminal, "export_recovery_required")
	var seen: Dictionary = {}
	var admission: _ADMISSION = _ADMISSION.new()
	if not _inputs_match(admission) or _targets.is_empty():
		return _fail(terminal, "stale_authoring_inputs")
	for value: Variant in groups:
		var group: Dictionary = GFVariantData.as_dictionary(value)
		var id: String = GFVariantData.get_option_string(group, "id")
		if (
			seen.has(id)
			or GFVariantData.get_option_bool(
				GFVariantData.get_option_dictionary(deliveries, id),
				"dry_run"
			)
			or not _targets.has(id)
			or group.get("inputs") != _digest
		):
			return _fail(terminal, "invalid_staged_target")
		var compiler_files: Dictionary = GFVariantData.get_option_dictionary(group, "compiler_files")
		if not GFConfigPipelineArtifactManifest.new()._files_match(compiler_files, _options):
			return _fail(terminal, "compiler_changed_during_export")
		if not _resolve_owner(
			GFVariantData.get_option_string(group, "commit_script"),
			compiler_files
		):
			return _fail(terminal, "editor_commit_stage_unavailable")
		var conflict_reason: String = admission.admit_compiler(compiler_files)
		if not conflict_reason.is_empty():
			return _fail(terminal, conflict_reason)
		seen[id] = true
		var prior: Dictionary = _targets[id]
		var files: Dictionary = GFVariantData.get_option_dictionary(group, "files")
		var destination_issue: String = admission.admit_destinations(
			_generated_root,
			StringName(id),
			_artifact_paths[id]
		)
		if not destination_issue.is_empty():
			return _fail(terminal, destination_issue)
		if files.size() != prior.size():
			return _fail(terminal, "invalid_staged_outputs")
		if not _staging.matches_plan(
			group,
			_artifact_paths[id]
		):
			return _fail(terminal, "invalid_staged_plan")
		for path: String in prior:
			if (
				not files.has(path)
				or files[path] == ""
				or FileAccess.get_sha256(_staging.file_for(path)) != files[path]
			):
				return _fail(terminal, "staged_output_changed")
			if _resource_uids.has(path):
				var staged_uid: int = _DATABASE_UID.read(_staging.file_for(path))
				if ResourceUID.id_to_text(staged_uid) != _resource_uids[path]:
					return _fail(terminal, "staged_resource_uid_changed")
			if (
				prior[path] == ""
				or not _accepts_destination(path)
				or _identity(path) != prior[path]
			):
				return _fail(terminal, "export_destination_changed")
	for id: String in _targets:
		if not seen.has(id):
			var target: Dictionary = GFVariantData.get_option_dictionary(deliveries, id)
			if GFVariantData.get_option_bool(target, "dry_run"):
				continue
			return _fail(terminal, "missing_staged_target")
	for value: Variant in groups:
		var group: Dictionary = GFVariantData.as_dictionary(value)
		var id: String = GFVariantData.get_option_string(group, "id")
		var report: Dictionary = runner if _single else deliveries.get(id, {})
		var receipt: Dictionary = _install(
			report,
			id,
			GFVariantData.get_option_dictionary(group, "files"),
			GFVariantData.get_option_dictionary(group, "compiler_files"),
			admission
		)
		if not GFVariantData.get_option_bool(receipt, "ok"):
			var destinations: Dictionary = _targets[id]
			_RECOVERY.retain(
				PackedStringArray(destinations.keys()),
				owner,
				receipt,
				_scan_after_recovery
			)
			runner["export_result"] = receipt
			runner["failed_target"] = id
			return _fail(
				terminal,
				GFVariantData.get_option_string(
					receipt,
					"status",
					"export_delivery_failed"
				)
			)
		if not _single:
			report["success"] = true
	return terminal


## 按宿主批准的路径及事务内实际复制的文件生成终态；暂存成功不能算作交付。
## [br]
## @api private
func _describe_artifacts(
	report: Dictionary,
	id: String,
	delivered: bool,
	written: PackedStringArray
) -> void:
	var paths: Dictionary = _artifact_paths.get(id, {})
	report["written"] = not written.is_empty()
	const RESULT_KEYS: Dictionary = {
		"output_path": "save_result",
		"access_output_path": "access_result",
		"manifest_path": "manifest_result",
	}
	for role: String in paths:
		var path: String = paths[role]
		var copied: bool = written.has(path)
		var status: String = "not_delivered"
		if delivered:
			status = "written" if copied else "unchanged"
		report[RESULT_KEYS[role]] = {
			"path": path,
			"output_path": path,
			"success": delivered,
			"written": copied,
			"status": status,
		}
	if not _single:
		report["output_path"] = GFVariantData.get_option_string(paths, "output_path")
		report["access_output_path"] = GFVariantData.get_option_string(paths, "access_output_path")
		report["manifest_path"] = GFVariantData.get_option_string(paths, "manifest_path")


## 宿主终态至多请求一次资源发现。
## [br]
## @api private
func _request_resource_scan() -> void:
	preload("../gf_config_resource_scan.gd").request()


## 仅允许实际声明的提交阶段接管宿主事务。
## [br]
## @api private
func _resolve_owner(expected: String, compiler_files: Dictionary) -> bool:
	var builtin: Script = GFConfigPipelineCommitStage
	if owner == null:
		if expected != builtin.resource_path:
			return false
		owner = GFConfigPipelineCommitStage.new()
	var implementation: Script = owner.get_script()
	if implementation == GFConfigPipelineCommitStage:
		return expected == builtin.resource_path
	if expected.is_empty() or expected != _commit_binding.get("entry"):
		return false
	if Engine.is_editor_hint() and not implementation.is_tool():
		return false
	var hosts: Dictionary = GFVariantData.get_option_dictionary(_commit_binding, "hosts")
	for path: String in hosts:
		var digests: Array = hosts[path]
		if not digests.has(compiler_files.get(path)):
			return false
	return not hosts.is_empty()


## 在快照与终结之间复制并核实暂存产物，失败时恢复同一目标。
## [br]
## @api private
func _install(
	report: Dictionary,
	id: String,
	files: Dictionary,
	compiler_files: Dictionary,
	admission: _ADMISSION
) -> Dictionary:
	_scan_after_recovery = false
	var written: PackedStringArray = []
	var changed_resource: bool = false
	var prior: Dictionary = _targets[id]
	var paths: PackedStringArray = PackedStringArray(prior.keys())
	for path: String in paths:
		if not _accepts_destination(path) or _identity(path) != prior[path]:
			return { "ok": false, "status": "export_destination_changed" }
	var path_issue: String = admission.recheck(paths)
	if not path_issue.is_empty():
		return { "ok": false, "status": path_issue }
	if not GFConfigPipelineArtifactManifest.new()._files_match(compiler_files, _options):
		return { "ok": false, "status": "compiler_changed_during_export" }
	var transaction: Dictionary = owner.begin(
		paths,
		{
			"allowed_roots": PackedStringArray([_generated_root]),
		}
	)
	if not GFVariantData.get_option_bool(transaction, "ok"):
		return transaction
	var error: String = ""
	if owner.get_script() != GFConfigPipelineCommitStage:
		error = admission.recheck(paths)
		if error.is_empty() and not GFConfigPipelineArtifactManifest.new()._files_match(compiler_files, _options):
			error = "compiler_changed_during_export"
	for path: String in paths:
		if not error.is_empty():
			break
		if not _accepts_destination(path) or _identity(path) != prior[path]:
			error = "export_destination_changed"
			break
		if files[path] == prior[path]:
			continue
		var mkdir: Error = DirAccess.make_dir_recursive_absolute(path.get_base_dir())
		if (
			mkdir != OK
			or DirAccess.copy_absolute(
				_staging.file_for(path),
				path
			) != OK
			or _identity(path) != files[path]
		):
			error = "staged_output_copy_failed"
			break
		var _added: bool = written.append(path)
		if path.begins_with("res://"):
			changed_resource = true
	if error.is_empty() and not GFConfigPipelineArtifactManifest.new()._files_match(compiler_files, _options):
		error = "compiler_changed_during_export"
	if error.is_empty():
		error = admission.recheck(paths)
	if error.is_empty() and _inputs_match():
		var completed: Dictionary = owner.complete(transaction)
		if changed_resource and GFVariantData.get_option_bool(
			_options,
			"scan_filesystem",
			true
		):
			if GFVariantData.get_option_bool(completed, "ok"):
				_scan_after_delivery = true
			elif GFVariantData.get_option_string(completed, "recovery_action") == "complete":
				_scan_after_recovery = true
		_describe_artifacts(
			report,
			id,
			true,
			written
		)
		completed["written_paths"] = written
		return completed
	var rollback: Dictionary = owner.rollback(transaction)
	if not GFVariantData.get_option_bool(rollback, "ok"):
		return rollback
	return { "ok": false, "status": error if not error.is_empty() else "stale_authoring_inputs" }


## 从固定计划中只保留针对最终文件的约束；文本摘要仅用于采用文本写入器的产物。
## [br]
## @api private
func _pin_destination_guard(
	path: String,
	options: Dictionary,
	text: bool = true
) -> void:
	var guard: Dictionary = {}
	if options.has("allowed_roots"):
		guard["allowed_roots"] = options["allowed_roots"]
	if text and options.has("expected_previous_sha256"):
		guard["expected_previous_sha256"] = options["expected_previous_sha256"]
	if not guard.is_empty():
		_destination_guards[path] = guard.duplicate(true)


## 在读取旧文件和实际安装前核对宿主持有的项目规则。
## [br]
## @api private
func _accepts_destination(path: String) -> bool:
	if not _EXPORT_PATHS.accepts_destination(_generated_root, path):
		return false
	if not _destination_guards.has(path):
		return true
	var guard: Dictionary = _destination_guards[path]
	return preload("res://addons/gf/kernel/editor/gf_generated_artifact_report.gd").destination_matches(path, guard)


## 区分文件缺失和无法读取摘要。
## [br]
## @api private
func _identity(path: String) -> String:
	if DirAccess.dir_exists_absolute(path):
		return ""
	return FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "missing"


## 每次最终交付均复核作者输入。
## [br]
## @api private
func _inputs_match(admission: _ADMISSION = _ADMISSION.new()) -> bool:
	if _profile == null or _digest.is_empty():
		return false
	var capture: Dictionary = GFConfigPipelineArtifactManifest.new().capture_inputs(_profile, _options)
	return (
		GFVariantData.get_option_bool(capture, "success")
		and capture.get("digest") == _digest
		and admission.admit(_profile, capture).is_empty()
		and admission.accepts_root(_generated_root)
	)


## 将宿主错误保留在工作台实际读取的控制字段中。
## [br]
## @api private
func _fail(terminal: Dictionary, reason: String) -> Dictionary:
	terminal["success"] = false
	terminal["exit_code"] = 1
	terminal["error"] = reason
	return terminal
