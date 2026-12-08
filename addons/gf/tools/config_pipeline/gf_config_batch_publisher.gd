@tool
# 多消费方发布协议。每次从同一份封存作者 IR 生成不可变批次。
extends RefCounted


# --- 常量 ---

## 以完整整数、严格重复键策略及制作期预算读取批次元数据。
## [br]
## @api private
const _JSON_OPTIONS: Dictionary = {
	"exact_integers": true,
	"reject_duplicate_members": true,
	"include_content_sha256": true,
	"max_bytes": 67108864,
	"max_nodes": 4194304,
}

## 按作者记录身份计算两次发布之间的差异。
## [br]
## @api private
const _DIFF = preload("gf_config_release_diff.gd")


# --- 私有变量 ---

## 本次候选批次的物理位置。
## [br]
## @api private
var _stage: String = ""

## 当前对象是否仍拥有安全清理候选目录的资格。
## [br]
## @api private
var _owns_stage: bool = false

## 本次目标集合的当前清单路径。
## [br]
## @api private
var _current: String = ""

## 预览时只计算发布结果。
## [br]
## @api private
var _dry: bool = false

## 记录共同身份、目标及逐项凭据的批次清单。
## [br]
## @api private
var _manifest: Dictionary = {}

## 累计作者和消费方投影的验证结果。
## [br]
## @api private
var _report: Dictionary = {}

## 作者库可精确序列化的快照。
## [br]
## @api private
var _snapshot: Dictionary = {}

## 与上一次成功批次比较的变更报告。
## [br]
## @api private
var _diff: Dictionary = {}

## 本次执行所用 Profile 的逻辑标识。
## [br]
## @api private
var _id: StringName = &""

## 可选的工作台作业目录，供取消和进度通信。
## [br]
## @api private
var _job: String = ""


# --- 框架内部方法 ---

## 在同一作者输入上生成、校验并发布一整批消费方产物。
## [br]
## @api framework_internal
## [br]
## @param profile: 已保存的制作 Profile。
## [br]
## @param options: 本次执行参数。
## [br]
## @schema options: 支持目标集合、严格模式、预览、登记意图、源摘要、基线清单摘要和工作预算。
## [br]
## @param compile: 构建一次作者 IR 和作者数据库。
## [br]
## @param session: 从 Profile 与执行参数构造编译会话。
## [br]
## @param target_stage: 按目标权限投影并验证作者 IR。
## [br]
## @param commit_stage: 准备并核对稳定 ID 登记候选。
## [br]
## @param writer: 序列化指定消费方的配置数据库。
## [br]
## @param accessor: 生成该消费方的类型化访问器。
## [br]
## @return: 发布结果及其版本凭据。
## [br]
## @schema return: success、error、report、manifest、manifest_path、release_diff 和写入状态。
func publish(
	profile: GFConfigPipelineProfile,
	options: Dictionary,
	compile: Callable,
	session: Callable,
	target_stage: GFConfigPipelineTargetStage,
	commit_stage: GFConfigPipelineCommitStage,
	writer: Callable,
	accessor: Callable
) -> Dictionary:
	if not OS.has_feature("editor"):
		return _failure("authoring_host_required")
	_id = profile.profile_id
	_dry = GFVariantData.get_option_bool(options, "dry_run")
	_job = GFVariantData.get_option_string(options, "job_directory")
	var root: String = profile.release_root.trim_suffix("/")
	if root.is_empty():
		root = "user://gf-config/releases/" + (profile.resource_path + "|" + String(_id)).sha256_text().left(24)
	if (
		not (
			root.begins_with("user://")
			or root.begins_with("res://.godot/")
		)
		or ".." in root.split("/")
		or root.contains("\\")
		or root == "user:/"
	):
		return _failure("invalid_release_root")
	var chosen: PackedStringArray = PackedStringArray()
	if options.has("targets"):
		var declared: Dictionary = {}
		for target: GFConfigPipelineConsumerTarget in profile.consumer_targets:
			if target != null:
				declared[String(target.target_id)] = true
		var selected: Variant = options.targets
		var names: Array
		if selected is String:
			var csv: String = selected
			names = Array(csv.split(","))
		elif selected is PackedStringArray:
			var packed: PackedStringArray = selected
			names = Array(packed)
		elif selected is Array:
			names = selected
		if names.is_empty() or names.size() > 64:
			return _failure("invalid_release_targets")
		for value: Variant in names:
			if not (value is String or value is StringName):
				return _failure("invalid_release_targets")
			var id: String = str(value).strip_edges()
			if not declared.has(id) or id in chosen:
				return _failure("invalid_release_targets")
			var _chosen_appended: bool = chosen.append(id)
		chosen.sort()
		if chosen.size() < declared.size():
			root = root.path_join("g-" + JSON.stringify(Array(chosen)).sha256_text().left(20))
	_current = root.path_join("current.json")
	var baseline: Dictionary = {}
	var previous: String = "missing"
	if FileAccess.file_exists(_current):
		var opened: Dictionary = _read(_current)
		var manifest: Dictionary = GFVariantData.get_option_dictionary(opened, "data")
		if not opened.ok or manifest.get("format") != "gf.config.release.v1":
			return _failure("invalid_release_manifest")
		baseline = manifest
		previous = opened.content_sha256
	if options.get("expected_release_base", previous) != previous:
		return _failure("stale_release_baseline")
	var author: GFConfigPipelineProfile = profile.duplicate_profile()
	if (
		author == null
		or author.sources.is_empty()
		or profile.consumer_targets.size() > 64
	):
		return _failure("invalid_release_profile")
	var helper: GFConfigPipelineArtifactManifest = GFConfigPipelineArtifactManifest.new()
	var inputs: Dictionary = helper.capture_inputs(profile, options)
	if not inputs.success or options.get("expected_input_digest", inputs.digest) != inputs.digest:
		return _failure("stale_authoring_inputs")
	var batch: String = Crypto.new().generate_random_bytes(16).hex_encode()
	_stage = root.path_join("batches").path_join(batch)
	_manifest = {
		"format": "gf.config.release.v1",
		"batch_id": batch,
		"input_digest": inputs.digest,
		"baseline_sha256": previous,
		"timestamp": int(Time.get_unix_time_from_system()),
		"targets": {},
		"profile_id": String(_id),
	}
	var effective: Dictionary = session.call(
		author,
		options,
		true
	)
	if not GFConfigWorkBudget.from_options(effective).is_ok():
		return _failure("invalid_work_budget")
	var _removed: bool = effective.erase("consumer_target")
	if not _job.is_empty():
		effective["release_progress"] = { "directory": _job, "batch_id": batch }
	_progress(
		"compile",
		"",
		0,
		author.sources.size()
	)
	var built: Dictionary = compile.call(author.sources, effective)
	_report = built.get("report", {})
	if not built.success:
		return _failure(built.get("error", "author_build_failed"))
	if _strict_blocked(options):
		return _failure("strict_warning")
	var author_ir: GFConfigPipelineIR = built.get("author_ir")
	var registry_receipt: Dictionary = baseline.get("registry", {})
	if not registry_receipt.is_empty() and not author.stable_id_registry_path.is_empty():
		var pinned: String = _pinned_file(
			root,
			baseline,
			registry_receipt
		)
		if pinned.is_empty():
			return _failure("invalid_registry_receipt")
		author.stable_id_registry_path = pinned
	var plan: Dictionary = commit_stage.prepare_stable_ids(author, author_ir)
	if not plan.success:
		return _failure(plan.get("error", "stable_id_error"))
	if (
		not GFVariantData.get_option_array(plan, "changes").is_empty()
		and not _dry
		and not GFVariantData.get_option_bool(options, "register_ids")
	):
		return _failure("stable_id_registration_required")
	if _cancelled():
		return _failure("cancelled")
	var targets: Array = author.consumer_targets.duplicate()
	if not chosen.is_empty():
		var is_selected: Callable = func(target: GFConfigPipelineConsumerTarget) -> bool:
			return target != null and target.target_id in chosen
		targets = targets.filter(is_selected)
	if targets.is_empty():
		targets.append(null)
	if not _dry:
		if DirAccess.make_dir_recursive_absolute(root.path_join("batches")) != OK or DirAccess.make_dir_absolute(_stage) != OK:
			return _failure("release_directory_unavailable")
		_owns_stage = true
	for i: int in targets.size():
		var target: GFConfigPipelineConsumerTarget = targets[i]
		var id: String = String(target.target_id) if target != null else "default"
		_progress(
			"project",
			id,
			i,
			targets.size()
		)
		if _cancelled():
			return _failure("cancelled")
		var selected: Dictionary = options.duplicate()
		if target != null:
			selected["target"] = id
		var resolved: Dictionary = author.resolve_consumer(selected)
		if not resolved.success:
			return _failure("invalid_consumer_target")
		var projected: Dictionary = built
		if target != null:
			var projection_options: Dictionary = effective.duplicate()
			projection_options["consumer_target"] = target
			projected = target_stage.materialize_database(author_ir, projection_options)
			GFConfigValidationReport.new().merge_report(
				_report,
				GFVariantData.get_option_dictionary(projected, "report"),
				true
			)
			GFConfigValidationReport.new().finalize_report(_report)
			if not projected.success or _strict_blocked(options):
				return _failure("strict_warning" if projected.success else projected.get("error", "target_validation_failed"))
		var database: GFConfigDatabaseResource = projected.database
		var written: Dictionary = _write_target(
			author,
			id,
			GFVariantData.get_option_dictionary(resolved, "options"),
			database,
			writer,
			accessor
		)
		if not written.success:
			return _failure(written.get("error", "target_write_failed"))
		_manifest.targets[id] = written.artifacts
	var author_database: GFConfigDatabaseResource = built.database
	var snapshot: Dictionary = target_stage.make_database_export(author_database)
	if not snapshot.success:
		return _failure(snapshot.error)
	_snapshot = snapshot.data
	var old_snapshot: Dictionary = {}
	if not baseline.is_empty():
		var old_path: String = _pinned_file(
			root,
			baseline,
			GFVariantData.get_option_dictionary(baseline, "author")
		)
		if old_path.is_empty():
			return _failure("invalid_author_snapshot")
		var opened: Dictionary = _read(old_path)
		if not opened.ok:
			return _failure("invalid_author_snapshot")
		old_snapshot = opened.data
	_diff = _DIFF.compare(
		old_snapshot,
		_snapshot,
		GFConfigWorkBudget.from_options(effective)
	)
	if not _diff.success:
		return _failure("release_diff_budget")
	if not _dry:
		var registry: GFConfigStableIDRegistry = plan.candidate
		var staging_error: String = _write_manifest(registry)
		if not staging_error.is_empty():
			return _failure(staging_error)
	var validation: Dictionary = helper.make_source_receipt_validation_report(
		profile,
		built,
		options
	)
	var fresh: Dictionary = helper.capture_inputs(profile, options)
	if (
		not validation.get("stable", false)
		or not fresh.success
		or fresh.digest != inputs.digest
		or not commit_stage.stable_ids_are_fresh(plan)
	):
		return _failure("stale_authoring_inputs")
	if _cancelled():
		return _failure("cancelled")
	if _dry:
		return _result(true, "")
	_progress(
		"publish",
		"",
		targets.size(),
		targets.size()
	)
	var output: Array = []
	var cancel_path: String = "" if _job.is_empty() else ProjectSettings.globalize_path(_job.path_join("cancel"))
	var python: String = OS.get_environment("GF_PYTHON")
	if python.is_empty():
		python = "python" if OS.get_name() == "Windows" else "python3"
	# 交给操作系统提交后，即便进程报告丢失也须保留可能已被读者固定的批次。
	_owns_stage = false
	var exit_code: int = OS.execute(
		python,
		[
			ProjectSettings.globalize_path("res://addons/gf/tools/config_pipeline/commit_release.py"),
			ProjectSettings.globalize_path(root),
			batch,
			previous,
			cancel_path,
		],
		output,
		true
	)
	if exit_code != 0:
		return _failure("release_commit_failed: " + str(output))
	return _result(true, "")


# --- 私有/辅助方法 ---

## 在最后一次复核输入前写完全部候选文件。
## [br]
## @api private
func _write_manifest(candidate: GFConfigStableIDRegistry) -> String:
	var author_file: String = _stage.path_join("author.json")
	if not _write_json(author_file, _snapshot):
		return "author_snapshot_write_failed"
	var author_receipt: Dictionary = _receipt("author.json")
	if author_receipt.sha256 == "":
		return "author_digest_unavailable"
	_manifest["author"] = author_receipt
	if candidate != null:
		if not _write_json(
			_stage.path_join("registry.json"),
			candidate.to_record()
		):
			return "registry_write_failed"
		var registry_receipt: Dictionary = _receipt("registry.json")
		if registry_receipt.sha256 == "":
			return "registry_digest_unavailable"
		_manifest["registry"] = registry_receipt
	if not _write_json(
		_stage.path_join("manifest.json"),
		_manifest
	):
		return "manifest_write_failed"
	return ""


## 生成一个消费方的数据库与可选访问器，并记录独立摘要。
## [br]
## @api private
func _write_target(
	profile: GFConfigPipelineProfile,
	id: String,
	opts: Dictionary,
	database: GFConfigDatabaseResource,
	writer: Callable,
	accessor: Callable
) -> Dictionary:
	var destination: String = profile.resolve_output_path(opts)
	var folder: String = "t-" + id.sha256_text().left(16)
	var file_name: String = folder + "/database." + destination.get_extension().to_lower()
	if not _dry and DirAccess.make_dir_absolute(_stage.path_join(folder)) != OK:
		return { "success": false, "error": "target_directory_unavailable" }
	var flags: Dictionary = profile.make_save_options(opts)
	flags.merge(
		{
			"scan_filesystem": false,
			"dry_run": _dry,
			"output_format": &"auto",
		},
		true
	)
	var saved: Dictionary = writer.call(
		database,
		_stage.path_join(file_name),
		flags
	)
	if not saved.success:
		return saved
	var database_receipt: Dictionary = _receipt(file_name, destination)
	if not _dry and database_receipt.sha256 == "":
		return { "success": false, "error": "database_digest_unavailable" }
	var artifacts: Dictionary = { "database": database_receipt }
	var access_path: String = profile.resolve_access_output_path(opts)
	if not access_path.is_empty():
		var access_flags: Dictionary = profile.make_access_options(opts)
		access_flags.merge(
			{ "scan_filesystem": false, "dry_run": _dry },
			true
		)
		var access_name: String = folder + "/access.gd"
		var generated: Dictionary = accessor.call(
			database,
			_stage.path_join(access_name),
			profile.resolve_access_class_name(opts),
			profile.resolve_access_provider_accessor(opts),
			access_flags
		)
		if not generated.success:
			return generated
		var access_receipt: Dictionary = _receipt(access_name, access_path)
		if not _dry and access_receipt.sha256 == "":
			return { "success": false, "error": "accessor_digest_unavailable" }
		artifacts["accessor"] = access_receipt
	return { "success": true, "artifacts": artifacts }


## 为候选文件计算摘要并保留消费方的物化位置。
## [br]
## @api private
func _receipt(relative: String, destination: String = "") -> Dictionary:
	return {
		"path": relative,
		"sha256": "" if _dry else FileAccess.get_sha256(_stage.path_join(relative)),
		"destination": destination,
	}


## 验证已提交批次的作者或登记簿成员身份后取得其路径。
## [br]
## @api private
func _pinned_file(
	root: String,
	manifest: Dictionary,
	entry: Dictionary
) -> String:
	var id: String = manifest.get("batch_id", "")
	var relative: String = entry.get("path", "")
	if (
		id.length() != 32
		or not id.is_valid_hex_number()
		or relative not in ["author.json", "registry.json"]
	):
		return ""
	var path: String = root.path_join("batches").path_join(id).path_join(relative)
	var digest: String = entry.get("sha256", "")
	return path if digest.length() == 64 and FileAccess.get_sha256(path) == digest else ""


## 检查累积诊断是否达到本次严格发布的拒绝条件。
## [br]
## @api private
func _strict_blocked(options: Dictionary) -> bool:
	return GFVariantData.get_option_bool(options, "strict") and GFVariantData.get_option_int(_report, "warning_count") > 0


## 清理仍归本调用拥有的候选目录并返回失败报告。
## [br]
## @api private
func _failure(error: Variant) -> Dictionary:
	if _owns_stage and _stage == _current.get_base_dir().path_join("batches").path_join(GFVariantData.get_option_string(_manifest, "batch_id")):
		_remove_candidate(_stage)
	return _result(false, error)


## 清理本次候选批次的文件与子目录，跳过目录链接。
## [br]
## @api private
func _remove_candidate(directory: String) -> void:
	for child: String in DirAccess.get_directories_at(directory):
		var handle: DirAccess = DirAccess.open(directory)
		if handle != null and not handle.is_link(child):
			_remove_candidate(directory.path_join(child))
	for file: String in DirAccess.get_files_at(directory):
		var _removed: Error = DirAccess.remove_absolute(directory.path_join(file))
	var _removed_2: Error = DirAccess.remove_absolute(directory)


## 为 CLI 和工作台构造同一份预览或发布报告。
## [br]
## @api private
func _result(success: bool, error: Variant) -> Dictionary:
	return {
		"success": success,
		"error": error,
		"profile_id": _id,
		"report": _report,
		"manifest": _manifest if success else {},
		"manifest_path": _current,
		"output_path": _current,
		"release_diff": _diff,
		"strict_blocked": error == "strict_warning",
		"save_result": { "written": success and not _dry },
	}


## 读取当前工作进程的取消信号。
## [br]
## @api private
func _cancelled() -> bool:
	return not _job.is_empty() and FileAccess.file_exists(_job.path_join("cancel"))


## 向工作台报告批次、阶段、目标和处理计数。
## [br]
## @api private
func _progress(
	phase: String,
	target: String,
	complete: int,
	total: int
) -> void:
	if not _job.is_empty():
		var _ok: bool = _write_json(
			_job.path_join("progress.json"),
			{
				"stage": phase,
				"target": target,
				"completed": complete,
				"total": total,
				"batch_id": _manifest.batch_id,
			}
		)


## 写入完整精度的候选 JSON，并核对文件错误。
## [br]
## @api private
static func _write_json(path: String, value: Dictionary) -> bool:
	var file: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return false
	var ok: bool = file.store_string(
		JSON.stringify(
			value,
			"",
			true,
			true
		) + "\n"
	)
	file.flush()
	return ok and file.get_error() == OK


## 按发布元数据的解析策略读取 JSON 文件。
## [br]
## @api private
static func _read(path: String) -> Dictionary:
	return GFJsonDocumentReader.read_file(
		path,
		GFJsonDocumentReader.Root.OBJECT,
		_JSON_OPTIONS
	)
