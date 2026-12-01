## GFSaveProfileUtility: 多 section 存档的异步协调器。
##
## 每个 profile 只串行推进一个当前 IO；超时后无法取消的写入会 detached 保留路径所有权。
## 连续保存通过 generation 合并为最新后续写入；读取在保存屏障后执行，并在主线程完成迁移、校验和 provider 事务化应用。
## [br]
## @api public
## [br]
## @category runtime_service
## [br]
## @since 10.0.0
class_name GFSaveProfileUtility
extends GFUtility


# --- 信号 ---

## 任一 profile 操作进入终态时发出。
## [br]
## @api public
## [br]
## @since 10.0.0
## [br]
## @param result: 隔离终态结果。
signal profile_operation_completed(result: GFSaveProfileResult)

## profile 状态机发生变化时发出。
## [br]
## @api public
## [br]
## @since 10.0.0
## [br]
## @param profile_id: profile ID。
## [br]
## @param previous_state: 变化前状态。
## [br]
## @param current_state: 变化后状态。
signal profile_state_changed(
	profile_id: StringName,
	previous_state: StringName,
	current_state: StringName
)

## 受管事务可重新查询的 generation 证据发生变化时发出。
##
## 该信号不携带路径或载荷；观察方必须用 profile ID 与 generation 重新查询，
## 不能把通知顺序当作持久化终态。
## [br]
## @api framework_internal
## [br]
## @since 11.0.0
## [br]
## @param profile_id: 证据所属 Profile ID。
## [br]
## @param generation: 发生变化的 generation。
signal profile_generation_evidence_changed(profile_id: StringName, generation: int)


# --- 常量 ---

## Profile 空闲。
## [br]
## @api public
## [br]
## @since 10.0.0
const STATE_IDLE: StringName = &"idle"

## 正在主线程分片准备 section Snapshot。
## [br]
## @api public
## [br]
## @since 11.0.0
const STATE_PREPARING: StringName = &"preparing"

## 正在等待保存 IO。
## [br]
## @api public
## [br]
## @since 10.0.0
const STATE_SAVING: StringName = &"saving"

## 正在等待读取 IO。
## [br]
## @api public
## [br]
## @since 10.0.0
const STATE_LOADING: StringName = &"loading"

## 正在等待有界重试截止时间。
## [br]
## @api public
## [br]
## @since 10.0.0
const STATE_RETRY_WAIT: StringName = &"retry_wait"

## 正在迁移、校验或事务化应用 section。
## [br]
## @api public
## [br]
## @since 10.0.0
const STATE_APPLYING: StringName = &"applying"

## Utility 已释放。
## [br]
## @api public
## [br]
## @since 10.0.0
const STATE_DISPOSED: StringName = &"disposed"

## 受管 Profile 禁止全部直接操作。
## [br]
## @api framework_internal
## [br]
## @since 11.0.0
const MANAGED_ACCESS_BLOCKED: int = 0

## 受管 Profile 只允许直接 save 与 flush。
## [br]
## @api framework_internal
## [br]
## @since 11.0.0
const MANAGED_ACCESS_SAVE_FLUSH: int = 1

## 分块准备阶段中扫描 Provider 的阶段标识。
## [br]
## @api private
## [br]
const _PREPARATION_PHASE_PROVIDER_SCAN: StringName = &"provider_scan"

## 分块准备阶段中调用 Provider 开始准备的阶段标识。
## [br]
## @api private
## [br]
const _PREPARATION_PHASE_PROVIDER_BEGIN: StringName = &"provider_begin"

## 分块准备阶段中处理保留 section 的阶段标识。
## [br]
## @api private
## [br]
const _PREPARATION_PHASE_PRESERVED: StringName = &"preserved"

## 分块准备阶段中完成文档组装的阶段标识。
## [br]
## @api private
## [br]
const _PREPARATION_PHASE_FINALIZE: StringName = &"finalize"

## 将底层载荷诊断转换为 Profile 结果报告的脚本资源。
## [br]
## @api private
## [br]
const _PAYLOAD_VALIDATION_ADAPTER = preload("res://addons/gf/extensions/save/profile/gf_save_payload_validation_adapter.gd")

## 严格的框架同步元数据契约。
## [br]
## @api private
const _SYNC_CHECKPOINT_SCRIPT = preload("res://addons/gf/extensions/save/sync/gf_save_sync_checkpoint.gd")


# --- 公共变量 ---

## 每帧全部 Profile 共享的保存准备 work-unit 预算。
##
## 该预算是协作式上界；框架无法抢占单次 Provider 回调，因此 Provider 必须保证
## 每个 work unit 的成本有界。
## [br]
## @api public
## [br]
## @since 11.0.0
var save_preparation_work_budget_per_tick: int = 64:
	set(value):
		save_preparation_work_budget_per_tick = maxi(value, 1)

## 单个 Profile 每次轮转最多获得的准备 work units。
## [br]
## @api public
## [br]
## @since 11.0.0
var save_preparation_slice_budget: int = 8:
	set(value):
		save_preparation_slice_budget = maxi(value, 1)

## 每帧保存准备的软时间预算（微秒）；为 0 时只使用确定性 work-unit 预算。
##
## 时间预算只能阻止开始下一个协作式 slice，不能抢占正在运行的 Provider 回调。
## [br]
## @api public
## [br]
## @since 11.0.0
var save_preparation_time_budget_usec: int = 2000:
	set(value):
		save_preparation_time_budget_usec = maxi(value, 0)


# --- 私有变量 ---

## Profile 操作使用的 Storage Utility。
## [br]
## @api private
## [br]
var _storage: GFSaveProfileStore = null

## Profile 保存准备阶段读取时间的单调时钟。
## [br]
## @api private
## [br]
var _clock: GFClock = null

## 标记时钟是否由调用方显式注入。
## [br]
## @api private
## [br]
var _clock_explicit: bool = false

## 标记 Storage 是否由调用方显式设置。
## [br]
## @api private
## [br]
var _storage_explicit: bool = false

## 按 Profile ID 保存的运行状态。
## [br]
## @api private
## [br]
var _states: Dictionary = {}

## 标记 Utility 是否已释放。
## [br]
## @api private
## [br]
var _disposed: bool = false

## 标记是否请求在安全时机释放 Utility。
## [br]
## @api private
## [br]
var _dispose_requested: bool = false

## 当前同步处理嵌套深度。
## [br]
## @api private
## [br]
var _processing_depth: int = 0

## 当前不安全 Provider/状态回调的嵌套深度。
## [br]
## @api private
## [br]
var _unsafe_callback_depth: int = 0

## 等待发出完成通知的操作队列。
## [br]
## @api private
## [br]
var _pending_completion_operations: Array[GFSaveProfileOperation] = []

## 标记 Utility 是否正在发出完成通知。
## [br]
## @api private
## [br]
var _emitting_completions: bool = false

## 待处理 Profile 调度链表的头节点。
## [br]
## @api private
## [br]
var _pending_schedule_head: ProfileState = null

## 待处理 Profile 调度链表的尾节点。
## [br]
## @api private
## [br]
var _pending_schedule_tail: ProfileState = null

## 活跃保存准备链表的头节点。
## [br]
## @api private
## [br]
var _active_preparation_head: ProfileState = null

## 活跃保存准备链表的尾节点。
## [br]
## @api private
## [br]
var _active_preparation_tail: ProfileState = null

## 标记 Utility 是否接受新的操作请求。
## [br]
## @api private
## [br]
var _admission_open: bool = true

## 等待 Utility 完成 quiesce 的异步完成对象。
## [br]
## @api private
## [br]
var _quiesce_completion: GFAsyncCompletion = null

## 下一个管理操作使用的递增序号。
## [br]
## @api private
## [br]
var _next_management_serial: int = 1


# --- Godot 生命周期方法 ---

func _init() -> void:
	_clock = GFClock.new()
	tick_enabled = true
	ignore_pause = true
	ignore_time_scale = true


# --- 公共方法 ---

## 获取同步确认文档捕获的固定预算；不等于远端上传预算。
## [br]
## @api public
## [br]
## @since 12.0.0
## [br]
## @return 独立的规范编码预算。
## [br]
## @schema return: Dictionary with max_depth:int,max_items:int,max_output_bytes:int,max_string_length:int.
static func get_sync_snapshot_limits() -> Dictionary:
	return {
		"max_depth": 128,
		"max_items": 1000000,
		"max_output_bytes": 67108864,
		"max_string_length": 16777216,
	}


## 只读测量完整同步文档封套，不创建确认快照或复制未经验证的数据。
## [br]
## @api public
## [br]
## @since 12.0.0
## [br]
## @param document_data: 调用期间保持不变的完整文档数据。
## [br]
## @schema document_data: GFSaveDocument 封套；这里只检查原生值与捕获预算，不代替 schema 验证。
## [br]
## @return 预算报告；失败 observed 只包含已遍历部分。
## [br]
## @schema return: Dictionary with ok:bool,error_kind:StringName,path:String,layer:StringName,limits:Dictionary,observed:Dictionary.
static func measure_sync_snapshot(document_data: Dictionary) -> Dictionary:
	var options: Dictionary = get_sync_snapshot_limits()
	var limits: Dictionary = options.duplicate()
	options["allow_floats"] = true
	var measured: Dictionary = GFDeterministicVariantSerializer.measure_canonical(document_data, options)
	var ok: bool = GFVariantData.get_option_bool(measured, "ok")
	var kind: StringName = &""
	if not ok:
		kind = &"sync_snapshot_budget_exceeded" if not GFVariantData.get_option_string(measured, "limit_kind").is_empty() else &"invalid_sync_snapshot"
	return {
		"ok": ok,
		"error_kind": kind,
		"path": "" if ok else "document",
		"layer": &"save_sync_snapshot",
		"limits": limits,
		"observed": measured,
	}


## 在架构 ready 阶段采用已注册的 Storage 和 Time 服务。
##
## `setup()` 显式注入的依赖不会被覆盖。
## [br]
## @api public
## [br]
## @since 10.0.0
func ready() -> void:
	if not _storage_explicit:
		var storage_value: Variant = get_utility(GFSaveProfileStore)
		if storage_value is GFSaveProfileStore:
			var architecture_storage: GFSaveProfileStore = storage_value
			_set_storage(architecture_storage)
	if not _clock_explicit:
		var time_value: Variant = get_utility(GFTimeProvider)
		if time_value is GFTimeProvider:
			var time_provider: GFTimeProvider = time_value
			_clock = time_provider.get_clock()


## 声明架构模式下必须显式注册的 Storage 依赖。
##
## `setup()` 仍可用于 standalone 测试与非 Architecture 所有权场景；进入 Architecture
## 生命周期时不会因此绕过 GFSaveProfileStore 的显式注册要求。
## [br]
## @api public
## [br]
## @since 11.0.0
## [br]
## @return 仅包含 GFSaveProfileStore 的依赖声明。
func get_required_utilities() -> Array[Script]:
	var dependencies: Array[Script] = [GFSaveProfileStore]
	return dependencies


## 激活 Profile 服务；底层 Storage 未配置时失败，不创建业务 profile。
## [br]
## @api public
## [br]
## @since 11.0.0
## [br]
## @param _scope: 当前 Profile 服务激活阶段的取消作用域。
## [br]
## @return Storage 可用且实例未 dispose/quiesce 时成功，否则返回失败终态。
func begin_activation(_scope: GFAsyncScope) -> GFAsyncCompletion:
	var completion: GFAsyncCompletion = GFAsyncCompletion.new()
	if _disposed:
		var _failed_disposed: bool = completion.fail("Save Profile Utility is disposed.")
		return completion
	if _quiesce_completion != null:
		var _failed_quiesced: bool = completion.fail("Save Profile Utility cannot reactivate after quiesce.")
		return completion
	if _storage == null:
		var _failed_storage: bool = completion.fail("GFSaveProfileStore must be configured before activation.")
		return completion
	_quiesce_completion = null
	_admission_open = true
	var _succeeded: bool = completion.succeed()
	return completion


## 关闭新 profile 工作准入，并等待已接纳 operation、preparation、retry 与 detached 写入收敛。
##
## 静默期间不会注册业务 profile，也不会取消已接纳工作；这些工作继续由 lifecycle tick
## 和底层 Storage 完成回调推进。
## [br]
## @api public
## [br]
## @since 11.0.0
## [br]
## @param scope: 当前 Profile 服务静默阶段的取消作用域。
## [br]
## @return 所有已接纳工作进入终态后成功的一次性完成源。
func begin_quiesce(scope: GFAsyncScope) -> GFAsyncCompletion:
	_admission_open = false
	_block_all_managed_access_for_shutdown()
	if _quiesce_completion != null:
		return _quiesce_completion
	_quiesce_completion = GFAsyncCompletion.new()
	if scope != null:
		var _bound: bool = _quiesce_completion.bind_cancel_token(scope)
	_try_complete_quiesce()
	return _quiesce_completion


## 推进到期重试。
## [br]
## @api public
## [br]
## @since 10.0.0
## [br]
## @param _delta: 未使用；重试只读取注入时钟的单调时间。
func tick(_delta: float) -> void:
	if _disposed:
		return
	_begin_processing()
	var now_msec: int = _clock.get_monotonic_msec()
	for state_value: Variant in _states.values():
		var state: ProfileState = _get_state_value(state_value)
		if state == null:
			continue
		if (state.manager_reset_operation != null and state.manager_reset_operation.is_completed()):
			_clear_manager_reset_operation(state)
		_reap_expired_managed_permit_if_safe(state)
		if _expire_prior_write_wait(state, now_msec):
			continue
		if state.mode == STATE_RETRY_WAIT and now_msec >= state.retry_due_msec:
			_retry_current_io(state)
		elif (
			state.mode in [STATE_SAVING, STATE_LOADING]
			and state.current_storage_operation != null
			and not state.current_storage_operation.is_completed()
			and now_msec >= state.current_io_deadline_msec
		):
			_handle_current_io_timeout(state)
	if not _disposed and not _dispose_requested:
		_drain_pending_schedule_queue()
	if not _disposed and not _dispose_requested:
		_advance_save_preparations()
	_end_processing()


## 终止所有未完成操作并释放底层信号连接。
## [br]
## @api public
## [br]
## @since 10.0.0
func dispose() -> void:
	if _disposed:
		return
	_admission_open = false
	_block_all_managed_access_for_shutdown()
	if _processing_depth > 0 or _has_active_manager_reset_work():
		_dispose_requested = true
		return
	_dispose_now()
	_drain_completion_events()
	_try_complete_quiesce()


## 显式注入底层存储和可选时钟。
## [br]
## @api public
## [br]
## @since 10.0.0
## [br]
## @param storage: 负责规范标识、读写与恢复授权的 Profile 存储后端。
## [br]
## @param clock: 可选单调时钟；为空时保留当前时钟。
## [br]
## @return 当前 Utility；准入关闭、参数无效、已释放、处于不安全回调或已有 profile 时返回 null。
func setup(storage: GFSaveProfileStore, clock: GFClock = null) -> GFSaveProfileUtility:
	if (
		not _admission_open
		or _disposed
		or _unsafe_callback_depth > 0
		or storage == null
		or not _states.is_empty()
	):
		return null
	_storage_explicit = true
	_set_storage(storage)
	if clock != null:
		_clock = clock
		_clock_explicit = true
	return self


## 注册一个 profile 及其可选迁移注册表。
## [br]
## @api public
## [br]
## @since 10.0.0
## [br]
## @param profile: profile 声明和 section providers。
## [br]
## @param migrations: 该 profile 的迁移注册表。
## [br]
## @return 包含 registered、规范存储标识和全部校验问题的结构化报告。
## [br]
## @schema return: GFValidationReportDictionary-compatible report with registered, profile_id, schema_id, canonical_storage_key, issues, counts, summary, and next_actions.
func register_profile(profile: GFSaveProfile, migrations: GFSaveMigrationRegistry = null) -> Dictionary:
	var report: Dictionary = { "issues": [] }
	if profile != null:
		_append_report_issues(
			report,
			profile.validate_profile()
		)
	else:
		_append_registration_issue(
			report,
			&"missing_profile",
			"Profile is required.",
			"profile"
		)
	if _disposed:
		_append_registration_issue(
			report,
			&"utility_disposed",
			"Save Profile Utility is disposed.",
			"utility"
		)
	if not _admission_open and not _disposed:
		_append_registration_issue(
			report,
			&"utility_quiescing",
			"Save Profile Utility is not accepting new registrations.",
			"utility"
		)
	if _unsafe_callback_depth > 0:
		_append_registration_issue(
			report,
			&"reentrant_registration",
			"Profile registration is not allowed from a Provider or state callback.",
			"utility"
		)
	if _storage == null:
		_append_registration_issue(
			report,
			&"storage_unconfigured",
			"GFSaveProfileStore must be configured before registration.",
			"storage"
		)
	var canonical_storage_key: String = ""
	if (
		profile != null
		and _storage != null
		and not profile.storage_key.is_empty()
		and _unsafe_callback_depth == 0
		and _admission_open
		and not _disposed
	):
		var store: GFSaveProfileStore = _storage
		_enter_unsafe_callback()
		canonical_storage_key = store.resolve_key(profile.storage_key)
		_exit_unsafe_callback()
		if (
			_disposed
			or _dispose_requested
			or not _admission_open
			or _storage != store
		):
			_append_registration_issue(
				report,
				&"registration_interrupted",
				"The Profile store or admission changed during key resolution.",
				"storage_key"
			)
		if canonical_storage_key.is_empty():
			_append_registration_issue(
				report,
				&"invalid_storage_path",
				"The Profile store rejected this storage key.",
				"storage_key"
			)
	if profile != null and _states.has(profile.profile_id):
		_append_registration_issue(
			report,
			&"duplicate_profile_id",
			"Profile id is already registered.",
			"profile_id"
		)
	for state_value: Variant in _states.values():
		var existing: ProfileState = _get_state_value(state_value)
		if (
			existing != null
			and not canonical_storage_key.is_empty()
			and existing.storage_key == canonical_storage_key
		):
			_append_registration_issue(
				report,
				&"duplicate_storage_target",
				"Canonical storage target is already owned by another Profile.",
				"storage_key"
			)
	if not GFVariantData.get_option_array(report, "issues").is_empty():
		return _finalize_registration_report(
			report,
			profile,
			canonical_storage_key,
			false
		)
	var state: ProfileState = ProfileState.new()
	state.profile_id = profile.profile_id
	state.schema_id = profile.get_effective_schema_id()
	state.storage_key = canonical_storage_key
	state.schema_version = profile.schema_version
	state.schema = profile.build_schema()
	state.providers = profile.get_providers()
	state.recovery_policy = _duplicate_recovery_policy(profile.recovery_policy)
	state.save_enabled = profile.save_enabled
	state.load_enabled = profile.load_enabled
	for provider: GFSaveSectionProvider in state.providers:
		if provider == null or not provider.lock_definition_for_framework():
			_append_registration_issue(
				report,
				&"provider_lock_failed",
				"Provider could not be locked for runtime ownership.",
				"providers"
			)
			return _finalize_registration_report(
				report,
				profile,
				canonical_storage_key,
				false
			)
		state.provider_ids[provider.section_id] = true
		var payload_policy: GFSavePayloadPolicy = provider.copy_payload_policy_for_framework()
		if payload_policy != null:
			state.payload_policies[provider.section_id] = payload_policy
	state.migrations = migrations
	_states[profile.profile_id] = state
	return _finalize_registration_report(
		report,
		profile,
		canonical_storage_key,
		true
	)


## 注销空闲 profile。
## [br]
## @api public
## [br]
## @since 10.0.0
## [br]
## @param profile_id: profile ID。
## [br]
## @return 准入开放、回调安全且 profile 空闲并无任何待处理工作时返回 true。
func unregister_profile(profile_id: StringName) -> bool:
	var state: ProfileState = _get_state(profile_id)
	return _unregister_profile(state, null)


## 请求异步保存 profile。
##
## 在途写入期间的新请求只保留最新 generation；每个句柄在覆盖自身 generation
## 的写入成功或失败后完成。
## [br]
## @api public
## [br]
## @since 10.0.0
## [br]
## @param profile_id: profile ID。
## [br]
## @param request: 一次性保存请求；null 表示三个元数据字典均为空。
## [br]
## @return 保存操作句柄；无效请求返回已失败句柄。
func save_profile(profile_id: StringName, request: GFSaveProfileRequest = null) -> GFSaveProfileOperation:
	return _request_save_profile(
		profile_id,
		request,
		null,
		[]
	)


## 请求异步读取、迁移、校验并应用 profile。
##
## 捕获调用时的写入屏障。受管对账成功后从已采用的持久化状态读取，新的保存会建立下一道屏障。
## [br]
## @api public
## [br]
## @since 10.0.0
## [br]
## @param profile_id: profile ID。
## [br]
## @param context: 迁移和 provider 应用使用的临时上下文。
## [br]
## @param metadata: 仅写入终态结果的调用方元数据。
## [br]
## @schema context: Dictionary with caller-defined ephemeral operation data.
## [br]
## @schema metadata: Dictionary with caller-defined result metadata.
## [br]
## @return 读取操作句柄；无效请求返回已失败句柄。
func load_profile(
	profile_id: StringName,
	context: Dictionary = {},
	metadata: Dictionary = {}
) -> GFSaveProfileOperation:
	return _request_load_profile(
		profile_id,
		context,
		metadata,
		null,
		false
	)


## 等待调用时的写入屏障。严格对账成功后，屏障回到最近确认写入的代次，原未知保存仍保留其终态。
## [br]
## @api public
## [br]
## @since 10.0.0
## [br]
## @param profile_id: profile ID。
## [br]
## @param metadata: 仅写入终态结果的调用方元数据。
## [br]
## @schema metadata: Dictionary with caller-defined result metadata.
## [br]
## @return flush 操作句柄；没有待保存 generation 时立即成功。
func flush_profile(profile_id: StringName, metadata: Dictionary = {}) -> GFSaveProfileOperation:
	return _request_flush_profile(
		profile_id,
		metadata,
		null
	)


## 获取已成功持久化的 generation。
## [br]
## @api public
## [br]
## @since 10.0.0
## [br]
## @param profile_id: profile ID。
## [br]
## @return 未注册或从未保存时返回 0。
func get_persisted_generation(profile_id: StringName) -> int:
	var state: ProfileState = _get_state(profile_id)
	return state.persisted_generation if state != null else 0


## 获取稳定状态机快照。
## [br]
## @api public
## [br]
## @since 10.0.0
## [br]
## @param profile_id: profile ID。
## [br]
## @return profile 状态摘要；未注册时为空字典。
## [br]
## @schema return: Dictionary with profile_id, schema_id, state, generation, persisted_generation, failed_generation, save_queue_size, load_queue_size, flush_queue_size, current_generation, attempt_count, schedule_enqueued, preparation_enqueued, preparation_phase, preparation_provider_index, preparation_section_id, preparation_work_units, preparation_duration_msec, storage_duration_msec, write_outcome_unknown, unknown_write_generations, detached_write_count, and detached_storage_request_ids.
func get_profile_state_snapshot(profile_id: StringName) -> Dictionary:
	var state: ProfileState = _get_state(profile_id)
	if state == null:
		return {}
	return {
		"profile_id": profile_id,
		"schema_id": state.schema_id,
		"state": state.mode,
		"generation": state.generation,
		"persisted_generation": state.persisted_generation,
		"failed_generation": state.last_failed_generation,
		"save_queue_size": state.save_operations.size(),
		"load_queue_size": state.load_operations.size(),
		"flush_queue_size": state.flush_operations.size(),
		"current_generation": state.current_generation,
		"attempt_count": state.current_attempt_count,
		"schedule_enqueued": state.pending_schedule_enqueued,
		"preparation_enqueued": state.active_preparation_enqueued,
		"preparation_phase": state.current_preparation_phase,
		"preparation_provider_index": state.current_preparation_provider_index,
		"preparation_section_id": state.current_preparation_section_id,
		"preparation_work_units": state.current_preparation_work_units,
		"preparation_duration_msec": _get_current_preparation_duration(state),
		"storage_duration_msec": _get_current_storage_duration(state),
		"write_outcome_unknown": not state.unknown_write_generations.is_empty(),
		"unknown_write_generations": _get_sorted_generation_keys(state.unknown_write_generations),
		"detached_write_count": state.detached_write_operations.size(),
		"detached_storage_request_ids": _get_sorted_request_ids(state.detached_write_operations),
	}


# --- 框架内部方法 ---

## 开启同步文档捕获；不改变已保存的数据或账号绑定。
## [br]
## @api framework_internal
## [br]
## @since 12.0.0
## [br]
## @param profile_id: 已注册 Profile。
## [br]
## @return 注册且未释放时为 true；后续成功保存或加载建立快照。
func enable_sync_snapshot_for_framework(profile_id: StringName) -> bool:
	var state: ProfileState = _get_state(profile_id)
	if (
		state == null
		or _disposed
		or _dispose_requested
	):
		return false
	state._sync_snapshot_enabled = true
	return true


## 获取内容代际，不包含 checkpoint 专用写入次数。
## [br]
## @api framework_internal
## [br]
## @since 12.0.0
## [br]
## @param profile_id: 已注册 Profile。
## [br]
## @return 非负代际；未注册时为 -1。
func get_sync_generation_for_framework(profile_id: StringName) -> int:
	var state: ProfileState = _get_state(profile_id)
	return state._sync_content_generation if state != null else -1


## 获取已确认的当前同步快照；在途、失败或未知写入不能冒充已确认版本。
## [br]
## @api framework_internal
## [br]
## @since 12.0.0
## [br]
## @param profile_id: 已启用捕获的 Profile。
## [br]
## @return 独立数据快照或空字典；包含业务载荷，不应用于日志。
## [br]
## @schema return: Empty on unavailable; otherwise Dictionary with document:GFSaveDocument,checkpoint:Dictionary,local_generation:int.
func get_sync_snapshot_for_framework(profile_id: StringName) -> Dictionary:
	var state: ProfileState = _get_state(profile_id)
	if (
		state == null
		or not state._sync_snapshot_enabled
		or state._sync_document.is_empty()
	):
		return {}
	if (
		state.mode != STATE_IDLE
		or _has_pending_operations(state)
		or not state.detached_write_operations.is_empty()
		or state.barrier_generation != state.persisted_generation
	):
		return {}
	var document: GFSaveDocument = GFSaveDocument.from_dict(state._sync_document)
	if document == null:
		return {}
	return {
		"document": document,
		"checkpoint": state._sync_checkpoint.duplicate(true) if not state._sync_checkpoint.is_empty() else _SYNC_CHECKPOINT_SCRIPT.initial(),
		"local_generation": state._sync_content_generation,
	}


## 为事务协调器原子声明一个已注册 Profile 的管理所有权。
##
## 返回值是 Utility 创建的 opaque capability；调用方不得公开、复制或伪造它。
## [br]
## @api framework_internal
## [br]
## @since 11.0.0
## [br]
## @param profile_id: 已注册且空闲的 Profile ID。
## [br]
## @param owner: 管理该 Profile 的协调器实例。
## [br]
## @return 成功时返回 opaque permit；否则返回 null。
func claim_profile_management_for_framework(profile_id: StringName, owner: Object) -> RefCounted:
	var state: ProfileState = _get_state(profile_id)
	_reap_expired_managed_permit_if_safe(state)
	if (
		not _admission_open
		or _disposed
		or _dispose_requested
		or _unsafe_callback_depth > 0
		or owner == null
		or state == null
		or state.memory_transaction_active
		or state.managed_permit != null
		or state.mode != STATE_IDLE
		or _has_pending_operations(state)
		or state.manager_reset_operation != null
		or not state.detached_write_operations.is_empty()
	):
		return null
	var permit: ManagedProfilePermit = ManagedProfilePermit.new()
	if not permit.configure_for_framework(owner, _next_management_serial):
		return null
	_next_management_serial += 1
	state.managed_permit = permit
	state.managed_access = MANAGED_ACCESS_BLOCKED
	return permit


## 更新受管 Profile 的直接操作权限。
## [br]
## @api framework_internal
## [br]
## @since 11.0.0
## [br]
## @param profile_id: 受管 Profile ID。
## [br]
## @param permit: claim 时返回的 opaque capability。
## [br]
## @param access: `MANAGED_ACCESS_*` 常量之一。
## [br]
## @return BLOCKED 在 capability 匹配时立即生效；放宽权限还要求稳定且准入开放。
func set_profile_managed_access_for_framework(
	profile_id: StringName,
	permit: RefCounted,
	access: int
) -> bool:
	var state: ProfileState = _get_state(profile_id)
	_reap_expired_managed_permit_if_safe(state)
	if (
		state == null
		or not _is_valid_managed_permit(state, permit)
		or access not in [MANAGED_ACCESS_BLOCKED, MANAGED_ACCESS_SAVE_FLUSH]
	):
		return false
	if access == MANAGED_ACCESS_BLOCKED:
		state.managed_access = MANAGED_ACCESS_BLOCKED
		return true
	if (
		not _admission_open
		or _disposed
		or _dispose_requested
		or _unsafe_callback_depth > 0
		or state.memory_transaction_active
		or state.manager_reset_operation != null
	):
		return false
	state.managed_access = access
	return true


## 释放一个空闲 Profile 的管理 capability。
## [br]
## @api framework_internal
## [br]
## @since 11.0.0
## [br]
## @param profile_id: 受管 Profile ID。
## [br]
## @param permit: claim 时返回的 opaque capability。
## [br]
## @return Profile 空闲且 capability 匹配时返回 true。
func release_profile_management_for_framework(profile_id: StringName, permit: RefCounted) -> bool:
	var state: ProfileState = _get_state(profile_id)
	_reap_expired_managed_permit_if_safe(state)
	if (
		not _admission_open
		or _disposed
		or _dispose_requested
		or _unsafe_callback_depth > 0
		or state == null
		or state.memory_transaction_active
		or not _is_valid_managed_permit(state, permit)
		or state.mode != STATE_IDLE
		or _has_pending_operations(state)
		or state.manager_reset_operation != null
		or not state.detached_write_operations.is_empty()
	):
		return false
	state.managed_permit.invalidate_for_framework()
	state.managed_permit = null
	state.managed_access = MANAGED_ACCESS_BLOCKED
	return true


## 放弃一个 management capability，并立即关闭该 Profile 的全部受管与直接准入。
##
## 已接纳的低层工作不会被取消；Utility 会在 pending、内存事务与物理写入尾部
## 全部收敛后自动清理失效 capability。该入口只减少权限，可用于 manager 关闭路径。
## [br]
## @api framework_internal
## [br]
## @since 11.0.0
## [br]
## @param profile_id: 受管 Profile ID。
## [br]
## @param permit: claim 时返回的 opaque capability。
## [br]
## @return capability 身份匹配且已被失效时返回 true。
func abandon_profile_management_for_framework(profile_id: StringName, permit: RefCounted) -> bool:
	var state: ProfileState = _get_state(profile_id)
	if (
		_disposed
		or state == null
		or permit == null
		or state.managed_permit == null
		or state.managed_permit != permit
	):
		return false
	state.managed_access = MANAGED_ACCESS_BLOCKED
	state.managed_permit.invalidate_for_framework()
	_reap_expired_managed_permit_if_safe(state)
	return true


## 以 manager capability 请求保存。
## [br]
## @api framework_internal
## [br]
## @since 11.0.0
## [br]
## @param profile_id: 受管 Profile ID。
## [br]
## @param request: 一次性保存请求。
## [br]
## @param permit: claim 时返回的 opaque capability。
## [br]
## @param section_overrides: 当前 generation 必须原样持久化的候选 section。
## [br]
## @return 低层保存操作；capability 无效时返回失败句柄且不 claim request。
func save_profile_for_manager_for_framework(
	profile_id: StringName,
	request: GFSaveProfileRequest,
	permit: RefCounted,
	section_overrides: Array[GFSaveSection] = []
) -> GFSaveProfileOperation:
	return _request_save_profile(
		profile_id,
		request,
		permit,
		section_overrides
	)


## 以 manager capability 请求严格读取。
## [br]
## @api framework_internal
## [br]
## @since 11.0.0
## [br]
## @param profile_id: 受管 Profile ID。
## [br]
## @param context: Provider 与迁移临时上下文。
## [br]
## @param metadata: 低层结果元数据。
## [br]
## @param permit: claim 时返回的 opaque capability。
## [br]
## @param reconcile: 域持有对账租约时设为 true，全部写入停止后严格重读并采用持久化状态。
## [br]
## @schema context: Dictionary with caller-defined ephemeral operation data.
## [br]
## @schema metadata: Dictionary with caller-defined result metadata.
## [br]
## @return 忽略 `ACTION_USE_CURRENT_STATE` 的低层读取操作。
func load_profile_strict_for_manager_for_framework(
	profile_id: StringName,
	context: Dictionary,
	metadata: Dictionary,
	permit: RefCounted,
	reconcile: bool = false
) -> GFSaveProfileOperation:
	return _request_load_profile(
		profile_id,
		context,
		metadata,
		permit,
		true,
		reconcile
	)


## 为受管 Profile 的精确 Storage 读取结果创建一次性 family reset 授权。
##
## 仅在 observed_result 仍携带同一后端、同一冻结 storage_key 的恢复
## CORRUPT 来源绑定时返回可用授权；高层文档损坏或来源不匹配返回 null。
## [br]
## @api framework_internal
## [br]
## @since 11.0.0
## [br]
## @param profile_id: 受管 Profile ID。
## [br]
## @param observed_result: 严格读取保留的底层 Storage 结果。
## [br]
## @param permit: claim 时返回的 opaque capability。
## [br]
## @return 可用于同一 Profile logical family 的一次性授权；不可授权时为 null。
func create_profile_family_reset_authorization_for_manager_for_framework(
	profile_id: StringName,
	observed_result: GFSaveStoreRead,
	permit: RefCounted
) -> RefCounted:
	var state: ProfileState = _get_state(profile_id)
	_reap_expired_managed_permit_if_safe(state)
	if (
		not _admission_open
		or _disposed
		or _dispose_requested
		or _unsafe_callback_depth > 0
		or state == null
		or _storage == null
		or observed_result == null
		or not _is_valid_managed_permit(state, permit)
		or state.memory_transaction_active
		or state.mode != STATE_IDLE
		or _has_pending_operations(state)
		or state.current_storage_operation != null
		or state.manager_reset_operation != null
		or not state.detached_write_operations.is_empty()
		or state.pending_schedule_enqueued
		or state.active_preparation_enqueued
	):
		return null
	var authorization: RefCounted = _storage.authorize_recovery(state.storage_key, observed_result)
	return authorization


## 在 coordinator 消费 reset 授权前复核目标 Storage family 仍是原 corrupt 观察快照。
## [br]
## @api framework_internal
## [br]
## @since 11.0.0
## [br]
## @param profile_id: 受管 Profile ID。
## [br]
## @param authorization: 待复核且尚未消费的 family reset 授权。
## [br]
## @param permit: claim 时返回的 opaque capability。
## [br]
## @return Profile、permit 与当前 Storage family 快照都匹配时返回 true。
func validate_profile_family_reset_authorization_for_manager_for_framework(
	profile_id: StringName,
	authorization: RefCounted,
	permit: RefCounted
) -> bool:
	var state: ProfileState = _get_state(profile_id)
	_reap_expired_managed_permit_if_safe(state)
	if (
		not _admission_open
		or _disposed
		or _dispose_requested
		or _unsafe_callback_depth > 0
		or state == null
		or _storage == null
		or authorization == null
		or not _is_valid_managed_permit(state, permit)
		or state.memory_transaction_active
		or state.mode != STATE_IDLE
		or _has_pending_operations(state)
		or state.current_storage_operation != null
		or state.manager_reset_operation != null
		or not state.detached_write_operations.is_empty()
		or state.pending_schedule_enqueued
		or state.active_preparation_enqueued
	):
		return false
	return _storage.can_recover(state.storage_key, authorization)


## 以 manager capability 对受管 Profile 的 frozen Storage family 发起 reset/recreate。
## [br]
## @api framework_internal
## [br]
## @since 11.0.0
## [br]
## @param profile_id: 受管 Profile ID。
## [br]
## @param authorization: 同一 Utility 为该 Profile 创建的可用一次性授权。
## [br]
## @param permit: claim 时返回的 opaque capability。
## [br]
## @return 低层 reset 物理操作；身份、准入或授权无效时返回 null 且不 claim 授权。
func reset_profile_family_for_manager_for_framework(
	profile_id: StringName,
	authorization: RefCounted,
	permit: RefCounted
) -> GFSavePersistenceOperation:
	var state: ProfileState = _get_state(profile_id)
	_reap_expired_managed_permit_if_safe(state)
	if (
		not _admission_open
		or _disposed
		or _dispose_requested
		or _unsafe_callback_depth > 0
		or state == null
		or _storage == null
		or authorization == null
		or not _is_valid_managed_permit(state, permit)
		or state.memory_transaction_active
		or state.mode != STATE_IDLE
		or _has_pending_operations(state)
		or state.current_storage_operation != null
		or state.manager_reset_operation != null
		or not state.detached_write_operations.is_empty()
		or state.pending_schedule_enqueued
		or state.active_preparation_enqueued
	):
		return null
	_begin_processing()
	var operation: GFSavePersistenceOperation = _storage.recover(state.storage_key, authorization)
	if operation != null:
		if operation.get_operation() != GFSavePersistenceOperation.OPERATION_RESET or operation.get_request_id() <= 0:
			_end_processing()
			return null
	_observe_manager_reset_operation(state, operation)
	_end_processing()
	return operation


## 以 manager capability 请求 flush。
## [br]
## @api framework_internal
## [br]
## @since 11.0.0
## [br]
## @param profile_id: 受管 Profile ID。
## [br]
## @param metadata: 低层结果元数据。
## [br]
## @param permit: claim 时返回的 opaque capability。
## [br]
## @schema metadata: Dictionary with caller-defined result metadata.
## [br]
## @return 低层 flush 操作。
func flush_profile_for_manager_for_framework(
	profile_id: StringName,
	metadata: Dictionary,
	permit: RefCounted
) -> GFSaveProfileOperation:
	return _request_flush_profile(
		profile_id,
		metadata,
		permit
	)


## 以 manager capability 注销 Profile。
## [br]
## @api framework_internal
## [br]
## @since 11.0.0
## [br]
## @param profile_id: 受管 Profile ID。
## [br]
## @param permit: claim 时返回的 opaque capability。
## [br]
## @return 注销成功时返回 true。
func unregister_profile_for_manager_for_framework(profile_id: StringName, permit: RefCounted) -> bool:
	return _unregister_profile(
		_get_state(profile_id),
		permit
	)


## 获取事务协调器所需的无载荷编译描述。
## [br]
## @api framework_internal
## [br]
## @since 11.0.0
## [br]
## @param profile_id: 已注册 Profile ID。
## [br]
## @return 编译身份、能力与 Provider 引用；不存在时为空。
## [br]
## @schema return: Internal Dictionary with profile_id, schema_id, schema_version, save_enabled, load_enabled, providers, and generation fields.
func get_profile_descriptor_for_manager_for_framework(profile_id: StringName) -> Dictionary:
	var state: ProfileState = _get_state(profile_id)
	if state == null:
		return {}
	return {
		"profile_id": state.profile_id,
		"schema_id": state.schema_id,
		"schema_version": state.schema_version,
		"save_enabled": state.save_enabled,
		"load_enabled": state.load_enabled,
		"providers": state.providers.duplicate(),
		"generation": state.generation,
	}


## 查询 generation 的竞态安全持久化证据。
## [br]
## @api framework_internal
## [br]
## @since 11.0.0
## [br]
## @param profile_id: Profile ID。
## [br]
## @param generation: 目标写入代次，0 表示尚未分配代次时查询 Profile 的写入状态。
## [br]
## @return payload-free evidence；Profile 或 generation 无效时为空。
## [br]
## @schema return: Internal Dictionary with state, profile_id, generation, persisted_generation, writes_pending, status, error_code, error, and storage_request_ids fields.
func get_generation_evidence_for_framework(profile_id: StringName, generation: int) -> Dictionary:
	var state: ProfileState = _get_state(profile_id)
	if state == null or generation < 0:
		return {}
	var evidence: Dictionary = {
		"state": &"pending",
		"profile_id": profile_id,
		"generation": generation,
		"persisted_generation": state.persisted_generation,
		"writes_pending": _has_unsettled_writes(state),
		"status": &"",
		"error_code": int(OK),
		"error": "",
		"storage_request_ids": PackedInt64Array(),
	}
	if generation == 0:
		evidence["state"] = &"unresolved"
		return evidence
	var barrier_failure: Dictionary = _get_barrier_failure(state, generation)
	if not barrier_failure.is_empty():
		var failure_status: StringName = GFVariantData.get_option_string_name(barrier_failure, "status")
		evidence["state"] = (&"outcome_unknown" if failure_status == GFSaveProfileResult.STATUS_OUTCOME_UNKNOWN else &"failed")
		evidence["status"] = failure_status
		evidence["error_code"] = GFVariantData.get_option_int(
			barrier_failure,
			"error_code",
			int(FAILED)
		)
		evidence["error"] = GFVariantData.get_option_string(barrier_failure, "error")
		evidence["storage_request_ids"] = _get_request_id_array(GFVariantData.get_option_value(barrier_failure, "storage_request_ids"))
		return evidence
	if generation <= state.persisted_generation:
		evidence["state"] = &"persisted"
		return evidence
	if not _has_pending_save_covering_generation(state, generation):
		evidence["state"] = &"unresolved"
	return evidence


## 捕获并应用受管 Profile 的完整 section replacement 候选。
##
## 本方法只执行内存阶段；调用方必须保留成功结果中的 snapshots，直到持久化
## 确认或显式逆序回滚。结果不得进入外部日志。
## [br]
## @api framework_internal
## [br]
## @since 11.0.0
## [br]
## @param profile_id: 受管且空闲的活动 Profile ID。
## [br]
## @param candidates: 已完成边界校验的候选 section。
## [br]
## @param context: Provider apply/rollback 临时上下文。
## [br]
## @param permit: claim 时返回的 opaque capability。
## [br]
## @schema context: Dictionary with caller-defined ephemeral operation data.
## [br]
## @param retention_deletions: 与本次候选一起提交的保留内容删除指令。
## [br]
## @schema retention_deletions: Dictionary[StringName, Dictionary]，分区 ID 对应 GFSavePayloadPolicy.merge 的删除指令。
## [br]
## @param replace_retained: true 将候选作为完整保留基线；false 将当前运行投影合并到原基线。
## [br]
## @return 内部 apply 结果；成功结果含 provider_ids 与 snapshots。
## [br]
## @schema return: Internal Dictionary with ok, failure_stage, failed_section_id, error_code, error, rollback_errors, provider_ids, snapshots, and accepted full candidates fields.
func apply_profile_candidates_for_manager_for_framework(
	profile_id: StringName,
	candidates: Array[GFSaveSection],
	context: Dictionary,
	permit: RefCounted,
	retention_deletions: Dictionary = {},
	replace_retained: bool = false
) -> Dictionary:
	var state: ProfileState = _get_state(profile_id)
	if (
		not _admission_open
		or _disposed
		or _dispose_requested
		or not _is_valid_managed_permit(state, permit)
		or _unsafe_callback_depth > 0
		or state.memory_transaction_active
		or state.mode != STATE_IDLE
		or _has_pending_operations(state)
		or not state.detached_write_operations.is_empty()
		or (
			candidates.is_empty()
			and not replace_retained
		)
	):
		return _make_candidate_failure(
			&"admission",
			&"",
			ERR_BUSY,
			"Managed Profile candidates are not admitted in the current state."
		)
	state.memory_transaction_active = true
	_begin_processing()
	var candidates_by_id: Dictionary = {}
	for candidate: GFSaveSection in candidates:
		if candidate == null:
			return _finish_managed_memory_transaction(
				state,
				_make_candidate_failure(
					&"validation",
					&"",
					ERR_INVALID_DATA,
					"Candidate section is null."
				)
			)
		var section_id: StringName = candidate.get_section_id()
		if section_id == &"" or candidates_by_id.has(section_id):
			return _finish_managed_memory_transaction(
				state,
				_make_candidate_failure(
					&"validation",
					section_id,
					ERR_INVALID_DATA,
					"Candidate section IDs must be non-empty and unique."
				)
			)
		candidates_by_id[section_id] = candidate
	for section_id: Variant in retention_deletions:
		if not candidates_by_id.has(section_id) or not retention_deletions[section_id] is Dictionary:
			return _finish_managed_memory_transaction(
				state,
				_make_candidate_failure(
					&"validation",
					&"",
					ERR_INVALID_DATA,
					"Retention deletion sections must match mutation candidates."
				)
			)
	var ordered_providers: Array[GFSaveSectionProvider] = []
	var snapshots: Dictionary = {}
	for provider: GFSaveSectionProvider in state.providers:
		if provider == null or not candidates_by_id.has(provider.section_id):
			continue
		var candidate: GFSaveSection = _get_section_value(GFVariantData.get_option_value(candidates_by_id, provider.section_id))
		if (
			candidate == null
			or candidate.get_schema_version() != provider.schema_version
			or not provider.load_enabled
			or not provider.save_enabled
			or not GFVariantData.get_option_bool(
				candidate.validate_section(),
				"ok",
				false
			)
		):
			return _finish_managed_memory_transaction(
				state,
				_make_candidate_failure(
					&"validation",
					provider.section_id,
					ERR_INVALID_DATA,
					"Candidate section does not match a mutable persisted Provider."
				)
			)
		_enter_unsafe_callback()
		if not replace_retained:
			candidate = _merge_retained_section(
				state,
				candidate,
				GFVariantData.get_option_dictionary(retention_deletions, provider.section_id)
			)
		var snapshot: GFSaveSection = _capture_retained_section(
			state,
			provider,
			context
		)
		_exit_unsafe_callback()
		var permit_remains_valid: bool = _is_valid_managed_permit(state, permit)
		if (
			snapshot == null
			or candidate == null
			or _dispose_requested
			or not _admission_open
			or not permit_remains_valid
		):
			var snapshot_error_code: Error = ERR_INVALID_DATA
			var snapshot_error: String = "Save section Provider failed to capture a mutation rollback snapshot."
			if _dispose_requested:
				snapshot_error_code = ERR_UNAVAILABLE
				snapshot_error = "Save Profile Utility was disposed during mutation capture."
			elif not _admission_open:
				snapshot_error_code = ERR_BUSY
				snapshot_error = "Save Profile Utility began quiescing during mutation capture."
			elif not permit_remains_valid:
				snapshot_error_code = ERR_UNAUTHORIZED
				snapshot_error = ("Managed Profile authority was abandoned during mutation capture.")
			return _finish_managed_memory_transaction(
				state,
				_make_candidate_failure(
					&"snapshot",
					provider.section_id,
					snapshot_error_code,
					snapshot_error
				)
			)
		ordered_providers.append(provider)
		snapshots[provider.section_id] = snapshot
		candidates_by_id[provider.section_id] = candidate
	if ordered_providers.size() != candidates_by_id.size():
		return _finish_managed_memory_transaction(
			state,
			_make_candidate_failure(
				&"validation",
				&"",
				ERR_DOES_NOT_EXIST,
				"At least one candidate section is not owned by the Profile."
			)
		)
	var attempted: Array[GFSaveSectionProvider] = []
	for provider: GFSaveSectionProvider in ordered_providers:
		attempted.append(provider)
		var candidate: GFSaveSection = _get_section_value(GFVariantData.get_option_value(candidates_by_id, provider.section_id))
		_enter_unsafe_callback()
		var apply_error: Error = _apply_retained_section(
			state,
			provider,
			candidate,
			context
		)
		_exit_unsafe_callback()
		var permit_remains_valid: bool = _is_valid_managed_permit(state, permit)
		if (
			apply_error == OK
			and not _dispose_requested
			and _admission_open
			and permit_remains_valid
		):
			continue
		var rollback_errors: Array[GFSaveRollbackFailure] = _rollback_providers(
			state,
			attempted,
			snapshots,
			context
		)
		var terminal_apply_error: Error = apply_error
		var apply_error_message: String = "Save section Provider failed to apply a mutation candidate."
		if _dispose_requested:
			terminal_apply_error = ERR_UNAVAILABLE
			apply_error_message = "Save Profile Utility was disposed during mutation apply."
		elif not _admission_open:
			terminal_apply_error = ERR_BUSY
			apply_error_message = "Save Profile Utility began quiescing during mutation apply."
		elif not permit_remains_valid:
			terminal_apply_error = ERR_UNAUTHORIZED
			apply_error_message = "Managed Profile authority was abandoned during mutation apply."
		var failure: Dictionary = _make_candidate_failure(
			&"apply",
			provider.section_id,
			terminal_apply_error,
			apply_error_message
		)
		failure["rollback_errors"] = rollback_errors
		return _finish_managed_memory_transaction(state, failure)
	var provider_ids: PackedStringArray = PackedStringArray()
	var accepted_candidates: Array[GFSaveSection] = []
	for provider: GFSaveSectionProvider in ordered_providers:
		var _appended: bool = provider_ids.append(String(provider.section_id))
		accepted_candidates.append(_get_section_value(candidates_by_id.get(provider.section_id)))
	return _finish_managed_memory_transaction(
		state,
		{
			"ok": true,
			"provider_ids": provider_ids,
			"snapshots": snapshots,
			"candidates": accepted_candidates,
			"rollback_errors": [],
		}
	)


## 应用完整下载文档，沿用候选回滚并记录未知分区的原值。
## [br]
## @api framework_internal
## [br]
## @since 12.0.0
## [br]
## @param profile_id: 受管活动 Profile。
## [br]
## @param document: 不含框架 checkpoint 的完整本地候选。
## [br]
## @param context: Provider 临时上下文。
## [br]
## @param permit: 管理能力凭证。
## [br]
## @schema context: Dictionary of ephemeral pure data.
## [br]
## @return 与分区候选相同的回滚记录；snapshots 的 int 键0保存未知分区数组。
## [br]
## @schema return: Internal candidate result with ok,provider_ids,snapshots,candidates,rollback_errors; snapshots contains StringName->GFSaveSection plus optional int(0)->Array[GFSaveSection].
func apply_sync_document_for_manager_for_framework(
	profile_id: StringName,
	document: GFSaveDocument,
	context: Dictionary,
	permit: RefCounted
) -> Dictionary:
	var state: ProfileState = _get_state(profile_id)
	if (
		state == null
		or document == null
		or not _is_valid_managed_permit(state, permit)
	):
		return _make_candidate_failure(
			&"validation",
			&"",
			ERR_INVALID_DATA,
			"Sync document is unavailable."
		)
	if document.get_metadata().has(_SYNC_CHECKPOINT_SCRIPT.METADATA_KEY) or not GFVariantData.get_option_bool(
		state.schema.validate_document(document, true),
		"ok"
	):
		return _make_candidate_failure(
			&"validation",
			&"",
			ERR_INVALID_DATA,
			"Sync document does not match the Profile schema."
		)
	var current: GFSaveDocument = GFSaveDocument.from_dict(state._sync_document)
	var candidates: Array[GFSaveSection] = []
	for provider: GFSaveSectionProvider in state.providers:
		if provider == null:
			continue
		var section: GFSaveSection = document.get_section(provider.section_id)
		if provider.save_enabled and provider.load_enabled:
			if section == null:
				return _make_candidate_failure(
					&"validation",
					provider.section_id,
					ERR_INVALID_DATA,
					"Sync candidate must contain every mutable Provider section."
				)
			candidates.append(section)
		elif section != null:
			var old_section: GFSaveSection = current.get_section(provider.section_id) if current != null else null
			if old_section == null or old_section.to_dict() != section.to_dict():
				return _make_candidate_failure(
					&"validation",
					provider.section_id,
					ERR_INVALID_DATA,
					"Sync cannot modify a non-mutable Provider section."
				)
	var applied: Dictionary = apply_profile_candidates_for_manager_for_framework(
		profile_id,
		candidates,
		context,
		permit,
		{},
		true
	)
	if not GFVariantData.get_option_bool(applied, "ok"):
		return applied
	var snapshots: Dictionary = GFVariantData.get_option_dictionary(applied, "snapshots")
	snapshots[0] = state.preserved_unknown_sections.duplicate()
	applied["snapshots"] = snapshots
	_update_preserved_unknown_sections(state, document)
	return applied


## 逆序恢复一次已成功 apply 的受管候选集合。
## [br]
## @api framework_internal
## [br]
## @since 11.0.0
## [br]
## @param profile_id: 受管 Profile ID。
## [br]
## @param provider_ids: apply 时返回的稳定 Provider 顺序。
## [br]
## @param snapshots: apply 时返回的内部回滚快照。
## [br]
## @param context: Provider rollback 临时上下文。
## [br]
## @param permit: claim 时返回的 opaque capability。
## [br]
## @schema snapshots: Internal Dictionary keyed by section ID with GFSaveSection values; a complete sync replacement also uses int key0 for the original Array[GFSaveSection] of preserved unknown sections.
## [br]
## @schema context: Dictionary with caller-defined ephemeral operation data.
## [br]
## @return 按逆序排列的回滚失败证据。
func rollback_profile_candidates_for_manager_for_framework(
	profile_id: StringName,
	provider_ids: PackedStringArray,
	snapshots: Dictionary,
	context: Dictionary,
	permit: RefCounted
) -> Array[GFSaveRollbackFailure]:
	var state: ProfileState = _get_state(profile_id)
	var providers: Array[GFSaveSectionProvider] = []
	if (
		not _admission_open
		or _disposed
		or _dispose_requested
		or not _is_valid_managed_permit(state, permit)
		or _unsafe_callback_depth > 0
		or state.memory_transaction_active
		or state.mode != STATE_IDLE
		or _has_pending_operations(state)
		or not state.detached_write_operations.is_empty()
	):
		return _make_management_rollback_failure(provider_ids)
	state.memory_transaction_active = true
	_begin_processing()
	for provider_id: String in provider_ids:
		var selected: GFSaveSectionProvider = null
		for provider: GFSaveSectionProvider in state.providers:
			if provider != null and provider.section_id == StringName(provider_id):
				selected = provider
				break
		if selected == null:
			return _finish_managed_memory_rollback(
				state,
				_make_management_rollback_failure(provider_ids)
			)
		providers.append(selected)
	if snapshots.has(0):
		state.preserved_unknown_sections.clear()
		var preserved: Variant = snapshots.get(0)
		if preserved is Array:
			for section: Variant in preserved:
				if section is GFSaveSection:
					state.preserved_unknown_sections.append(section)
	return _finish_managed_memory_rollback(
		state,
		_rollback_providers(
			state,
			providers,
			snapshots,
			context
		)
	)


# --- 私有/辅助方法 ---

## 仅在准入开放、档案空闲且没有回调、内存事务、排队工作或脱离写入时注销；托管档案必须提供精确有效 permit，注销前撤销该 permit。
## [br]
## @api private
func _unregister_profile(state: ProfileState, managed_permit: RefCounted) -> bool:
	_reap_expired_managed_permit_if_safe(state)
	var managed_call: bool = _is_valid_managed_permit(state, managed_permit)
	if (
		not _admission_open
		or _disposed
		or _dispose_requested
		or _unsafe_callback_depth > 0
		or state == null
		or state.memory_transaction_active
		or (
			managed_permit != null
			and not managed_call
		)
		or (
			managed_permit == null
			and state.managed_permit != null
		)
		or state.mode != STATE_IDLE
		or _has_pending_operations(state)
		or not state.detached_write_operations.is_empty()
		or not state.unknown_write_generations.is_empty()
		or state.pending_schedule_enqueued
		or state.active_preparation_enqueued
	):
		return false
	if state.managed_permit != null:
		state.managed_permit.invalidate_for_framework()
		state.managed_permit = null
	var _erased: bool = _states.erase(state.profile_id)
	return true


## 校验托管权限、保存能力及回调/加载互斥后，一次性领取请求数据并推进 generation；保存覆盖项须与定义匹配，准入失败返回已拒绝操作。
## [br]
## @api private
func _request_save_profile(
	profile_id: StringName,
	request: GFSaveProfileRequest,
	managed_permit: RefCounted,
	section_overrides: Array[GFSaveSection]
) -> GFSaveProfileOperation:
	var state: ProfileState = _get_state(profile_id)
	_reap_expired_managed_permit_if_safe(state)
	var managed_call: bool = _is_valid_managed_permit(state, managed_permit)
	if not _admission_open:
		return _make_rejected_operation(
			GFSaveProfileOperation.OPERATION_SAVE,
			profile_id,
			GFSaveProfileResult.STATUS_BUSY,
			ERR_BUSY,
			"Save Profile Utility is quiescing."
		)
	if state == null or _disposed:
		return _make_rejected_operation(
			GFSaveProfileOperation.OPERATION_SAVE,
			profile_id,
			GFSaveProfileResult.STATUS_INVALID_PROFILE,
			ERR_DOES_NOT_EXIST,
			"Save profile is not registered."
		)
	if managed_permit != null and not managed_call:
		return _make_rejected_operation(
			GFSaveProfileOperation.OPERATION_SAVE,
			profile_id,
			GFSaveProfileResult.STATUS_INVALID_REQUEST,
			ERR_UNAUTHORIZED,
			"Managed Profile permit is invalid."
		)
	if (not managed_call and not _is_direct_managed_operation_allowed(state, GFSaveProfileOperation.OPERATION_SAVE)):
		return _make_rejected_operation(
			GFSaveProfileOperation.OPERATION_SAVE,
			profile_id,
			GFSaveProfileResult.STATUS_BUSY,
			ERR_BUSY,
			"Managed Profile save is not admitted in the current domain state."
		)
	if (state.managed_permit != null and not state.detached_write_operations.is_empty()):
		return _make_rejected_operation(
			GFSaveProfileOperation.OPERATION_SAVE,
			profile_id,
			GFSaveProfileResult.STATUS_BUSY,
			ERR_BUSY,
			"Managed Profile save is blocked until every detached write settles."
		)
	if not state.save_enabled:
		return _make_rejected_operation(
			GFSaveProfileOperation.OPERATION_SAVE,
			profile_id,
			GFSaveProfileResult.STATUS_UNSUPPORTED_OPERATION,
			ERR_UNAVAILABLE,
			"Save is disabled for this Profile."
		)
	if (
		_unsafe_callback_depth > 0
		or state.memory_transaction_active
		or _is_load_active(state)
		or state.reconcile_load_operation != null
	):
		return _make_rejected_operation(
			GFSaveProfileOperation.OPERATION_SAVE,
			profile_id,
			GFSaveProfileResult.STATUS_BUSY,
			ERR_BUSY,
			"Save is not accepted during load/apply or a Provider callback."
		)
	var compiled_overrides: Dictionary = _compile_section_overrides(state, section_overrides)
	if not section_overrides.is_empty() and compiled_overrides.size() != section_overrides.size():
		return _make_rejected_operation(
			GFSaveProfileOperation.OPERATION_SAVE,
			profile_id,
			GFSaveProfileResult.STATUS_INVALID_REQUEST,
			ERR_INVALID_DATA,
			"Managed save section overrides do not match the Profile definition."
		)
	var owned_request: GFSaveProfileRequest = request
	if owned_request == null:
		owned_request = GFSaveProfileRequest.create(
			{},
			{},
			{}
		)
	var claim: Dictionary = owned_request.claim_for_framework()
	if claim.is_empty():
		return _make_rejected_operation(
			GFSaveProfileOperation.OPERATION_SAVE,
			profile_id,
			GFSaveProfileResult.STATUS_INVALID_REQUEST,
			ERR_INVALID_PARAMETER,
			"Save request is invalid or already claimed."
		)
	var document_metadata_value: Variant = claim.get("document_metadata")
	var context_value: Variant = claim.get("context")
	var result_metadata_value: Variant = claim.get("result_metadata")
	if (
		not document_metadata_value is Dictionary
		or not context_value is Dictionary
		or not result_metadata_value is Dictionary
	):
		return _make_rejected_operation(
			GFSaveProfileOperation.OPERATION_SAVE,
			profile_id,
			GFSaveProfileResult.STATUS_INVALID_REQUEST,
			ERR_INVALID_DATA,
			"Save request ownership record is invalid."
		)
	var document_metadata: Dictionary = document_metadata_value
	var context: Dictionary = context_value
	var result_metadata: Dictionary = result_metadata_value
	_begin_processing()
	state.generation += 1
	state.barrier_generation = state.generation
	var checkpoint: Dictionary = GFVariantData.get_option_dictionary(claim, "sync_checkpoint")
	if (
		checkpoint.is_empty()
		and (
			state._sync_snapshot_enabled
			or not state._sync_checkpoint.is_empty()
		)
	):
		checkpoint = state._sync_checkpoint.duplicate(true) if not state._sync_checkpoint.is_empty() else _SYNC_CHECKPOINT_SCRIPT.initial()
		state._sync_content_generation += 1
		checkpoint["local_generation"] = state._sync_content_generation
	elif not checkpoint.is_empty():
		state._sync_content_generation = maxi(
			state._sync_content_generation,
			GFVariantData.get_option_int(checkpoint, "local_generation")
		)
	if not checkpoint.is_empty():
		document_metadata[_SYNC_CHECKPOINT_SCRIPT.METADATA_KEY] = checkpoint
	state.latest_save_metadata = document_metadata
	state.latest_save_context = context
	state.latest_save_section_overrides = compiled_overrides
	var operation: GFSaveProfileOperation = _make_save_operation(
		profile_id,
		state.generation,
		result_metadata
	)
	state.save_operations.append(operation)
	_enqueue_schedule(state)
	_end_processing()
	return operation


## 核对准入、托管权限和加载能力，拒绝 Provider 回调或内存事务中的请求；记录当前 generation 作为加载屏障并排队调度。
## [br]
## @api private
func _request_load_profile(
	profile_id: StringName,
	context: Dictionary,
	metadata: Dictionary,
	managed_permit: RefCounted,
	strict_recovery: bool,
	reconcile: bool = false
) -> GFSaveProfileOperation:
	var state: ProfileState = _get_state(profile_id)
	_reap_expired_managed_permit_if_safe(state)
	var managed_call: bool = _is_valid_managed_permit(state, managed_permit)
	if not _admission_open:
		return _make_rejected_operation(
			GFSaveProfileOperation.OPERATION_LOAD,
			profile_id,
			GFSaveProfileResult.STATUS_BUSY,
			ERR_BUSY,
			"Save Profile Utility is quiescing."
		)
	if state == null or _disposed:
		return _make_rejected_operation(
			GFSaveProfileOperation.OPERATION_LOAD,
			profile_id,
			GFSaveProfileResult.STATUS_INVALID_PROFILE,
			ERR_DOES_NOT_EXIST,
			"Save profile is not registered."
		)
	if managed_permit != null and not managed_call:
		return _make_rejected_operation(
			GFSaveProfileOperation.OPERATION_LOAD,
			profile_id,
			GFSaveProfileResult.STATUS_INVALID_REQUEST,
			ERR_UNAUTHORIZED,
			"Managed Profile permit is invalid."
		)
	if (not managed_call and not _is_direct_managed_operation_allowed(state, GFSaveProfileOperation.OPERATION_LOAD)):
		return _make_rejected_operation(
			GFSaveProfileOperation.OPERATION_LOAD,
			profile_id,
			GFSaveProfileResult.STATUS_BUSY,
			ERR_BUSY,
			"Managed Profile load must use its transaction coordinator."
		)
	if not state.load_enabled:
		return _make_rejected_operation(
			GFSaveProfileOperation.OPERATION_LOAD,
			profile_id,
			GFSaveProfileResult.STATUS_UNSUPPORTED_OPERATION,
			ERR_UNAVAILABLE,
			"Load is disabled for this Profile."
		)
	if (
		reconcile
		and (
			not managed_call
			or state.managed_access != MANAGED_ACCESS_BLOCKED
			or state.reconcile_load_operation != null
			or _has_unsettled_writes(state)
		)
	):
		return _make_rejected_operation(
			GFSaveProfileOperation.OPERATION_LOAD,
			profile_id,
			GFSaveProfileResult.STATUS_BUSY,
			ERR_BUSY,
			"Reconciliation requires exclusive access after every write has stopped."
		)
	if _unsafe_callback_depth > 0 or state.memory_transaction_active:
		return _make_rejected_operation(
			GFSaveProfileOperation.OPERATION_LOAD,
			profile_id,
			GFSaveProfileResult.STATUS_BUSY,
			ERR_BUSY,
			"Load is not accepted from a Provider or state callback."
		)
	_begin_processing()
	var operation: GFSaveProfileOperation = _make_operation(
		GFSaveProfileOperation.OPERATION_LOAD,
		profile_id,
		state.barrier_generation,
		context,
		metadata,
		strict_recovery,
		managed_permit
	)
	if operation.is_completed():
		_end_processing()
		return operation
	if reconcile:
		state.reconcile_load_operation = operation
	state.load_operations.append(operation)
	_enqueue_schedule(state)
	_end_processing()
	return operation


## 校验 flush 权限后记录当前 generation 的完成屏障；已满足屏障时立即完成，否则进入调度，不自行创建新保存 generation。
## [br]
## @api private
func _request_flush_profile(
	profile_id: StringName,
	metadata: Dictionary,
	managed_permit: RefCounted
) -> GFSaveProfileOperation:
	var state: ProfileState = _get_state(profile_id)
	_reap_expired_managed_permit_if_safe(state)
	var managed_call: bool = _is_valid_managed_permit(state, managed_permit)
	if not _admission_open:
		return _make_rejected_operation(
			GFSaveProfileOperation.OPERATION_FLUSH,
			profile_id,
			GFSaveProfileResult.STATUS_BUSY,
			ERR_BUSY,
			"Save Profile Utility is quiescing."
		)
	if state == null or _disposed:
		return _make_rejected_operation(
			GFSaveProfileOperation.OPERATION_FLUSH,
			profile_id,
			GFSaveProfileResult.STATUS_INVALID_PROFILE,
			ERR_DOES_NOT_EXIST,
			"Save profile is not registered."
		)
	if managed_permit != null and not managed_call:
		return _make_rejected_operation(
			GFSaveProfileOperation.OPERATION_FLUSH,
			profile_id,
			GFSaveProfileResult.STATUS_INVALID_REQUEST,
			ERR_UNAUTHORIZED,
			"Managed Profile permit is invalid."
		)
	if (not managed_call and not _is_direct_managed_operation_allowed(state, GFSaveProfileOperation.OPERATION_FLUSH)):
		return _make_rejected_operation(
			GFSaveProfileOperation.OPERATION_FLUSH,
			profile_id,
			GFSaveProfileResult.STATUS_BUSY,
			ERR_BUSY,
			"Managed Profile flush is not admitted in the current domain state."
		)
	if not state.save_enabled:
		return _make_rejected_operation(
			GFSaveProfileOperation.OPERATION_FLUSH,
			profile_id,
			GFSaveProfileResult.STATUS_UNSUPPORTED_OPERATION,
			ERR_UNAVAILABLE,
			"Flush is disabled for this Profile."
		)
	if _unsafe_callback_depth > 0 or state.memory_transaction_active:
		return _make_rejected_operation(
			GFSaveProfileOperation.OPERATION_FLUSH,
			profile_id,
			GFSaveProfileResult.STATUS_BUSY,
			ERR_BUSY,
			"Flush is not accepted from a Provider or state callback."
		)
	_begin_processing()
	var operation: GFSaveProfileOperation = _make_operation(
		GFSaveProfileOperation.OPERATION_FLUSH,
		profile_id,
		state.barrier_generation,
		{},
		metadata
	)
	if operation.is_completed():
		_end_processing()
		return operation
	state.flush_operations.append(operation)
	_complete_ready_flushes(state)
	if not operation.is_completed():
		_enqueue_schedule(state)
	_end_processing()
	return operation


## 将有待处理操作且当前可调度的状态追加到待调度链表。
## [br]
## @api private
## [br]
func _enqueue_schedule(state: ProfileState) -> void:
	if (
		_disposed
		or _dispose_requested
		or state == null
		or not _has_pending_operations(state)
	):
		return
	if state.is_scheduling:
		state.schedule_requested = true
		return
	if state.pending_schedule_enqueued:
		return
	state.pending_schedule_enqueued = true
	state.pending_schedule_next = null
	if _pending_schedule_tail != null:
		_pending_schedule_tail.pending_schedule_next = state
	else:
		_pending_schedule_head = state
	_pending_schedule_tail = state


## 从待调度链表移除头部状态并清除其排队链接与标记。
## [br]
## @api private
## [br]
func _pop_pending_schedule() -> ProfileState:
	var state: ProfileState = _pending_schedule_head
	if state == null:
		return null
	_pending_schedule_head = state.pending_schedule_next
	if _pending_schedule_head == null:
		_pending_schedule_tail = null
	state.pending_schedule_next = null
	state.pending_schedule_enqueued = false
	return state


## 逐个取出待调度状态，对 idle 且仍有操作的状态执行调度。
## [br]
## @api private
## [br]
func _drain_pending_schedule_queue() -> void:
	while (
		_pending_schedule_head != null
		and not _disposed
		and not _dispose_requested
	):
		var state: ProfileState = _pop_pending_schedule()
		if (
			state != null
			and state.mode == STATE_IDLE
			and _has_pending_operations(state)
		):
			_schedule(state)


## 在空闲模式下按保存轮次与最早加载屏障推进请求；重入调度只设置再次调度标记，加载等待覆盖其 generation 的保存完成或失败。
## [br]
## @api private
func _schedule(state: ProfileState) -> void:
	if (
		_disposed
		or _dispose_requested
		or state == null
	):
		return
	if state.is_scheduling:
		state.schedule_requested = true
		return
	state.is_scheduling = true
	state.schedule_requested = true
	while (
		state.schedule_requested
		and not _disposed
		and not _dispose_requested
	):
		state.schedule_requested = false
		while (
			state.mode == STATE_IDLE
			and not _disposed
			and not _dispose_requested
		):
			_complete_ready_flushes(state)
			if state.save_turn_due:
				state.save_turn_due = false
				if not state.save_operations.is_empty():
					_start_save(state)
					if state.mode != STATE_IDLE:
						break
					continue
			if not state.load_operations.is_empty():
				var oldest_load: GFSaveProfileOperation = state.load_operations.front()
				var target_generation: int = oldest_load.get_requested_generation()
				var waiting_for_save: bool = (target_generation > state.persisted_generation and _has_pending_save_covering_generation(state, target_generation))
				if not waiting_for_save:
					var _removed_load: GFSaveProfileOperation = state.load_operations.pop_front()
					state.save_turn_due = not state.save_operations.is_empty()
					var barrier_failure: Dictionary = _get_barrier_failure(state, target_generation)
					if oldest_load != state.reconcile_load_operation and not barrier_failure.is_empty():
						_complete_operation(
							state,
							oldest_load,
							false,
							GFVariantData.get_option_string_name(barrier_failure, "status"),
							_get_error_code(
								barrier_failure,
								"error_code",
								FAILED
							),
							"Load barrier failed: %s" % (GFVariantData.get_option_string(barrier_failure, "error")),
							barrier_failure
						)
						continue
					_start_load(state, oldest_load)
					break
			if not state.save_operations.is_empty():
				state.save_turn_due = false
				_start_save(state)
				if state.mode != STATE_IDLE:
					break
				continue
			break
	state.is_scheduling = false


## 将尚未入列的 PREPARING 状态追加到准备链表尾部。
## [br]
## @api private
## [br]
func _enqueue_active_preparation(state: ProfileState) -> void:
	if (
		_disposed
		or _dispose_requested
		or state == null
		or state.mode != STATE_PREPARING
		or state.active_preparation_enqueued
	):
		return
	state.active_preparation_enqueued = true
	state.active_preparation_next = null
	if _active_preparation_tail != null:
		_active_preparation_tail.active_preparation_next = state
	else:
		_active_preparation_head = state
	_active_preparation_tail = state


## 从准备链表移除头部状态并清除其排队链接与标记。
## [br]
## @api private
## [br]
func _pop_active_preparation() -> ProfileState:
	var state: ProfileState = _active_preparation_head
	if state == null:
		return null
	_active_preparation_head = state.active_preparation_next
	if _active_preparation_head == null:
		_active_preparation_tail = null
	state.active_preparation_next = null
	state.active_preparation_enqueued = false
	return state


## 按工作量和可选微秒预算轮转准备队列，每个 slice 至少扣一个工作单位；未完成的准备重新入队，释放请求出现时停止。
## [br]
## @api private
func _advance_save_preparations() -> void:
	if _active_preparation_head == null:
		return
	var remaining_work_units: int = maxi(save_preparation_work_budget_per_tick, 1)
	var started_at_usec: int = Time.get_ticks_usec()
	while remaining_work_units > 0 and _active_preparation_head != null:
		var state: ProfileState = _pop_active_preparation()
		if state == null:
			return
		if state.mode != STATE_PREPARING:
			continue
		var slice_budget: int = mini(
			maxi(save_preparation_slice_budget, 1),
			remaining_work_units
		)
		var consumed: int = _advance_save_preparation(state, slice_budget)
		remaining_work_units -= maxi(consumed, 1)
		if (
			not _disposed
			and not _dispose_requested
			and state.mode == STATE_PREPARING
		):
			_enqueue_active_preparation(state)
		if _disposed or _dispose_requested:
			return
		if (save_preparation_time_budget_usec > 0 and Time.get_ticks_usec() - started_at_usec >= save_preparation_time_budget_usec):
			return


## 捕获最新 generation 与其请求载荷并从 latest 槽转交给 current 槽，重置本轮准备/I/O 计量，标记覆盖的保存操作运行中并进入准备队列。
## [br]
## @api private
func _start_save(state: ProfileState) -> void:
	state.current_kind = GFSaveProfileOperation.OPERATION_SAVE
	state.current_generation = state.generation
	state.current_attempt_count = 0
	state.current_storage_request_ids = PackedInt64Array()
	state.current_context = state.latest_save_context
	state.current_metadata = state.latest_save_metadata
	state.current_section_overrides = state.latest_save_section_overrides
	state.latest_save_context = {}
	state.latest_save_metadata = {}
	state.latest_save_section_overrides = {}
	state.current_preparation_provider_index = 0
	state.current_preserved_section_index = 0
	state.current_preparation_phase = _PREPARATION_PHASE_PROVIDER_SCAN
	state.current_preparation_provider = null
	state.current_preparation_operation = null
	state.current_preparation_section_id = &""
	state.current_preparation_work_units = 0
	state.current_preparation_started_at_msec = _clock.get_monotonic_msec()
	state.current_preparation_duration_msec = 0
	state.current_storage_duration_msec = 0
	state.current_io_started_at_msec = -1
	state.current_section_records = {}
	state.current_retention_baselines = {}
	state.current_section_ids_by_entry_index = []
	state.current_sections_entry_index = -1
	state.current_write = null
	_mark_save_operations_running(state, state.current_generation)
	_set_mode(state, STATE_PREPARING)
	_enqueue_active_preparation(state)


## 在工作预算内推进 Provider 快照、覆盖 section、保留 section 和最终组装阶段；领取快照所有权失败即结束保存，Provider 调用期间设置不安全回调边界。
## [br]
## @api private
func _advance_save_preparation(state: ProfileState, work_budget: int) -> int:
	if (
		state == null
		or state.mode != STATE_PREPARING
		or work_budget <= 0
	):
		return 0
	var consumed: int = 0
	while consumed < work_budget and state.mode == STATE_PREPARING:
		if state.current_preparation_operation != null:
			var operation: GFSaveSectionSnapshotOperation = state.current_preparation_operation
			if operation.is_pending():
				var operation_budget: int = work_budget - consumed
				_enter_unsafe_callback()
				var operation_units: int = operation.advance_for_framework(operation_budget)
				_exit_unsafe_callback()
				var charged_units: int = maxi(operation_units, 1)
				consumed += charged_units
				state.current_preparation_work_units += charged_units
				if _dispose_requested:
					break
			if operation.is_pending():
				break
			if not operation.is_successful():
				_finish_save_failure(
					state,
					operation.get_error_code(),
					operation.get_error(),
					GFSaveProfileResult.STATUS_PREPARATION_FAILED,
					state.current_preparation_section_id
				)
				break
			var snapshot: GFSaveSectionSnapshot = operation.take_snapshot_for_framework()
			var snapshot_record: Dictionary = (snapshot.claim_for_framework() if snapshot != null else {})
			if snapshot_record.is_empty():
				_finish_save_failure(
					state,
					ERR_INVALID_DATA,
					"Save section Snapshot ownership could not be claimed.",
					GFSaveProfileResult.STATUS_PREPARATION_FAILED,
					state.current_preparation_section_id
				)
				break
			_store_current_section_record(
				state,
				state.current_preparation_section_id,
				snapshot_record
			)
			state.current_preparation_operation = null
			state.current_preparation_section_id = &""
			continue

		match state.current_preparation_phase:
			_PREPARATION_PHASE_PROVIDER_SCAN:
				if state.current_preparation_provider_index >= state.providers.size():
					state.current_preparation_phase = _PREPARATION_PHASE_PRESERVED
					continue
				var provider: GFSaveSectionProvider = state.providers[state.current_preparation_provider_index]
				state.current_preparation_provider_index += 1
				consumed += 1
				state.current_preparation_work_units += 1
				if provider == null or not provider.save_enabled:
					continue
				var override: GFSaveSection = _get_section_value(GFVariantData.get_option_value(state.current_section_overrides, provider.section_id))
				if override != null:
					var override_record: Dictionary = override.get_transfer_record_for_framework()
					if override_record.is_empty():
						_finish_save_failure(
							state,
							ERR_INVALID_DATA,
							"Managed section override could not enter the save transfer.",
							GFSaveProfileResult.STATUS_PREPARATION_FAILED,
							provider.section_id
						)
						break
					_store_current_section_record(
						state,
						provider.section_id,
						override_record
					)
					continue
				state.current_preparation_provider = provider
				state.current_preparation_section_id = provider.section_id
				state.current_preparation_phase = _PREPARATION_PHASE_PROVIDER_BEGIN
			_PREPARATION_PHASE_PROVIDER_BEGIN:
				var provider: GFSaveSectionProvider = state.current_preparation_provider
				if provider == null:
					_finish_save_failure(
						state,
						ERR_BUG,
						"Save preparation lost its current Provider.",
						GFSaveProfileResult.STATUS_PREPARATION_FAILED,
						state.current_preparation_section_id
					)
					break
				consumed += 1
				state.current_preparation_work_units += 1
				_enter_unsafe_callback()
				var preparation: GFSaveSectionSnapshotOperation = provider.begin_save_snapshot(state.current_context)
				_exit_unsafe_callback()
				state.current_preparation_provider = null
				state.current_preparation_operation = preparation
				state.current_preparation_phase = _PREPARATION_PHASE_PROVIDER_SCAN
				if _dispose_requested:
					break
				if preparation == null:
					_finish_save_failure(
						state,
						ERR_INVALID_DATA,
						"Save section Provider failed to create a Snapshot Operation.",
						GFSaveProfileResult.STATUS_PREPARATION_FAILED,
						provider.section_id
					)
					break
			_PREPARATION_PHASE_PRESERVED:
				if state.current_preserved_section_index >= state.preserved_unknown_sections.size():
					state.current_preparation_phase = _PREPARATION_PHASE_FINALIZE
					continue
				var section: GFSaveSection = state.preserved_unknown_sections[state.current_preserved_section_index]
				state.current_preserved_section_index += 1
				consumed += 1
				state.current_preparation_work_units += 1
				if section == null:
					continue
				var section_id: StringName = section.get_section_id()
				if state.provider_ids.has(section_id):
					continue
				var preserved_record: Dictionary = section.get_transfer_record_for_framework()
				if preserved_record.is_empty():
					_finish_save_failure(
						state,
						ERR_INVALID_DATA,
						"Preserved unknown section could not enter the save transfer.",
						GFSaveProfileResult.STATUS_PREPARATION_FAILED,
						section_id
					)
					break
				_store_current_section_record(
					state,
					section_id,
					preserved_record
				)
			_PREPARATION_PHASE_FINALIZE:
				consumed += 1
				state.current_preparation_work_units += 1
				_complete_save_preparation(state)
				break
			_:
				_finish_save_failure(
					state,
					ERR_BUG,
					"Save preparation entered an invalid phase.",
					GFSaveProfileResult.STATUS_PREPARATION_FAILED,
					state.current_preparation_section_id
				)
				break
	return consumed


## 将 section 与元数据组装为文档并转交 Storage payload 所有权；交接成功后结束准备计时并启动写入，失败则终结本轮保存。
## [br]
## @api private
func _complete_save_preparation(state: ProfileState) -> void:
	var document_data: Dictionary = {}
	document_data["format"] = GFSaveDocument.FORMAT_ID
	document_data["format_version"] = GFSaveDocument.FORMAT_VERSION
	document_data["schema_id"] = state.schema_id
	document_data["schema_version"] = state.schema_version
	state.current_sections_entry_index = document_data.size()
	document_data["sections"] = state.current_section_records
	document_data["metadata"] = state.current_metadata
	if state._sync_snapshot_enabled:
		var measured: Dictionary = measure_sync_snapshot(document_data)
		if not GFVariantData.get_option_bool(measured, "ok"):
			_finish_save_failure(
				state,
				ERR_INVALID_DATA,
				"Sync document snapshot is invalid or exceeds its capture budget.",
				GFSaveProfileResult.STATUS_PREPARATION_FAILED
			)
			return
	state._current_sync_checkpoint = GFVariantData.get_option_dictionary(state.current_metadata, _SYNC_CHECKPOINT_SCRIPT.METADATA_KEY).duplicate(true)
	state._current_sync_document = document_data.duplicate(true) if state._sync_snapshot_enabled else {}
	state.current_section_records = {}
	state.current_metadata = {}
	state.current_context = {}
	state.current_write = _storage.prepare_write(state.storage_key, document_data)
	if state.current_write == null:
		_finish_save_failure(
			state,
			ERR_INVALID_DATA,
			"Save document could not enter the Storage transfer boundary.",
			GFSaveProfileResult.STATUS_PREPARATION_FAILED
		)
		return
	_complete_current_preparation_timing(state)
	_set_mode(state, STATE_SAVING)
	_start_current_save_io(state)


## 将选中的加载操作及其 generation、上下文和元数据设为当前任务，标记运行中并进入 LOADING；状态回调请求释放后不再启动 I/O。
## [br]
## @api private
func _start_load(state: ProfileState, operation: GFSaveProfileOperation) -> void:
	state.current_kind = GFSaveProfileOperation.OPERATION_LOAD
	state.current_load_operation = operation
	state.current_generation = operation.get_requested_generation()
	state.current_attempt_count = 0
	state.current_storage_request_ids = PackedInt64Array()
	state.current_context = operation.get_context_for_framework()
	state.current_metadata = operation.get_metadata_for_framework()
	var _started: bool = operation.start_for_framework()
	_set_mode(state, STATE_LOADING)
	if _dispose_requested:
		return
	_start_current_load_io(state)


## 检查存储与 payload transfer 可用后增加尝试次数并启动异步保存，由观察入口统一接管同步完成和异步完成。
## [br]
## @api private
func _start_current_save_io(state: ProfileState) -> void:
	if (
		_disposed
		or _dispose_requested
		or state.mode != STATE_SAVING
		or state.current_storage_operation != null
	):
		return
	if state.current_attempt_count == 0 and not state.detached_write_operations.is_empty():
		if state.prior_write_deadline_msec < 0:
			state.prior_write_deadline_msec = _clock.get_monotonic_msec() + state.recovery_policy.io_timeout_msec
		return
	if state.prior_write_deadline_msec >= 0 and _expire_prior_write_wait(
		state,
		_clock.get_monotonic_msec()
	):
		return
	state.prior_write_deadline_msec = -1
	if _storage == null:
		_finish_save_failure(
			state,
			ERR_UNCONFIGURED,
			"Profile store is not configured.",
			GFSaveProfileResult.STATUS_STORAGE_FAILED
		)
		return
	if state.current_write == null:
		_finish_save_failure(
			state,
			ERR_INVALID_DATA,
			"Storage payload transfer is unavailable.",
			GFSaveProfileResult.STATUS_STORAGE_FAILED
		)
		return
	state.current_attempt_count += 1
	var generation: int = state.current_generation
	var already_deferring: bool = state.deferring_write_completions
	state.deferring_write_completions = true
	_begin_current_io_timing(state)
	var operation: GFSavePersistenceOperation = state.current_write.submit()
	if _is_expected_storage_operation(operation, GFSavePersistenceOperation.OPERATION_SAVE):
		_observe_storage_operation(state, operation)
	else:
		state.deferred_write_completions.append(_reject_unaccepted_save.bind(state, generation))
	if already_deferring:
		return
	# 接管返回的句柄后按到达顺序结算。结算时新到的通知也排在已有通知之后。
	var index: int = 0
	while index < state.deferred_write_completions.size():
		var completion: Callable = state.deferred_write_completions[index]
		index += 1
		var _settled: Variant = completion.call()
	state.deferred_write_completions.clear()
	state.deferring_write_completions = false


## 清理已超时且尚未提交的保存，保留其他代次仍在执行的写入。
## [br]
## @api private
func _expire_prior_write_wait(state: ProfileState, now_msec: int) -> bool:
	if state.prior_write_deadline_msec < 0 or now_msec < state.prior_write_deadline_msec:
		return false
	_finish_save_failure(
		state,
		ERR_TIMEOUT,
		"Timed out waiting for a prior write. This generation was not submitted.",
		GFSaveProfileResult.STATUS_BUSY
	)
	return true


## 旧请求已经确认同一代保存成功时，后端拒绝的重试无需再结算。
## [br]
## @api private
func _reject_unaccepted_save(state: ProfileState, generation: int) -> void:
	if state.current_generation == generation and state.current_kind == GFSaveProfileOperation.OPERATION_SAVE:
		_observe_storage_operation(state, null)


## 检查存储可用后增加尝试次数并开始加载计时，将异步读取交给统一观察入口。
## [br]
## @api private
func _start_current_load_io(state: ProfileState) -> void:
	if _disposed or _dispose_requested:
		return
	if _storage == null:
		_finish_load_failure(
			state,
			GFSaveProfileResult.STATUS_STORAGE_FAILED,
			ERR_UNCONFIGURED,
			"Profile store is not configured."
		)
		return
	state.current_attempt_count += 1
	_begin_current_io_timing(state)
	var operation: GFSavePersistenceOperation = _storage.read_profile(state.storage_key)
	_observe_storage_operation(state, operation)


## 清除重试到期时间，根据当前操作种类恢复 SAVING 或 LOADING 并重启 I/O。
## [br]
## @api private
func _retry_current_io(state: ProfileState) -> void:
	if _disposed or _dispose_requested:
		return
	state.retry_due_msec = 0
	if state.current_kind == GFSaveProfileOperation.OPERATION_SAVE:
		_set_mode(state, STATE_SAVING)
		_start_current_save_io(state)
	elif state.current_kind == GFSaveProfileOperation.OPERATION_LOAD:
		_set_mode(state, STATE_LOADING)
		_start_current_load_io(state)


## 仅在策略允许该错误与尝试次数且延迟为正时，按单调毫秒时钟设置重试到期时间并进入 RETRY_WAIT。
## [br]
## @api private
func _schedule_retry(state: ProfileState, error_code: Error) -> bool:
	var policy: GFSaveRecoveryPolicy = state.recovery_policy
	if policy == null or not policy.can_retry(error_code, state.current_attempt_count):
		return false
	var delay_msec: int = policy.get_retry_delay_msec(state.current_attempt_count)
	if delay_msec <= 0:
		return false
	state.retry_due_msec = _clock.get_monotonic_msec() + delay_msec
	_set_mode(state, STATE_RETRY_WAIT)
	return true


## 优先按恢复策略排队重试；不能重试时，依据该 generation 是否仍有未知写入结果区分 OUTCOME_UNKNOWN 与存储失败。
## [br]
## @api private
func _handle_save_failure(
	state: ProfileState,
	error_code: Error,
	error: String
) -> void:
	if _schedule_retry(state, error_code):
		if state.unknown_write_generations.has(state.current_generation):
			_emit_generation_evidence_changed(state, state.current_generation)
		return
	_finish_save_failure(
		state,
		error_code,
		error,
		(GFSaveProfileResult.STATUS_OUTCOME_UNKNOWN if state.unknown_write_generations.has(state.current_generation) else GFSaveProfileResult.STATUS_STORAGE_FAILED)
	)


## 先尝试重试，再按读取失败类型选择状态；仅非严格恢复加载可依策略使用当前内存状态作为恢复成功。
## [br]
## @api private
func _handle_load_failure(state: ProfileState, result: GFSaveStoreRead) -> void:
	if _schedule_retry(
		state,
		result.get_error_code()
	):
		return
	var status: StringName = GFSaveProfileResult.STATUS_STORAGE_FAILED
	var recovery_action: StringName = GFSaveRecoveryPolicy.ACTION_FAIL
	if result.get_status() == GFSaveStoreRead.Status.FUTURE_VERSION:
		status = GFSaveProfileResult.STATUS_FUTURE_SCHEMA
	elif result.get_status() == GFSaveStoreRead.Status.MIGRATION_FAILED:
		status = GFSaveProfileResult.STATUS_MIGRATION_FAILED
	elif result.get_status() == GFSaveStoreRead.Status.MISSING:
		status = GFSaveProfileResult.STATUS_MISSING
		recovery_action = state.recovery_policy.missing_file_action
	elif result.get_status() == GFSaveStoreRead.Status.CORRUPT:
		status = GFSaveProfileResult.STATUS_CORRUPT
		recovery_action = state.recovery_policy.corrupt_file_action
	if (recovery_action == GFSaveRecoveryPolicy.ACTION_USE_CURRENT_STATE and not _current_load_requires_strict_recovery(state)):
		_finish_load_success(
			state,
			GFSaveProfileResult.STATUS_RECOVERED,
			{
				"recovered": true,
				"recovery_action": recovery_action,
				"storage_result": result,
			}
		)
		return
	_finish_load_failure(
		state,
		status,
		result.get_error_code(),
		result.get_error(),
		{ "storage_result": result }
	)


# 文档与 provider 事务


## 进入 APPLYING 后校验托管加载权限、文档格式和 schema，按需迁移再事务应用；仅成功后更新未知 section 保留集，失败报告区分快照、应用与回滚阶段。
## [br]
## @api private
func _process_loaded_document(state: ProfileState, storage_result: GFSaveStoreRead) -> void:
	_set_mode(state, STATE_APPLYING)
	if not _is_current_managed_load_authorized(state):
		_finish_load_failure(
			state,
			GFSaveProfileResult.STATUS_DISPOSED,
			ERR_UNAVAILABLE,
			"Load authorization ended before document apply."
		)
		return
	var payload: Dictionary = storage_result.get_payload()
	var inspection: Dictionary = GFSaveDocument.inspect_dict(payload)
	if not GFVariantData.get_option_bool(
		inspection,
		"ok",
		false
	):
		_handle_corrupt_document(
			state,
			storage_result,
			inspection
		)
		return
	var document: GFSaveDocument = GFSaveDocument.from_dict(payload)
	if document == null:
		_handle_corrupt_document(
			state,
			storage_result,
			inspection
		)
		return
	var original_metadata: Dictionary = document.get_metadata()
	var original_checkpoint: Dictionary = GFVariantData.get_option_dictionary(original_metadata, _SYNC_CHECKPOINT_SCRIPT.METADATA_KEY)
	if original_metadata.has(_SYNC_CHECKPOINT_SCRIPT.METADATA_KEY) and not _SYNC_CHECKPOINT_SCRIPT.validate(original_checkpoint):
		_finish_load_failure(
			state,
			GFSaveProfileResult.STATUS_VALIDATION_FAILED,
			ERR_INVALID_DATA,
			"Invalid framework sync checkpoint."
		)
		return
	if document.get_schema_id() != state.schema_id:
		_finish_load_failure(
			state,
			GFSaveProfileResult.STATUS_SCHEMA_MISMATCH,
			ERR_INVALID_DATA,
			"Save document schema id does not match the profile.",
			{
				"document": document,
				"storage_result": storage_result,
				"validation_report": inspection,
			}
		)
		return
	if _has_future_schema(state, document):
		_finish_load_failure(
			state,
			GFSaveProfileResult.STATUS_FUTURE_SCHEMA,
			ERR_INVALID_DATA,
			"Save document uses a newer schema version.",
			{
				"document": document,
				"storage_result": storage_result,
				"validation_report": inspection,
			}
		)
		return
	var schema: GFSaveDocumentSchema = state.schema
	var migration_result: GFSaveMigrationResult = null
	if _needs_migration(state, document):
		if state.migrations == null:
			_finish_load_failure(
				state,
				GFSaveProfileResult.STATUS_MIGRATION_FAILED,
				ERR_DOES_NOT_EXIST,
				"Save document requires a migration registry.",
				{ "document": document, "storage_result": storage_result }
			)
			return
		migration_result = state.migrations.migrate(
			document,
			schema,
			state.current_context
		)
		if migration_result == null or not migration_result.is_successful():
			_finish_load_failure(
				state,
				GFSaveProfileResult.STATUS_MIGRATION_FAILED,
				migration_result.get_error_code() if migration_result != null else FAILED,
				migration_result.get_error() if migration_result != null else "Save migration returned no result.",
				{
					"document": document,
					"storage_result": storage_result,
					"migration_result": migration_result,
				}
			)
			return
		document = migration_result.get_document()
	var migrated_metadata: Dictionary = document.get_metadata()
	if migrated_metadata.has(_SYNC_CHECKPOINT_SCRIPT.METADATA_KEY) != original_metadata.has(_SYNC_CHECKPOINT_SCRIPT.METADATA_KEY) or GFVariantData.get_option_dictionary(migrated_metadata, _SYNC_CHECKPOINT_SCRIPT.METADATA_KEY) != original_checkpoint:
		_finish_load_failure(
			state,
			GFSaveProfileResult.STATUS_VALIDATION_FAILED,
			ERR_INVALID_DATA,
			"Migration must preserve framework sync checkpoint."
		)
		return
	var validation: Dictionary = schema.validate_document(document, true)
	if not GFVariantData.get_option_bool(
		validation,
		"ok",
		false
	):
		var status: StringName = (GFSaveProfileResult.STATUS_FUTURE_SCHEMA if _report_has_issue(validation, &"future_schema_version") else GFSaveProfileResult.STATUS_VALIDATION_FAILED)
		_finish_load_failure(
			state,
			status,
			ERR_INVALID_DATA,
			_get_first_validation_message(validation, "Save document validation failed."),
			{
				"document": document,
				"storage_result": storage_result,
				"migration_result": migration_result,
				"validation_report": validation,
			}
		)
		return
	var apply_result: Dictionary = _apply_document_transactionally(
		state,
		document,
		state.current_context
	)
	if not GFVariantData.get_option_bool(
		apply_result,
		"ok",
		false
	):
		var rollback_errors: Array[GFSaveRollbackFailure] = _get_rollback_failure_array(
			GFVariantData.get_option_value(
				apply_result,
				"rollback_errors",
				[]
			)
		)
		var failure_stage: StringName = GFVariantData.get_option_string_name(apply_result, "failure_stage")
		var status: StringName = GFSaveProfileResult.STATUS_APPLY_FAILED
		if failure_stage == &"snapshot":
			status = GFSaveProfileResult.STATUS_SNAPSHOT_FAILED
		elif failure_stage == &"disposed":
			status = GFSaveProfileResult.STATUS_DISPOSED
		elif not rollback_errors.is_empty():
			status = GFSaveProfileResult.STATUS_ROLLBACK_FAILED
		if not rollback_errors.is_empty():
			status = GFSaveProfileResult.STATUS_ROLLBACK_FAILED
		_finish_load_failure(
			state,
			status,
			_get_error_code(
				apply_result,
				"error_code",
				ERR_INVALID_DATA
			),
			GFVariantData.get_option_string(
				apply_result,
				"error",
				"Save section apply failed."
			),
			{
				"document": document,
				"storage_result": storage_result,
				"migration_result": migration_result,
				"validation_report": validation,
				"failed_section_id": GFVariantData.get_option_string_name(apply_result, "failed_section_id"),
				"rollback_errors": rollback_errors,
			}
		)
		return
	_update_preserved_unknown_sections(state, document)
	state.retention_generation = state.current_generation
	state._sync_checkpoint = original_checkpoint.duplicate(true)
	state._sync_content_generation = GFVariantData.get_option_int(original_checkpoint, "local_generation")
	state._sync_confirmed_generation = state.current_generation
	state._sync_document = document.to_dict() if state._sync_snapshot_enabled else {}
	if state.reconcile_load_operation != null and state.current_load_operation == state.reconcile_load_operation:
		_clear_generation_evidence_through(state, state.generation)
		state.barrier_generation = state.persisted_generation
	_finish_load_success(
		state,
		GFSaveProfileResult.STATUS_LOADED,
		{
			"document": document,
			"storage_result": storage_result,
			"migration_result": migration_result,
			"validation_report": validation,
		}
	)


## 先为所有参与加载的 Provider 捕获回滚快照，再逐项应用；每次回调前后复核托管权限，失败或撤权时逆序回滚所有已尝试项，包含本次失败项。
## [br]
## @api private
func _apply_document_transactionally(
	state: ProfileState,
	document: GFSaveDocument,
	context: Dictionary
) -> Dictionary:
	var providers: Array[GFSaveSectionProvider] = []
	var snapshots: Dictionary = {}
	for provider: GFSaveSectionProvider in state.providers:
		if (
			provider == null
			or not provider.load_enabled
			or not document.has_section(provider.section_id)
		):
			continue
		if not _is_current_managed_load_authorized(state):
			return _make_revoked_load_failure(provider.section_id)
		_enter_unsafe_callback()
		var snapshot: GFSaveSection = _capture_retained_section(
			state,
			provider,
			context
		)
		_exit_unsafe_callback()
		if not _is_current_managed_load_authorized(state):
			return _make_revoked_load_failure(provider.section_id)
		if snapshot == null:
			return {
				"ok": false,
				"error_code": ERR_INVALID_DATA,
				"error": "Save section provider failed to capture a rollback snapshot.",
				"failed_section_id": provider.section_id,
				"rollback_errors": [],
				"failure_stage": &"snapshot",
			}
		providers.append(provider)
		snapshots[provider.section_id] = snapshot
	var attempted: Array[GFSaveSectionProvider] = []
	for provider: GFSaveSectionProvider in providers:
		if not _is_current_managed_load_authorized(state):
			var revoked_rollback_errors: Array[GFSaveRollbackFailure] = _rollback_providers(
				state,
				attempted,
				snapshots,
				context
			)
			var revoked_failure: Dictionary = _make_revoked_load_failure(provider.section_id)
			revoked_failure["rollback_errors"] = revoked_rollback_errors
			return revoked_failure
		attempted.append(provider)
		_enter_unsafe_callback()
		var apply_error: Error = _apply_retained_section(
			state,
			provider,
			document.get_section(provider.section_id),
			context
		)
		_exit_unsafe_callback()
		var authorization_revoked: bool = not _is_current_managed_load_authorized(state)
		if apply_error == OK and not authorization_revoked:
			continue
		var rollback_errors: Array[GFSaveRollbackFailure] = _rollback_providers(
			state,
			attempted,
			snapshots,
			context
		)
		return {
			"ok": false,
			"error_code": ERR_UNAVAILABLE if authorization_revoked else apply_error,
			"error": ("Load authorization ended during Provider apply." if authorization_revoked else "Save section provider failed to apply its section."),
			"failed_section_id": provider.section_id,
			"rollback_errors": rollback_errors,
			"failure_stage": &"disposed" if authorization_revoked else &"apply",
		}
	return { "ok": true }


## 构造因 managed load permit 已失效而产生的 section 加载失败结果。
## [br]
## @api private
## [br]
func _make_revoked_load_failure(section_id: StringName) -> Dictionary:
	return {
		"ok": false,
		"error_code": ERR_UNAVAILABLE,
		"error": "Load authorization ended before Provider apply.",
		"failed_section_id": section_id,
		"rollback_errors": [],
		"failure_stage": &"disposed",
	}


## 按尝试顺序的逆序回滚 Provider，每次回调设置不安全边界；继续收集各 section 的回滚失败，不因一次失败中断。
## [br]
## @api private
func _rollback_providers(
	state: ProfileState,
	attempted: Array[GFSaveSectionProvider],
	snapshots: Dictionary,
	context: Dictionary
) -> Array[GFSaveRollbackFailure]:
	var errors: Array[GFSaveRollbackFailure] = []
	for index: int in range(
		attempted.size() - 1,
		-1,
		-1
	):
		var provider: GFSaveSectionProvider = attempted[index]
		var snapshot: GFSaveSection = _get_section_value(GFVariantData.get_option_value(snapshots, provider.section_id))
		_enter_unsafe_callback()
		var rollback_error: Error = _apply_retained_section(
			state,
			provider,
			snapshot,
			context,
			true
		)
		_exit_unsafe_callback()
		if rollback_error != OK:
			var failure: GFSaveRollbackFailure = GFSaveRollbackFailure.new()
			var _configured: bool = failure.configure_for_framework(provider.section_id, rollback_error)
			errors.append(failure)
	return errors


## 依据损坏恢复策略结束加载；只有非严格恢复请求可使用当前状态，其他情况报告 CORRUPT 并保留校验诊断。
## [br]
## @api private
func _handle_corrupt_document(
	state: ProfileState,
	storage_result: GFSaveStoreRead,
	validation_report: Dictionary
) -> void:
	var action: StringName = state.recovery_policy.corrupt_file_action
	if (action == GFSaveRecoveryPolicy.ACTION_USE_CURRENT_STATE and not _current_load_requires_strict_recovery(state)):
		_finish_load_success(
			state,
			GFSaveProfileResult.STATUS_RECOVERED,
			{
				"recovered": true,
				"recovery_action": action,
				"storage_result": storage_result,
				"validation_report": validation_report,
			}
		)
		return
	_finish_load_failure(
		state,
		GFSaveProfileResult.STATUS_CORRUPT,
		ERR_FILE_CORRUPT,
		_get_first_validation_message(validation_report, "Save document is malformed."),
		{ "storage_result": storage_result, "validation_report": validation_report }
	)


# 完成与清理


## 以当前保存 generation 和本轮计量信息完成其覆盖的请求，具体筛选交给 success-through 入口。
## [br]
## @api private
func _complete_save_operations_success(state: ProfileState) -> void:
	_complete_save_operations_success_through(
		state,
		state.current_generation,
		state.current_attempt_count,
		state.current_storage_request_ids,
		state.current_preparation_duration_msec,
		state.current_storage_duration_msec,
		state.current_preparation_work_units
	)


## 完成请求 generation 不大于指定 generation 的保存，并标记被合并的旧请求；保留更晚请求，只有覆盖最新代次时才清空 latest 载荷。
## [br]
## @api private
func _complete_save_operations_success_through(
	state: ProfileState,
	generation: int,
	attempt_count: int,
	storage_request_ids: PackedInt64Array,
	preparation_duration_msec: int,
	storage_duration_msec: int,
	preparation_work_units: int
) -> void:
	var remaining: Array[GFSaveProfileOperation] = []
	for operation: GFSaveProfileOperation in state.save_operations:
		if operation.get_requested_generation() <= generation:
			_complete_operation(
				state,
				operation,
				true,
				GFSaveProfileResult.STATUS_SAVED,
				OK,
				"",
				{
					"attempt_count": attempt_count,
					"coalesced": operation.get_requested_generation() < generation,
					"storage_request_ids": storage_request_ids,
					"preparation_duration_msec": preparation_duration_msec,
					"storage_duration_msec": storage_duration_msec,
					"preparation_work_units": preparation_work_units,
				}
			)
		else:
			remaining.append(operation)
	state.save_operations = remaining
	if generation >= state.generation:
		state.latest_save_context = {}
		state.latest_save_metadata = {}
		state.latest_save_section_overrides = {}


## 记录当前 generation 的失败证据并终结其覆盖的保存请求；清理当前工作后恢复空闲、结算 flush 屏障并排队后续工作，最后通知证据变化。
## [br]
## @api private
func _finish_save_failure(
	state: ProfileState,
	error_code: Error,
	error: String,
	status: StringName,
	failed_section_id: StringName = &"",
	validation_report: Dictionary = {}
) -> void:
	var failed_generation: int = state.current_generation
	for request_id: int in state.detached_write_operations.keys():
		var record: Dictionary = GFVariantData.as_dictionary(state.detached_write_operations.get(request_id))
		if GFVariantData.get_option_int(record, "generation") != failed_generation:
			continue
		var operation: GFSavePersistenceOperation = _get_storage_operation_value(record.get("operation"))
		if operation != null and operation.is_successful():
			# 后端较早订阅的监听器可以在成功通知到达本服务之前结算重试。
			_on_detached_write_completed(
				operation,
				state.profile_id,
				request_id,
				failed_generation
			)
			return
	_finalize_save_timing_for_terminal(state)
	_record_generation_failure(
		state,
		failed_generation,
		status,
		error_code,
		error,
		failed_section_id,
		state.current_storage_request_ids
	)
	state.last_failed_generation = maxi(state.last_failed_generation, failed_generation)
	state.last_failure_status = status
	state.last_failure_error_code = error_code
	state.last_failure_error = error
	state.last_failure_section_id = failed_section_id
	var remaining: Array[GFSaveProfileOperation] = []
	for operation: GFSaveProfileOperation in state.save_operations:
		if operation.get_requested_generation() <= failed_generation:
			_complete_operation(
				state,
				operation,
				false,
				status,
				error_code,
				error,
				{
					"attempt_count": state.current_attempt_count,
					"failed_section_id": failed_section_id,
					"storage_request_ids": state.current_storage_request_ids,
					"preparation_duration_msec": state.current_preparation_duration_msec,
					"storage_duration_msec": state.current_storage_duration_msec,
					"preparation_work_units": state.current_preparation_work_units,
					"validation_report": validation_report,
				}
			)
		else:
			remaining.append(operation)
	state.save_operations = remaining
	if failed_generation >= state.generation:
		state.latest_save_context = {}
		state.latest_save_metadata = {}
		state.latest_save_section_overrides = {}
	_clear_current(state)
	_set_mode(state, STATE_IDLE)
	_complete_ready_flushes(state)
	_enqueue_schedule(state)
	_reap_expired_managed_permit_if_safe(state)
	_emit_generation_evidence_changed(state, failed_generation)


## 补入当前尝试次数和存储请求标识后完成加载，清理当前工作并恢复空闲调度。
## [br]
## @api private
func _finish_load_success(
	state: ProfileState,
	status: StringName,
	options: Dictionary = {}
) -> void:
	var operation: GFSaveProfileOperation = state.current_load_operation
	var result_options: Dictionary = options.duplicate(true)
	result_options["attempt_count"] = state.current_attempt_count
	result_options["storage_request_ids"] = state.current_storage_request_ids
	_complete_operation(
		state,
		operation,
		true,
		status,
		OK,
		"",
		result_options
	)
	_clear_current(state)
	_set_mode(state, STATE_IDLE)
	_enqueue_schedule(state)
	_reap_expired_managed_permit_if_safe(state)


## 带失败状态与当前 I/O 证据完成加载，再清理工作并恢复空闲调度；更晚排队请求仍保留。
## [br]
## @api private
func _finish_load_failure(
	state: ProfileState,
	status: StringName,
	error_code: Error,
	error: String,
	options: Dictionary = {}
) -> void:
	var operation: GFSaveProfileOperation = state.current_load_operation
	var result_options: Dictionary = options.duplicate(true)
	result_options["attempt_count"] = state.current_attempt_count
	result_options["storage_request_ids"] = state.current_storage_request_ids
	_complete_operation(
		state,
		operation,
		false,
		status,
		error_code,
		error,
		result_options
	)
	_clear_current(state)
	_set_mode(state, STATE_IDLE)
	_enqueue_schedule(state)
	_reap_expired_managed_permit_if_safe(state)


## 已持久化 generation 的 flush 立即成功；仍有覆盖保存则继续等待，否则仅在存在明确屏障失败时终结。
## [br]
## @api private
func _complete_ready_flushes(state: ProfileState) -> void:
	var remaining: Array[GFSaveProfileOperation] = []
	for operation: GFSaveProfileOperation in state.flush_operations:
		var target: int = operation.get_requested_generation()
		if target <= state.persisted_generation:
			var _started_persisted_flush: bool = operation.start_for_framework()
			_complete_operation(
				state,
				operation,
				true,
				GFSaveProfileResult.STATUS_FLUSHED,
				OK,
				""
			)
			continue
		if _has_pending_save_covering_generation(state, target):
			remaining.append(operation)
			continue
		var barrier_failure: Dictionary = _get_barrier_failure(state, target)
		if barrier_failure.is_empty():
			remaining.append(operation)
			continue
		var _started_failed_flush: bool = operation.start_for_framework()
		_complete_operation(
			state,
			operation,
			false,
			GFVariantData.get_option_string_name(barrier_failure, "status"),
			_get_error_code(
				barrier_failure,
				"error_code",
				FAILED
			),
			"Flush target generation failed: %s" % (GFVariantData.get_option_string(barrier_failure, "error")),
			barrier_failure
		)
	state.flush_operations = remaining


## 为尚未完成的操作组装结果并设置终态；成功设置终态后仅加入通知队列，实际信号由 drain 路径派发。
## [br]
## @api private
func _complete_operation(
	state: ProfileState,
	operation: GFSaveProfileOperation,
	ok: bool,
	status: StringName,
	error_code: Error,
	error: String,
	options: Dictionary = {}
) -> void:
	if operation == null or operation.is_completed():
		return
	var result: GFSaveProfileResult = GFSaveProfileResult.new()
	result.configure_for_framework(
		ok,
		status,
		operation.get_operation(),
		operation.get_profile_id(),
		operation.get_requested_generation(),
		state.persisted_generation if state != null else 0,
		GFVariantData.get_option_int(options, "attempt_count"),
		operation.get_started_at_msec_for_framework(),
		_clock.get_monotonic_msec(),
		GFVariantData.get_option_bool(options, "coalesced"),
		GFVariantData.get_option_bool(options, "recovered"),
		GFVariantData.get_option_string_name(options, "recovery_action"),
		GFVariantData.get_option_string_name(options, "failed_section_id"),
		error_code,
		error,
		_get_document_value(GFVariantData.get_option_value(options, "document")),
		_get_storage_result_value(GFVariantData.get_option_value(options, "storage_result")),
		_get_migration_result_value(GFVariantData.get_option_value(options, "migration_result")),
		GFVariantData.get_option_dictionary(options, "validation_report"),
		_get_rollback_failure_array(
			GFVariantData.get_option_value(
				options,
				"rollback_errors",
				[]
			)
		),
		operation.get_metadata_for_framework(),
		_get_request_id_array(GFVariantData.get_option_value(options, "storage_request_ids")),
		GFVariantData.get_option_int(options, "preparation_duration_msec"),
		GFVariantData.get_option_int(options, "storage_duration_msec"),
		GFVariantData.get_option_int(options, "preparation_work_units")
	)
	if operation.complete_for_framework(result):
		if state != null and state.reconcile_load_operation == operation:
			state.reconcile_load_operation = null
		_pending_completion_operations.append(operation)


## 结束所有排队与当前请求；仍有未知写入证据的保存和 flush 报 OUTCOME_UNKNOWN，其他报 DISPOSED，随后断开脱离写入观察并清理当前工作。
## [br]
## @api private
func _complete_all_pending_as_disposed(state: ProfileState) -> void:
	if state.current_kind == GFSaveProfileOperation.OPERATION_SAVE:
		_finalize_save_timing_for_terminal(state)
	for operation: GFSaveProfileOperation in state.save_operations:
		var covered_by_current: bool = (
			state.current_kind == GFSaveProfileOperation.OPERATION_SAVE
			and state.current_generation > 0
			and operation.get_requested_generation() <= state.current_generation
		)
		var unknown_request_ids: PackedInt64Array = _get_disposal_unknown_request_ids(
			state,
			operation.get_requested_generation()
		)
		var unknown: bool = not unknown_request_ids.is_empty()
		_complete_operation(
			state,
			operation,
			false,
			GFSaveProfileResult.STATUS_OUTCOME_UNKNOWN if unknown else GFSaveProfileResult.STATUS_DISPOSED,
			ERR_BUSY if unknown else ERR_UNAVAILABLE,
			"Storage write outcome is unknown after disposal." if unknown else "Save profile utility was disposed.",
			{
				"attempt_count": state.current_attempt_count if covered_by_current else 0,
				"storage_request_ids": unknown_request_ids,
				"preparation_duration_msec": (state.current_preparation_duration_msec if covered_by_current else 0),
				"storage_duration_msec": (state.current_storage_duration_msec if covered_by_current else 0),
				"preparation_work_units": (state.current_preparation_work_units if covered_by_current else 0),
			}
		)
	for operation: GFSaveProfileOperation in state.load_operations:
		_complete_operation(
			state,
			operation,
			false,
			GFSaveProfileResult.STATUS_DISPOSED,
			ERR_UNAVAILABLE,
			"Save profile utility was disposed."
		)
	for operation: GFSaveProfileOperation in state.flush_operations:
		var unknown_request_ids: PackedInt64Array = _get_disposal_unknown_request_ids(
			state,
			operation.get_requested_generation()
		)
		var unknown: bool = not unknown_request_ids.is_empty()
		_complete_operation(
			state,
			operation,
			false,
			GFSaveProfileResult.STATUS_OUTCOME_UNKNOWN if unknown else GFSaveProfileResult.STATUS_DISPOSED,
			ERR_BUSY if unknown else ERR_UNAVAILABLE,
			"Flush target may still reach storage after disposal." if unknown else "Save profile utility was disposed.",
			{ "storage_request_ids": unknown_request_ids }
		)
	if state.current_load_operation != null:
		_complete_operation(
			state,
			state.current_load_operation,
			false,
			GFSaveProfileResult.STATUS_DISPOSED,
			ERR_UNAVAILABLE,
			"Save profile utility was disposed."
		)
	state.save_operations.clear()
	state.load_operations.clear()
	state.flush_operations.clear()
	_disconnect_detached_writes(state)
	_clear_current(state)


## 结束计时、断开当前 I/O 观察并取消快照准备，释放 payload transfer 和本轮载荷；清空 current 状态，不直接修改排队操作集合。
## [br]
## @api private
func _clear_current(state: ProfileState) -> void:
	state.prior_write_deadline_msec = -1
	_complete_current_io_timing(state)
	_clear_current_storage_operation(state)
	if state.current_preparation_operation != null:
		var _cancelled: bool = state.current_preparation_operation.cancel_for_framework()
	state.current_preparation_operation = null
	state.current_preparation_provider = null
	state.current_preparation_phase = _PREPARATION_PHASE_PROVIDER_SCAN
	state.current_preparation_provider_index = 0
	state.current_preserved_section_index = 0
	state.current_preparation_section_id = &""
	state.current_preparation_work_units = 0
	state.current_preparation_started_at_msec = -1
	state.current_preparation_duration_msec = 0
	state.current_storage_duration_msec = 0
	state.current_section_records = {}
	state.current_retention_baselines = {}
	state._current_sync_checkpoint = {}
	state._current_sync_document = {}
	state.current_section_ids_by_entry_index = []
	state.current_sections_entry_index = -1
	state.current_load_operation = null
	state.current_kind = &""
	state.current_generation = 0
	state.current_attempt_count = 0
	if state.current_write != null:
		state.current_write.release()
	state.current_write = null
	state.current_context = {}
	state.current_metadata = {}
	state.current_section_overrides = {}
	state.retry_due_msec = 0
	state.current_io_deadline_msec = 0
	state.current_io_started_at_msec = -1
	state.current_storage_request_ids = PackedInt64Array()


# 对象与校验


## 创建普通 Profile operation，并用当前单调时间和输入上下文完成配置。
## [br]
## @api private
## [br]
func _make_operation(
	operation_kind: StringName,
	profile_id: StringName,
	generation: int,
	context: Dictionary,
	result_metadata: Dictionary,
	strict_recovery: bool = false,
	manager_permit: RefCounted = null
) -> GFSaveProfileOperation:
	var operation: GFSaveProfileOperation = GFSaveProfileOperation.new()
	var configured: bool = operation.configure_for_framework(
		operation_kind,
		profile_id,
		generation,
		_clock.get_monotonic_msec(),
		context,
		result_metadata,
		strict_recovery,
		manager_permit
	)
	if not configured:
		return _make_rejected_operation(
			operation_kind,
			profile_id,
			GFSaveProfileResult.STATUS_INVALID_REQUEST,
			ERR_INVALID_PARAMETER,
			"Request metadata must be bounded pure data."
		)
	return operation


## 创建 save operation，并通过专用入口接收结果元数据。
## [br]
## @api private
## [br]
func _make_save_operation(
	profile_id: StringName,
	generation: int,
	result_metadata: Dictionary
) -> GFSaveProfileOperation:
	var operation: GFSaveProfileOperation = GFSaveProfileOperation.new()
	var _configured: bool = operation.configure_save_ownership_for_framework(
		profile_id,
		generation,
		_clock.get_monotonic_msec(),
		result_metadata
	)
	return operation


## 创建已启动的拒绝结果 operation，并在未嵌套处理中排出完成通知。
## [br]
## @api private
## [br]
func _make_rejected_operation(
	operation_kind: StringName,
	profile_id: StringName,
	status: StringName,
	error_code: Error,
	error: String
) -> GFSaveProfileOperation:
	var operation: GFSaveProfileOperation = (
		_make_save_operation(
			profile_id,
			0,
			{}
		)
		if operation_kind == GFSaveProfileOperation.OPERATION_SAVE
		else _make_operation(
			operation_kind,
			profile_id,
			0,
			{},
			{}
		)
	)
	var _started: bool = operation.start_for_framework()
	_complete_operation(
		null,
		operation,
		false,
		status,
		error_code,
		error
	)
	if _processing_depth == 0:
		_drain_completion_events()
	return operation


## 增加同步处理嵌套深度。
## [br]
## @api private
## [br]
func _begin_processing() -> void:
	_processing_depth += 1


## 减少处理深度；归零时处理延迟释放、完成通知和 quiesce 检查。
## [br]
## @api private
## [br]
func _end_processing() -> void:
	_processing_depth = maxi(
		_processing_depth - 1,
		0
	)
	if _processing_depth > 0:
		return
	if _dispose_requested and not _has_active_manager_reset_work():
		_dispose_now()
	_drain_completion_events()
	_try_complete_quiesce()


## 增加正在执行的 Provider 或状态回调深度。
## [br]
## @api private
## [br]
func _enter_unsafe_callback() -> void:
	_unsafe_callback_depth += 1


## 减少正在执行的 Provider 或状态回调深度，下限为零。
## [br]
## @api private
## [br]
func _exit_unsafe_callback() -> void:
	_unsafe_callback_depth = maxi(
		_unsafe_callback_depth - 1,
		0
	)


## 若 manager reset 尚未结算则保留释放请求；否则先标记 disposed，再终结各档案请求、撤销 permit、清空调度队列并断开存储。
## [br]
## @api private
func _dispose_now() -> void:
	if _disposed:
		return
	if _has_active_manager_reset_work():
		_dispose_requested = true
		return
	_disposed = true
	_dispose_requested = false
	for state_value: Variant in _states.values():
		var state: ProfileState = _get_state_value(state_value)
		if state == null:
			continue
		_set_mode(state, STATE_DISPOSED)
		_complete_all_pending_as_disposed(state)
		if state.managed_permit != null:
			state.managed_permit.invalidate_for_framework()
			state.managed_permit = null
		_clear_manager_reset_operation(state)
	_states.clear()
	_pending_schedule_head = null
	_pending_schedule_tail = null
	_active_preparation_head = null
	_active_preparation_tail = null
	_disconnect_storage()
	_try_complete_quiesce()


## 仅在处理深度为零且未在派发时批量消费完成队列；先清空本批队列，再发工具级结果和操作级完成信号，回调产生的新完成进入后续批次。
## [br]
## @api private
func _drain_completion_events() -> void:
	if _processing_depth > 0 or _emitting_completions:
		return
	_emitting_completions = true
	while not _pending_completion_operations.is_empty():
		var batch: Array[GFSaveProfileOperation] = _pending_completion_operations.duplicate()
		_pending_completion_operations.clear()
		for operation: GFSaveProfileOperation in batch:
			if operation == null:
				continue
			var result: GFSaveProfileResult = operation.get_result()
			if result == null:
				continue
			profile_operation_completed.emit(result.duplicate_result())
			var _emitted: bool = operation.emit_completed_for_framework()
	_emitting_completions = false


## 检查状态是否有一个正在执行且模式非 idle 的 load。
## [br]
## @api private
## [br]
func _is_load_active(state: ProfileState) -> bool:
	return (
		state != null
		and state.current_kind == GFSaveProfileOperation.OPERATION_LOAD
		and state.mode != STATE_IDLE
	)


## 读取当前 load operation 的 strict-recovery 标记。
## [br]
## @api private
## [br]
func _current_load_requires_strict_recovery(state: ProfileState) -> bool:
	return (
		state != null
		and state.current_load_operation != null
		and state.current_load_operation.requires_strict_recovery_for_framework()
	)


## 先拒绝 Utility 释放后的加载续执行，再校验可选 manager permit；quiesce 仍允许在途操作排空。
## [br]
## @api private
## [br]
func _is_current_managed_load_authorized(state: ProfileState) -> bool:
	if (
		_disposed
		or _dispose_requested
		or state == null
		or state.current_load_operation == null
	):
		return false
	var permit: RefCounted = state.current_load_operation.get_manager_permit_for_framework()
	if permit == null:
		return true
	return _is_valid_managed_permit(state, permit)


## 失效 permit 先阻断托管访问；只有没有事务、I/O、排队工作和脱离写入且档案空闲时才清除 permit。
## [br]
## @api private
func _reap_expired_managed_permit_if_safe(state: ProfileState) -> void:
	if (
		state == null
		or _unsafe_callback_depth > 0
		or state.managed_permit == null
		or state.managed_permit.is_active_for_framework()
	):
		return
	state.managed_access = MANAGED_ACCESS_BLOCKED
	if (
		state.memory_transaction_active
		or state.mode != STATE_IDLE
		or _has_pending_operations(state)
		or state.current_storage_operation != null
		or state.manager_reset_operation != null
		or not state.detached_write_operations.is_empty()
		or state.pending_schedule_enqueued
		or state.active_preparation_enqueued
	):
		return
	state.managed_permit.invalidate_for_framework()
	state.managed_permit = null


## 将所有仍持有 permit 的档案设为访问阻断，不在此撤销或释放 permit。
## [br]
## @api private
func _block_all_managed_access_for_shutdown() -> void:
	for state_value: Variant in _states.values():
		var state: ProfileState = _get_state_value(state_value)
		if state != null and state.managed_permit != null:
			state.managed_access = MANAGED_ACCESS_BLOCKED


## 要求传入引用与档案当前 permit 完全相同，且该 permit 仍活跃。
## [br]
## @api private
func _is_valid_managed_permit(state: ProfileState, permit_value: RefCounted) -> bool:
	if (
		state == null
		or state.managed_permit == null
		or permit_value == null
	):
		return false
	return state.managed_permit == permit_value and state.managed_permit.is_active_for_framework()


## 检查是否有任何 ProfileState 持有 manager reset operation 对象。
## [br]
## @api private
## [br]
func _has_active_manager_reset_work() -> bool:
	for state_value: Variant in _states.values():
		var state: ProfileState = _get_state_value(state_value)
		if state != null and state.manager_reset_operation != null:
			return true
	return false


## 未托管档案允许直接操作；托管档案仅在有效 permit 与 SAVE_FLUSH 权限下允许直接保存或 flush，加载须经协调器。
## [br]
## @api private
func _is_direct_managed_operation_allowed(state: ProfileState, operation_kind: StringName) -> bool:
	_reap_expired_managed_permit_if_safe(state)
	if state == null or state.managed_permit == null:
		return true
	if not state.managed_permit.is_active_for_framework():
		return false
	return (state.managed_access == MANAGED_ACCESS_SAVE_FLUSH and (operation_kind in [GFSaveProfileOperation.OPERATION_SAVE, GFSaveProfileOperation.OPERATION_FLUSH,]))


## 验证后端返回的请求标识与操作类型。
## [br]
## @api private
func _is_expected_storage_operation(operation: GFSavePersistenceOperation, expected: StringName) -> bool:
	return (
		operation != null
		and operation.get_request_id() > 0
		and operation.get_operation() == expected
	)


## 保持同一 Profile 内完成通知的到达顺序，让同步回调只能追加本次提交的后续通知。
## [br]
## @api private
func _dispatch_storage_completion(
	result: GFSavePersistenceOperation,
	profile_id: StringName,
	handler: Callable
) -> void:
	if result == null or not result.is_completed():
		return
	var state: ProfileState = _get_state(profile_id)
	if state != null and state.deferring_write_completions:
		state.deferred_write_completions.append(handler.bind(result))
	else:
		var _settled: Variant = handler.call(result)


## 保存当前 I/O 身份并绑定档案与 request id；同步完成直接进入同一完成回调，否则单次订阅，空操作转换为对应保存或加载失败。
## [br]
## @api private
func _observe_storage_operation(state: ProfileState, operation: GFSavePersistenceOperation) -> void:
	var expected: StringName = GFSavePersistenceOperation.OPERATION_SAVE if state.current_kind == GFSaveProfileOperation.OPERATION_SAVE else GFSavePersistenceOperation.OPERATION_LOAD
	if not _is_expected_storage_operation(operation, expected):
		_complete_current_io_timing(state)
		if state.current_kind == GFSaveProfileOperation.OPERATION_SAVE:
			_handle_save_failure(
				state,
				ERR_CANT_CREATE,
				"Storage returned no save operation."
			)
		else:
			_handle_load_failure(
				state,
				GFSaveStoreRead.new(
					GFSaveStoreRead.Status.FAILED,
					{},
					ERR_CANT_CREATE,
					"Storage returned no load operation."
				)
			)
		return
	state.current_storage_operation = operation
	_append_request_id(
		state.current_storage_request_ids,
		operation.get_request_id()
	)
	var handler: Callable = _on_storage_operation_completed.bind(
		state.profile_id,
		operation.get_request_id()
	)
	var callback: Callable = _dispatch_storage_completion.bind(state.profile_id, handler)
	state.current_storage_callback = callback
	if operation.is_completed():
		var _settled: Variant = callback.call(operation)
	else:
		var _connected: Error = operation.completed.connect(
			callback,
			CONNECT_ONE_SHOT as Object.ConnectFlags
		) as Error


## 持有 manager reset 操作直到结算；已完成则立即清除，否则绑定档案与请求标识单次订阅，连接失败保留操作供轮询处理。
## [br]
## @api private
func _observe_manager_reset_operation(state: ProfileState, operation: GFSavePersistenceOperation) -> void:
	if state == null or operation == null:
		return
	state.manager_reset_operation = operation
	if operation.is_completed():
		_clear_manager_reset_operation(state)
		return
	var callback: Callable = (
		Callable(self, "_on_manager_reset_operation_completed").bind(
			state.profile_id,
			operation.get_request_id()
		)
	)
	state.manager_reset_callback = callback
	var connected: Error = operation.completed.connect(
		callback,
		CONNECT_ONE_SHOT as Object.ConnectFlags
	) as Error
	if connected != OK:
		state.manager_reset_callback = Callable()


## 断开 manager reset 的已连接回调，再清空操作和回调引用；不取消底层操作。
## [br]
## @api private
func _clear_manager_reset_operation(state: ProfileState) -> void:
	if state == null:
		return
	if (
		state.manager_reset_operation != null
		and state.manager_reset_callback.is_valid()
		and (state.manager_reset_operation.completed.is_connected(state.manager_reset_callback))
	):
		state.manager_reset_operation.completed.disconnect(state.manager_reset_callback)
	state.manager_reset_operation = null
	state.manager_reset_callback = Callable()


## 断开当前存储操作的完成观察并清空引用和截止时间，不在此取消底层 I/O。
## [br]
## @api private
func _clear_current_storage_operation(state: ProfileState) -> void:
	if state.current_storage_operation != null and state.current_storage_callback.is_valid():
		if state.current_storage_operation.completed.is_connected(state.current_storage_callback):
			state.current_storage_operation.completed.disconnect(state.current_storage_callback)
	state.current_storage_operation = null
	state.current_storage_callback = Callable()
	state.current_io_deadline_msec = 0


## 写入超时先计入脱离尾部耗时并转为持续观察，再走保存失败或重试；读取超时只断开当前观察并报告可重试的 I/O 失败。
## [br]
## @api private
func _handle_current_io_timeout(state: ProfileState) -> void:
	var operation_kind: StringName = state.current_kind
	if operation_kind == GFSaveProfileOperation.OPERATION_SAVE:
		_account_detached_write_tails(state, state.current_generation)
	_complete_current_io_timing(state)
	if operation_kind == GFSaveProfileOperation.OPERATION_SAVE:
		_detach_current_write(state)
		_handle_save_failure(
			state,
			ERR_TIMEOUT,
			"Storage save completion timed out."
		)
	else:
		_clear_current_storage_operation(state)
		_handle_load_failure(
			state,
			GFSaveStoreRead.new(
				GFSaveStoreRead.Status.FAILED,
				{},
				ERR_TIMEOUT,
				"Storage load completion timed out."
			)
		)


## 结束前一段 IO 计时后记录新起点和基于 timeout 的截止时间。
## [br]
## @api private
## [br]
func _begin_current_io_timing(state: ProfileState) -> void:
	if state == null:
		return
	_complete_current_io_timing(state)
	state.current_io_started_at_msec = _clock.get_monotonic_msec()
	state.current_io_deadline_msec = (state.current_io_started_at_msec + state.recovery_policy.io_timeout_msec)


## 累加当前 IO 区间的非负毫秒耗时并清除计时起点。
## [br]
## @api private
## [br]
func _complete_current_io_timing(state: ProfileState) -> void:
	if state == null or state.current_io_started_at_msec < 0:
		return
	state.current_storage_duration_msec += maxi(
		_clock.get_monotonic_msec() - state.current_io_started_at_msec,
		0
	)
	state.current_io_started_at_msec = -1


## 累加当前准备区间的非负毫秒耗时并清除计时起点。
## [br]
## @api private
## [br]
func _complete_current_preparation_timing(state: ProfileState) -> void:
	if state == null or state.current_preparation_started_at_msec < 0:
		return
	state.current_preparation_duration_msec += maxi(
		_clock.get_monotonic_msec() - state.current_preparation_started_at_msec,
		0
	)
	state.current_preparation_started_at_msec = -1


## 保存当前 section 记录；首次遇到该 ID 时同时追加到索引顺序表。
## [br]
## @api private
## [br]
func _store_current_section_record(
	state: ProfileState,
	section_id: StringName,
	record: Dictionary
) -> void:
	if state == null or section_id == &"":
		return
	_enter_unsafe_callback()
	var accepted: bool = _prepare_retained_record(
		state,
		section_id,
		record
	)
	_exit_unsafe_callback()
	if not accepted or _dispose_requested:
		_finish_save_failure(
			state,
			ERR_INVALID_DATA,
			"Section payload or retention deletions violate the registered policy.",
			GFSaveProfileResult.STATUS_PREPARATION_FAILED,
			section_id
		)
		return
	var section_key: String = String(section_id)
	if not state.current_section_records.has(section_key):
		state.current_section_ids_by_entry_index.append(section_id)
	state.current_section_records[section_key] = record


## 捕获完整回滚快照；保留基线属于当前 Profile，不能从共享 Provider 获取。
## [br]
## @api private
func _capture_retained_section(
	state: ProfileState,
	provider: GFSaveSectionProvider,
	context: Dictionary
) -> GFSaveSection:
	return _merge_retained_section(
		state,
		provider.capture_section(context)
	)


## 将当前运行候选与本档位的保留数据合并，返回独立持久化 section。
## [br]
## @api private
func _merge_retained_section(
	state: ProfileState,
	section: GFSaveSection,
	deletions: Dictionary = {}
) -> GFSaveSection:
	if section == null:
		return null
	var section_id: StringName = section.get_section_id()
	var policy: GFSavePayloadPolicy = state.payload_policies.get(section_id)
	if policy == null:
		return section if deletions.is_empty() else null
	var result: Dictionary = policy.merge(
		section.get_payload(),
		state.retention_baselines.get(section_id),
		deletions
	)
	if not GFVariantData.get_option_bool(result, "ok"):
		return null
	return GFSaveSection.new().configure(
		section_id,
		section.get_schema_version(),
		result.get("payload"),
		section.get_metadata()
	)


## 只把已知投影交给 Provider；应用成功后接纳对应基线，回滚使用完全相同的边界。
## [br]
## @api private
func _apply_retained_section(
	state: ProfileState,
	provider: GFSaveSectionProvider,
	section: GFSaveSection,
	context: Dictionary,
	rollback: bool = false
) -> Error:
	if section == null:
		return ERR_INVALID_DATA
	var policy: GFSavePayloadPolicy = state.payload_policies.get(provider.section_id)
	var projection: GFSaveSection = section
	var result: Dictionary = {}
	if policy != null:
		result = policy.project(section.get_payload())
		if not GFVariantData.get_option_bool(result, "ok"):
			return ERR_INVALID_DATA
		projection = GFSaveSection.new().configure(
			provider.section_id,
			section.get_schema_version(),
			result.get("projection"),
			section.get_metadata()
		)
	var outcome: Error = provider.rollback_section(projection, context) if rollback else provider.apply_section(projection, context)
	if outcome == OK and policy != null:
		state.retention_baselines[provider.section_id] = result.get("baseline")
	return outcome


## 在 Provider 分片结束后执行单个有界保留步骤，完整候选和基线各自拥有数据。
## [br]
## @api private
func _prepare_retained_record(
	state: ProfileState,
	section_id: StringName,
	record: Dictionary
) -> bool:
	var deletion_value: Variant = record.get("retention_deletions", {})
	if not deletion_value is Dictionary:
		return false
	var deletions: Dictionary = deletion_value
	var _removed: bool = record.erase("retention_deletions")
	var policy: GFSavePayloadPolicy = state.payload_policies.get(section_id)
	if policy == null:
		return deletions.is_empty()
	var result: Dictionary = policy.merge(
		record.get("payload"),
		state.retention_baselines.get(section_id),
		deletions
	)
	if not GFVariantData.get_option_bool(result, "ok"):
		return false
	record["payload"] = result.get("payload")
	state.current_retention_baselines[section_id] = result.get("baseline")
	return true


## 只接纳未被更新代替的已确认写入基线，防止迟到结果覆盖较新的档位数据。
## [br]
## @api private
func _confirm_retention(
	state: ProfileState,
	generation: int,
	baselines: Dictionary
) -> void:
	if generation < state.retention_generation:
		return
	for section_id: Variant in baselines:
		state.retention_baselines[section_id] = baselines[section_id]
	state.retention_generation = generation


## 结束准备与 IO 计时，并更新当前 generation 的 detached write 耗时。
## [br]
## @api private
## [br]
func _finalize_save_timing_for_terminal(state: ProfileState) -> void:
	if state == null:
		return
	_complete_current_preparation_timing(state)
	_complete_current_io_timing(state)
	_account_detached_write_tails(state, state.current_generation)


## 对指定 generation 的脱离写入累计自上次计量以来的非负毫秒差，并推进各记录计量起点，避免重复累计同一时间段。
## [br]
## @api private
func _account_detached_write_tails(state: ProfileState, generation: int) -> void:
	if state == null or generation <= 0:
		return
	var now_msec: int = _clock.get_monotonic_msec()
	for request_id_value: Variant in state.detached_write_operations.keys():
		var request_id: int = GFVariantData.to_int(request_id_value, 0)
		var record: Dictionary = GFVariantData.as_dictionary(state.detached_write_operations.get(request_id_value))
		if (record.is_empty() or GFVariantData.get_option_int(record, "generation") != generation):
			continue
		var accounted_at_msec: int = GFVariantData.get_option_int(
			record,
			"tail_accounted_at_msec",
			now_msec
		)
		var tail_delta_msec: int = maxi(
			now_msec - accounted_at_msec,
			0
		)
		if tail_delta_msec > 0:
			state.current_storage_duration_msec += tail_delta_msec
			record["storage_duration_msec"] = (GFVariantData.get_option_int(record, "storage_duration_msec") + tail_delta_msec)
		record["tail_accounted_at_msec"] = now_msec
		state.detached_write_operations[request_id] = record


## 将请求 generation 不高于当前处理值且仍 pending 的 save 操作启动。
## [br]
## @api private
## [br]
func _mark_save_operations_running(state: ProfileState, generation: int) -> void:
	for operation: GFSaveProfileOperation in state.save_operations:
		if operation.get_requested_generation() <= generation and operation.is_pending():
			var _started: bool = operation.start_for_framework()


## 检查保存、读取、flush 队列或当前 load 是否仍有操作。
## [br]
## @api private
## [br]
func _has_pending_operations(state: ProfileState) -> bool:
	return (
		not state.save_operations.is_empty()
		or not state.load_operations.is_empty()
		or not state.flush_operations.is_empty()
		or state.current_load_operation != null
	)


## 把当前写入从主 I/O 槽移交到脱离记录，保留 generation、计量和完成观察并登记结果未知；不把超时解释为取消或确定失败。
## [br]
## @api private
func _detach_current_write(state: ProfileState) -> void:
	var operation: GFSavePersistenceOperation = state.current_storage_operation
	if operation == null:
		return
	var request_id: int = operation.get_request_id()
	if state.current_storage_callback.is_valid():
		if operation.completed.is_connected(state.current_storage_callback):
			operation.completed.disconnect(state.current_storage_callback)
	state.current_storage_operation = null
	state.current_storage_callback = Callable()
	state.current_io_deadline_msec = 0
	var request_ids: PackedInt64Array = _get_unknown_request_ids_for_generation(state, state.current_generation)
	_append_request_id(request_ids, request_id)
	state.unknown_write_generations[state.current_generation] = request_ids
	var handler: Callable = _on_detached_write_completed.bind(
		state.profile_id,
		request_id,
		state.current_generation
	)
	var callback: Callable = _dispatch_storage_completion.bind(state.profile_id, handler)
	var detached_at_msec: int = _clock.get_monotonic_msec()
	state.detached_write_operations[request_id] = {
		"operation": operation,
		"callback": callback,
		"generation": state.current_generation,
		"retention_baselines": state.current_retention_baselines,
		"sync_checkpoint": state._current_sync_checkpoint,
		"sync_document": state._current_sync_document,
		"attempt_count": state.current_attempt_count,
		"preparation_duration_msec": state.current_preparation_duration_msec,
		"storage_duration_msec": state.current_storage_duration_msec,
		"preparation_work_units": state.current_preparation_work_units,
		"storage_request_ids": state.current_storage_request_ids.duplicate(),
		"detached_at_msec": detached_at_msec,
		"tail_accounted_at_msec": detached_at_msec,
	}
	if operation.is_completed():
		var _settled: Variant = callback.call(operation)
	else:
		var _connected: Error = operation.completed.connect(
			callback,
			CONNECT_ONE_SHOT as Object.ConnectFlags
		) as Error


## 返回覆盖目标 generation 的未知写入结果或最高 generation 失败记录。
## [br]
## @api private
## [br]
func _get_barrier_failure(state: ProfileState, target_generation: int) -> Dictionary:
	var unknown_ids: PackedInt64Array = _get_unknown_request_ids_covering(state, target_generation)
	if not unknown_ids.is_empty():
		return {
			"status": GFSaveProfileResult.STATUS_OUTCOME_UNKNOWN,
			"error_code": int(ERR_BUSY),
			"error": "A covering Storage write has no confirmed terminal outcome.",
			"failed_section_id": &"",
			"storage_request_ids": unknown_ids,
		}
	if target_generation <= state.persisted_generation:
		return {}
	var selected_generation: int = -1
	var selected_failure: Dictionary = {}
	for generation_value: Variant in state.generation_failures.keys():
		var generation: int = GFVariantData.to_int(generation_value, -1)
		if generation >= target_generation and generation > selected_generation:
			selected_generation = generation
			selected_failure = (GFVariantData.as_dictionary(state.generation_failures.get(generation, {})).duplicate(true))
	return selected_failure


## 检查当前或排队的未完成 save 是否覆盖目标 generation。
## [br]
## @api private
## [br]
func _has_pending_save_covering_generation(state: ProfileState, target_generation: int) -> bool:
	if (
		state.current_kind == GFSaveProfileOperation.OPERATION_SAVE
		and state.mode != STATE_IDLE
		and state.current_generation >= target_generation
	):
		return true
	for operation: GFSaveProfileOperation in state.save_operations:
		if not operation.is_completed() and operation.get_requested_generation() >= target_generation:
			return true
	return false


## 判断该 Profile 是否仍有排队、执行中或超时脱离的写入可能发布结果。
## [br]
## @api private
func _has_unsettled_writes(state: ProfileState) -> bool:
	return not state.detached_write_operations.is_empty() or _has_pending_save_covering_generation(state, 0)


## 按 generation 保存失败状态、错误、section 和复制后的请求 ID 列表。
## [br]
## @api private
## [br]
func _record_generation_failure(
	state: ProfileState,
	generation: int,
	status: StringName,
	error_code: Error,
	error: String,
	failed_section_id: StringName,
	storage_request_ids: PackedInt64Array
) -> void:
	state.generation_failures[generation] = {
		"status": status,
		"error_code": int(error_code),
		"error": error,
		"failed_section_id": failed_section_id,
		"storage_request_ids": storage_request_ids.duplicate(),
	}


## 删除键值不大于指定 generation 的失败证据。
## [br]
## @api private
## [br]
func _clear_generation_evidence_through(state: ProfileState, generation: int) -> void:
	for key: Variant in state.generation_failures.keys():
		if GFVariantData.to_int(
			key,
			generation + 1
		) <= generation:
			var _erased_failure: bool = state.generation_failures.erase(key)
	for key: Variant in state.unknown_write_generations.keys():
		var unknown_generation: int = GFVariantData.to_int(key, -1)
		if unknown_generation > generation:
			continue
		for request_id: int in _get_unknown_request_ids_for_generation(state, unknown_generation):
			if not state.detached_write_operations.has(request_id):
				_remove_unknown_request_id(
					state,
					unknown_generation,
					request_id
				)


## 返回指定 generation 记录的未知写入请求 ID。
## [br]
## @api private
## [br]
func _get_unknown_request_ids_for_generation(state: ProfileState, generation: int) -> PackedInt64Array:
	return _get_request_id_array(
		state.unknown_write_generations.get(
			generation,
			PackedInt64Array()
		)
	)


## 从指定 generation 的未知写入列表移除请求 ID，空列表时删除该项。
## [br]
## @api private
## [br]
func _remove_unknown_request_id(
	state: ProfileState,
	generation: int,
	request_id: int
) -> void:
	var remaining: PackedInt64Array = PackedInt64Array()
	for candidate: int in _get_unknown_request_ids_for_generation(state, generation):
		if candidate != request_id:
			var _appended: bool = remaining.append(candidate)
	if remaining.is_empty():
		var _erased: bool = state.unknown_write_generations.erase(generation)
	else:
		state.unknown_write_generations[generation] = remaining


## 收集覆盖目标 generation 的未知写入请求 ID 并排序。
## [br]
## @api private
## [br]
func _get_unknown_request_ids_covering(state: ProfileState, target_generation: int) -> PackedInt64Array:
	var result: PackedInt64Array = PackedInt64Array()
	for generation_value: Variant in state.unknown_write_generations.keys():
		var generation: int = GFVariantData.to_int(generation_value, -1)
		if generation < target_generation:
			continue
		for request_id: int in _get_unknown_request_ids_for_generation(state, generation):
			_append_request_id(result, request_id)
	result.sort()
	return result


## 收集覆盖目标 generation 的未知请求，并补入仍进行中的当前写入请求。
## [br]
## @api private
## [br]
func _get_disposal_unknown_request_ids(state: ProfileState, target_generation: int) -> PackedInt64Array:
	var result: PackedInt64Array = _get_unknown_request_ids_covering(state, target_generation)
	if (
		state.current_kind == GFSaveProfileOperation.OPERATION_SAVE
		and state.current_generation >= target_generation
		and state.current_storage_operation != null
		and not state.current_storage_operation.is_completed()
	):
		for request_id: int in state.current_storage_request_ids:
			_append_request_id(result, request_id)
	result.sort()
	return result


## 断开各 detached write 的完成回调并清空记录表。
## [br]
## @api private
## [br]
func _disconnect_detached_writes(state: ProfileState) -> void:
	for record_value: Variant in state.detached_write_operations.values():
		var record: Dictionary = GFVariantData.as_dictionary(record_value)
		var operation: GFSavePersistenceOperation = _get_storage_operation_value(GFVariantData.get_option_value(record, "operation"))
		var callback: Callable = _get_callable_value(
			GFVariantData.get_option_value(
				record,
				"callback",
				Callable()
			)
		)
		if (
			operation != null
			and callback.is_valid()
			and operation.completed.is_connected(callback)
		):
			operation.completed.disconnect(callback)
	state.detached_write_operations.clear()


## 仅将正数且尚未出现的请求 ID 追加到数组。
## [br]
## @api private
## [br]
func _append_request_id(request_ids: PackedInt64Array, request_id: int) -> void:
	if request_id > 0 and not request_ids.has(request_id):
		var _appended: bool = request_ids.append(request_id)


## 复制 PackedInt64Array，或从其他数组筛出可转换的请求 ID。
## [br]
## @api private
## [br]
func _get_request_id_array(value: Variant) -> PackedInt64Array:
	if value is PackedInt64Array:
		var packed_value: PackedInt64Array = value
		return packed_value.duplicate()
	var result: PackedInt64Array = PackedInt64Array()
	if value is Array:
		for item: Variant in value:
			_append_request_id(
				result,
				GFVariantData.to_int(item)
			)
	return result


## 将字典键转换为整数 generation 数组并升序排列。
## [br]
## @api private
## [br]
func _get_sorted_generation_keys(source: Dictionary) -> PackedInt64Array:
	var result: PackedInt64Array = PackedInt64Array()
	for key: Variant in source.keys():
		var _appended: bool = result.append(GFVariantData.to_int(key))
	result.sort()
	return result


## 将字典键转换为整数请求 ID 数组并升序排列。
## [br]
## @api private
## [br]
func _get_sorted_request_ids(source: Dictionary) -> PackedInt64Array:
	var result: PackedInt64Array = PackedInt64Array()
	for key: Variant in source.keys():
		var _appended: bool = result.append(GFVariantData.to_int(key))
	result.sort()
	return result


## 只保留注册 schema 明确列出的不受 Provider 管理的分区。
## [br]
## @api private
## [br]
func _update_preserved_unknown_sections(state: ProfileState, document: GFSaveDocument) -> void:
	state.preserved_unknown_sections.clear()
	for section: GFSaveSection in document.get_sections():
		if section == null or _state_has_provider(
			state,
			section.get_section_id()
		):
			continue
		if state.schema.preserved_sections.has(String(section.get_section_id())):
			state.preserved_unknown_sections.append(section.duplicate_section())


## 检查 ProfileState 是否包含指定 ID 的非空 Provider。
## [br]
## @api private
## [br]
func _state_has_provider(state: ProfileState, section_id: StringName) -> bool:
	for provider: GFSaveSectionProvider in state.providers:
		if provider != null and provider.section_id == section_id:
			return true
	return false


## 从 Variant Array 中筛选回滚失败对象，并复制每项后返回。
## [br]
## @api private
## [br]
func _get_rollback_failure_array(value: Variant) -> Array[GFSaveRollbackFailure]:
	var result: Array[GFSaveRollbackFailure] = []
	if not value is Array:
		return result
	var values: Array = value
	for entry: Variant in values:
		if entry is GFSaveRollbackFailure:
			var failure: GFSaveRollbackFailure = entry
			result.append(failure.duplicate_failure())
	return result


## 构造失败候选结果；传入 OK 错误码时使用 FAILED，并初始化回滚列表。
## [br]
## @api private
## [br]
func _make_candidate_failure(
	failure_stage: StringName,
	failed_section_id: StringName,
	error_code: Error,
	error: String
) -> Dictionary:
	return {
		"ok": false,
		"failure_stage": failure_stage,
		"failed_section_id": failed_section_id,
		"error_code": int(error_code if error_code != OK else FAILED),
		"error": error,
		"rollback_errors": [],
	}


## 解除内存事务标记、尝试回收失效 permit 并退出处理层，原样返回事务结果。
## [br]
## @api private
func _finish_managed_memory_transaction(state: ProfileState, result: Dictionary) -> Dictionary:
	if state != null:
		state.memory_transaction_active = false
		_reap_expired_managed_permit_if_safe(state)
	_end_processing()
	return result


## 解除内存事务标记并退出处理层，保留并返回回滚错误集合。
## [br]
## @api private
func _finish_managed_memory_rollback(state: ProfileState, errors: Array[GFSaveRollbackFailure]) -> Array[GFSaveRollbackFailure]:
	if state != null:
		state.memory_transaction_active = false
		_reap_expired_managed_permit_if_safe(state)
	_end_processing()
	return errors


## 校验覆盖 section 唯一、存在可保存 Provider 且 schema 版本匹配，复制每个有效 section；任何一项无效即返回空字典。
## [br]
## @api private
func _compile_section_overrides(state: ProfileState, sections: Array[GFSaveSection]) -> Dictionary:
	var compiled: Dictionary = {}
	if state == null:
		return compiled
	for section: GFSaveSection in sections:
		if section == null or compiled.has(section.get_section_id()):
			return {}
		var matching_provider: GFSaveSectionProvider = null
		for provider: GFSaveSectionProvider in state.providers:
			if provider != null and provider.section_id == section.get_section_id():
				matching_provider = provider
				break
		if (
			matching_provider == null
			or not matching_provider.save_enabled
			or matching_provider.schema_version != section.get_schema_version()
			or not GFVariantData.get_option_bool(
				section.validate_section(),
				"ok",
				false
			)
		):
			return {}
		compiled[section.get_section_id()] = section.duplicate_section()
	return compiled


## 为 Provider 管理操作失败构造一个 ERR_UNAUTHORIZED 回滚记录。
## [br]
## @api private
## [br]
func _make_management_rollback_failure(provider_ids: PackedStringArray) -> Array[GFSaveRollbackFailure]:
	var failures: Array[GFSaveRollbackFailure] = []
	if provider_ids.is_empty():
		return failures
	var failure: GFSaveRollbackFailure = GFSaveRollbackFailure.new()
	var _configured: bool = failure.configure_for_framework(
		StringName(provider_ids[provider_ids.size() - 1]),
		ERR_UNAUTHORIZED
	)
	failures.append(failure)
	return failures


## 复制恢复动作、重试数组、瞬态错误码及 IO timeout 设置。
## [br]
## @api private
## [br]
func _duplicate_recovery_policy(source: GFSaveRecoveryPolicy) -> GFSaveRecoveryPolicy:
	var copy: GFSaveRecoveryPolicy = GFSaveRecoveryPolicy.new()
	copy.missing_file_action = source.missing_file_action
	copy.corrupt_file_action = source.corrupt_file_action
	copy.retry_delays_msec = source.retry_delays_msec.duplicate()
	copy.transient_error_codes = source.transient_error_codes.duplicate()
	copy.io_timeout_msec = source.io_timeout_msec
	return copy


## 将来源报告的 issues 按原字段追加到目标报告。
## [br]
## @api private
## [br]
func _append_report_issues(target: Dictionary, source: Dictionary) -> void:
	for issue_value: Variant in GFVariantData.get_option_array(source, "issues"):
		var issue: Dictionary = GFVariantData.as_dictionary(issue_value)
		var _issue: Variant = GFValidationReportDictionary.append_issue(
			target,
			GFVariantData.get_option_string(
				issue,
				"severity",
				"error"
			),
			GFVariantData.get_option_string_name(
				issue,
				"kind",
				&"invalid_profile"
			),
			GFVariantData.get_option_string(
				issue,
				"message",
				"Profile validation failed."
			),
			issue
		)


## 向注册报告追加指定类别、消息和路径的错误 issue。
## [br]
## @api private
## [br]
func _append_registration_issue(
	report: Dictionary,
	kind: StringName,
	message: String,
	path: String
) -> void:
	var _issue: Variant = GFValidationReportDictionary.append_issue(
		report,
		"error",
		kind,
		message,
		{ "path": path }
	)


## 填入注册状态和 Profile 标识后生成标准化注册报告。
## [br]
## @api private
## [br]
func _finalize_registration_report(
	report: Dictionary,
	profile: GFSaveProfile,
	canonical_storage_key: String,
	registered: bool
) -> Dictionary:
	report["registered"] = registered
	report["profile_id"] = profile.profile_id if profile != null else &""
	report["schema_id"] = profile.get_effective_schema_id() if profile != null else &""
	report["canonical_storage_key"] = canonical_storage_key
	return GFValidationReportDictionary.finalize_report(
		report,
		"Save profile registration",
		{
			"include_issue_count": true,
			"next_actions": {
				"missing_profile": "Provide one valid GFSaveProfile.",
				"utility_disposed": "Create a new Save Profile Utility.",
				"utility_quiescing": "Wait for shutdown or create a new Save Profile Utility.",
				"reentrant_registration": "Register Profiles outside Provider and state callbacks.",
				"storage_unconfigured": "Call setup or register GFSaveProfileStore before registration.",
				"invalid_storage_path": "Use one path accepted by the active Storage path policy.",
				"duplicate_profile_id": "Use one unique runtime Profile id.",
				"duplicate_storage_target": "Assign one canonical storage target to exactly one Profile.",
				"provider_lock_failed": "Fix Provider validation before registration.",
			},
			"fallback_action": "Review the first registration issue.",
			"no_action": "Save Profile registration is valid.",
		}
	)


## 检查文档或其受管 section 是否低于对应 schema 版本。
## [br]
## @api private
## [br]
func _needs_migration(state: ProfileState, document: GFSaveDocument) -> bool:
	if document.get_schema_version() < state.schema_version:
		return true
	for provider: GFSaveSectionProvider in state.providers:
		if provider == null or not document.has_section(provider.section_id):
			continue
		var section: GFSaveSection = document.get_section(provider.section_id)
		if section != null and section.get_schema_version() < provider.schema_version:
			return true
	return false


## 检查文档或其受管 section 是否高于对应 schema 版本。
## [br]
## @api private
## [br]
func _has_future_schema(state: ProfileState, document: GFSaveDocument) -> bool:
	if document.get_schema_version() > state.schema_version:
		return true
	for provider: GFSaveSectionProvider in state.providers:
		if provider == null or not document.has_section(provider.section_id):
			continue
		var section: GFSaveSection = document.get_section(provider.section_id)
		if section != null and section.get_schema_version() > provider.schema_version:
			return true
	return false


## 检查报告 issues 中是否存在指定 kind。
## [br]
## @api private
## [br]
func _report_has_issue(report: Dictionary, kind: StringName) -> bool:
	for issue_value: Variant in GFVariantData.get_option_array(report, "issues"):
		var issue: Dictionary = GFVariantData.as_dictionary(issue_value)
		if GFVariantData.get_option_string_name(issue, "kind") == kind:
			return true
	return false


## 返回第一条验证 issue 的消息；没有 issue 时使用 fallback。
## [br]
## @api private
## [br]
func _get_first_validation_message(report: Dictionary, fallback: String) -> String:
	var issues: Array = GFVariantData.get_option_array(report, "issues")
	if issues.is_empty():
		return fallback
	return GFVariantData.get_option_string(
		GFVariantData.as_dictionary(issues[0]),
		"message",
		fallback
	)


## 读取字典中的错误码；字段缺失时使用传入的 fallback。
## [br]
## @api private
## [br]
func _get_error_code(
	source: Dictionary,
	key: String,
	fallback: Error
) -> Error:
	return GFVariantData.get_option_int(
		source,
		key,
		int(fallback)
	) as Error


## 返回已累计准备耗时，并在计时仍进行时加入当前区间的毫秒数。
## [br]
## @api private
## [br]
func _get_current_preparation_duration(state: ProfileState) -> int:
	if state == null:
		return 0
	if state.current_preparation_started_at_msec < 0:
		return state.current_preparation_duration_msec
	return (
		state.current_preparation_duration_msec
		+ maxi(
			_clock.get_monotonic_msec() - state.current_preparation_started_at_msec,
			0
		)
	)


## 返回已累计 Storage 耗时，并加入尚未结束的 IO 区间。
## [br]
## @api private
## [br]
func _get_current_storage_duration(state: ProfileState) -> int:
	if state == null:
		return 0
	var duration_msec: int = state.current_storage_duration_msec
	var now_msec: int = _clock.get_monotonic_msec()
	if state.current_io_started_at_msec >= 0:
		duration_msec += maxi(
			now_msec - state.current_io_started_at_msec,
			0
		)
	if state.current_generation <= 0:
		return duration_msec
	for record_value: Variant in state.detached_write_operations.values():
		var record: Dictionary = GFVariantData.as_dictionary(record_value)
		if (record.is_empty() or GFVariantData.get_option_int(record, "generation") != state.current_generation):
			continue
		duration_msec += maxi(
			now_msec
			- (
				GFVariantData.get_option_int(
					record,
					"tail_accounted_at_msec",
					now_msec
				)
			),
			0
		)
	return duration_msec


## 仅在处理、通知、调度、准备、各档案事务及全部 I/O 尾部均已排空时完成静默句柄；检查中可回收安全失效的 permit。
## [br]
## @api private
func _try_complete_quiesce() -> void:
	if (
		_quiesce_completion == null
		or not _quiesce_completion.is_pending()
		or _processing_depth > 0
		or _emitting_completions
		or not _pending_completion_operations.is_empty()
		or _pending_schedule_head != null
		or _active_preparation_head != null
	):
		return
	for state_value: Variant in _states.values():
		var state: ProfileState = _get_state_value(state_value)
		_reap_expired_managed_permit_if_safe(state)
		if (
			state != null
			and (
				state.memory_transaction_active
				or state.mode != STATE_IDLE
				or _has_pending_operations(state)
				or state.current_storage_operation != null
				or state.manager_reset_operation != null
				or not state.detached_write_operations.is_empty()
				or state.pending_schedule_enqueued
				or state.active_preparation_enqueued
			)
		):
			return
	var _succeeded: bool = _quiesce_completion.succeed()


## 替换持有的存储工具引用，相同实例时不操作；不在此连接信号。
## [br]
## @api private
func _set_storage(storage: GFSaveProfileStore) -> void:
	if _storage == storage:
		return
	_storage = storage


## 清除存储工具引用，不释放由外部拥有的存储实例。
## [br]
## @api private
func _disconnect_storage() -> void:
	_storage = null


## 状态变化时先写入新模式，再在不安全回调边界内发出前后状态通知。
## [br]
## @api private
func _set_mode(state: ProfileState, mode: StringName) -> void:
	if state.mode == mode:
		return
	var previous: StringName = state.mode
	state.mode = mode
	_enter_unsafe_callback()
	profile_state_changed.emit(
		state.profile_id,
		previous,
		mode
	)
	_exit_unsafe_callback()


## 仅为有效档案和正 generation 发出证据变化通知，通知期间阻止不安全的 Provider 操作重入。
## [br]
## @api private
func _emit_generation_evidence_changed(state: ProfileState, generation: int) -> void:
	if (
		state == null
		or generation <= 0
		or _disposed
	):
		return
	_enter_unsafe_callback()
	profile_generation_evidence_changed.emit(state.profile_id, generation)
	_exit_unsafe_callback()


## 按 Profile ID 读取 ProfileState。
## [br]
## @api private
## [br]
func _get_state(profile_id: StringName) -> ProfileState:
	return _get_state_value(GFVariantData.get_option_value(_states, profile_id))


## 将 Variant 转为 ProfileState，类型不符时返回 null。
## [br]
## @api private
## [br]
func _get_state_value(value: Variant) -> ProfileState:
	if value is ProfileState:
		var state: ProfileState = value
		return state
	return null


## 将 Variant 转为 GFSaveDocument，类型不符时返回 null。
## [br]
## @api private
## [br]
func _get_document_value(value: Variant) -> GFSaveDocument:
	if value is GFSaveDocument:
		var document: GFSaveDocument = value
		return document
	return null


## 将 Variant 转为 GFSaveSection，类型不符时返回 null。
## [br]
## @api private
## [br]
func _get_section_value(value: Variant) -> GFSaveSection:
	if value is GFSaveSection:
		var section: GFSaveSection = value
		return section
	return null


## 将 Variant 转为 GFSaveStoreRead，类型不符时返回 null。
## [br]
## @api private
## [br]
func _get_storage_result_value(value: Variant) -> GFSaveStoreRead:
	if value is GFSaveStoreRead:
		var result: GFSaveStoreRead = value
		return result
	return null


## 将 Variant 转为 GFSavePersistenceOperation，类型不符时返回 null。
## [br]
## @api private
## [br]
func _get_storage_operation_value(value: Variant) -> GFSavePersistenceOperation:
	if value is GFSavePersistenceOperation:
		var operation: GFSavePersistenceOperation = value
		return operation
	return null


## 返回 Variant 中的 Callable 值；类型不符时返回空 Callable。
## [br]
## @api private
## [br]
func _get_callable_value(value: Variant) -> Callable:
	return value if value is Callable else Callable()


## 将 Variant 转为 GFSaveMigrationResult，类型不符时返回 null。
## [br]
## @api private
## [br]
func _get_migration_result_value(value: Variant) -> GFSaveMigrationResult:
	if value is GFSaveMigrationResult:
		var result: GFSaveMigrationResult = value
		return result
	return null


## 仅接收不早于已确认代际的 checkpoint，防止迟到 IO 回退状态。
## [br]
## @api private
func _confirm_sync_checkpoint(
	state: ProfileState,
	generation: int,
	checkpoint: Dictionary,
	document_data: Dictionary
) -> void:
	if generation < state._sync_confirmed_generation:
		return
	state._sync_confirmed_generation = generation
	state._sync_checkpoint = checkpoint
	state._sync_content_generation = maxi(
		state._sync_content_generation,
		GFVariantData.get_option_int(checkpoint, "local_generation")
	)
	if state._sync_snapshot_enabled:
		state._sync_document = document_data


# --- 信号处理函数 ---

# 存储终态


## 核对档案当前操作及结果 request id 后消费完成；保存成功推进持久化 generation，加载在应用前再次核对托管权限，失配或旧回调不写回。
## [br]
## @api private
func _on_storage_operation_completed(
	result: GFSavePersistenceOperation,
	profile_id: StringName,
	request_id: int
) -> void:
	if _disposed:
		return
	_begin_processing()
	var state: ProfileState = _get_state(profile_id)
	if (
		state == null
		or state.current_storage_operation == null
		or result == null
		or result != state.current_storage_operation
		or not result.is_completed()
		or result.get_request_id() != request_id
	):
		_end_processing()
		return
	_complete_current_io_timing(state)
	_clear_current_storage_operation(state)
	if result.get_operation() == GFSavePersistenceOperation.OPERATION_SAVE:
		if not result.is_successful():
			if result.get_status() == GFSavePersistenceOperation.Status.OUTCOME_UNKNOWN:
				var ids: PackedInt64Array = _get_unknown_request_ids_for_generation(state, state.current_generation)
				_append_request_id(ids, request_id)
				state.unknown_write_generations[state.current_generation] = ids
				_finish_save_failure(
					state,
					result.get_error_code(),
					"The store could not confirm the write.",
					GFSaveProfileResult.STATUS_OUTCOME_UNKNOWN
				)
			elif result.get_status() == GFSavePersistenceOperation.Status.INVALID_PAYLOAD:
				var adapted_validation: Dictionary = _PAYLOAD_VALIDATION_ADAPTER.adapt_for_framework(
					result.get_details(),
					state.current_sections_entry_index,
					state.current_section_ids_by_entry_index
				)
				_finish_save_failure(
					state,
					result.get_error_code(),
					"Storage worker rejected the prepared Save payload.",
					GFSaveProfileResult.STATUS_PREPARATION_FAILED,
					GFVariantData.get_option_string_name(adapted_validation, "failed_section_id"),
					GFVariantData.get_option_dictionary(adapted_validation, "validation_report")
				)
			else:
				_handle_save_failure(
					state,
					result.get_error_code(),
					"Storage save failed."
				)
		else:
			var completed_generation: int = state.current_generation
			_finalize_save_timing_for_terminal(state)
			state.persisted_generation = maxi(state.persisted_generation, completed_generation)
			_confirm_sync_checkpoint(
				state,
				completed_generation,
				state._current_sync_checkpoint,
				state._current_sync_document
			)
			_confirm_retention(
				state,
				completed_generation,
				state.current_retention_baselines
			)
			_clear_generation_evidence_through(state, completed_generation)
			_complete_save_operations_success(state)
			_clear_current(state)
			_set_mode(state, STATE_IDLE)
			_complete_ready_flushes(state)
			_enqueue_schedule(state)
			_reap_expired_managed_permit_if_safe(state)
			_emit_generation_evidence_changed(state, completed_generation)
	elif result.get_operation() == GFSavePersistenceOperation.OPERATION_LOAD:
		var read_result: GFSaveStoreRead = result.get_read_result()
		if not _is_current_managed_load_authorized(state):
			_finish_load_failure(
				state,
				GFSaveProfileResult.STATUS_DISPOSED,
				ERR_UNAVAILABLE,
				"Load authorization ended before Provider apply."
			)
		elif read_result == null:
			_handle_load_failure(
				state,
				GFSaveStoreRead.new(
					GFSaveStoreRead.Status.FAILED,
					{},
					FAILED,
					"Storage returned no read result."
				)
			)
		elif read_result.get_status() != GFSaveStoreRead.Status.LOADED:
			_handle_load_failure(state, read_result)
		else:
			_process_loaded_document(state, read_result)
	_end_processing()


## 仅在档案仍持有该 request id 且结果匹配时清除 reset 观察并尝试回收 permit。
## [br]
## @api private
func _on_manager_reset_operation_completed(
	result: GFSavePersistenceOperation,
	profile_id: StringName,
	request_id: int
) -> void:
	if _disposed:
		return
	_begin_processing()
	var state: ProfileState = _get_state(profile_id)
	if (
		state == null
		or state.manager_reset_operation == null
		or result == null
		or result != state.manager_reset_operation
		or not result.is_completed()
		or result.get_request_id() != request_id
	):
		_end_processing()
		return
	_clear_manager_reset_operation(state)
	_reap_expired_managed_permit_if_safe(state)
	_end_processing()


## 消费仍登记的脱离写入并移除未知证据；迟到成功可完成其覆盖请求，若同代重试仍在进行则转交其 I/O 后收尾，迟到失败仅在没有其他未知写入时记录确定失败。
## [br]
## @api private
func _on_detached_write_completed(
	result: GFSavePersistenceOperation,
	profile_id: StringName,
	request_id: int,
	generation: int
) -> void:
	if _disposed:
		return
	_begin_processing()
	var state: ProfileState = _get_state(profile_id)
	if state == null or not state.detached_write_operations.has(request_id):
		_end_processing()
		return
	var record: Dictionary = GFVariantData.as_dictionary(state.detached_write_operations.get(request_id, {}))
	var operation: GFSavePersistenceOperation = _get_storage_operation_value(GFVariantData.get_option_value(record, "operation"))
	if (
		result == null
		or result != operation
		or not result.is_completed()
	):
		_end_processing()
		return
	var callback: Callable = _get_callable_value(
		GFVariantData.get_option_value(
			record,
			"callback",
			Callable()
		)
	)
	if (
		operation != null
		and callback.is_valid()
		and operation.completed.is_connected(callback)
	):
		operation.completed.disconnect(callback)
	var owns_current_retry: bool = (
		state.current_kind == GFSaveProfileOperation.OPERATION_SAVE
		and state.current_generation == generation
		and state.mode != STATE_IDLE
	)
	var record_storage_duration_msec: int = GFVariantData.get_option_int(record, "storage_duration_msec")
	if owns_current_retry:
		_account_detached_write_tails(state, generation)
		record_storage_duration_msec = state.current_storage_duration_msec
	else:
		var now_msec: int = _clock.get_monotonic_msec()
		record_storage_duration_msec += maxi(
			now_msec
			- (
				GFVariantData.get_option_int(
					record,
					"tail_accounted_at_msec",
					now_msec
				)
			),
			0
		)
	var _erased: bool = state.detached_write_operations.erase(request_id)
	if result.get_status() != GFSavePersistenceOperation.Status.OUTCOME_UNKNOWN or generation <= state.persisted_generation:
		_remove_unknown_request_id(
			state,
			generation,
			request_id
		)
	if result.is_successful():
		var attempt_count: int = GFVariantData.get_option_int(record, "attempt_count")
		var preparation_duration_msec: int = GFVariantData.get_option_int(record, "preparation_duration_msec")
		var storage_duration_msec: int = record_storage_duration_msec
		var preparation_work_units: int = GFVariantData.get_option_int(record, "preparation_work_units")
		var request_ids: PackedInt64Array = _get_request_id_array(
			GFVariantData.get_option_value(
				record,
				"storage_request_ids",
				PackedInt64Array()
			)
		)
		if owns_current_retry:
			_complete_current_preparation_timing(state)
			_complete_current_io_timing(state)
			attempt_count = maxi(attempt_count, state.current_attempt_count)
			preparation_duration_msec = maxi(preparation_duration_msec, state.current_preparation_duration_msec)
			storage_duration_msec = state.current_storage_duration_msec
			preparation_work_units = maxi(preparation_work_units, state.current_preparation_work_units)
			for current_request_id: int in state.current_storage_request_ids:
				_append_request_id(request_ids, current_request_id)
			if state.current_storage_operation != null:
				_detach_current_write(state)
		state.persisted_generation = maxi(state.persisted_generation, generation)
		_confirm_sync_checkpoint(
			state,
			generation,
			GFVariantData.get_option_dictionary(record, "sync_checkpoint"),
			GFVariantData.get_option_dictionary(record, "sync_document")
		)
		_confirm_retention(
			state,
			generation,
			GFVariantData.get_option_dictionary(record, "retention_baselines")
		)
		_clear_generation_evidence_through(state, generation)
		_complete_save_operations_success_through(
			state,
			generation,
			attempt_count,
			request_ids,
			preparation_duration_msec,
			storage_duration_msec,
			preparation_work_units
		)
		if owns_current_retry:
			_clear_current(state)
			_set_mode(state, STATE_IDLE)
	elif generation > state.persisted_generation:
		var error_code: Error = result.get_error_code()
		if not state.unknown_write_generations.has(generation):
			_record_generation_failure(
				state,
				generation,
				GFSaveProfileResult.STATUS_STORAGE_FAILED,
				error_code,
				"Timed-out Storage write later completed with a failure.",
				&"",
				PackedInt64Array([request_id])
			)
	_complete_ready_flushes(state)
	_enqueue_schedule(state)
	_reap_expired_managed_permit_if_safe(state)
	_emit_generation_evidence_changed(state, generation)
	if state.prior_write_deadline_msec >= 0 and state.detached_write_operations.is_empty():
		_start_current_save_io(state)
	_end_processing()


# --- 内部类 ---

## 单个 Save Profile 的隔离调度状态。
## [br]
## @api framework_internal
## [br]
## @category internal_helper
## [br]
## @since 10.0.0
class ProfileState extends RefCounted:


	# --- 公共变量 ---

	## 编译后的运行时 Profile ID。
	## [br]
	## @api framework_internal
	var profile_id: StringName = &""

	## 编译后的文档 schema ID。
	## [br]
	## @api framework_internal
	var schema_id: StringName = &""

	## Storage 规范化文件目标。
	## [br]
	## @api framework_internal
	var storage_key: String = ""

	## 编译后的文档 schema 版本。
	## [br]
	## @api framework_internal
	var schema_version: int = 1

	## 编译后的文档 schema。
	## [br]
	## @api framework_internal
	var schema: GFSaveDocumentSchema = null

	## 已锁定定义的 Provider 顺序。
	## [br]
	## @api framework_internal
	var providers: Array[GFSaveSectionProvider] = []

	## 编译后的 Provider ID 集合。
	## [br]
	## @api framework_internal
	## [br]
	## @schema provider_ids: Dictionary keyed by StringName section IDs with boolean membership values.
	var provider_ids: Dictionary = {}

	## 各分区独占的注册政策副本。
	## [br]
	## @api framework_internal
	## [br]
	## @schema payload_policies: Dictionary[StringName, GFSavePayloadPolicy]。
	var payload_policies: Dictionary = {}

	## 当前档位接受的完整载荷基线，不向 Provider 暴露。
	## [br]
	## @api framework_internal
	## [br]
	## @schema retention_baselines: Dictionary[StringName, Variant]，值通过对应政策准入。
	var retention_baselines: Dictionary = {}

	## 当前保存候选所对应的独立基线，确认写入后才提交。
	## [br]
	## @api framework_internal
	## [br]
	## @schema current_retention_baselines: Dictionary[StringName, Variant]，只包含当前候选中的已知分区。
	var current_retention_baselines: Dictionary = {}

	## 最近接受基线的 generation，拒绝迟到写入覆盖。
	## [br]
	## @api framework_internal
	var retention_generation: int = 0

	## 隔离恢复政策副本。
	## [br]
	## @api framework_internal
	var recovery_policy: GFSaveRecoveryPolicy = null

	## 是否接受保存和 flush。
	## [br]
	## @api framework_internal
	var save_enabled: bool = true

	## 是否接受读取。
	## [br]
	## @api framework_internal
	var load_enabled: bool = true

	## 最近成功读取后需要透明保留的未知 section。
	## [br]
	## @api framework_internal
	var preserved_unknown_sections: Array[GFSaveSection] = []

	## 可选迁移注册表。
	## [br]
	## @api framework_internal
	var migrations: GFSaveMigrationRegistry = null

	## 事务协调器持有的 opaque 管理 capability。
	## [br]
	## @api framework_internal
	var managed_permit: ManagedProfilePermit = null

	## 当前允许的直接受管操作集合。
	## [br]
	## @api framework_internal
	var managed_access: int = MANAGED_ACCESS_BLOCKED

	## 当前是否正在执行同步的受管内存事务。
	## [br]
	## @api framework_internal
	var memory_transaction_active: bool = false

	## 当前状态机状态。
	## [br]
	## @api framework_internal
	var mode: StringName = STATE_IDLE

	## 最新请求 generation。
	## [br]
	## @api framework_internal
	var generation: int = 0

	## 新读取与 flush 需要等待的代次。成功对账后采用严格重读的状态，后续保存仍按 generation 递增。
	## [br]
	## @api framework_internal
	var barrier_generation: int = 0

	## 已持久化 generation。
	## [br]
	## @api framework_internal
	var persisted_generation: int = 0

	## 最近失败 generation。
	## [br]
	## @api framework_internal
	var last_failed_generation: int = 0

	## 最近保存失败的稳定状态。
	## [br]
	## @api framework_internal
	var last_failure_status: StringName = GFSaveProfileResult.STATUS_STORAGE_FAILED

	## 最近保存失败的 Error 码。
	## [br]
	## @api framework_internal
	var last_failure_error_code: Error = FAILED

	## 最近保存失败描述。
	## [br]
	## @api framework_internal
	var last_failure_error: String = ""

	## 最近保存失败 section ID。
	## [br]
	## @api framework_internal
	var last_failure_section_id: StringName = &""

	## 未完成保存句柄。
	## [br]
	## @api framework_internal
	var save_operations: Array[GFSaveProfileOperation] = []

	## 等待读取句柄。
	## [br]
	## @api framework_internal
	var load_operations: Array[GFSaveProfileOperation] = []

	## 等待 generation 屏障的 flush 句柄。
	## [br]
	## @api framework_internal
	var flush_operations: Array[GFSaveProfileOperation] = []

	## 当前读取句柄。
	## [br]
	## @api framework_internal
	var current_load_operation: GFSaveProfileOperation = null

	## 已由受管域授权、等待调度或正在执行的严格对账读取。
	## [br]
	## @api framework_internal
	var reconcile_load_operation: GFSaveProfileOperation = null

	## 当前 IO 类型。
	## [br]
	## @api framework_internal
	var current_kind: StringName = &""

	## 当前 IO 对应 generation。
	## [br]
	## @api framework_internal
	var current_generation: int = 0

	## 当前 IO 尝试次数。
	## [br]
	## @api framework_internal
	var current_attempt_count: int = 0

	## 本代等待旧物理写入的截止时间，未等待时为 -1；这段时间不算本代 I/O。
	## [br]
	## @api framework_internal
	var prior_write_deadline_msec: int = -1

	## 提交和派发已接收通知期间，同一 Profile 的新完成通知按到达顺序排队。
	## [br]
	## @api framework_internal
	var deferring_write_completions: bool = false

	## 后端返回新句柄后，按到达顺序处理的旧请求结算。
	## [br]
	## @api framework_internal
	var deferred_write_completions: Array[Callable] = []

	## 当前保存准备 phase。
	## [br]
	## @api framework_internal
	var current_preparation_phase: StringName = _PREPARATION_PHASE_PROVIDER_SCAN

	## Provider scan 已选择、等待 begin 的 Provider。
	## [br]
	## @api framework_internal
	var current_preparation_provider: GFSaveSectionProvider = null

	## 当前保存准备正在推进的 Provider Operation。
	## [br]
	## @api framework_internal
	var current_preparation_operation: GFSaveSectionSnapshotOperation = null

	## 下一个 Provider 索引。
	## [br]
	## @api framework_internal
	var current_preparation_provider_index: int = 0

	## 下一个透明保留 section 索引。
	## [br]
	## @api framework_internal
	var current_preserved_section_index: int = 0

	## 当前准备中的 section ID。
	## [br]
	## @api framework_internal
	var current_preparation_section_id: StringName = &""

	## 当前 generation 已消费的准备 work units。
	## [br]
	## @api framework_internal
	var current_preparation_work_units: int = 0

	## 当前 generation 的准备开始时间。
	## [br]
	## @api framework_internal
	var current_preparation_started_at_msec: int = -1

	## 当前 generation 的准备耗时。
	## [br]
	## @api framework_internal
	var current_preparation_duration_msec: int = 0

	## 当前 generation 已累计的活跃 Storage IO 耗时。
	## [br]
	## @api framework_internal
	var current_storage_duration_msec: int = 0

	## 当前物理 IO attempt 的开始时间。
	## [br]
	## @api framework_internal
	var current_io_started_at_msec: int = -1

	## 准备阶段按 section ID 归集的唯一记录。
	## [br]
	## @api framework_internal
	## [br]
	## @schema current_section_records: Dictionary keyed by section ID with owned section records.
	var current_section_records: Dictionary = {}

	## sections Dictionary 的 entry index 到 section ID 的隔离映射。
	## [br]
	## @api framework_internal
	var current_section_ids_by_entry_index: Array[StringName] = []

	## Save 文档根 Dictionary 中 sections 字段的 entry index。
	## [br]
	## @api framework_internal
	var current_sections_entry_index: int = -1

	## Storage 已接管的当前 generation 不透明 payload lease。
	## [br]
	## @api framework_internal
	var current_write: GFSaveProfileWrite = null

	## 当前底层请求专属句柄。
	## [br]
	## @api framework_internal
	var current_storage_operation: GFSavePersistenceOperation = null

	## 当前底层请求终态回调。
	## [br]
	## @api framework_internal
	var current_storage_callback: Callable = Callable()

	## manager 接纳并等待物理终态的 Storage family reset。
	## [br]
	## @api framework_internal
	var manager_reset_operation: GFSavePersistenceOperation = null

	## manager reset 的内部生命周期回调。
	## [br]
	## @api framework_internal
	var manager_reset_callback: Callable = Callable()

	## 当前底层 IO 单调超时截止时间。
	## [br]
	## @api framework_internal
	var current_io_deadline_msec: int = 0

	## 当前操作触发过的底层请求 ID。
	## [br]
	## @api framework_internal
	var current_storage_request_ids: PackedInt64Array = PackedInt64Array()

	## generation 到稳定失败证据的映射。
	## [br]
	## @api framework_internal
	## [br]
	## @schema generation_failures: Dictionary keyed by generation with typed failure evidence.
	var generation_failures: Dictionary = {}

	## generation 到未确认写请求 ID 的映射。
	## [br]
	## @api framework_internal
	## [br]
	## @schema unknown_write_generations: Dictionary keyed by generation with PackedInt64Array request IDs.
	var unknown_write_generations: Dictionary = {}

	## 超时后仍由当前 profile 保有的底层写请求。
	## [br]
	## @api framework_internal
	## [br]
	## @schema detached_write_operations: Dictionary keyed by request ID with operation, callback, generation, attempt_count, timing, and storage_request_ids.
	var detached_write_operations: Dictionary = {}

	## 是否已经进入 O(1) pending schedule 队列。
	## [br]
	## @api framework_internal
	var pending_schedule_enqueued: bool = false

	## pending schedule 侵入式单链后继。
	## [br]
	## @api framework_internal
	var pending_schedule_next: ProfileState = null

	## 是否已经进入 O(1) active preparation 轮转队列。
	## [br]
	## @api framework_internal
	var active_preparation_enqueued: bool = false

	## active preparation 侵入式单链后继。
	## [br]
	## @api framework_internal
	var active_preparation_next: ProfileState = null

	## 是否正在迭代调度当前 profile。
	## [br]
	## @api framework_internal
	var is_scheduling: bool = false

	## 调度期间是否出现新的调度请求。
	## [br]
	## @api framework_internal
	var schedule_requested: bool = false

	## 已服务一个就绪读取后，是否应先给等待保存一个调度轮次。
	## [br]
	## @api framework_internal
	var save_turn_due: bool = false

	## 当前操作临时上下文。
	## [br]
	## @api framework_internal
	## [br]
	## @schema current_context: Dictionary with caller-defined ephemeral operation data.
	var current_context: Dictionary = {}

	## 当前操作结果元数据或文档元数据。
	## [br]
	## @api framework_internal
	## [br]
	## @schema current_metadata: Dictionary with caller-defined operation metadata.
	var current_metadata: Dictionary = {}

	## 当前 generation 由受管 mutation 固定的 section 候选。
	## [br]
	## @api framework_internal
	## [br]
	## @schema current_section_overrides: Internal Dictionary keyed by section ID with GFSaveSection values.
	var current_section_overrides: Dictionary = {}

	## 最新待保存 generation 的上下文。
	## [br]
	## @api framework_internal
	## [br]
	## @schema latest_save_context: Dictionary with caller-defined ephemeral operation data.
	var latest_save_context: Dictionary = {}

	## 最新待保存 generation 的文档元数据。
	## [br]
	## @api framework_internal
	## [br]
	## @schema latest_save_metadata: Dictionary with caller-defined persisted document metadata.
	var latest_save_metadata: Dictionary = {}

	## 最新待保存 generation 的受管 section 候选。
	## [br]
	## @api framework_internal
	## [br]
	## @schema latest_save_section_overrides: Internal Dictionary keyed by section ID with GFSaveSection values.
	var latest_save_section_overrides: Dictionary = {}

	## 下一次重试的单调毫秒截止时间。
	## [br]
	## @api framework_internal
	var retry_due_msec: int = 0


	# --- 私有变量 ---

	## 是否为同步保留一份已确认文档。
	## [br]
	## @api private
	var _sync_snapshot_enabled: bool = false

	## 已确认的框架 checkpoint。
	## [br]
	## @api private
	var _sync_checkpoint: Dictionary = {}

	## 已确认文档，仅在启用同步时保留。
	## [br]
	## @api private
	var _sync_document: Dictionary = {}

	## 内容代际；checkpoint 专用写入不递增。
	## [br]
	## @api private
	var _sync_content_generation: int = 0

	## 最近确认 checkpoint 的物理代际。
	## [br]
	## @api private
	var _sync_confirmed_generation: int = 0

	## 当前写入所冻结的 checkpoint。
	## [br]
	## @api private
	var _current_sync_checkpoint: Dictionary = {}

	## 当前写入文档的隔离副本。
	## [br]
	## @api private
	var _current_sync_document: Dictionary = {}


## 受管 Profile 的不可伪造进程内 capability。
## [br]
## @api framework_internal
## [br]
## @category internal_helper
## [br]
## @since 11.0.0
class ManagedProfilePermit extends RefCounted:


	# --- 私有变量 ---

	## 托管协调者的弱引用；owner 失效后 permit 不再活跃。
	## [br]
	## @api private
	var _owner: WeakRef = null

	## 创建 permit 时保存的正数序号；失效时清零，有效性检查要求它仍为正值。
	## [br]
	## @api private
	var _serial: int = 0

	## 显式撤销标记；有效性还要求 owner 弱引用仍指向有效对象。
	## [br]
	## @api private
	var _active: bool = false


	# --- 框架内部方法 ---

	## 绑定唯一 owner 与正数 serial，首次配置成功后激活 capability。
	## [br]
	## @api framework_internal
	## [br]
	## @since 11.0.0
	## [br]
	## @param owner: 持有 capability 的事务协调器。
	## [br]
	## @param serial: Utility 分配的正数单调身份。
	## [br]
	## @return 未配置且参数有效时返回 true。
	func configure_for_framework(owner: Object, serial: int) -> bool:
		if (
			_active
			or owner == null
			or serial <= 0
		):
			return false
		_owner = weakref(owner)
		_serial = serial
		_active = true
		return true


	## 查询 capability 是否仍激活且 owner 仍然存活。
	## [br]
	## @api framework_internal
	## [br]
	## @since 11.0.0
	## [br]
	## @return capability 可继续用于受管调用时返回 true。
	func is_active_for_framework() -> bool:
		return (
			_active
			and _serial > 0
			and _owner != null
			and _owner.get_ref() != null
		)


	## 不可逆地失效 capability 并清除 owner 与 serial。
	## [br]
	## @api framework_internal
	## [br]
	## @since 11.0.0
	func invalidate_for_framework() -> void:
		_active = false
		_owner = null
		_serial = 0
