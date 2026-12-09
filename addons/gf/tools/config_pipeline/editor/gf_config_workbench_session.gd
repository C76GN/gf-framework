@tool

# 工作台草稿、显式保存、调用参数和恢复状态；执行使用同一个 CLI Command/Runner。
extends RefCounted


# --- 常量 ---

## 新草稿使用版本化预设；当前会话不在保存时重新覆盖用户编辑值。
## [br]
## @api private
const _PRESET_SCRIPT = preload("res://addons/gf/tools/config_pipeline/editor/gf_config_workbench_preset.gd")

## 与 CLI 共用的执行入口；工作台只构造参数并保留其原始报告。
## [br]
## @api private
const _COMMAND_SCRIPT = preload("res://addons/gf/tools/config_pipeline/gf_config_pipeline_command.gd")

## 保存 Profile 前解析目标路径，沿用导表管线的输出边界检查。
## [br]
## @api private
const _OUTPUT_PATH_POLICY_SCRIPT = preload("res://addons/gf/tools/config_pipeline/gf_config_pipeline_output_path_policy.gd")

## 工作台同步执行的来源数量上限；更大批次交由独立 CLI 处理。
## [br]
## @api private
const _MAX_SOURCES: int = 16

## 单个来源的字节准入上限，同时传给 CLI；不承诺解析时长或内存上限。
## [br]
## @api private
const _MAX_SOURCE_BYTES: int = 2 * 1024 * 1024

## 工作台准入时所有来源的累计字节上限，防止逐文件合规却形成过大同步批次。
## [br]
## @api private
const _MAX_TOTAL_BYTES: int = 8 * 1024 * 1024


# --- 私有变量 ---

## 页面独占的可编辑草稿；加载时复制来源和 Schema，get_profile 返回此可变对象。
## [br]
## @api private
var _profile: GFConfigPipelineProfile = null

## 已采用的保存路径；新建草稿为空，保存完成或恢复完成后才更新。
## [br]
## @api private
var _profile_path: String = ""

## 最近接受的磁盘 Profile 摘要；保存和执行前用它拒绝外部修改后的旧草稿。
## [br]
## @api private
var _saved_digest: String = ""

## 草稿是否需要显式保存；事务完成后仍有新编辑或磁盘摘要不符时保持为 true。
## [br]
## @api private
var _dirty: bool = false

## 执行结果是否过期，与草稿是否已保存独立；编辑、恢复或输入变化会重新置位。
## [br]
## @api private
var _stale: bool = true

## 当前加载、准入或执行报告；get_state 返回其中同一字典，不提供隔离副本。
## [br]
## @api private
var _result: Dictionary = {}

## 最近成功只读操作的作者输入凭据；写入后清除，外部变更不能沿用旧预览。
## [br]
## @api private
var _preview_input_digest: String = ""

## 上次批次预览采用的当前清单摘要。
## [br]
## @api private
var _preview_release_base: String = ""

## 上次批次预览对应的 Profile 路径。
## [br]
## @api private
var _preview_release_path: String = ""

## 执行前捕获的 Profile、资源依赖和来源摘要，用于事后及定时新鲜度复核。
## [br]
## @api private
var _input_digests: Dictionary = {}

## 后台执行使用文件元数据提示过期，精确内容摘要由编译进程核对。
## [br]
## @api private
var _background_inputs: bool = false

## 后端尚需恢复的事务报告；保留其原始句柄和终态动作，未解决前拒绝新的保存与执行。
## [br]
## @api private
var _recovery_result: Dictionary = {}

## 每次草稿编辑递增；保存后的确认只清除对应版本的脏状态，不吞掉较晚编辑。
## [br]
## @api private
var _edit_revision: int = 0

## 文件已写出但事务清理未完成时保存的草稿身份、版本与摘要；仅匹配事务恢复成功后确认保存。
## [br]
## @api private
var _pending_profile_save: Dictionary = {}


# --- 框架内部方法 ---

## 获取仅属于本页面的工作草稿；调用方修改后必须调用 mark_changed。
## [br]
## @api framework_internal
## [br]
## @return: 草稿或 null。
func get_profile() -> GFConfigPipelineProfile:
	return _profile


## 返回保存、新鲜度和执行结果三个独立维度。
## [br]
## @api framework_internal
## [br]
## @return: 当前快照。
## [br]
## @schema return: Dictionary，包含 profile_path、dirty、stale、result、recovery_required。
func get_state() -> Dictionary:
	return {
		"profile_path": _profile_path,
		"dirty": _dirty,
		"stale": _stale,
		"result": _result,
		"recovery_required": GFVariantData.get_option_bool(_recovery_result, "recovery_required"),
	}


## 采用新建预设；不保存任何文件。
## [br]
## @api framework_internal
## [br]
## @param source_path: 来源路径。
## [br]
## @param database_name: 任务名称。
## [br]
## @param output_root: 输出根。
func create_profile(
	source_path: String,
	database_name: String,
	output_root: String
) -> void:
	_profile = _PRESET_SCRIPT.make_profile(
		source_path,
		database_name,
		output_root
	)
	_profile_path = ""
	_saved_digest = ""
	_preview_input_digest = ""
	_result = {}
	mark_changed()


## 从磁盘加载并受控复制 Profile、来源和 Schema；复制失败保留原草稿及保存身份。
## [br]
## @api framework_internal
## [br]
## @param path: Profile 路径。
## [br]
## @return: 是否成功。
func load_profile(path: String) -> bool:
	var loaded: Dictionary = GFConfigPipelineRunner.new().load_profile(path)
	var value: Variant = loaded.get("profile")
	if not (value is GFConfigPipelineProfile):
		_result = loaded
		return false
	var original: GFConfigPipelineProfile = value
	var editor_error: Variant = _check_editor_resources(original)
	if not GFDiagnosticMessage.raw_text(editor_error).is_empty():
		_result = { "success": false }
		GFDiagnosticMessage.set_field(
			_result,
			"error",
			editor_error
		)
		return false
	var candidate: GFConfigPipelineProfile = original.duplicate_profile()
	if candidate == null:
		_result = {
			"success": false,
			"error_code": "profile_copy_failed",
			"error": "Cannot copy the Profile or its source schemas within the type graph limits.",
		}
		return false
	_profile = candidate
	_profile_path = path
	_saved_digest = FileAccess.get_sha256(path)
	_preview_input_digest = ""
	_dirty = false
	_stale = true
	_result = {}
	return true


## 将草稿标为未保存，并使旧结果过期。
## [br]
## @api framework_internal
func mark_changed() -> void:
	_edit_revision += 1
	_dirty = true
	_stale = true


## 关闭已由调用方处理保存/放弃选择的任务；不会删除磁盘 Profile。
## [br]
## @api framework_internal
func clear_profile() -> void:
	_profile = null
	_profile_path = ""
	_saved_digest = ""
	_preview_input_digest = ""
	_dirty = false
	_stale = true
	_result = {}
	_input_digests.clear()


## 显式保存草稿。原文件变化或新路径已存在时拒绝覆盖；Schema 以草稿副本嵌入。
## [br]
## @api framework_internal
## [br]
## @param path: 新建或另存路径；空值表示原路径。
## [br]
## @return: 保存或恢复报告。
## [br]
## @schema return: Dictionary，包含 success、error 和 transaction_result。
func save_profile(path: String = "") -> Dictionary:
	var target: String = path if not path.is_empty() else _profile_path
	if (
		_profile == null
		or target.is_empty()
		or not target.ends_with(".tres")
	):
		return { "success": false, "error": "Select a .tres Profile path." }
	var resolved: Dictionary = _OUTPUT_PATH_POLICY_SCRIPT.resolve_output_path(
		target,
		{},
		"Profile "
	)
	if not GFVariantData.get_option_bool(resolved, "success"):
		return resolved
	target = GFVariantData.get_option_string(resolved, "path")
	if target.begins_with("res://.godot/"):
		return { "success": false, "error": "Save the Profile in a user-owned project directory." }
	if get_state()["recovery_required"]:
		return { "success": false, "error": "Resolve the pending file transaction first." }
	if (
		FileAccess.file_exists(target)
		and (
			target != _profile_path
			or FileAccess.get_sha256(target) != _saved_digest
		)
	):
		return { "success": false, "error": "The Profile changed on disk or the destination already exists. Reload or save to a new path.", }
	var transaction: Dictionary = GFArtifactWriteTransaction.begin(
		PackedStringArray([target]),
		{
			"allowed_roots": ["res://", "user://"],
		}
	)
	if not GFVariantData.get_option_bool(transaction, "ok"):
		adopt_recovery_report(transaction)
		return {
			"success": false,
			"error": "Profile transaction could not begin.",
			"transaction_result": transaction,
		}
	var mkdir_error: Error = DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(target.get_base_dir()))
	var saved_profile: GFConfigPipelineProfile = _profile
	var saved_revision: int = _edit_revision
	var save_error: Error = mkdir_error if mkdir_error != OK else ResourceSaver.save(saved_profile, target)
	var written_digest: String = FileAccess.get_sha256(target) if save_error == OK else ""
	var final_result: Dictionary = (GFArtifactWriteTransaction.complete(transaction) if save_error == OK else GFArtifactWriteTransaction.rollback(transaction))
	_recovery_result = final_result
	var success: bool = save_error == OK and GFVariantData.get_option_bool(final_result, "ok")
	if success:
		_finalize_profile_save(
			saved_profile,
			target,
			written_digest,
			saved_revision
		)
	elif (
		save_error == OK
		and GFVariantData.get_option_bool(final_result, "recovery_required")
		and GFVariantData.get_option_string(final_result, "recovery_action") == "complete"
	):
		_pending_profile_save = {
			"profile": saved_profile,
			"path": target,
			"digest": written_digest,
			"revision": saved_revision,
			"transaction_id": GFVariantData.get_option_string(transaction, "transaction_id"),
		}
	return {
		"success": success,
		"error": (
			""
			if success
			else (
				error_string(save_error)
				if save_error != OK
				else "Profile transaction cleanup requires recovery."
			)
		),
		"transaction_result": final_result,
	}


## 使用保存的 Profile 与显式执行参数调用既有 Command；严格模式先结算诊断再提交。
## [br]
## @api framework_internal
## [br]
## @param operation: build、export 或 inspect；inspect 只返回本次校验通过的结构与来源。
## [br]
## @param options: 本次执行开关。
## [br]
## @schema options: Dictionary，支持 dry_run、changed_only、write_manifest、strict。
## [br]
## @return: 原始 Command 报告，附 elapsed_msec。
## [br]
## @schema return: Dictionary，与 GFConfigPipelineCommand.run 相同。
func run_operation(operation: String, options: Dictionary) -> Dictionary:
	var admission: Dictionary = get_admission_report()
	if not GFVariantData.get_option_bool(admission, "success"):
		_result = admission
		return admission
	if _dirty or _profile_path.is_empty():
		_result = { "success": false, "error": "Save the Profile before running." }
		return _result
	if FileAccess.get_sha256(_profile_path) != _saved_digest:
		_stale = true
		_result = { "success": false, "error": "The saved Profile changed on disk. Reload it before running." }
		return _result
	_background_inputs = false
	var before_inputs: Dictionary = _capture_inputs()
	var start_usec: int = Time.get_ticks_usec()
	_result = _COMMAND_SCRIPT.new().run(
		make_arguments(operation, options),
		{ "report_rule_source": true, }
	)
	_result["elapsed_msec"] = float(Time.get_ticks_usec() - start_usec) / 1000.0
	var runner_result: Dictionary = GFVariantData.get_option_dictionary(_result, "runner_result")
	_recovery_result = GFVariantData.get_option_dictionary(runner_result, "export_result")
	_input_digests = before_inputs
	_stale = before_inputs != _capture_inputs()
	if runner_result.has("release_action"):
		_remember_reviewed_batch(_result, runner_result)
		return _result
	_preview_release_base = ""
	_preview_release_path = ""
	var writing: bool = operation in [
		"export",
		"publish",
		"register-ids",
	] and not GFVariantData.get_option_bool(options, "dry_run")
	if GFVariantData.get_option_bool(_result, "success"):
		if writing:
			_preview_input_digest = ""
		elif not _stale:
			var loaded: Dictionary = GFConfigPipelineRunner.new().load_profile(_profile_path)
			var raw_profile: Variant = loaded.get("profile")
			if raw_profile is GFConfigPipelineProfile:
				var saved_profile: GFConfigPipelineProfile = raw_profile
				var captured: Dictionary = GFConfigPipelineArtifactManifest.new().capture_inputs(saved_profile)
				_preview_input_digest = GFVariantData.get_option_string(captured, "digest") if GFVariantData.get_option_bool(captured, "success") else ""
	return _result


## 构建 CLI 参数数组；UI 与复制命令使用同一数组。
## [br]
## @api framework_internal
## [br]
## @param operation: 执行操作。
## [br]
## @param options: 本次执行开关。
## [br]
## @schema options: Dictionary，支持 dry_run、changed_only、write_manifest、strict。
## [br]
## @return: 不包含 shell 语法的参数数组。
func make_arguments(operation: String, options: Dictionary) -> PackedStringArray:
	var arguments: PackedStringArray = [
		"--profile",
		_profile_path,
		"--operation",
		operation,
		"--json",
	]
	for option: String in [
		"dry_run",
		"register_ids",
		"changed_only",
		"write_manifest",
		"strict",
	]:
		if GFVariantData.get_option_bool(options, option):
			var _appended: bool = arguments.append("--" + option.replace("_", "-"))
	for option: String in [
		"target",
		"targets",
		"candidate_batch",
		"baseline_profile",
	]:
		var value: String = GFVariantData.get_option_string(options, option)
		if not value.is_empty():
			arguments.append_array(["--" + option.replace("_", "-"), value])
	if (
		operation in [
			"export",
			"publish",
			"register-ids",
		]
		and not GFVariantData.get_option_bool(options, "dry_run")
		and not _preview_input_digest.is_empty()
		and (
			operation == "publish"
			or _preview_release_path.is_empty()
		)
	):
		var previous_run: Dictionary = GFVariantData.get_option_dictionary(_result, "runner_result")
		if (
			operation == "publish"
			and not options.has("candidate_batch")
			and previous_run.get("release_action") == "compile"
			and _preview_release_path == _profile_path
		):
			var candidate: Dictionary = GFVariantData.get_option_dictionary(previous_run, "manifest")
			var requested_targets: String = GFVariantData.get_option_string(
				options,
				"targets",
				GFVariantData.get_option_string(options, "target")
			)
			var selected: PackedStringArray = requested_targets.split(",", false)
			for index: int in selected.size():
				selected[index] = selected[index].strip_edges()
			selected.sort()
			var compiled: PackedStringArray = PackedStringArray(GFVariantData.get_option_dictionary(candidate, "targets").keys())
			compiled.sort()
			if selected.is_empty():
				for consumer: GFConfigPipelineConsumerTarget in _profile.consumer_targets:
					if consumer != null:
						var _added: bool = selected.append(String(consumer.target_id))
				if selected.is_empty():
					var _default_added: bool = selected.append("default")
				selected.sort()
			if selected == compiled:
				arguments.append_array(["--candidate-batch", GFVariantData.get_option_string(candidate, "batch_id")])
		arguments.append_array(["--expected-input-digest", _preview_input_digest])
		if (
			operation == "publish"
			and not _preview_release_base.is_empty()
			and _preview_release_path == _profile_path
		):
			arguments.append_array(["--expected-release-base", _preview_release_base])
	if not GFVariantData.get_option_bool(options, "background") and not arguments.has("--candidate-batch"):
		arguments.append_array(
			[
				"--max-validation-cells",
				"4000",
				"--max-source-bytes",
				str(_MAX_SOURCE_BYTES),
			]
		)
	return arguments


## 检查工作台来源和资源。后台批次由独立编译进程执行 Profile 的预算。
## [br]
## @param background: 是否执行已保存的后台批次。
## [br]
## @api framework_internal
## [br]
## @return: 有界来源准入报告。
## [br]
## @schema return: Dictionary，包含 success、error、source_count、total_bytes。
func get_admission_report(background: bool = false) -> Dictionary:
	if (
		_profile == null
		or _profile.sources.is_empty()
		or (
			not background
			and _profile.sources.size() > _MAX_SOURCES
		)
	):
		return { "success": false, "error": "The workbench supports 1–16 sources. Use the CLI for larger batches." }
	if GFVariantData.get_option_bool(_recovery_result, "recovery_required"):
		return { "success": false, "error": "A file transaction requires recovery before another operation." }
	var editor_error: Variant = _check_editor_resources(_profile)
	if not GFDiagnosticMessage.raw_text(editor_error).is_empty():
		var rejected: Dictionary = { "success": false }
		GFDiagnosticMessage.set_field(
			rejected,
			"error",
			editor_error
		)
		return rejected
	if background:
		if (
			_dirty
			or _profile_path.is_empty()
			or _saved_digest != FileAccess.get_sha256(_profile_path)
		):
			return { "success": false, "error": "Save or reload the Profile before running." }
		return { "success": true, "source_count": _profile.sources.size() }
	var total: int = 0
	for source: GFConfigPipelineTableSource in _profile.sources:
		if source == null:
			return { "success": false, "error": "A table source is null." }
		var file: FileAccess = FileAccess.open(source.source_path, FileAccess.READ)
		if file == null:
			var rejected: Dictionary = { "success": false }
			GFDiagnosticMessage.set_field(
				rejected,
				"error",
				GFDiagnosticMessage.create(
					"config_pipeline.cannot_read_source",
					"Cannot read source: %s",
					[source.source_path]
				)
			)
			return rejected
		var size: int = file.get_length()
		file.close()
		total += size
		if size > _MAX_SOURCE_BYTES or total > _MAX_TOTAL_BYTES:
			return { "success": false, "error": "Workbench limit: 2 MiB per file, 8 MiB total. Use the CLI for larger inputs.", }
	return {
		"success": true,
		"source_count": _profile.sources.size(),
		"total_bytes": total,
	}


## 重新核对有界输入摘要；只将旧结果变为过期，不自动执行。
## [br]
## @api framework_internal
func refresh_freshness() -> void:
	if _stale or _input_digests.is_empty():
		return
	if not GFVariantData.get_option_bool(
		get_admission_report(_background_inputs),
		"success"
	) or _capture_inputs(_background_inputs) != _input_digests:
		_stale = true


## 接管创建样例时尚未终结的事务报告，供同一恢复入口继续处理。
## [br]
## @api framework_internal
## [br]
## @param report: 样例或文件提交返回的真实事务报告。
## [br]
## @schema report: Dictionary，包含 recovery_required、recovery_action、recovery_transaction。
func adopt_recovery_report(report: Dictionary) -> void:
	if GFVariantData.get_option_bool(report, "recovery_required"):
		_recovery_result = report


## 重试后端要求的终态动作，保留 opaque 恢复句柄。
## [br]
## @api framework_internal
## [br]
## @return: 恢复报告。
## [br]
## @schema return: Dictionary，GFArtifactWriteTransaction 恢复结果。
func recover() -> Dictionary:
	var transaction: Dictionary = GFVariantData.get_option_dictionary(_recovery_result, "recovery_transaction")
	var action: String = GFVariantData.get_option_string(_recovery_result, "recovery_action")
	if transaction.is_empty() or action not in ["complete", "rollback"]:
		return { "ok": false, "error": "No pending recovery." }
	_recovery_result = (GFArtifactWriteTransaction.complete(transaction) if action == "complete" else GFArtifactWriteTransaction.rollback(transaction))
	if GFVariantData.get_option_bool(_recovery_result, "ok"):
		if (
			action == "complete"
			and not _pending_profile_save.is_empty()
			and (GFVariantData.get_option_string(transaction, "transaction_id") == GFVariantData.get_option_string(_pending_profile_save, "transaction_id"))
		):
			var saved_profile: GFConfigPipelineProfile = _pending_profile_save.get("profile")
			_finalize_profile_save(
				saved_profile,
				GFVariantData.get_option_string(_pending_profile_save, "path"),
				GFVariantData.get_option_string(_pending_profile_save, "digest"),
				GFVariantData.get_option_int(_pending_profile_save, "revision")
			)
		_pending_profile_save.clear()
	_stale = true
	return _recovery_result


## 将独立工作进程完成的同一份报告交给工作台。
## [br]
## @api framework_internal
## [br]
## @param result: 命令的 JSON 结果。
## [br]
## @schema result: success、runner_result、dry_run 和 error。
## [br]
## @param captured_inputs: 启动工作进程时保存的文件状态。
## [br]
## @schema captured_inputs: 路径映射到修改时间、字节长度或缺失标记。
func adopt_release_result(result: Dictionary, captured_inputs: Dictionary) -> void:
	_result = result
	var runner: Dictionary = GFVariantData.get_option_dictionary(result, "runner_result")
	_recovery_result = GFVariantData.get_option_dictionary(runner, "export_result")
	_background_inputs = true
	_input_digests = captured_inputs
	_remember_reviewed_batch(result, runner)
	_stale = _dirty or captured_inputs != _capture_inputs(true)


## 返回交给后台发布进程前固定的来源身份。
## [br]
## @api framework_internal
## [br]
## @return: 输入路径与摘要。
## [br]
## @schema return: String 路径到修改时间与字节数、missing 或 unreadable 的映射。
func capture_release_inputs() -> Dictionary:
	return _capture_inputs(true)


# --- 私有/辅助方法 ---

## 捕获编译或预览时见到的输入及发布基线，用于下次显式发布。
## [br]
## @api private
func _remember_reviewed_batch(result: Dictionary, runner: Dictionary) -> void:
	var manifest: Dictionary = GFVariantData.get_option_dictionary(runner, "manifest")
	var reviewed: bool = GFVariantData.get_option_bool(result, "success") and str(
		runner.get(
			"release_action",
			runner.get("operation", "")
		)
	) in ["compile", "preview"]
	_preview_input_digest = GFVariantData.get_option_string(manifest, "input_digest") if reviewed else ""
	_preview_release_base = str(manifest.get("baseline_sha256", "")) if not _preview_input_digest.is_empty() else ""
	_preview_release_path = _profile_path


## 仅确认仍属于当前草稿的写入；编辑版本或磁盘内容已改变时保留脏状态，避免恢复旧事务覆盖新草稿状态。
## [br]
## @api private
func _finalize_profile_save(
	saved_profile: GFConfigPipelineProfile,
	path: String,
	digest: String,
	revision: int
) -> void:
	# 清理完成只确认实际写入的草稿与摘要；稍后编辑和外部磁盘修改仍需用户处理。
	if _profile != saved_profile:
		return
	_profile_path = path
	_saved_digest = digest
	_dirty = (
		_edit_revision != revision
		or digest.is_empty()
		or not FileAccess.file_exists(path)
		or FileAccess.get_sha256(path) != digest
	)
	_stale = true


## 编辑器内检查 Profile、Schema 及校验规则的脚本是否支持 @tool；不支持时返回首个原因，引导改走 CLI。
## [br]
## @api private
func _check_editor_resources(profile: GFConfigPipelineProfile) -> Variant:
	if not _is_editor_context():
		return ""
	var resources: Array[Resource] = [profile]
	resources.append_array(profile.consumer_targets)
	for source: GFConfigPipelineTableSource in profile.sources:
		if source == null:
			continue
		resources.append(source)
		if source.schema == null:
			continue
		var schema: GFConfigTableSchema = source.schema
		resources.append(schema)
		resources.append_array(schema.columns)
		resources.append_array(schema.indexes)
		resources.append_array(schema.references)
		resources.append_array(schema.record_validation_rules)
		resources.append_array(schema.table_validation_rules)
		for column: GFConfigTableColumn in schema.columns:
			if column != null:
				resources.append_array(column.validation_rules)
				resources.append_array(column.element_validation_rules)
	if not _append_structured_editor_resources(resources):
		return "Configuration type resources exceed the editor admission budget. Use the CLI with explicit limits."
	for resource: Resource in resources:
		if resource == null:
			continue
		var script_value: Variant = resource.get_script()
		if script_value is Script:
			var script: Script = script_value
			if not script.is_tool():
				return GFDiagnosticMessage.create(
					"config_pipeline.editor.tool_required",
					"Editor execution requires @tool on configuration Resources and custom rules. Use the CLI for: %s",
					[script.resource_path]
				)
	return ""


## 保持生产环境使用真实编辑器标志，允许 headless 测试复用同一准入分支。
## [br]
## @api private
func _is_editor_context() -> bool:
	return Engine.is_editor_hint()


## 只读取固定类型字段枚举嵌套资源，先检查脚本再允许编译器调用规则，避免非 tool 规则先被执行。
## [br]
## @api private
func _append_structured_editor_resources(resources: Array[Resource]) -> bool:
	var budget: GFConfigWorkBudget = GFConfigWorkBudget.new()
	var seen: Dictionary = {}
	var index: int = 0
	while index < resources.size():
		if not budget.consume_work(1, "workbench.type_resources"):
			return false
		var resource: Resource = resources[index]
		index += 1
		if resource == null or seen.has(resource.get_instance_id()):
			continue
		seen[resource.get_instance_id()] = true
		var children: Array[Resource] = []
		if resource is GFConfigTableColumn:
			var column: GFConfigTableColumn = resource
			children.append(column.type_definition)
			children.append_array(column.validation_rules)
			children.append_array(column.element_validation_rules)
		elif resource is GFConfigTypeDefinition:
			var definition: GFConfigTypeDefinition = resource
			children.append_array(definition.fields)
			children.append(definition.base_type)
			children.append(definition.element_type)
			children.append(definition.map_value_type)
			children.append_array(definition.variants)
		if not budget.admit_value(children, "workbench.type_resources"):
			return false
		resources.append_array(children)
	return true


## 为当前已保存任务收集路径到文件摘要的映射，覆盖 Profile 依赖及各数据源；只用于结果新鲜度判断。
## [br]
## @api private
func _capture_inputs(metadata_only: bool = false) -> Dictionary:
	var result: Dictionary = { _profile_path: _file_identity(_profile_path, metadata_only) }
	_capture_resource_dependencies(
		_profile_path,
		result,
		metadata_only
	)
	for source: GFConfigPipelineTableSource in _profile.sources:
		if source != null:
			result[source.source_path] = _file_identity(source.source_path, metadata_only)
	if not _profile.stable_id_registry_path.is_empty():
		result[_profile.stable_id_registry_path] = _file_identity(_profile.stable_id_registry_path, metadata_only)
	return result


## 选择轻量新鲜度提示或供同步操作使用的完整摘要。
## [br]
## @api private
func _file_identity(path: String, metadata_only: bool) -> Variant:
	if not FileAccess.file_exists(path):
		return "missing"
	if not metadata_only:
		return FileAccess.get_sha256(path)
	var file: FileAccess = FileAccess.open(path, FileAccess.READ)
	if file == null:
		return "unreadable"
	var size: int = file.get_length()
	file.close()
	return [FileAccess.get_modified_time(path), size]


## 按 ResourceLoader 依赖信息递归记录 tres/res/gd 摘要；已记录路径终止递归，脚本只取摘要不继续展开。
## [br]
## @api private
func _capture_resource_dependencies(
	path: String,
	result: Dictionary,
	metadata_only: bool
) -> void:
	for dependency: String in ResourceLoader.get_dependencies(path):
		var dependency_path: String = dependency.get_slice(
			"::",
			dependency.get_slice_count("::") - 1
		)
		if result.has(dependency_path) or dependency_path.get_extension() not in [
			"tres",
			"res",
			"gd",
		]:
			continue
		result[dependency_path] = _file_identity(dependency_path, metadata_only)
		if dependency_path.get_extension() != "gd":
			_capture_resource_dependencies(
				dependency_path,
				result,
				metadata_only
			)
