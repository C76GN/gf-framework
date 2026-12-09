@tool
# 多消费方发布协议。每次从同一份封存作者 IR 生成不可变批次。
extends RefCounted


# --- 常量 ---

## 比较各目标实际生成的数据库和访问器。
## [br]
## @api private
const _DIFF = preload("gf_config_release_diff.gd")

## 直接登记和批次登记使用同一份归属记录。
## [br]
## @api private
const _AUTHORITY = preload("gf_config_registry_authority.gd")

## 配置保存、分发目的地与登记簿共用的资源 URI 策略。
## [br]
## @api private
const _PATH_POLICY = preload("gf_config_pipeline_output_path_policy.gd")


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

## 本次操作为 compile、preview 或 publish。
## [br]
## @api private
var _action: StringName = &"compile"

## 本次发布的可核实状态，与提交进程是否正常退出分别报告。
## [br]
## @api private
var _publication_status: String = "not_committed"

## 交付提交程序后的真实退出码；尚未调用时为空。
## [br]
## @api private
var _commit_exit_code: Variant = null

## 提交程序异常或失去确认时的诊断。
## [br]
## @api private
var _commit_diagnostic: String = ""

## 记录共同身份、目标及逐项凭据的批次清单。
## [br]
## @api private
var _manifest: Dictionary = {}

## 本调用编译或读取的候选清单的精确摘要，供提交程序核对。
## [br]
## @api private
var _candidate_digest: String = ""

## 累计作者和消费方投影的验证结果。
## [br]
## @api private
var _report: Dictionary = {}

## 本次运行开始时固定的发布目录，提供所有目标的上次发布和共享身份历史。
## [br]
## @api private
var _catalog: Dictionary = {}

## 与本次固定目录来自相同字节的摘要。
## [br]
## @api private
var _catalog_digest: String = "missing"

## 规范登记路径及具备写入资格的一方。
## [br]
## @api private
var _authority: Dictionary = {}

## 已按摘要核验的历史批次，避免同一批次被重复读取。
## [br]
## @api private
var _previous_manifests: Dictionary = {}

## 按消费方汇总真实产物差异；基线不完整时总数为空。
## [br]
## @api private
var _diff: Dictionary = {
	"targets": {},
	"changes": [],
	"change_count": null,
	"known_change_count": 0,
	"truncated": false,
}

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
## @param helper: 已配置实际编译阶段的清单服务。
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
## @param resolve_format: 使用流水线写出器同一套格式选择规则。
## [br]
## @return: 发布结果及其版本凭据。
## [br]
## @schema return: success、error、report、manifest、manifest_path、release_diff 和写入状态。
func publish(
	profile: GFConfigPipelineProfile,
	options: Dictionary,
	helper: GFConfigPipelineArtifactManifest,
	compile: Callable,
	session: Callable,
	target_stage: GFConfigPipelineTargetStage,
	commit_stage: GFConfigPipelineCommitStage,
	writer: Callable,
	accessor: Callable,
	resolve_format: Callable
) -> Dictionary:
	if not OS.has_feature("editor"):
		return _failure("authoring_host_required")
	_id = profile.profile_id
	_action = &"preview" if GFVariantData.get_option_bool(options, "dry_run") else GFVariantData.get_option_string_name(
		options,
		"release_action",
		&"compile"
	)
	if _action not in [
		&"compile",
		&"preview",
		&"publish",
	]:
		return _failure("invalid_release_action")
	_job = GFVariantData.get_option_string(options, "job_directory")
	var existing: String = GFVariantData.get_option_string(options, "candidate_batch")
	if options.has("candidate_batch"):
		if existing.is_empty() or _action == &"compile":
			return _failure("invalid_candidate_batch")
		for key: Variant in options:
			if key not in [
				"candidate_batch",
				"target",
				"targets",
				"strict",
				"register_ids",
				"expected_input_digest",
				"expected_release_base",
				"release_action",
				"dry_run",
				"job_directory",
			]:
				return _failure("candidate_option_not_allowed: " + str(key))
	var chosen: PackedStringArray = PackedStringArray()
	if options.has("targets") and options.has("target"):
		return _failure("invalid_release_targets")
	if options.has("targets") or options.has("target"):
		var declared: Dictionary = {}
		for target: GFConfigPipelineConsumerTarget in profile.consumer_targets:
			if target != null:
				declared[String(target.target_id)] = true
		var selected: Variant = options.get(
			"targets",
			[options.get("target")]
		)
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
	var state: Dictionary = _open_catalog(profile)
	if not state.success:
		return _failure(state.error)
	var previous: String = state.digest
	if options.get("expected_release_base", previous) != previous:
		return _failure("stale_release_baseline")
	if profile.sources.is_empty() or profile.consumer_targets.size() > 64:
		return _failure("invalid_release_profile")
	var inputs: Dictionary = helper.capture_inputs(profile, options)
	if not inputs.success or options.get("expected_input_digest", inputs.digest) != inputs.digest:
		return _failure("stale_authoring_inputs")
	if not existing.is_empty():
		return _use_candidate(
			profile,
			options,
			existing,
			previous,
			GFVariantData.get_option_string(inputs, "digest"),
			GFVariantData.get_option_string(inputs, "registry_digest"),
			chosen
		)
	var author: GFConfigPipelineProfile = profile.duplicate_profile()
	if author == null:
		return _failure("invalid_release_profile")
	var batch: String = Crypto.new().generate_random_bytes(16).hex_encode()
	_stage = _candidate_directory(batch)
	_manifest = {
		"format": "gf.config.release.v2",
		"full_selection": chosen.is_empty() or chosen.size() == profile.consumer_targets.size(),
		"registry_domain": GFVariantData.get_option_string(_authority, "domain"),
		"registry_input_sha256": inputs.registry_digest,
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
	var plan: Dictionary = _prepare_stable_ids(
		author,
		author_ir,
		commit_stage
	)
	if not plan.success:
		return _failure(plan.get("error", "stable_id_error"))
	_manifest["registration_pending"] = not GFVariantData.get_option_array(plan, "changes").is_empty()
	if (
		_action == &"publish"
		and _manifest.registration_pending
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
	var plans: Dictionary = {}
	var destinations: Dictionary = {}
	var compiled_options: Dictionary = {}
	var include_access: bool = false
	for target: GFConfigPipelineConsumerTarget in targets:
		var id: String = String(target.target_id) if target != null else "default"
		var selected: Dictionary = options.duplicate()
		if target != null:
			selected["target"] = id
		var plan_target: Dictionary = _plan_delivery(
			author,
			selected,
			destinations
		)
		if not plan_target.success:
			return _failure(plan_target.error, id)
		plans[id] = plan_target
		compiled_options[id] = plan_target.options
		include_access = include_access or not GFVariantData.get_option_string(plan_target, "access_path").is_empty()
	if DirAccess.make_dir_recursive_absolute(_stage.get_base_dir()) != OK or DirAccess.make_dir_absolute(_stage) != OK:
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
				return _failure(
					"strict_warning" if projected.success else projected.get("error", "target_validation_failed"),
					id
				)
		var database: GFConfigDatabaseResource = projected.database
		var written: Dictionary = _write_target(
			author,
			id,
			GFVariantData.get_option_dictionary(plans, id),
			database,
			writer,
			accessor,
			resolve_format
		)
		if not written.success:
			return _failure(
				written.get("error", "target_write_failed"),
				id
			)
		_manifest.targets[id] = written.artifacts
	_manifest["warning_count"] = GFVariantData.get_option_int(_report, "warning_count")
	_compare_targets(GFConfigWorkBudget.from_options(effective))
	var registry: GFConfigStableIDRegistry = plan.get("candidate")
	var provenance: Dictionary = helper.capture_release_compilation_for_framework(
		author,
		options,
		compiled_options,
		include_access
	)
	if not provenance.success:
		return _failure(provenance.error)
	_manifest["compiler_fingerprint"] = provenance.compiler_fingerprint
	_manifest["compiler_sha256"] = provenance.compiler_sha256
	_manifest["target_options_sha256"] = provenance.target_options_sha256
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
	if _action == &"preview":
		_cleanup_candidate()
		return _result(true, "")
	if _action == &"compile":
		_owns_stage = false
		return _result(true, "")
	return _commit(previous)


## 为只读构建固定与任意目标发布相同的身份登记历史。
## [br]
## @api framework_internal
## [br]
## @param profile: 声明发布根与登记域的 Profile。
## [br]
## @param author_ir: 完整作者记录。
## [br]
## @param stage: 验证稳定 ID 的构建阶段。
## [br]
## @return: 登记计划或读取失败。
## [br]
## @schema return: success、changes、candidate、error，具体字段同 prepare_stable_ids。
func inspect_stable_ids(
	profile: GFConfigPipelineProfile,
	author_ir: GFConfigPipelineIR,
	stage: GFConfigPipelineCommitStage
) -> Dictionary:
	var state: Dictionary = _open_catalog(profile, true)
	if not state.success:
		return state
	return _prepare_stable_ids(
		profile,
		author_ir,
		stage
	)


# --- 私有/辅助方法 ---

## 在一个操作中固定一次发布目录，同时取得各目标和登记簿的历史。
## [br]
## @api private
func _open_catalog(profile: GFConfigPipelineProfile, direct: bool = false) -> Dictionary:
	if not profile.stable_id_registry_path.is_empty():
		var resolved: Dictionary = _PATH_POLICY.resolve_output_path(
			profile.stable_id_registry_path,
			{},
			"稳定 ID 登记簿"
		)
		if not resolved.success or profile.stable_id_registry_path.get_extension().to_lower() != "json":
			return { "success": false, "error": "invalid_registry_path" }
		_authority = _AUTHORITY.inspect(GFVariantData.get_option_string(resolved, "path"))
		if not _authority.success:
			return _authority
	var root: String = profile.release_root.trim_suffix("/")
	var owner_catalog: String = GFVariantData.get_option_string(_authority, "catalog")
	if direct and not owner_catalog.is_empty():
		root = owner_catalog.get_base_dir()
	elif root.is_empty():
		var resource: String = profile.resource_path
		var identity: String = String(profile.profile_id).strip_edges()
		if resource.is_empty() and identity.is_empty():
			if direct:
				return { "success": true, "digest": "missing" }
			return { "success": false, "error": "release_identity_required: set release_root, save the Profile or assign a stable profile_id" }
		root = "user://gf-config/releases/" + (resource + "|" + identity).sha256_text().left(24)
	if (
		not (
			root.begins_with("user://")
			or root.begins_with("res://.godot/")
		)
		or ".." in root.split("/")
		or root.contains("\\")
		or root == "user:/"
	):
		return { "success": false, "error": "invalid_release_root" }
	_current = root.simplify_path().path_join("current.json")
	if not owner_catalog.is_empty() and owner_catalog != _current:
		return { "success": false, "error": "registry_owned_by_release: " + owner_catalog }
	var previous: String = "missing"
	if FileAccess.file_exists(_current):
		var opened: Dictionary = GFConfigRelease.read_metadata_for_framework(_current)
		_catalog = GFVariantData.get_option_dictionary(opened, "data")
		if (
			not opened.ok
			or not is_same(
				_catalog.get("format"),
				"gf.config.catalog.v2"
			)
			or not _catalog.get("groups") is Dictionary
			or not _catalog.get("latest") is Dictionary
			or not _catalog.get("registries") is Dictionary
			or not _catalog.get("default_group") is String
		):
			return { "success": false, "error": "invalid_release_catalog" }
		previous = opened.content_sha256
		_catalog_digest = previous
		if (
			not _authority.is_empty()
			and not _authority.claimed
			and GFVariantData.get_option_dictionary(_catalog, "registries").has(_authority.domain)
		):
			_authority.catalog = _current
	return { "success": true, "digest": previous }


## 从已固定的目录选择同一身份域最新登记簿，首次发布使用作者声明的源。
## [br]
## @api private
func _prepare_stable_ids(
	profile: GFConfigPipelineProfile,
	author_ir: GFConfigPipelineIR,
	stage: GFConfigPipelineCommitStage
) -> Dictionary:
	var registries: Dictionary = GFVariantData.get_option_dictionary(_catalog, "registries")
	var domain: String = GFVariantData.get_option_string(_authority, "domain")
	var pinned: String = ""
	if (
		not _authority.is_empty()
		and _authority.catalog == _current
		and registries.has(domain)
	):
		pinned = _registry_path(
			_current.get_base_dir(),
			GFVariantData.get_option_dictionary(registries, domain)
		)
		if pinned.is_empty():
			return { "success": false, "error": "invalid_registry_receipt" }
	var plan: Dictionary = stage.prepare_stable_ids(
		profile,
		author_ir,
		pinned
	)
	plan["authority"] = _authority
	if not _authority.is_empty() and is_same(_authority.catalog, _current):
		plan["catalog_path"] = _current
		plan["catalog_digest"] = _catalog_digest
	return plan


## 取得候选目录，预览放入独立临时根。
## [br]
## @api private
func _candidate_directory(batch: String) -> String:
	if _action == &"preview":
		return "user://gf-config/previews".path_join(batch)
	return _current.get_base_dir().path_join("batches").path_join(batch)


## 在相同的输入凭据、发布基线与目标范围下使用已编译候选，复用其不可变字节。
## [br]
## @api private
func _use_candidate(
	profile: GFConfigPipelineProfile,
	options: Dictionary,
	id: String,
	previous: String,
	input_digest: String,
	registry_digest: String,
	chosen: PackedStringArray
) -> Dictionary:
	if (
		_action == &"compile"
		or id.length() != 32
		or not id.is_valid_hex_number()
	):
		return _failure("invalid_candidate_batch")
	_stage = _current.get_base_dir().path_join("batches").path_join(id)
	var path: String = _stage.path_join("manifest.json")
	if not FileAccess.file_exists(path):
		return _failure("invalid_candidate_batch")
	var read: Dictionary = GFConfigRelease.read_metadata_for_framework(path)
	_manifest = GFVariantData.get_option_dictionary(read, "data")
	if (
		not read.ok
		or _manifest.get("format") != "gf.config.release.v2"
		or _manifest.get("batch_id") != id
		or _manifest.get("profile_id") != String(profile.profile_id)
	):
		return _failure("invalid_candidate_batch")
	if (
		not _manifest.get("compiler_fingerprint") is Dictionary
		or GFVariantData.get_option_string(_manifest, "compiler_sha256").length() != 64
		or not _manifest.get("target_options_sha256") is Dictionary
		or not _manifest.get("warning_count") is int
		or not _manifest.get("registration_pending") is bool
		or not _manifest.get("full_selection") is bool
	):
		return _failure("invalid_candidate_batch")
	if (
		not is_same(
			_manifest.get("registry_input_sha256"),
			registry_digest
		)
		or _manifest.get("registry_domain") != GFVariantData.get_option_string(_authority, "domain")
		or GFVariantData.get_option_dictionary(_manifest, "targets").is_empty()
	):
		return _failure("invalid_candidate_batch")
	_candidate_digest = read.content_sha256
	if _manifest.get("input_digest") != input_digest or _manifest.get("baseline_sha256") != previous:
		return _failure("stale_candidate")
	var recorded_targets: Dictionary = GFVariantData.get_option_dictionary(_manifest, "targets")
	var names: PackedStringArray = PackedStringArray(recorded_targets.keys())
	names.sort()
	if not chosen.is_empty() and chosen != names:
		return _failure("candidate_targets_mismatch")
	var destinations: Dictionary = {}
	for name: String in names:
		var artifacts: Dictionary = GFVariantData.get_option_dictionary(recorded_targets, name)
		if not _DIFF.verify_target_files(
			_stage,
			name,
			artifacts
		):
			return _failure("invalid_candidate_artifact", name)
		for role: String in artifacts:
			var receipt: Dictionary = GFVariantData.get_option_dictionary(artifacts, role)
			var destination: String = GFVariantData.get_option_string(receipt, "destination")
			var policy: Dictionary = {
				"allow_gf_source_output": is_same(
					receipt.get("allow_gf_source_output"),
					true
				),
			}
			var checked: Dictionary = _claim_destination(
				destination,
				policy,
				destinations
			)
			if not checked.success:
				return _failure(checked.error, name)
			if checked.path != destination:
				return _failure("invalid_delivery_destination", name)
	_report = {
		"warning_count": _manifest.warning_count,
		"error_count": 0,
		"issues": [],
	}
	if _strict_blocked(options):
		return _failure("strict_warning")
	if (
		_action == &"publish"
		and _manifest.registration_pending
		and not GFVariantData.get_option_bool(options, "register_ids")
	):
		return _failure("stable_id_registration_required")
	_compare_targets(GFConfigWorkBudget.from_options(profile.make_build_options(options)))
	var fresh: Dictionary = GFConfigPipelineArtifactManifest.new().capture_inputs(profile, options)
	if not fresh.success or fresh.digest != input_digest:
		return _failure("stale_authoring_inputs")
	if _cancelled():
		return _failure("cancelled")
	return _commit(previous) if _action == &"publish" else _result(true, "")


## 将各目标和登记簿在同一个目录指针下提交，提交前再次核对所有产物摘要。
## [br]
## @api private
func _commit(previous: String) -> Dictionary:
	if not _authority.is_empty():
		var writer: String = _authority.catalog if _authority.claimed else _current
		if writer.is_empty() and _manifest.registration_pending:
			return _failure("registry_owned_by_direct_export: use register-ids with the direct export")
		if writer.is_empty() and _manifest.has("registry"):
			return _failure("stale_registry_authority")
		var claim_error: String = _AUTHORITY.claim(_authority, writer)
		if not claim_error.is_empty():
			return _failure(claim_error)
	var target_count: int = GFVariantData.get_option_dictionary(_manifest, "targets").size()
	_progress(
		"publish",
		"",
		target_count,
		target_count
	)
	var root: String = _current.get_base_dir()
	var batch: String = _manifest.batch_id
	var output: Array = []
	var cancel_path: String = "" if _job.is_empty() else ProjectSettings.globalize_path(_job.path_join("cancel"))
	var python: String = OS.get_environment("GF_PYTHON")
	if python.is_empty():
		python = "python" if OS.get_name() == "Windows" else "python3"
	# 交给操作系统提交后，即便进程报告丢失也须保留可能已被读者固定的批次。
	_owns_stage = false
	var limits: Dictionary = GFConfigRelease.metadata_options_for_framework()
	var exit_code: int = OS.execute(
		python,
		[
			ProjectSettings.globalize_path("res://addons/gf/tools/config_pipeline/commit_release.py"),
			ProjectSettings.globalize_path(root),
			batch,
			previous,
			"--cancel-path=" + cancel_path,
			"--manifest-sha256=" + _candidate_digest,
			"--max-bytes=%d" % limits.max_bytes,
			"--max-nodes=%d" % limits.max_nodes,
			"--max-depth=%d" % limits.max_depth,
			"--max-string-chars=%d" % limits.max_string_chars,
			"--registry-path=" + (ProjectSettings.globalize_path(GFVariantData.get_option_string(_authority, "path")) if not _authority.is_empty() else ""),
			"--registry-sha256=" + str(_manifest.registry_input_sha256),
		],
		output,
		true
	)
	return _confirm_commit(exit_code, output)


## 将子进程的回执与尝试身份核对；回执丢失时只接受当前目录给出的正向证据。
## [br]
## @api private
func _confirm_commit(exit_code: int, output: Array) -> Dictionary:
	_commit_exit_code = exit_code
	var message: String = "\n".join(output)
	var receipt: Dictionary = {}
	for line: String in message.split("\n", false):
		if line.begins_with("GF_CONFIG_COMMIT="):
			var parsed: Variant = JSON.parse_string(line.trim_prefix("GF_CONFIG_COMMIT="))
			if parsed is Dictionary:
				receipt = parsed
	var matches: bool = is_same(
		receipt.get("batch_id"),
		_manifest.batch_id
	) and is_same(
		receipt.get("sha256"),
		_candidate_digest
	)
	if exit_code != 0 or not matches:
		_commit_diagnostic = message.left(4096) if not message.is_empty() else "commit_process_exit_%d" % exit_code
	if matches and receipt.get("status") == "committed":
		_publication_status = "committed"
	elif _current_confirms_candidate():
		_publication_status = "committed"
	elif matches and receipt.get("status") == "not_committed":
		_publication_status = "not_committed"
		return _failure("release_commit_rejected: " + _commit_diagnostic)
	else:
		_publication_status = "unknown"
		return _failure("release_commit_unconfirmed")
	return _result(true, "")


## 固定一次当前目录，核对本次选择的批次编号和清单摘要。
## [br]
## @api private
func _current_confirms_candidate() -> bool:
	if not FileAccess.file_exists(_current):
		return false
	var read: Dictionary = GFConfigRelease.read_metadata_for_framework(_current)
	var catalog: Dictionary = GFVariantData.get_option_dictionary(read, "data")
	if not read.ok or not is_same(
		catalog.get("format"),
		"gf.config.catalog.v2"
	):
		return false
	var names: PackedStringArray = PackedStringArray(GFVariantData.get_option_dictionary(_manifest, "targets").keys())
	names.sort()
	var group: String = "\n".join(names).sha256_text()
	var receipt: Dictionary = GFVariantData.get_option_dictionary(
		GFVariantData.get_option_dictionary(catalog, "groups"),
		group
	)
	return is_same(
		receipt.get("batch_id"),
		_manifest.batch_id
	) and is_same(
		receipt.get("sha256"),
		_candidate_digest
	)


## 在最后一次复核输入前写完全部候选文件。
## [br]
## @api private
func _write_manifest(candidate: GFConfigStableIDRegistry) -> String:
	if (
		candidate != null
		and (
			not _authority.claimed
			or _authority.catalog == _current
		)
	):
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
	var verified: Dictionary = GFConfigRelease.read_metadata_for_framework(_stage.path_join("manifest.json"))
	if not verified.ok:
		return "release_manifest_unreadable: " + str(verified.error_kind)
	_candidate_digest = verified.content_sha256
	return ""


## 在创建暂存目录之前冻结真实交付路径，并检查本批次所有目标之间的冲突。
## [br]
## @api private
func _plan_delivery(
	profile: GFConfigPipelineProfile,
	selected: Dictionary,
	destinations: Dictionary
) -> Dictionary:
	var resolved: Dictionary = profile.resolve_consumer(selected)
	if not resolved.success:
		return { "success": false, "error": "invalid_consumer_target" }
	var opts: Dictionary = GFVariantData.get_option_dictionary(resolved, "options")
	var flags: Dictionary = profile.make_save_options(opts)
	var database_path: Dictionary = _claim_destination(
		profile.resolve_output_path(opts),
		flags,
		destinations
	)
	if not database_path.success:
		return database_path
	var destination: String = database_path.path
	var access_path: String = profile.resolve_access_output_path(opts)
	var access_flags: Dictionary = {}
	if not access_path.is_empty():
		access_flags = profile.make_access_options(opts)
		var checked: Dictionary = _claim_destination(
			access_path,
			access_flags,
			destinations
		)
		if not checked.success:
			return checked
		access_path = checked.path
	return {
		"success": true,
		"options": opts,
		"database_path": destination,
		"access_path": access_path,
		"save_options": flags,
		"access_options": access_flags,
	}


## 生成一个消费方的数据库与可选访问器，并记录独立摘要。
## [br]
## @api private
func _write_target(
	profile: GFConfigPipelineProfile,
	id: String,
	delivery: Dictionary,
	database: GFConfigDatabaseResource,
	writer: Callable,
	accessor: Callable,
	resolve_format: Callable
) -> Dictionary:
	var folder: String = "t-" + id.sha256_text().left(16)
	var opts: Dictionary = delivery.options
	var destination: String = delivery.database_path
	var access_path: String = delivery.access_path
	var flags: Dictionary = delivery.save_options
	var access_flags: Dictionary = delivery.access_options
	var format: StringName = resolve_format.call(destination, flags)
	var extension: String = destination.get_extension().to_lower()
	if format == &"json":
		extension = "json"
	elif format == &"resource" and extension not in ["res", "tres"]:
		if GFVariantData.get_option_string_name(
			flags,
			"output_format",
			&"auto"
		) != &"resource":
			return { "success": false, "error": "invalid_resource_destination" }
		extension = "tres"
	if DirAccess.make_dir_absolute(_stage.path_join(folder)) != OK:
		return { "success": false, "error": "target_directory_unavailable" }
	var file_name: String = folder + "/database." + extension
	flags.merge(
		{
			"scan_filesystem": false,
			"dry_run": false,
			"output_format": format,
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
	var database_receipt: Dictionary = _receipt(
		file_name,
		destination,
		flags
	)
	database_receipt["format"] = String(format)
	if database_receipt.sha256 == "":
		return { "success": false, "error": "database_digest_unavailable" }
	var artifacts: Dictionary = { "database": database_receipt }
	if not access_path.is_empty():
		access_flags.merge(
			{ "scan_filesystem": false, "dry_run": false },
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
		var access_receipt: Dictionary = _receipt(
			access_name,
			access_path,
			access_flags
		)
		if access_receipt.sha256 == "":
			return { "success": false, "error": "accessor_digest_unavailable" }
		artifacts["accessor"] = access_receipt
	return { "success": true, "artifacts": artifacts }


## 为候选文件计算摘要并保留消费方的物化位置。
## [br]
## @api private
func _receipt(
	relative: String,
	destination: String = "",
	options: Dictionary = {}
) -> Dictionary:
	var receipt: Dictionary = {
		"path": relative,
		"sha256": FileAccess.get_sha256(_stage.path_join(relative)),
		"destination": destination,
	}
	if GFVariantData.get_option_bool(options, "allow_gf_source_output"):
		receipt["allow_gf_source_output"] = true
	return receipt


## 按最终交付 URI 登记本批次的文件身份。暂存路径不参与这项检查。
## [br]
## @api private
func _claim_destination(
	path: String,
	options: Dictionary,
	destinations: Dictionary
) -> Dictionary:
	var resolved: Dictionary = _PATH_POLICY.resolve_output_path(
		path,
		options,
		"交付产物"
	)
	if not resolved.success:
		return { "success": false, "error": "invalid_delivery_destination" }
	var canonical: String = resolved.path
	var identity: String = canonical.to_lower()
	if destinations.has(identity):
		return { "success": false, "error": "duplicate_delivery_destination" }
	for occupied: String in destinations:
		if identity.begins_with(occupied + "/") or occupied.begins_with(identity + "/"):
			return { "success": false, "error": "conflicting_delivery_destination" }
	destinations[identity] = true
	return resolved


## 按照单一发布目录选择同一声明身份域最新的登记簿。
## [br]
## @api private
func _registry_path(root: String, receipt: Dictionary) -> String:
	var id: String = GFVariantData.get_option_string(receipt, "batch_id")
	if (
		id.length() != 32
		or not id.is_valid_hex_number()
		or receipt.get("path") != "registry.json"
	):
		return ""
	var path: String = root.path_join("batches").path_join(id).path_join("registry.json")
	var digest: String = GFVariantData.get_option_string(receipt, "sha256")
	return path if (
		digest.length() == 64
		and FileAccess.file_exists(path)
		and FileAccess.get_sha256(path) == digest
	) else ""


## 每个目标分别固定其最近的成功发布，保留未知状态及有界明细。
## [br]
## @api private
func _compare_targets(budget: GFConfigWorkBudget) -> void:
	var root: String = _current.get_base_dir()
	var latest: Dictionary = GFVariantData.get_option_dictionary(_catalog, "latest")
	_diff.change_count = 0
	var details: Array = _diff.changes
	var targets: Dictionary = GFVariantData.get_option_dictionary(_manifest, "targets")
	for id: String in targets:
		var ref: Dictionary = GFVariantData.get_option_dictionary(latest, id)
		var batch: String = GFVariantData.get_option_string(ref, "batch_id")
		if not batch.is_empty() and not _previous_manifests.has(batch):
			_previous_manifests[batch] = GFConfigRelease.read_manifest_for_framework(root, ref)
		var comparison: Dictionary = _DIFF.compare_target(
			root,
			GFVariantData.get_option_dictionary(_previous_manifests, batch),
			id,
			GFVariantData.get_option_dictionary(targets, id),
			_stage,
			budget
		)
		if latest.has(id) and comparison.status == "no_baseline":
			comparison.merge(
				{ "status": "unavailable", "reason": "invalid_baseline_manifest" },
				true
			)
		if comparison.change_count == null:
			_diff.change_count = null
		else:
			_diff.known_change_count += GFVariantData.get_option_int(comparison, "change_count")
			if _diff.change_count != null:
				_diff.change_count = _diff.known_change_count
		for change: Dictionary in comparison.changes:
			if details.size() >= 2048:
				_diff.truncated = true
				break
			change["target"] = id
			details.append(change)
		_diff.truncated = _diff.truncated or comparison.truncated
		var _removed: bool = comparison.erase("changes")
		comparison["baseline_batch"] = batch
		_diff.targets[id] = comparison


## 检查累积诊断是否达到本次严格发布的拒绝条件。
## [br]
## @api private
func _strict_blocked(options: Dictionary) -> bool:
	return GFVariantData.get_option_bool(options, "strict") and GFVariantData.get_option_int(_report, "warning_count") > 0


## 清理仍归本调用拥有的候选目录并返回失败报告。
## [br]
## @api private
func _failure(error: Variant, target: String = "") -> Dictionary:
	_cleanup_candidate()
	var result: Dictionary = _result(false, error)
	result["failed_target"] = target
	return result


## 仅回收本调用实际创建且尚未交付的候选目录。
## [br]
## @api private
func _cleanup_candidate() -> void:
	if _owns_stage and _stage == _candidate_directory(GFVariantData.get_option_string(_manifest, "batch_id")):
		_remove_candidate(_stage)
		_owns_stage = false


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
	var published: Variant = null
	if _publication_status != "unknown":
		published = _publication_status == "committed"
	return {
		"success": success,
		"error": error,
		"profile_id": _id,
		"report": _report,
		"manifest": _manifest if success or _commit_exit_code != null else {},
		"manifest_path": _current,
		"output_path": _current,
		"release_diff": _diff,
		"strict_blocked": error == "strict_warning",
		"release_action": _action,
		"publication_status": _publication_status,
		"published": published,
		"commit_exit_code": _commit_exit_code,
		"commit_diagnostic": _commit_diagnostic,
		"candidate_sha256": _candidate_digest,
		"candidate_path": _stage if (
			success
			and _action != &"preview"
		)
		or _commit_exit_code != null else "",
		"save_result": { "written": success and _action != &"preview" },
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
