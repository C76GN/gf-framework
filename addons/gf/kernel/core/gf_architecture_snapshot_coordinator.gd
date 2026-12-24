## GFArchitectureSnapshotCoordinator: GFArchitecture 的 Model 与全局快照内部协调器。
##
## 负责 Model 快照收集/恢复、分帧等待和命令历史聚合，让
## GFArchitecture 保持公共门面职责。
## [br]
## @api framework_internal
## [br]
## @category internal_helper
## [br]
## @since 4.4.0
## [br]
## @layer kernel/core
class_name GFArchitectureSnapshotCoordinator
extends RefCounted


# --- 常量 ---

## 用于读取和收窄快照字典字段的 Variant 工具脚本。
## [br]
## @api private
const _GF_VARIANT_ACCESS_SCRIPT = preload("res://addons/gf/kernel/core/gf_variant_access.gd")

## JSON 值与真实共享关系随同一次投影生成。
## [br]
## @api private
const _Projection = _GF_VARIANT_ACCESS_SCRIPT.SnapshotProjection

## 整个请求共享的投影工作量。
## [br]
## @api private
const _Work = _GF_VARIANT_ACCESS_SCRIPT.SnapshotWork

## 按每个 Model 的持久化形态计量。为旧预算下合法的四分量值预留展开空间。
## [br]
## @api private
## [br]
## @schema _MODEL_DEFAULTS: Per-model JSON depth, node, collection and byte limits.
const _MODEL_DEFAULTS: Dictionary = {
	"max_depth": 48,
	"max_nodes": 131_072,
	"max_collection_items": 131_072,
	"max_bytes": 4 * 1024 * 1024,
}

## 全局历史单独计量，容纳默认命令快照及其外层字段。深度还受引擎原生容器比较限制。
## [br]
## @api private
## [br]
## @schema _HISTORY_DEFAULTS: Global history JSON depth, node, collection and byte limits.
const _HISTORY_DEFAULTS: Dictionary = {
	"max_depth": 32,
	"max_nodes": 131_072,
	"max_collection_items": 131_072,
	"max_bytes": 4 * 1024 * 1024,
}

## 当前全局快照格式版本。
## [br]
## @api private
const _SNAPSHOT_FORMAT_VERSION: int = 1

## 捕获或恢复事务已占用时使用的错误文本。
## [br]
## @api private
const _SNAPSHOT_BUSY_ERROR: String = ("A snapshot transaction is already running; concurrent or reentrant capture/restore is not allowed.")


# --- 私有变量 ---

## configure 提供的 Model 注册表字典引用。
## [br]
## @api private
var _models: Dictionary = {}

## 用于解析当前命令历史存储对象的回调。
## [br]
## @api private
var _command_history_store_resolver: Callable = Callable()

## 略过事务固定路径，按当前父链与依赖策略确认释放后可见的服务。
## [br]
## @api private
var _visible_history_resolver: Callable = Callable()

## 只有本架构注册的历史和本级 Model 共享缺省时间线。
## [br]
## @api private
var _local_history_resolver: Callable = Callable()

## 由架构固定本级和继承的历史服务查找路径。
## [br]
## @api private
var _pin_history_path: Callable = Callable()

## 退出恢复时解除本次固定。
## [br]
## @api private
var _unpin_history_path: Callable = Callable()

## 独占恢复凭证只由当前快照事务持有。
## [br]
## @api private
var _history_restore: Dictionary = {}

## configure 提供的每帧 Model 数量默认值。
## [br]
## @api private
var _default_models_per_frame: int = 8

## 同步、异步、保存、读回及回滚共用每个 Model 的投影预算。
## [br]
## @api private
## [br]
## @schema _model_limits: Validated per-model JSON limits.
var _model_limits: Dictionary = _MODEL_DEFAULTS

## 独立于调用方的配置，不允许在事务中途更换。
## [br]
## @api private
## [br]
## @schema _history_limits: Validated global history JSON limits.
var _history_limits: Dictionary = _HISTORY_DEFAULTS

## 分配给快照捕获/恢复事务的最近 generation。
## [br]
## @api private
var _snapshot_transaction_generation: int = 0

## 当前占用快照事务的 generation；0 表示没有活动事务。
## [br]
## @api private
var _active_snapshot_transaction_generation: int = 0

## 所有参与者共享一次提交通知，失败时整批丢弃。
## [br]
## @api private
var _pending_model_notifications: Array[Callable] = []

## 持有已进入应用阶段的真实对象，避免注册位变化后无法解除信号屏蔽。
## [br]
## @api private
var _applying_models: Array[GFModel] = []


# --- 框架内部方法 ---

## 绑定 Model 注册表和命令历史解析入口。
## [br]
## @api framework_internal
## [br]
## @since 4.4.0
## [br]
## @param model_registry: 当前架构的 Model 注册表实例字典。
## [br]
## @schema model_registry: Dictionary keyed by Script, storing GFModel instances.
## [br]
## @param command_history_store_resolver: 返回命令历史 Utility 的 Callable。
## [br]
## @param default_models_per_frame: 分帧快照默认每帧处理的 Model 数量。
## [br]
## @param pin_history_path: 在首次读历史前固定解析路径，返回解除固定的回调。
## [br]
## @param visible_history_resolver: 不使用事务固定路径的历史服务解析入口。
## [br]
## @param local_history_resolver: 只解析本架构注册的历史。父级服务不随本级 Model 隐式切换。
## [br]
## @return: 当前快照协调器实例。
func configure(
	model_registry: Dictionary,
	command_history_store_resolver: Callable,
	default_models_per_frame: int,
	pin_history_path: Callable = Callable(),
	visible_history_resolver: Callable = Callable(),
	local_history_resolver: Callable = Callable()
) -> GFArchitectureSnapshotCoordinator:
	_models = model_registry
	_command_history_store_resolver = command_history_store_resolver
	_pin_history_path = pin_history_path
	_visible_history_resolver = visible_history_resolver if visible_history_resolver.is_valid() else command_history_store_resolver
	_local_history_resolver = local_history_resolver if local_history_resolver.is_valid() else command_history_store_resolver
	_default_models_per_frame = maxi(default_models_per_frame, 0)
	return self


## 在事务之外一次性替换每个 Model 的持久化预算。上限为原生比较保留两层安全余量。
## [br]
## @api framework_internal
## [br]
## @param limits: 本次预算设置。
## [br]
## @schema limits: Optional positive max_depth (up to 48), max_nodes, max_collection_items and max_bytes.
## [br]
## @return 是否采用新配置。
func configure_model_snapshot_limits(limits: Dictionary) -> bool:
	var candidate: Dictionary = _snapshot_limits(limits, _MODEL_DEFAULTS)
	if candidate.is_empty():
		return false
	_model_limits = candidate
	return true


## 在事务之外一次性替换历史持久化预算。上限为原生比较保留两层安全余量。
## [br]
## @api framework_internal
## [br]
## @param limits: 本次预算设置。
## [br]
## @schema limits: Optional positive max_depth (up to 48), max_nodes, max_collection_items and max_bytes.
## [br]
## @return 是否采用新配置。
func configure_global_history_limits(limits: Dictionary) -> bool:
	var candidate: Dictionary = _snapshot_limits(limits, _HISTORY_DEFAULTS)
	if candidate.is_empty():
		return false
	_history_limits = candidate
	return true


## 收集所有已注册 Model 的状态快照。
## [br]
## @api framework_internal
## [br]
## @since 4.4.0
## [br]
## @return: 显式捕获 Result；成功时包含 snapshot，失败时不包含 snapshot；
## snapshot 事务忙时额外包含 phase=&"busy"。
## [br]
## @schema return: Dictionary with ok: bool, optional snapshot: Dictionary keyed by stable model save key, error: String, and optional phase: StringName for busy transaction failures.
func get_all_models_state() -> Dictionary:
	var snapshot_generation: int = _begin_snapshot_transaction()
	if snapshot_generation == 0:
		return _make_capture_busy_failure()
	var capture_result: Dictionary = _capture_all_models_state()
	return _finish_capture_transaction(snapshot_generation, capture_result)


## 分帧收集所有已注册 Model 的状态快照。
## [br]
## @api framework_internal
## [br]
## @since 4.4.0
## [br]
## 默认仅接收 get_snapshot_source() 提供的有界视图。普通 to_dict() 需显式设置 allow_blocking_model_capture 为 true。
## 单个 Model 的投影和身份查找可暂停。模型预算跨所有模型和重试累计，超限失败且不交付存档。
## [br]
## @param options: max_models_per_frame 控制 Model 之间的让帧，单个 Model 内仍按步数和时间推进。
## [br]
## @schema options: Optional model_steps_per_frame: positive int (32768), model_frame_usec: positive int (4000), max_model_work: positive int (33554432), allow_blocking_model_capture: bool, include_model_metrics: bool, max_models_per_frame: int.
## [br]
## 若注册表身份或稳定键在等待期间变化，捕获会显式失败。
## [br]
## @return: 显式捕获 Result；成功时包含 snapshot，失败时不包含 snapshot；
## snapshot 事务忙时额外包含 phase=&"busy"。
## [br]
## @schema return: Dictionary with ok: bool, optional snapshot: Dictionary keyed by stable model save key, error: String, and optional phase: StringName for busy transaction failures. Optional model_metrics includes steps and identity_comparisons. Model failure phases include model_source_required, source_changed and work_limit_exceeded.
func get_all_models_state_async(options: Dictionary = {}) -> Dictionary:
	var snapshot_generation: int = _begin_snapshot_transaction()
	if snapshot_generation == 0:
		return _make_capture_busy_failure()
	var schedule: Dictionary = _model_schedule(options)
	var capture_result: Dictionary = schedule
	if schedule.get("ok", false):
		capture_result = await _capture_all_models_state_async(schedule)
	return _finish_capture_transaction(
		snapshot_generation,
		_with_model_metrics(capture_result, schedule)
	)


## 从状态字典恢复所有已注册 Model 的数据。
## [br]
## @api framework_internal
## [br]
## @since 4.4.0
## [br]
## @param data: 捕获成功 Result 中的 Model snapshot 字典，不含 Result 外壳。
## [br]
## @schema data: Dictionary keyed by stable model save key, storing serialized model data.
## [br]
## @param options: 无历史字段且数据改变时默认拒绝覆盖本级非空历史。显式 start_new_timeline=true 使本级双栈与 Model 一起切换。
## [br]
## @schema options: Optional start_new_timeline: bool. A supplied command_history always uses its own restore protocol.
## [br]
## @return 原子恢复 Result。
## [br]
## @schema return: Dictionary with ok: bool, phase: StringName, rolled_back: bool, and error: String.
func restore_all_models_state(data: Dictionary, options: Dictionary = {}) -> Dictionary:
	var restore_generation: int = _begin_snapshot_transaction()
	if restore_generation == 0:
		return _make_restore_busy_failure()
	var plan_result: Dictionary = _prepare_restore(
		data,
		false,
		options
	)
	if not _GF_VARIANT_ACCESS_SCRIPT.get_option_bool(
		plan_result,
		"ok",
		false
	):
		return _finish_restore_transaction(restore_generation, plan_result)
	var entries: Array = plan_result["entries"]
	var restore_result: Dictionary = _apply_model_restore_plan(entries)
	return _finish_restore_transaction(
		restore_generation,
		_complete_restore(
			plan_result,
			Callable(),
			restore_result
		),
		entries
	)


## 分帧恢复所有已注册 Model 的数据。
## [br]
## @api framework_internal
## [br]
## @since 4.4.0
## [br]
## @param data: 捕获成功 Result 中的 Model snapshot 字典，不含 Result 外壳。
## [br]
## @schema data: Dictionary keyed by stable model save key, storing serialized model data.
## [br]
## @param options: max_models_per_frame 小于等于 0 时不主动让帧。无历史字段时可显式设置 start_new_timeline=true，随 Model 一起切换本级历史。
## [br]
## @schema options: Optional max_models_per_frame: int, start_new_timeline: bool. A supplied command_history always uses its own restore protocol.
## [br]
## @return 原子恢复 Result。
## [br]
## @schema return: Dictionary with ok: bool, phase: StringName, rolled_back: bool, and error: String.
func restore_all_models_state_async(data: Dictionary, options: Dictionary = {}) -> Dictionary:
	var restore_generation: int = _begin_snapshot_transaction()
	if restore_generation == 0:
		return _make_restore_busy_failure()
	var plan_result: Dictionary = _prepare_restore(
		data,
		false,
		options
	)
	if not _GF_VARIANT_ACCESS_SCRIPT.get_option_bool(
		plan_result,
		"ok",
		false
	):
		return _finish_restore_transaction(restore_generation, plan_result)
	var entries: Array = plan_result["entries"]
	var restore_result: Dictionary = await _apply_model_restore_plan_async(entries, options)
	return _finish_restore_transaction(
		restore_generation,
		_complete_restore(
			plan_result,
			Callable(),
			restore_result
		),
		entries
	)


## 获取包含 Model 状态和可选命令历史的全局快照。
## [br]
## @api framework_internal
## [br]
## @since 4.4.0
## [br]
## @return: 显式捕获 Result；成功时包含 snapshot，失败时不包含 snapshot；
## snapshot 事务忙时额外包含 phase=&"busy"。
## [br]
## @schema return: Dictionary with ok: bool, optional snapshot: Dictionary with format_version, models, and optional command_history fields, error: String, and optional phase: StringName including busy, validate or source_changed.
func get_global_snapshot() -> Dictionary:
	var snapshot_generation: int = _begin_snapshot_transaction()
	if snapshot_generation == 0:
		return _make_capture_busy_failure()
	var state: Dictionary = _read_global_history_state(_get_command_history_store())
	var result: Dictionary = state
	if state.get("ok", false):
		var store: Object = state["store"]
		var frozen: Dictionary = _freeze_global_snapshot(store)
		result = _deliver_global_capture(
			state,
			_assemble_global_snapshot(frozen, frozen)
		)
	return _finish_capture_transaction(snapshot_generation, result)


## 分帧获取包含 Model 状态和可选命令历史的全局快照。
## [br]
## @api framework_internal
## [br]
## @since 4.4.0
## [br]
## 默认仅接收 get_snapshot_source() 提供的有界视图。普通 to_dict() 需显式设置 allow_blocking_model_capture 为 true。
## 单个 Model 的投影和身份查找可暂停。模型预算跨所有模型和重试累计，超限失败且不交付存档。
## [br]
## @param options: 默认按 max_models_per_frame 物化。显式提供正整数 history_steps_per_frame 时采用分帧捕获并复核版本，capture_retries 指定来源变化后的重试次数，默认零。历史忙时默认拒绝。history_wait 可显式指定最大等待帧数及可选取消视图。
## [br]
## @schema options: Optional model_steps_per_frame: positive int (32768), model_frame_usec: positive int (4000), max_model_work: positive int (33554432), allow_blocking_model_capture: bool, include_model_metrics: bool, max_models_per_frame: int, history_steps_per_frame: positive int, capture_retries: nonnegative int, history_wait: Dictionary with max_frames: positive int and optional cancel_token: GFCancellationView.
## [br]
## [br]
## @return: 显式捕获 Result；成功时包含 snapshot，失败时不包含 snapshot；
## snapshot 事务忙时额外包含 phase=&"busy"。
## [br]
## @schema return: Dictionary with ok: bool, optional snapshot: Dictionary with format_version, models, and optional command_history fields, error: String, and optional phase: StringName including busy, validate, source_changed, timeout or cancelled. Optional model_metrics includes steps and identity_comparisons. Model failure phases include model_source_required, source_changed and work_limit_exceeded.
func get_global_snapshot_async(options: Dictionary = {}) -> Dictionary:
	if _active_snapshot_transaction_generation != 0:
		return _make_capture_busy_failure()
	var schedule: Dictionary = _global_capture_schedule(options)
	if not schedule.get("ok", false):
		return schedule
	var remaining: int = schedule["max_frames"]
	var retries: int = schedule["retries"]
	var tree: SceneTree = schedule["tree"]
	var token: GFCancellationView = schedule["token"]
	var generation: int = _begin_snapshot_transaction()
	var waiting_for: Object = null
	while generation != 0:
		if token != null and token.is_cancel_requested():
			return _finish_capture_transaction(
				generation,
				_make_capture_failure("Cancelled while waiting for stable command history.", &"cancelled")
			)
		var store: Object = _get_command_history_store()
		if waiting_for != null and not is_same(waiting_for, store):
			return _finish_capture_transaction(
				generation,
				_make_capture_failure("The command history service changed while waiting.", &"source_changed")
			)
		var work: _Work = schedule["work"]
		if work != null:
			work.reset_frame()
		var attempt: Dictionary = await _try_global_capture(schedule, store)
		if attempt.get("phase") == &"source_changed" and retries > 0:
			# 重试仍属于同一个捕获事务，每次都重新读取 Model 和历史。
			retries -= 1
			await tree.process_frame
			continue
		var result: Dictionary = _finish_capture_transaction(
			generation,
			_with_model_metrics(attempt, schedule)
		)
		if result.get("phase") != &"busy" or schedule["max_frames"] == 0:
			return result
		if remaining == 0:
			return _make_capture_failure("Timed out waiting for stable command history.", &"timeout")
		# 等历史操作完成时释放快照锁，继续前重新检查服务身份。
		waiting_for = store
		remaining -= 1
		await tree.process_frame
		generation = _begin_snapshot_transaction()
	return _make_capture_busy_failure()


## 从全局快照中恢复 Model 状态和可选命令历史。
## [br]
## @api framework_internal
## [br]
## @since 4.4.0
## [br]
## @param data: 捕获成功 Result 中的全局 snapshot 字典，不含 Result 外壳。
## [br]
## @schema data: Inner Dictionary with current format_version, models, and optional command_history fields.
## [br]
## @param command_builder: 用于反序列化具体 Command 实例的 Callable。
## [br]
## @param options: 无历史字段且数据改变时默认拒绝覆盖本级非空历史。显式 start_new_timeline=true 使本级双栈与 Model 一起切换。
## [br]
## @schema options: Optional start_new_timeline: bool. A supplied command_history always uses its own restore protocol.
## [br]
## @return 原子恢复 Result。
## [br]
## @schema return: Dictionary with ok: bool, phase: StringName, rolled_back: bool, and error: String.
func restore_global_snapshot(
	data: Dictionary,
	command_builder: Callable = Callable(),
	options: Dictionary = {}
) -> Dictionary:
	var restore_generation: int = _begin_snapshot_transaction()
	if restore_generation == 0:
		return _make_restore_busy_failure()
	var plan: Dictionary = _prepare_restore(
		data,
		true,
		options,
		command_builder
	)
	if not plan.get("ok", false):
		return _finish_restore_transaction(restore_generation, plan)
	var model_entries: Array = plan["entries"]
	var models_result: Dictionary = _apply_model_restore_plan(model_entries)
	var result: Dictionary = _complete_restore(
		plan,
		command_builder,
		models_result
	)
	return _finish_restore_transaction(
		restore_generation,
		result,
		model_entries
	)


## 分帧恢复全局快照中的 Model 状态和可选命令历史。
## [br]
## @api framework_internal
## [br]
## @since 4.4.0
## [br]
## @param data: 捕获成功 Result 中的全局 snapshot 字典，不含 Result 外壳。
## [br]
## @schema data: Inner Dictionary with current format_version, models, and optional command_history fields.
## [br]
## @param command_builder: 用于反序列化具体 Command 实例的 Callable。
## [br]
## @param options: max_models_per_frame 小于等于 0 时不主动让帧。无历史字段时可显式设置 start_new_timeline=true，随 Model 一起切换本级历史。
## [br]
## @schema options: Optional max_models_per_frame: int, start_new_timeline: bool. A supplied command_history always uses its own restore protocol.
## [br]
## @return 原子恢复 Result。
## [br]
## @schema return: Dictionary with ok: bool, phase: StringName, rolled_back: bool, and error: String.
func restore_global_snapshot_async(
	data: Dictionary,
	command_builder: Callable = Callable(),
	options: Dictionary = {}
) -> Dictionary:
	var restore_generation: int = _begin_snapshot_transaction()
	if restore_generation == 0:
		return _make_restore_busy_failure()
	var plan: Dictionary = _prepare_restore(
		data,
		true,
		options,
		command_builder
	)
	if not plan.get("ok", false):
		return _finish_restore_transaction(restore_generation, plan)
	var model_entries: Array = plan["entries"]
	var models_result: Dictionary = await _apply_model_restore_plan_async(model_entries, options)
	var result: Dictionary = _complete_restore(
		plan,
		command_builder,
		models_result
	)
	return _finish_restore_transaction(
		restore_generation,
		result,
		model_entries
	)


# --- 私有/辅助方法 ---

## 两类预算的配置规则一致，失败时不修改任何已生效的限制。
## [br]
## @api private
func _snapshot_limits(limits: Dictionary, defaults: Dictionary) -> Dictionary:
	if _active_snapshot_transaction_generation != 0:
		return {}
	var candidate: Dictionary = defaults.duplicate()
	for key: Variant in limits:
		if not key is String and not key is StringName:
			return {}
		if (
			not candidate.has(key)
			or not limits[key] is int
			or limits[key] <= 0
		):
			return {}
		candidate[key] = limits[key]
	if candidate["max_depth"] > 48:
		return {}
	return candidate


## 只接受完整的持久化投影。转换失败的标记永远不作为成功的 Model 数据返回。
## [br]
## @api private
func _project_model(model: GFModel, data: Dictionary) -> _Projection:
	return _GF_VARIANT_ACCESS_SCRIPT.project_snapshot(
		data,
		_model_limits,
		not model.uses_snapshot_value_tree()
	)


## 冻结当前 Model 集合及 JSON 状态，反序复核身份和状态稳定后返回快照；任一目标变化均返回失败报告。
## [br]
## @api private
func _capture_all_models_state() -> Dictionary:
	var frozen_capture: Dictionary = _freeze_model_capture()
	if not _GF_VARIANT_ACCESS_SCRIPT.get_option_bool(
		frozen_capture,
		"ok",
		false
	):
		return _make_capture_failure(
			_GF_VARIANT_ACCESS_SCRIPT.get_option_string(
				frozen_capture,
				"error",
				"Model snapshot capture failed."
			)
		)
	var stability_result: Dictionary = _verify_frozen_model_capture_stability(frozen_capture)
	if not _GF_VARIANT_ACCESS_SCRIPT.get_option_bool(
		stability_result,
		"ok",
		false
	):
		return stability_result
	var snapshot: Dictionary = frozen_capture["snapshot"]
	return _make_capture_success(snapshot)


## 先取得稳定视图或显式隔离的副本，跨帧阶段验证目标和版本。
## [br]
## @api private
func _capture_all_models_state_async(options: Dictionary) -> Dictionary:
	var frozen_capture: Dictionary = _begin_model_capture(options)
	if not frozen_capture.get("ok", false):
		return frozen_capture
	var stable: Dictionary = _verify_frozen_model_capture_stability(frozen_capture)
	if not stable.get("ok", false):
		return stable
	return await _materialize_frozen_model_capture(frozen_capture, options)


## 所有全局保存共用同一准入条件。独立历史序列化的成功回执不能证明 Model 已经提交。
## [br]
## @api private
func _read_global_history_state(store: Object, reserved: bool = false) -> Dictionary:
	if store == null:
		return {
			"ok": true,
			"store": null,
			"revision": 0,
		}
	var read_state: Callable = Callable(store, "get_global_history_state")
	if not _accepts_history_call(read_state, []):
		return _make_capture_failure("Global snapshots require get_global_history_state().", &"validate")
	var receipt: Dictionary = _GF_VARIANT_ACCESS_SCRIPT.as_dictionary(_invoke_history(read_state, []))
	if not _is_command_history_store_current(store):
		return _make_capture_failure("The command history service changed.", &"source_changed")
	var busy: Variant = receipt.get("busy")
	var revision: Variant = receipt.get("revision")
	if (
		not busy is bool
		or not revision is int
		or revision < 0
	):
		return _make_capture_failure("Invalid global history state.", &"validate")
	if not busy and reserved:
		return _make_capture_failure("The history service did not reserve the writer.", &"validate")
	if busy and not reserved:
		return _make_capture_failure("The command history has an unfinished operation or notification.", &"busy")
	return {
		"ok": true,
		"store": store,
		"revision": revision,
	}


## 最后一个业务回调和所有让帧结束后再检查。即使值相同，跨过一次历史事务也须放弃结果。
## [br]
## @api private
func _deliver_global_capture(initial: Dictionary, result: Dictionary) -> Dictionary:
	if not result.get("ok", false):
		return result
	var final_state: Dictionary = _read_global_history_state(_get_command_history_store())
	if not final_state.get("ok", false):
		return final_state
	if not is_same(
		initial["store"],
		final_state["store"]
	) or initial["revision"] != final_state["revision"]:
		return _make_capture_failure("History changed during global capture.", &"source_changed")
	return result


## 同步及默认异步共用冻结和反序复核，先确定历史版本才读取首个 Model。
## [br]
## @api private
func _freeze_global_snapshot(store: Object, schedule: Dictionary = {}) -> Dictionary:
	var frozen: Dictionary = _begin_model_capture(schedule)
	if not frozen.get("ok", false):
		return frozen
	var history: _Projection = null
	if store != null:
		var captured: Dictionary = _capture_history_state(store)
		if not captured.get("ok", false):
			return captured
		history = captured["projection"]
		frozen["history"] = history.value
	var stable: Dictionary = _verify_global_capture_stability(
		frozen,
		store,
		history,
		store != null
	)
	return frozen if stable.get("ok", false) else stable


## 只组装成功冻结和物化的内容，事务内部条目不会进入存档。
## [br]
## @api private
func _assemble_global_snapshot(frozen: Dictionary, models: Dictionary) -> Dictionary:
	if not models.get("ok", false):
		return models
	var snapshot: Dictionary = { "format_version": _SNAPSHOT_FORMAT_VERSION, "models": models["snapshot"] }
	if frozen.has("history"):
		snapshot["command_history"] = frozen["history"]
	return _make_capture_success(snapshot)


## 只有显式选择阻塞时才允许普通序列化器。两种策略互斥，避免忽略预算。
## [br]
## @api private
func _model_schedule(options: Dictionary) -> Dictionary:
	var blocking: Variant = options.get("allow_blocking_model_capture", false)
	var metrics: Variant = options.get("include_model_metrics", false)
	if not blocking is bool or not metrics is bool:
		return _make_capture_failure("Expected boolean Model capture options.", &"validate")
	var limits: Dictionary[String, int] = {
		"model_steps_per_frame": 32768,
		"model_frame_usec": 4000,
		"max_model_work": 33554432,
	}
	for key: String in limits:
		if options.has(key):
			var value: Variant = options[key]
			if (
				blocking
				or not value is int
				or value <= 0
			):
				return _make_capture_failure(
					"Expected a positive " + key + " for budgeted Model capture.",
					&"validate"
				)
			limits[key] = value
	var work: _Work
	if not blocking:
		var tree: SceneTree = _get_scene_tree_or_null()
		if tree == null:
			return _make_capture_failure("Budgeted Model capture requires a SceneTree.", &"validate")
		work = _Work.new(
			tree.process_frame,
			limits["model_steps_per_frame"],
			limits["max_model_work"],
			limits["model_frame_usec"]
		)
	return {
		"ok": true,
		"work": work,
		"metrics": metrics,
		"max_models_per_frame": _get_snapshot_models_per_frame(options),
	}


## 计数只在调用方请求时附加到结果，永远不进入存档。
## [br]
## @api private
func _with_model_metrics(result: Dictionary, schedule: Dictionary) -> Dictionary:
	var work: _Work = schedule.get("work")
	if work != null and schedule.get("metrics", false):
		result["model_metrics"] = { "steps": work.spent, "identity_comparisons": work.comparisons }
	return result


## 锁定本次调用的调度参数。等待额度跨全部尝试共用，显式分帧的重试次数单独计量。
## [br]
## @api private
func _global_capture_schedule(options: Dictionary) -> Dictionary:
	var steps: Variant = options.get("history_steps_per_frame", 0)
	var retries: Variant = options.get("capture_retries", 0)
	if options.has("history_steps_per_frame") or options.has("capture_retries"):
		if (
			not steps is int
			or steps <= 0
			or not retries is int
			or retries < 0
		):
			return _make_capture_failure("Expected positive history_steps_per_frame and nonnegative capture_retries.", &"validate")
	var frames: int = 0
	var token: GFCancellationView = null
	if options.has("history_wait"):
		var policy: Dictionary = _GF_VARIANT_ACCESS_SCRIPT.as_dictionary(options["history_wait"])
		var limit: Variant = policy.get("max_frames")
		var cancel: Variant = policy.get("cancel_token")
		var invalid_token: bool = cancel != null and not cancel is GFCancellationView
		if (
			not limit is int
			or limit <= 0
			or invalid_token
		):
			return _make_capture_failure("history_wait requires positive max_frames and an optional cancellation view.", &"validate")
		frames = limit
		token = cancel
	var tree: SceneTree = _get_scene_tree_or_null()
	var needs_tree: bool = steps > 0 or frames > 0
	if tree == null and needs_tree:
		return _make_capture_failure("Waiting or versioned capture requires a SceneTree.", &"validate")
	var schedule: Dictionary = _model_schedule(options)
	if schedule.get("ok", false):
		schedule.merge(
			{
				"steps": steps,
				"retries": retries,
				"max_frames": frames,
				"token": token,
				"tree": tree,
			}
		)
	return schedule


## 每轮捕获先验证历史可读，最后再次核实同一服务仍空闲且版本不变。
## [br]
## @api private
func _try_global_capture(schedule: Dictionary, store: Object) -> Dictionary:
	var state: Dictionary = _read_global_history_state(store)
	if not state.get("ok", false):
		return state
	var steps: int = schedule["steps"]
	var result: Dictionary
	if steps > 0:
		result = await _capture_versioned_attempt(store, schedule)
	else:
		var frozen: Dictionary = _freeze_global_snapshot(store, schedule)
		if not frozen.get("ok", false):
			return frozen
		var models: Dictionary = await _materialize_frozen_model_capture(frozen, schedule)
		result = _assemble_global_snapshot(frozen, models)
	return _deliver_global_capture(state, result)


## 拍下历史版本后分批冻结 Model。所有等待结束后同步复核目标、Model 值和命令版本。
## [br]
## @api private
func _capture_versioned_attempt(store: Object, schedule: Dictionary) -> Dictionary:
	var tree: SceneTree = schedule["tree"]
	var steps: int = schedule["steps"]
	var has_history: bool = store != null
	var step: Callable
	var matches: Callable
	if has_history:
		var begin: Callable = Callable(store, "begin_global_history_capture")
		if not _accepts_history_call(begin, []):
			return _make_capture_failure("The history service does not support versioned capture.", &"validate")
		var session: Dictionary = _GF_VARIANT_ACCESS_SCRIPT.as_dictionary(_invoke_history(begin, []))
		var advance: Variant = session.get("step")
		var verify: Variant = session.get("matches")
		if not advance is Callable or not verify is Callable:
			return _make_capture_failure("Could not begin versioned history capture.")
		step = advance
		matches = verify
		if not _accepts_history_call(
			step,
			[TYPE_INT]
		) or not _accepts_history_call(matches, []):
			return _make_capture_failure("Invalid versioned history capture callbacks.", &"validate")

	var frozen: Dictionary = _begin_model_capture(schedule)
	if not frozen.get("ok", false):
		return frozen
	var models: Dictionary = await _materialize_frozen_model_capture(frozen, schedule)
	if not models.get("ok", false):
		return models
	var snapshot: Dictionary = { "format_version": _SNAPSHOT_FORMAT_VERSION, "models": models["snapshot"] }
	if has_history:
		var captured: Dictionary = await _capture_history_steps(
			store,
			step,
			steps,
			tree
		)
		if not captured.get("ok", false):
			return captured
		snapshot["command_history"] = captured["snapshot"]
	var stable: Dictionary = _verify_frozen_model_capture_stability(frozen)
	if not stable.get("ok", false):
		return _make_capture_failure(
			_GF_VARIANT_ACCESS_SCRIPT.get_option_string(stable, "error"),
			&"source_changed"
		)
	if has_history:
		if not _is_command_history_store_current(store):
			return _make_capture_failure("The command history service changed.", &"source_changed")
		var same: Variant = _invoke_history(matches, [])
		if not same is bool:
			return _make_capture_failure("Invalid history version check result.")
		if not same or not _is_command_history_store_current(store):
			return _make_capture_failure("The history version changed during capture.", &"source_changed")
	elif _get_command_history_store() != null:
		return _make_capture_failure("A history service was installed during capture.", &"source_changed")
	return _make_capture_success(snapshot)


## 复制和持久化投影使用不同帧。服务不支持推进或返回非法回执时不退回阻塞路径。
## [br]
## @api private
func _capture_history_steps(
	store: Object,
	step: Callable,
	steps: int,
	tree: SceneTree
) -> Dictionary:
	while _is_command_history_store_current(store):
		var receipt: Variant = _invoke_history(
			step,
			[steps]
		)
		var report: Dictionary = _GF_VARIANT_ACCESS_SCRIPT.as_dictionary(receipt)
		if _history_result_ok(report):
			var raw: Variant = report.get("data")
			if not raw is Dictionary:
				return _make_capture_failure("Invalid history data from versioned capture.")
			var data: Dictionary = raw
			await tree.process_frame
			if not _is_command_history_store_current(store):
				break
			var projected: Variant = await _GF_VARIANT_ACCESS_SCRIPT.to_snapshot_json_async(
				data,
				_history_limits,
				steps,
				tree.process_frame
			)
			if not projected is Dictionary:
				return _make_capture_failure("Command history projection failed: %s." % projected)
			var result: Dictionary = projected
			return _make_capture_success(result)
		var reason: String = _GF_VARIANT_ACCESS_SCRIPT.get_option_string(report, "error_kind")
		if reason == "source_changed":
			break
		if not is_same(
			report.get("ok"),
			false
		) or reason != "pending":
			return _make_capture_failure("History capture failed: " + _history_failure_detail(report))
		await tree.process_frame
	return _make_capture_failure("History changed during capture.", &"source_changed")


## 创建包含 ok=true、snapshot 和空 error 的捕获结果字典。
## [br]
## @api private
func _make_capture_success(snapshot: Dictionary) -> Dictionary:
	return {
		"ok": true,
		"snapshot": snapshot,
		"error": "",
	}


## 创建捕获失败字典；error 为空时写入默认失败文本，可选加入 phase。
## [br]
## @api private
func _make_capture_failure(error: String, phase: StringName = &"") -> Dictionary:
	var failure_error: String = error
	if failure_error.is_empty():
		failure_error = "Snapshot capture failed."
	var result: Dictionary = { "ok": false, "error": failure_error, }
	if phase != &"":
		result["phase"] = phase
	return result


## 创建 phase 为 commit 且 rolled_back=false 的恢复成功结果。
## [br]
## @api private
func _make_restore_success() -> Dictionary:
	return {
		"ok": true,
		"phase": &"commit",
		"rolled_back": false,
		"error": "",
	}


## 创建恢复失败字典；error 为空时写入默认失败文本。
## [br]
## @api private
func _make_restore_failure(
	phase: StringName,
	error: String,
	rolled_back: bool = false
) -> Dictionary:
	var failure_error: String = error
	if failure_error.is_empty():
		failure_error = "Snapshot restore failed."
	return {
		"ok": false,
		"phase": phase,
		"rolled_back": rolled_back,
		"error": failure_error,
	}


## 创建 phase 为 busy 的恢复失败结果。
## [br]
## @api private
func _make_restore_busy_failure() -> Dictionary:
	return _make_restore_failure(&"busy", _SNAPSHOT_BUSY_ERROR)


## 创建包含 busy phase 的捕获失败结果。
## [br]
## @api private
func _make_capture_busy_failure() -> Dictionary:
	return _make_capture_failure(_SNAPSHOT_BUSY_ERROR, &"busy")


## 没有活动事务时递增并登记 generation；已占用时返回 0。
## [br]
## @api private
func _begin_snapshot_transaction() -> int:
	if _active_snapshot_transaction_generation != 0:
		return 0
	_snapshot_transaction_generation += 1
	_active_snapshot_transaction_generation = _snapshot_transaction_generation
	return _active_snapshot_transaction_generation


## generation 仍为当前活动事务时清空占用并返回结果，否则返回 commit 失败。
## [br]
## @api private
func _finish_capture_transaction(snapshot_generation: int, result: Dictionary) -> Dictionary:
	if (snapshot_generation <= 0 or _active_snapshot_transaction_generation != snapshot_generation):
		return _make_capture_failure("The snapshot capture transaction generation became invalid before completion.", &"commit")
	_active_snapshot_transaction_generation = 0
	return result if result.has("ok") else _make_capture_failure("Snapshot capture interrupted.")


## 独立和全局恢复在首次读取 Model 前独占历史，即使目标只包含 Model。
## [br]
## @api private
func _prepare_restore(
	data: Dictionary,
	global: bool,
	options: Dictionary,
	builder: Callable = Callable()
) -> Dictionary:
	var start_new: Variant = options.get("start_new_timeline", false)
	if not start_new is bool:
		return _make_restore_failure(&"validate", "start_new_timeline must be a boolean.")
	if _pin_history_path.is_valid():
		_unpin_history_path = _pin_history_path.call()
		if not _unpin_history_path.is_valid():
			return _make_restore_busy_failure()
	var store: Object = _get_command_history_store()
	if store != null:
		var state: Dictionary = _read_global_history_state(store)
		if not state["ok"]:
			return _make_restore_failure(
				_GF_VARIANT_ACCESS_SCRIPT.get_option_string_name(state, "phase"),
				_GF_VARIANT_ACCESS_SCRIPT.get_option_string(state, "error")
			)
		var begin: Callable = Callable(store, "begin_global_history_restore")
		if not _accepts_history_call(begin, []):
			return _make_restore_failure(&"validate", "Restoring models requires begin_global_history_restore().")
		_history_restore = _GF_VARIANT_ACCESS_SCRIPT.as_dictionary(_invoke_history(begin, [])).duplicate()
		if not _accepts_writer_call(
			"release",
			[TYPE_STRING_NAME]
		):
			_history_restore = {}
			return _make_restore_failure(&"validate", "The history writer requires release(phase).")
		if not _accepts_writer_call("commit", []):
			return _make_restore_failure(&"validate", "The history writer requires commit().")
		state = _read_global_history_state(store, true)
		if not state["ok"]:
			return _make_restore_failure(
				_GF_VARIANT_ACCESS_SCRIPT.get_option_string_name(state, "phase"),
				_GF_VARIANT_ACCESS_SCRIPT.get_option_string(state, "error")
			)
		if _history_restore.has("entries_match") and not _accepts_writer_call(
			"entries_match",
			[TYPE_DICTIONARY, TYPE_DICTIONARY]
		):
			return _make_restore_failure(&"validate", "Invalid history entry comparison callback.")
	var plan: Dictionary = _prepare_global_restore(data, builder) if global else _build_model_restore_plan(data)
	if (
		not plan["ok"]
		or plan.has("history_store")
		or store == null
	):
		return plan
	if not is_same(
		_local_history_resolver.call(),
		store
	):
		return plan
	return _prepare_timeline(
		plan,
		store,
		is_same(start_new, true)
	)


## 对私有恢复凭证使用与历史服务相同的签名检查。
## [br]
## @api private
func _restore_action(key: String) -> Callable:
	var value: Variant = _history_restore.get(key)
	return value if value is Callable else Callable()


## generation 仍为当前活动事务时清空占用并返回结果，否则返回 commit 失败。
## [br]
## @api private
func _finish_restore_transaction(
	restore_generation: int,
	result: Dictionary,
	entries: Array = []
) -> Dictionary:
	if (restore_generation <= 0 or _active_snapshot_transaction_generation != restore_generation):
		return _make_restore_failure(&"commit", "The snapshot restore transaction generation became invalid before completion.")
	var released: bool = true
	if not _history_restore.is_empty():
		released = is_same(
			_invoke_history(
				_restore_action("release"),
				[_GF_VARIANT_ACCESS_SCRIPT.get_option_string_name(result, "phase")]
			),
			true
		)
		_history_restore = {}
	if _unpin_history_path.is_valid():
		_unpin_history_path.call()
		_unpin_history_path = Callable()
	var notifications: Array[Callable] = _pending_model_notifications
	var models: Array[GFModel] = _applying_models
	_pending_model_notifications = []
	_applying_models = []
	for model: GFModel in models:
		model.end_snapshot_apply_for_framework()
	if released and result.get("ok", false):
		for publish: Callable in notifications:
			if publish.is_valid():
				publish.call()
		for model: GFModel in models:
			model.publish_snapshot_for_framework()
	_active_snapshot_transaction_generation = 0
	if not released:
		return _make_restore_failure(&"commit", "Could not release the command history writer.")
	for entry: Dictionary in entries:
		if entry.get("rollback_failed", false):
			result["error"] = (
				"%s Rollback incomplete for Model: %s."
				% [result.get("error", ""), entry["key"]]
			)
	return result if result.has("ok") else _make_restore_failure(&"validate", "Snapshot restore interrupted.")


## 同一帧取得所有有界视图。未迁移的 Model 在调用 to_dict 之前即失败。
## [br]
## @api private
func _begin_model_capture(schedule: Dictionary) -> Dictionary:
	var work: _Work = schedule.get("work")
	if work == null:
		return _freeze_model_capture()
	var targets: Dictionary = _collect_model_snapshot_entries()
	if not targets.get("ok", false):
		return _make_capture_failure(_GF_VARIANT_ACCESS_SCRIPT.get_option_string(targets, "error"))
	var entries: Array = targets["entries"]
	for entry: Dictionary in entries:
		var model: GFModel = _get_model_from_snapshot_entry(entry)
		if model == null:
			return _make_capture_failure("Model changed before capture.", &"source_changed")
		# 只在取得视图时核对具体脚本，不在每一步版本复核中重复反射。
		var script: Script = model.get_script()
		var declared: bool = (
			script != null
			and _GF_VARIANT_ACCESS_SCRIPT.count_script_methods(script, &"get_snapshot_source")
			> _GF_VARIANT_ACCESS_SCRIPT.count_script_methods(
				script.get_base_script(),
				&"get_snapshot_source"
			)
		)
		var source: Dictionary = model.get_snapshot_source() if declared else {}
		var revision: Variant = source.get("revision")
		var immutable: bool = is_same(
			source.get("immutable"),
			true
		)
		var versioned: bool = revision is int and revision >= 0
		var ambiguous: bool = immutable and source.has("revision")
		if (
			not source.get("view") is Dictionary
			or immutable == versioned
			or ambiguous
		):
			return _make_capture_failure(
				"Model %s needs a bounded get_snapshot_source() for budgeted capture." % entry["key"],
				&"model_source_required"
			)
		entry["revision"] = revision
		entry["view"] = source["view"]
		entry["value_tree"] = model.uses_snapshot_value_tree()
	return {
		"ok": true,
		"snapshot": {},
		"entries": entries,
		"budgeted": true,
	}


## 每次恢复遍历前检查单调版本。稳定视图在整个操作内由项目保证不变。
## [br]
## @api private
func _model_source_current(entry: Dictionary) -> bool:
	if not _is_frozen_model_target_current(entry):
		return false
	var model: GFModel = _get_model_from_snapshot_entry(entry)
	if entry["revision"] == null:
		return true
	var source: Dictionary = model.get_snapshot_source()
	return is_same(
		source.get("revision"),
		entry["revision"]
	) and _is_frozen_model_target_current(entry)


## 逐节点校验和记账，交付只需验证版本，不再同步遍历大型值树。
## [br]
## @api private
func _project_model_view(entry: Dictionary, work: _Work) -> Dictionary:
	if not _model_source_current(entry):
		return _make_capture_failure("Model source changed before projection.", &"source_changed")
	work.guard = _model_source_current.bind(entry)
	var view: Dictionary = entry["view"]
	var value_tree: bool = entry["value_tree"]
	var projected: Variant = await _GF_VARIANT_ACCESS_SCRIPT.to_snapshot_json_async(
		view,
		_model_limits,
		work.steps,
		work.frame,
		work,
		not value_tree
	)
	work.guard = Callable()
	if not projected is Dictionary:
		return _make_capture_failure(
			"Cannot project Model %s (%s)."
			% [entry["key"], projected],
			work.failure
		)
	var result: Dictionary = projected
	return _make_capture_success(result)


## 收集具有稳定键的当前 Model 并转换其字典为 JSON 兼容状态；序列化后复核整个目标集合，保留供后续稳定性检查的身份记录。
## [br]
## @api private
func _freeze_model_capture() -> Dictionary:
	var entry_report: Dictionary = _collect_model_snapshot_entries()
	if not _GF_VARIANT_ACCESS_SCRIPT.get_option_bool(
		entry_report,
		"ok",
		false
	):
		return _make_capture_failure(
			_GF_VARIANT_ACCESS_SCRIPT.get_option_string(
				entry_report,
				"error",
				"Model snapshot target collection failed."
			)
		)

	var entries: Array = entry_report["entries"]
	var frozen_state: Dictionary = {}
	for entry_variant: Variant in entries:
		var entry: Dictionary = _GF_VARIANT_ACCESS_SCRIPT.as_dictionary(entry_variant)
		var error: String = _freeze_model_entry(entry, frozen_state)
		if not error.is_empty():
			return _make_capture_failure(error)

	if not _are_frozen_model_targets_current(entries):
		return _make_capture_failure("The Model snapshot target set changed while freezing.")
	return {
		"ok": true,
		"snapshot": frozen_state,
		"entries": entries,
		"error": "",
	}


## 将一个 Model 的完整投影放入本次独占的结果。
## [br]
## @api private
func _freeze_model_entry(entry: Dictionary, frozen_state: Dictionary) -> String:
	var model: GFModel = _get_model_from_snapshot_entry(entry)
	if model == null:
		return "A Model snapshot target became invalid while freezing."
	var class_name_key: String = _GF_VARIANT_ACCESS_SCRIPT.get_option_string(entry, "key")
	var projection: _Projection = _project_model(
		model,
		model.to_dict()
	)
	if not projection.value is Dictionary:
		return (
			"The Model snapshot cannot be converted to Dictionary: %s (%s)."
			% [class_name_key, projection.value]
		)
	entry["projection"] = projection
	frozen_state[class_name_key] = projection.value
	return ""


## 对启用的历史存储再次采集并比较冻结状态，然后复核 Model；任一回调导致目标或内容变化都拒绝本次快照。
## [br]
## @api private
func _verify_global_capture_stability(
	frozen_models: Dictionary,
	history_util: Object,
	frozen_history: _Projection,
	has_history: bool
) -> Dictionary:
	if has_history:
		if history_util == null:
			return _make_capture_failure("Command history snapshot stability verification failed: the storage target is invalid.")
		var history_result: Dictionary = _capture_history_state(history_util)
		if not (
			_GF_VARIANT_ACCESS_SCRIPT.get_option_bool(
				history_result,
				"ok",
				false
			)
		):
			return _make_capture_failure(
				"Command history snapshot stability verification failed: %s"
				% (
					_GF_VARIANT_ACCESS_SCRIPT.get_option_string(
						history_result,
						"error",
						"Could not read the command history again."
					)
				)
			)
		var current_history: _Projection = history_result["projection"]
		if not current_history.matches(frozen_history):
			return _make_capture_failure("Command history snapshot stability verification failed: the current JSON state does not match the frozen state.")
	return _verify_frozen_model_capture_stability(frozen_models)


## 按冻结顺序的逆序重新序列化 Model，检测后序序列化器对前序状态的写入；逐项及末尾复核身份与稳定键，不提供跨线程锁定。
## [br]
## @api private
func _verify_frozen_model_capture_stability(frozen_capture: Dictionary) -> Dictionary:
	var entries: Array = frozen_capture["entries"]
	if not _are_frozen_model_targets_current(entries):
		return _make_capture_failure("Model snapshot stability verification failed: the target set changed.")
	# 初次冻结按正序执行；反序复核先观察后序 serializer 对前序 Model 的写入。
	for entry_index: int in range(
		entries.size() - 1,
		-1,
		-1
	):
		var entry_variant: Variant = entries[entry_index]
		var entry: Dictionary = _GF_VARIANT_ACCESS_SCRIPT.as_dictionary(entry_variant)
		if frozen_capture.has("budgeted"):
			if not _model_source_current(entry):
				return _make_capture_failure("Model snapshot version changed during capture.", &"source_changed")
			continue
		if not _is_frozen_model_target_current(entry):
			return _make_capture_failure("Model snapshot stability verification failed: target identity or stable key changed.")
		var model: GFModel = _get_model_from_snapshot_entry(entry)
		if model == null:
			return _make_capture_failure("Model snapshot stability verification failed: the target is invalid.")
		var class_name_key: String = _GF_VARIANT_ACCESS_SCRIPT.get_option_string(entry, "key")
		var current: _Projection = _project_model(
			model,
			model.to_dict()
		)
		if not current.value is Dictionary:
			return _make_capture_failure("Model snapshot stability verification failed: %s cannot be converted to Dictionary." % class_name_key)
		if not _is_frozen_model_target_current(entry):
			return _make_capture_failure("Model snapshot stability verification failed: the target identity or stable key of %s changed." % class_name_key)
		var expected: _Projection = entry.get("projection")
		if expected == null:
			return _make_capture_failure("Model snapshot stability verification failed: %s has no frozen Dictionary." % class_name_key)
		if not current.matches(expected):
			return _make_capture_failure("Model snapshot stability verification failed: the current JSON state of %s does not match its frozen state." % class_name_key)

	if not _are_frozen_model_targets_current(entries):
		return _make_capture_failure("Model snapshot stability verification failed: the target set changed during verification.")
	return { "ok": true, "error": "", }


## 逐个物化已隔离的投影或有版本的视图，并在每次让帧后确认目标身份。
## [br]
## @api private
func _materialize_frozen_model_capture(frozen_capture: Dictionary, options: Dictionary) -> Dictionary:
	var entries: Array = frozen_capture["entries"]
	if not _are_frozen_model_targets_current(entries):
		return _make_capture_failure("The Model snapshot target set changed before materialization across frames.")

	var frozen_state: Dictionary = frozen_capture["snapshot"]
	var materialized_state: Dictionary = {}
	var work: _Work = options["work"]
	var max_models_per_frame: int = _get_snapshot_models_per_frame(options)
	var processed_since_yield: int = 0
	for entry_index: int in range(entries.size()):
		var entry_variant: Variant = entries[entry_index]
		var entry: Dictionary = _GF_VARIANT_ACCESS_SCRIPT.as_dictionary(entry_variant)
		if not _is_frozen_model_target_current(entry):
			return _make_capture_failure("A Model snapshot target became invalid during materialization across frames.")
		var class_name_key: String = _GF_VARIANT_ACCESS_SCRIPT.get_option_string(entry, "key")
		if work == null:
			materialized_state[class_name_key] = frozen_state[class_name_key]
		else:
			var captured: Dictionary = await _project_model_view(entry, work)
			if not captured.get("ok", false):
				return captured
			materialized_state[class_name_key] = captured["snapshot"]
		processed_since_yield += 1
		if entry_index + 1 >= entries.size():
			continue
		var yielded: bool = await _wait_snapshot_frame_if_needed(processed_since_yield, max_models_per_frame)
		if yielded:
			processed_since_yield = 0
			if work != null:
				work.reset_frame()
			if not _are_frozen_model_targets_current(entries):
				return _make_capture_failure("The Model snapshot target set changed while waiting between frames.")

	if not _are_frozen_model_targets_current(entries):
		return _make_capture_failure("The Model snapshot target set changed after materialization across frames.")
	if work != null:
		var stable: Dictionary = _verify_frozen_model_capture_stability(frozen_capture)
		if not stable.get("ok", false):
			return stable
	return _make_capture_success(materialized_state)


## Model 注册数量与冻结条目数一致且每个条目仍指向原实例和稳定键时返回 true。
## [br]
## @api private
func _are_frozen_model_targets_current(entries: Array) -> bool:
	if _models.size() != entries.size():
		return false
	for entry_variant: Variant in entries:
		var entry: Dictionary = _GF_VARIANT_ACCESS_SCRIPT.as_dictionary(entry_variant)
		if not _is_frozen_model_target_current(entry):
			return false
	return true


## 条目中的 Script、Model、注册映射和稳定快照键都仍一致时返回 true。
## [br]
## @api private
func _is_frozen_model_target_current(entry: Dictionary) -> bool:
	var model: GFModel = _get_model_from_snapshot_entry(entry)
	if model == null:
		return false
	var script_value: Variant = _GF_VARIANT_ACCESS_SCRIPT.get_option_value(entry, "script")
	if not script_value is Script:
		return false
	var script_cls: Script = script_value
	if _get_model_key(script_cls, model) != _GF_VARIANT_ACCESS_SCRIPT.get_option_string(entry, "key"):
		return false
	if entry.has("value_tree") and model.uses_snapshot_value_tree() != entry["value_tree"]:
		return false
	return _get_model_from_snapshot_entry(entry) == model


## 验证格式版本、Model 字典及可选历史字典；含历史时要求有效命令构造器和仍为当前目标的完整历史读写服务，并返回该服务引用。
## [br]
## @api private
func _validate_global_snapshot(data: Dictionary, command_builder: Callable) -> Dictionary:
	if not data.has("format_version"):
		return _make_restore_failure(&"validate", "The global snapshot format version is invalid.")
	var format_version_value: Variant = data["format_version"]
	if (typeof(format_version_value) != TYPE_INT or format_version_value != _SNAPSHOT_FORMAT_VERSION):
		return _make_restore_failure(&"validate", "The global snapshot format version is invalid.")
	if not data.has("models") or not data["models"] is Dictionary:
		return _make_restore_failure(&"validate", "Global snapshot models must be a Dictionary.")
	if not data.has("command_history"):
		return _make_restore_success()
	if not data["command_history"] is Dictionary:
		return _make_restore_failure(&"validate", "Global snapshot command_history must be a Dictionary.")
	if not command_builder.is_valid():
		return _make_restore_failure(&"validate", "Restoring command history requires a valid command builder.")
	var history_util: Object = _get_command_history_store()
	if history_util == null:
		return _make_restore_failure(&"validate", "The snapshot contains command history, but this architecture has no command history storage service.")
	var payload: Dictionary = data["command_history"]
	if not _supports_history_transfer(
		history_util,
		true,
		payload
	):
		return _make_restore_failure(&"validate", "The command history storage service does not support complete snapshot transactions.")
	if not _is_command_history_store_current(history_util):
		return _make_restore_failure(&"validate", "The command history storage target changed during validation.")
	var success_result: Dictionary = _make_restore_success()
	success_result["history_store"] = history_util
	return success_result


## 架构事务要求历史服务显式接收同步预算。调用前拒绝签名错误的服务。
## [br]
## @api private
func _supports_history_transfer(
	store: Object,
	restoring: bool,
	payload: Dictionary = {}
) -> bool:
	if not is_instance_valid(store):
		return false
	if not _accepts_history_call(
		Callable(store, "serialize_full_history"),
		[TYPE_NIL]
	):
		return false
	if not restoring:
		return true
	return (
		_accepts_history_call(
			Callable(store, "validate_full_history"),
			[TYPE_DICTIONARY, TYPE_CALLABLE],
			payload
		)
		and _accepts_writer_call(
			"apply",
			[
				TYPE_DICTIONARY,
				TYPE_CALLABLE,
				TYPE_NIL,
			],
			payload
		)
		and _accepts_writer_call("readback", [])
		and _accepts_writer_call("checkpoint", [])
	)


## 凭证闭包没有可反射的默认参数信息，必须直接匹配协议参数个数。有签名的方法仍按实参核对。
## [br]
## @api private
func _accepts_writer_call(
	key: String,
	types: Array[int],
	payload: Dictionary = {}
) -> bool:
	var action: Callable = _restore_action(key)
	if not _accepts_history_call(
		action,
		types,
		payload
	):
		return false
	var receiver: Object = action.get_object()
	if receiver == null or not receiver.has_method(action.get_method()):
		return action.get_argument_count() == types.size()
	return true


## 预检方法的实际参数，包括首参字典的容器声明和同步调用的空预算。
## [br]
## @api private
func _accepts_history_call(
	action: Callable,
	types: Array[int],
	payload: Dictionary = {}
) -> bool:
	var signature: Dictionary = _GF_VARIANT_ACCESS_SCRIPT.check_call(action, types)
	if not signature["ok"]:
		return false
	if not signature.has("dictionary_types"):
		return true
	var hint: PackedStringArray = signature["dictionary_types"]
	return _GF_VARIANT_ACCESS_SCRIPT.accepts_dictionary(payload, hint)


## 隔离动态调用栈。引擎中断此方法时，事务层仍能拒绝空回执、回滚并释放事务。
## [br]
## @api private
func _invoke_history(action: Callable, arguments: Array) -> Variant:
	if not action.is_valid():
		return null
	return action.callv(arguments)


## 历史服务必须显式确认成功，拒绝空字典和可转换为真值的非布尔标志。
## [br]
## @api private
func _history_result_ok(result: Variant) -> bool:
	if not result is Dictionary:
		return false
	var receipt: Dictionary = result
	var ok: Variant = receipt.get("ok")
	return ok is bool and ok


## 沿用历史服务返回的失败种类和位置，区分执行失败和执行成功后的状态不匹配。
## [br]
## @api private
func _history_failure_detail(result: Variant) -> String:
	var failure: Dictionary = _GF_VARIANT_ACCESS_SCRIPT.as_dictionary(result)
	return (
		"%s at %s[%s] %s."
		% [
			failure.get("error_kind", "invalid_result"),
			failure.get("stack", ""),
			failure.get("index", -1),
			failure.get("error_path", "$"),
		]
	)


## 调用当前历史存储序列化并在回调前后确认服务身份，要求字典及 JSON 兼容转换成功，成功结果持有深拷贝。
## [br]
## @api private
func _capture_history_state(history_util: Object) -> Dictionary:
	if not _supports_history_transfer(history_util, false):
		return _make_capture_failure("Could not read the command history snapshot.")
	if not _is_command_history_store_current(history_util):
		return _make_capture_failure("The command history storage target changed before capture.")
	var serialized_state: Variant
	if not _history_restore.is_empty():
		serialized_state = _invoke_history(
			_restore_action("readback"),
			[]
		)
	else:
		serialized_state = _invoke_history(
			Callable(history_util, "serialize_full_history"),
			[null]
		)
	if not _is_command_history_store_current(history_util):
		return _make_capture_failure("The command history storage target changed during capture.")
	if not _history_result_ok(serialized_state):
		return _make_capture_failure("Command history serialization failed: " + _history_failure_detail(serialized_state))
	var receipt: Dictionary = serialized_state
	var payload: Variant = receipt.get("data")
	if not payload is Dictionary:
		return _make_capture_failure("The command history snapshot must be a Dictionary.")
	var history_state: Dictionary = payload
	var projection: _Projection = _GF_VARIANT_ACCESS_SCRIPT.project_snapshot(history_state, _history_limits)
	if not projection.value is Dictionary:
		return _make_capture_failure("Command history projection failed: %s." % projection.value)
	return {
		"ok": true,
		"snapshot": projection.value,
		"projection": projection,
	}


## 两种入口共享恢复计划。JSON 仅用于持久化和读回校验，原命令及共享关系由进程内凭证保留。
## [br]
## @api private
func _prepare_global_restore(data: Dictionary, command_builder: Callable) -> Dictionary:
	var validation: Dictionary = _validate_global_snapshot(data, command_builder)
	if not validation["ok"]:
		return validation
	var models: Dictionary = data["models"]
	if not validation.has("history_store"):
		return _build_model_restore_plan(models)
	# 先检查原图，禁止对未知深度或循环输入调用原生复制。独立的投影用于提交后核验。
	var raw: Dictionary = data["command_history"]
	var expected: Variant = _GF_VARIANT_ACCESS_SCRIPT.to_snapshot_json(raw, _history_limits)
	if not expected is Dictionary:
		return _make_restore_failure(
			&"validate",
			"Command history projection failed: %s." % expected
		)
	# 跨帧保留原始 Variant 类型，构建器仍可读取项目自己的 Packed 数组等字段。
	var target: Dictionary = _GF_VARIANT_ACCESS_SCRIPT.copy_snapshot(raw)
	var plan: Dictionary = _build_model_restore_plan(models)
	if not plan["ok"]:
		return plan
	var store: Object = _get_dictionary_object(validation, "history_store")
	if not _is_command_history_store_current(store):
		return _make_restore_failure(&"validate", "The command history storage target changed before checkpoint creation.")
	var checked: Variant = _invoke_history(
		Callable(store, "validate_full_history"),
		[target, command_builder]
	)
	if not _is_command_history_store_current(store):
		return _make_restore_failure(&"validate", "The command history storage target changed during preflight.")
	if not _history_result_ok(checked):
		return _make_restore_failure(
			&"validate",
			"Command history preflight failed: " + _history_failure_detail(checked)
		)
	plan["history_target"] = target
	plan["history_expected"] = expected
	return _prepare_history_checkpoint(plan, store)


## 没有历史字段时只比较本级 Model 的持久化投影。显式换档也可为相同内容开始新时间线。
## [br]
## @api private
func _prepare_timeline(
	plan: Dictionary,
	store: Object,
	start_new: bool
) -> Dictionary:
	var entries: Array = plan["entries"]
	if entries.is_empty():
		return plan
	var changed: bool = false
	for entry: Dictionary in entries:
		var before: _Projection = entry["before_json"]
		var target: _Projection = entry["target_json"]
		if not before.matches(target):
			changed = true
			break
	if not changed and not start_new:
		return plan
	if not _accepts_writer_call("has_entries", []):
		return _make_restore_failure(&"validate", "Local history writer must support has_entries() for a model-only timeline.")
	var has_entries: Variant = _invoke_history(
		_restore_action("has_entries"),
		[]
	)
	if not has_entries is bool:
		return _make_restore_failure(&"validate", "The local history writer must report a boolean for has_entries().")
	if not has_entries:
		return plan
	if not start_new:
		return _make_restore_failure(&"validate", "Restoring changed models without command_history conflicts with the current undo or redo stack.")
	if not _accepts_writer_call("stage_empty", []) or not _accepts_writer_call("checkpoint", []):
		return _make_restore_failure(&"validate", "The local history writer cannot atomically start a new timeline.")
	return _prepare_history_checkpoint(plan, store)


## 非持久化的换档无需调用命令序列化器，但必须能证明旧栈身份和撤销依据未改变。
## [br]
## @api private
func _prepare_history_checkpoint(plan: Dictionary, store: Object) -> Dictionary:
	var checkpoint: Dictionary = _GF_VARIANT_ACCESS_SCRIPT.as_dictionary(
		_invoke_history(
			_restore_action("checkpoint"),
			[]
		)
	)
	for key: String in ["matches", "restore"]:
		var item: Variant = checkpoint.get(key)
		var action: Callable = item if item is Callable else Callable()
		if not action.is_valid() or action.get_argument_count() != 0:
			return _make_restore_failure(&"validate", "The command history checkpoint requires matches() and restore().")
	plan["history_store"] = store
	plan["checkpoint"] = checkpoint.duplicate()
	if plan.has("history_target"):
		var baseline: Dictionary = _capture_history_state(store)
		if not baseline["ok"]:
			return _make_restore_failure(
				&"validate",
				_GF_VARIANT_ACCESS_SCRIPT.get_option_string(baseline, "error")
			)
		plan["history_before"] = baseline["snapshot"]
	if not _check_history_checkpoint(plan, "matches") or not _history_target_visible(store):
		return _make_restore_failure(&"validate", "The command history checkpoint does not match the live baseline.")
	return plan


## 凭证只可作用于原服务。自定义回调可能替换服务，且必须明确返回布尔值。
## [br]
## @api private
func _check_history_checkpoint(plan: Dictionary, action: String) -> bool:
	var store: Object = _get_dictionary_object(plan, "history_store")
	if not _is_command_history_store_current(store):
		return false
	var checkpoint: Dictionary = plan["checkpoint"]
	var callback: Callable = checkpoint[action]
	if not callback.is_valid():
		return false
	var result: Variant = _invoke_history(callback, [])
	return (
		result is bool
		and result
		and _is_command_history_store_current(store)
	)


## 凭证保留原服务以供回滚，提交另须确认释放后仍可查到该服务。
## [br]
## @api private
func _history_target_visible(store: Object) -> bool:
	return (
		_is_command_history_store_current(store)
		and _visible_history_resolver.is_valid()
		and is_same(
			_visible_history_resolver.call(),
			store
		)
	)


## Model 阶段可能跨帧。暂存前复核原服务，读回与 Model 校验通过后再确认可见性，最后提交历史。
## [br]
## @api private
func _complete_restore(
	plan: Dictionary,
	command_builder: Callable,
	models_result: Dictionary
) -> Dictionary:
	if not plan.has("history_store"):
		return models_result
	var entries: Array = plan["entries"]
	if not models_result["ok"]:
		if models_result["rolled_back"]:
			models_result["rolled_back"] = _verify_global_rollback(plan)
		return models_result
	var store: Object = plan["history_store"]
	if not _check_history_checkpoint(plan, "matches") or not _history_target_visible(store):
		var _models_restored: bool = _rollback_model_restore_entries(entries)
		return _make_restore_failure(&"commit", "The command history storage target or its baseline changed before commit.")
	var error: String = _stage_restore_history(
		plan,
		store,
		command_builder
	)
	if error.is_empty():
		if not _model_restore_entries_match_state(entries, "target") or not _history_target_visible(store):
			error = "The aggregate state before command history commit does not match the target snapshot."
	if error.is_empty() and not is_same(
		_invoke_history(
			_restore_action("commit"),
			[]
		),
		true
	):
		error = "The command history writer rejected the verified candidate."
	if error.is_empty():
		return _make_restore_success()
	var history_restored: bool = _check_history_checkpoint(plan, "matches") or _check_history_checkpoint(plan, "restore")
	var models_restored: bool = _rollback_model_restore_entries(entries, entries)
	return _make_restore_failure(
		&"commit",
		error,
		(
			history_restored
			and models_restored
			and _verify_global_rollback(plan)
		)
	)


## 同一写入凭证暂存空双栈或存档双栈，外部仍不可执行旧命令。
## [br]
## @api private
func _stage_restore_history(
	plan: Dictionary,
	store: Object,
	command_builder: Callable
) -> String:
	if not plan.has("history_target"):
		if not is_same(
			_invoke_history(
				_restore_action("stage_empty"),
				[]
			),
			true
		):
			return "The command history writer rejected the empty timeline."
		if not is_same(
			_invoke_history(
				_restore_action("has_entries"),
				[]
			),
			false
		):
			return "The staged timeline still contains command history."
		return ""
	var applied: Variant = _invoke_history(
		_restore_action("apply"),
		[
			plan["history_target"],
			command_builder,
			null,
		]
	)
	if not _history_result_ok(applied):
		return "Command history restore failed: " + _history_failure_detail(applied)
	var expected: Dictionary = plan["history_expected"]
	if not _history_state_matches(store, expected):
		return "The command history state after application does not match the target snapshot."
	return ""


## 首次读取、提交复核和回滚复核必须使用相同的结果校验和 JSON 转换。
## [br]
## @api private
func _history_state_matches(history_util: Object, expected_state: Dictionary) -> bool:
	var current: Dictionary = _capture_history_state(history_util)
	if not current["ok"]:
		return false
	var snapshot: Dictionary = current["snapshot"]
	if not _GF_VARIANT_ACCESS_SCRIPT.values_equal(snapshot, expected_state):
		return false
	if not _history_restore.has("entries_match"):
		return true
	return is_same(
		_invoke_history(
			_restore_action("entries_match"),
			[snapshot, expected_state]
		),
		true
	)


## Model 回滚与两端读回均可能触发项目回调，最后再查原命令身份与版本。
## [br]
## @api private
func _verify_global_rollback(plan: Dictionary) -> bool:
	var store: Object = _get_dictionary_object(plan, "history_store")
	var entries: Array = plan["entries"]
	var before: Dictionary = plan.get("history_before", {})
	return (
		_is_command_history_store_current(store)
		and (
			not plan.has("history_before")
			or _history_state_matches(store, before)
		)
		and _model_restore_entries_match_state(entries, "before")
		and _check_history_checkpoint(plan, "matches")
		and _history_target_visible(store)
	)


## 要求输入键与当前 Model 稳定键集合完全一致，记录各目标原状态及目标状态深拷贝；读取基线期间目标变化会令整个计划失败。
## [br]
## @api private
func _build_model_restore_plan(data: Dictionary) -> Dictionary:
	for data_key: Variant in data.keys():
		if typeof(data_key) != TYPE_STRING:
			return _make_restore_failure(&"validate", "Model snapshot keys must be String values.")

	var entry_report: Dictionary = _collect_model_snapshot_entries()
	if not _GF_VARIANT_ACCESS_SCRIPT.get_option_bool(
		entry_report,
		"ok",
		false
	):
		return _make_restore_failure(
			&"validate",
			_GF_VARIANT_ACCESS_SCRIPT.get_option_string(
				entry_report,
				"error",
				"Model snapshot target collection failed."
			)
		)

	var entries: Array = entry_report["entries"]
	var known_keys: Dictionary = {}
	for entry_variant: Variant in entries:
		var entry: Dictionary = _GF_VARIANT_ACCESS_SCRIPT.as_dictionary(entry_variant)
		var model: GFModel = _get_model_from_snapshot_entry(entry)
		if model == null or not _is_frozen_model_target_current(entry):
			return _make_restore_failure(&"validate", "A Model snapshot target became invalid during validation.")
		var class_name_key: String = _GF_VARIANT_ACCESS_SCRIPT.get_option_string(entry, "key")
		known_keys[class_name_key] = true

	for data_key: Variant in data.keys():
		var data_key_string: String = data_key
		if not known_keys.has(data_key_string):
			return _make_restore_failure(
				&"validate",
				"The snapshot contains an unregistered Model key: %s." % data_key_string
			)

	for known_key_variant: Variant in known_keys.keys():
		var known_key: String = known_key_variant
		if not data.has(known_key):
			return _make_restore_failure(
				&"validate",
				"The snapshot is missing a registered Model key: %s." % known_key
			)

	var restore_entries: Array[Dictionary] = []
	for entry_variant: Variant in entries:
		var entry: Dictionary = _GF_VARIANT_ACCESS_SCRIPT.as_dictionary(entry_variant)
		var model: GFModel = _get_model_from_snapshot_entry(entry)
		if model == null or not _is_frozen_model_target_current(entry):
			return _make_restore_failure(&"validate", "A Model snapshot target became invalid during validation.")
		var class_name_key: String = _GF_VARIANT_ACCESS_SCRIPT.get_option_string(entry, "key")
		if not data[class_name_key] is Dictionary:
			return _make_restore_failure(
				&"validate",
				"Model data must be a Dictionary: %s." % class_name_key
			)
		var restore_entry: Dictionary = entry.duplicate()
		var value_tree: bool = model.uses_snapshot_value_tree()
		restore_entry["value_tree"] = value_tree
		# 两次读取同一位置，区分借出的现场容器与序列化时临时构造的容器。
		var observed: Dictionary = model.to_dict() if value_tree else {}
		var before: Dictionary = model.to_dict()
		var target: Dictionary = data[class_name_key]
		if value_tree:
			var before_json: _Projection = _project_model(model, before)
			var target_json: _Projection = _project_model(model, target)
			if not before_json.value is Dictionary or not target_json.value is Dictionary:
				return _make_restore_failure(
					&"validate",
					"Invalid Model snapshot data: %s." % class_name_key
				)
			restore_entry["before_json"] = before_json
			restore_entry["target_json"] = target_json
			var journal: _ValueTreeRollback = _ValueTreeRollback.new()
			journal.remember(before, observed)
			restore_entry["journal"] = journal
			restore_entry["before"] = before
			restore_entry["target"] = _GF_VARIANT_ACCESS_SCRIPT.copy_snapshot_tree(target)
		else:
			# 现场与目标分别冻结，不跨模型、来源或后续回调复用身份。
			var baseline: Dictionary = _GF_VARIANT_ACCESS_SCRIPT.prepare_snapshot_graph(before, _model_limits)
			var destination: Dictionary = _GF_VARIANT_ACCESS_SCRIPT.prepare_snapshot_graph(target, _model_limits)
			if baseline.is_empty() or destination.is_empty():
				return _make_restore_failure(
					&"validate",
					"Invalid Model snapshot data: %s." % class_name_key
				)
			restore_entry["before_json"] = baseline["projection"]
			restore_entry["target_json"] = destination["projection"]
			restore_entry["before"] = baseline["copy"]
			restore_entry["target"] = destination["copy"]
		if not _is_frozen_model_target_current(restore_entry):
			return _make_restore_failure(&"validate", "The Model snapshot target changed while reading the restore baseline.")
		restore_entries.append(restore_entry)

	if not _are_model_restore_targets_current(restore_entries):
		return _make_restore_failure(&"validate", "The Model snapshot target set changed during validation.")
	return {
		"ok": true,
		"entries": restore_entries,
		"phase": &"validate",
		"rolled_back": false,
		"error": "",
	}


## 逐项写入并读回验证 Model 状态，回调前后检查目标身份；失败时尝试逆序回滚已触及项，目标失效时不能承诺完整恢复。
## [br]
## @api private
func _apply_model_restore_plan(entries: Array) -> Dictionary:
	for entry: Dictionary in entries:
		var participant: GFModel = _get_model_from_snapshot_entry(entry)
		if participant == null:
			return _make_restore_failure(&"apply", "A Model snapshot target became invalid before application.")
		participant.begin_snapshot_apply_for_framework(_pending_model_notifications)
		_applying_models.append(participant)
	var applied_entries: Array[Dictionary] = []
	for entry_variant: Variant in entries:
		var entry: Dictionary = _GF_VARIANT_ACCESS_SCRIPT.as_dictionary(entry_variant)
		if not _is_frozen_model_target_current(entry):
			var _partial_rollback_succeeded: bool = _rollback_model_restore_entries(applied_entries, entries)
			return _make_restore_failure(
				&"apply",
				"A Model snapshot target became invalid during application.",
				false
			)
		var model: GFModel = _get_model_from_snapshot_entry(entry)
		if model == null:
			var _missing_target_rollback_succeeded: bool = _rollback_model_restore_entries(applied_entries, entries)
			return _make_restore_failure(
				&"apply",
				"A Model snapshot target became invalid during application.",
				false
			)
		applied_entries.append(entry)
		var target: Dictionary = entry["target"]
		model.from_dict(target)
		if not _is_frozen_model_target_current(entry):
			var target_drift_rollback_succeeded: bool = _rollback_model_restore_entries(applied_entries, entries)
			return _make_restore_failure(
				&"apply",
				"The registered Model identity or save key changed during application: %s." % _GF_VARIANT_ACCESS_SCRIPT.get_option_string(entry, "key"),
				target_drift_rollback_succeeded
			)
		var applied_state: _Projection = _project_model(
			model,
			model.to_dict()
		)
		if not _is_frozen_model_target_current(entry):
			var verify_target_drift_rollback_succeeded: bool = _rollback_model_restore_entries(applied_entries, entries)
			return _make_restore_failure(
				&"apply",
				"The registered Model identity or save key changed during validation: %s." % _GF_VARIANT_ACCESS_SCRIPT.get_option_string(entry, "key"),
				verify_target_drift_rollback_succeeded
			)
		var target_state: _Projection = entry["target_json"]
		if not applied_state.matches(target_state):
			var apply_rollback_succeeded: bool = _rollback_model_restore_entries(applied_entries, entries)
			return _make_restore_failure(
				&"apply",
				"The Model state after application does not match the target snapshot: %s." % _GF_VARIANT_ACCESS_SCRIPT.get_option_string(entry, "key"),
				apply_rollback_succeeded
			)
	if not _model_restore_entries_match_state(entries, "target"):
		var final_rollback_succeeded: bool = _rollback_model_restore_entries(applied_entries, entries)
		return _make_restore_failure(
			&"commit",
			"The aggregate Model state does not match the target snapshot before restore commit.",
			final_rollback_succeeded
		)
	return _make_restore_success()


## 分帧核验冻结的目标与基线，最后一次推进内执行全部写入、核验与双栈提交。
## [br]
## @api private
func _apply_model_restore_plan_async(entries: Array, options: Dictionary) -> Dictionary:
	var limit: int = _get_snapshot_models_per_frame(options)
	var processed: int = 0
	for index: int in entries.size():
		var entry: Dictionary = entries[index]
		if not _is_frozen_model_target_current(entry):
			return _make_restore_failure(&"apply", "A Model snapshot target changed before asynchronous restore.")
		var target: _Projection = entry["target_json"]
		var model: GFModel = _get_model_from_snapshot_entry(entry)
		var staged: Dictionary = entry["target"]
		if not target.matches(_project_model(model, staged)):
			return _make_restore_failure(&"validate", "The staged Model does not match its target.")
		processed += 1
		if index + 1 < entries.size() and await _wait_snapshot_frame_if_needed(processed, limit):
			processed = 0
			if not _are_model_restore_targets_current(entries):
				return _make_restore_failure(&"apply", "The Model snapshot target set changed while waiting during asynchronous restore.")
	if entries.size() > limit and limit > 0:
		if not _model_restore_entries_match_state(entries, "before"):
			return _make_restore_failure(&"apply", "The Model baseline changed during asynchronous restore.")
	return _apply_model_restore_plan(entries)


## Model 注册数量与恢复计划条目数相同且每个冻结目标仍有效时返回 true。
## [br]
## @api private
func _are_model_restore_targets_current(entries: Array) -> bool:
	if _models.size() != entries.size():
		return false
	for entry_variant: Variant in entries:
		var entry: Dictionary = _GF_VARIANT_ACCESS_SCRIPT.as_dictionary(entry_variant)
		if not _is_frozen_model_target_current(entry):
			return false
	return true


## 所有冻结目标仍有效且其当前 JSON 状态分别等于 state_field 指定字典时返回 true。
## [br]
## @api private
func _model_restore_entries_match_state(entries: Array, state_field: String) -> bool:
	if not _are_model_restore_targets_current(entries):
		return false
	for entry_variant: Variant in entries:
		var entry: Dictionary = _GF_VARIANT_ACCESS_SCRIPT.as_dictionary(entry_variant)
		if (not entry.has(state_field) or not entry[state_field] is Dictionary):
			return false
		var model: GFModel = _get_model_from_snapshot_entry(entry)
		if model == null or not _is_frozen_model_target_current(entry):
			return false
		var readback: Dictionary = model.to_dict()
		var current_state: _Projection = _project_model(model, readback)
		if not _is_frozen_model_target_current(entry):
			return false
		var expected_state: _Projection = entry[state_field + "_json"]
		if not current_state.matches(expected_state):
			if state_field == "before":
				entry["rollback_failed"] = true
			return false
		if state_field == "before" and entry.has("journal"):
			var journal: _ValueTreeRollback = entry["journal"]
			if not journal.matches_borrowed(readback):
				entry["rollback_failed"] = true
				return false
	return _are_model_restore_targets_current(entries)


## 逆序恢复已触及 Model 的基线深拷贝并读回验证，失效目标跳过且令结果失败；末尾复核事务集合或已触及集合的整体基线。
## [br]
## @api private
func _rollback_model_restore_entries(applied_entries: Array[Dictionary], transaction_entries: Array = []) -> bool:
	var rolled_back: bool = true
	for index: int in range(
		applied_entries.size() - 1,
		-1,
		-1
	):
		var entry: Dictionary = applied_entries[index]
		entry["rollback_failed"] = true
		if not _is_frozen_model_target_current(entry):
			rolled_back = false
			continue
		var model: GFModel = _get_model_from_snapshot_entry(entry)
		if model == null:
			rolled_back = false
			continue
		var before: Dictionary = entry["before"]
		if entry.has("journal"):
			var journal: _ValueTreeRollback = entry["journal"]
			before = journal.restore()
		model.from_dict(before)
		if not _is_frozen_model_target_current(entry):
			rolled_back = false
			continue
		var rolled_back_state: _Projection = _project_model(
			model,
			model.to_dict()
		)
		if not _is_frozen_model_target_current(entry):
			rolled_back = false
			continue
		var expected_state: _Projection = entry["before_json"]
		if not rolled_back_state.matches(expected_state):
			rolled_back = false
		else:
			var _removed: bool = entry.erase("rollback_failed")
	var verification_entries: Array = transaction_entries
	if verification_entries.is_empty():
		verification_entries = applied_entries
	return (_model_restore_entries_match_state(verification_entries, "before") and rolled_back)


## 从 options 读取每帧 Model 数量并限制为非负值，缺失时使用 configure 默认值。
## [br]
## @api private
func _get_snapshot_models_per_frame(options: Dictionary) -> int:
	return maxi(
		_GF_VARIANT_ACCESS_SCRIPT.get_option_int(
			options,
			"max_models_per_frame",
			_default_models_per_frame
		),
		0
	)


## 达到正数帧预算且存在 SceneTree 时等待 process_frame，并返回是否实际让帧。
## [br]
## @api private
func _wait_snapshot_frame_if_needed(processed_count: int, max_models_per_frame: int) -> bool:
	if max_models_per_frame <= 0 or processed_count < max_models_per_frame:
		return false
	var scene_tree: SceneTree = _get_scene_tree_or_null()
	if scene_tree == null:
		return false
	await scene_tree.process_frame
	return true


## 主循环为 SceneTree 时返回它；其他主循环类型返回 null。
## [br]
## @api private
func _get_scene_tree_or_null() -> SceneTree:
	var main_loop: Variant = Engine.get_main_loop()
	if main_loop is SceneTree:
		var scene_tree: SceneTree = main_loop
		return scene_tree
	return null


## 调用有效的 history store resolver，并只接受 Object 返回值。
## [br]
## @api private
func _get_command_history_store() -> Object:
	if not _command_history_store_resolver.is_valid():
		return null
	var result: Variant = _command_history_store_resolver.call()
	if result is Object:
		var history_store: Object = result
		return history_store
	return null


## expected_store 仍有效且 resolver 当前返回同一对象时返回 true。
## [br]
## @api private
func _is_command_history_store_current(expected_store: Object) -> bool:
	if expected_store == null or not is_instance_valid(expected_store):
		return false
	var current_store: Object = _get_command_history_store()
	return (
		current_store != null
		and is_instance_valid(current_store)
		and current_store == expected_store
	)


## 校验 Model 注册实例并收集稳定键、脚本和实例；无效目标或重复键时返回失败字典。
## [br]
## @api private
func _collect_model_snapshot_entries() -> Dictionary:
	var entries: Array[Dictionary] = []
	var used_keys: Dictionary = {}
	var duplicate_keys: PackedStringArray = PackedStringArray()
	var invalid_target_error: String = ""
	for script_cls: Script in _models:
		var model_object: Object = _get_dictionary_object(_models, script_cls)
		if not model_object is GFModel:
			invalid_target_error = "The Model registry contains an invalid snapshot target."
			break
		var model: GFModel = model_object
		var class_name_key: String = _get_model_key(script_cls, model)
		if class_name_key.is_empty():
			invalid_target_error = "The Model has no stable snapshot key."
			break
		if used_keys.has(class_name_key):
			if not duplicate_keys.has(class_name_key):
				var _duplicate_appended: bool = duplicate_keys.append(class_name_key)
			continue
		used_keys[class_name_key] = true
		entries.append(
			{
				"key": class_name_key,
				"script": script_cls,
				"model": model,
			}
		)

	if not invalid_target_error.is_empty():
		return {
			"ok": false,
			"entries": [],
			"error": invalid_target_error,
		}

	if not duplicate_keys.is_empty():
		var duplicate_error: String = ("Duplicate Model snapshot key: %s. Provide a unique get_save_key() for each Model." % ", ".join(duplicate_keys))
		push_error("[GFArchitecture][architecture.snapshot_key_duplicate] Duplicate Model snapshot keys were found.\n%s" % duplicate_error)
		return {
			"ok": false,
			"entries": [],
			"error": duplicate_error,
		}

	return {
		"ok": true,
		"entries": entries,
		"error": "",
	}


## 条目中的 Model 和 Script 类型有效且注册表仍指向同一 Model 实例时返回该实例。
## [br]
## @api private
func _get_model_from_snapshot_entry(entry: Dictionary) -> GFModel:
	var model_value: Variant = _GF_VARIANT_ACCESS_SCRIPT.get_option_value(entry, "model")
	var script_value: Variant = _GF_VARIANT_ACCESS_SCRIPT.get_option_value(entry, "script")
	if not (model_value is GFModel) or not (script_value is Script):
		return null
	var script_cls: Script = script_value
	var model: GFModel = model_value
	if not is_instance_valid(model):
		return null
	var current_model: Object = _get_dictionary_object(_models, script_cls)
	if current_model != model:
		return null
	return model


## 使用 Variant 工具读取字典字段，并在值为 Object 时返回该对象。
## [br]
## @api private
func _get_dictionary_object(source: Dictionary, field_name: Variant) -> Object:
	var value: Variant = _GF_VARIANT_ACCESS_SCRIPT.get_option_value(source, field_name)
	if value is Object:
		var object_value: Object = value
		return object_value
	return null


## 优先返回非空 get_save_key()；否则使用全局类名，没有稳定标识时报错并返回空字符串。
## [br]
## @api private
func _get_model_key(script_cls: Script, model: GFModel = null) -> String:
	if model != null:
		var save_key: String = String(model.get_save_key())
		if not save_key.is_empty():
			return save_key

	var global_name: StringName = script_cls.get_global_name()
	if global_name != &"":
		return String(global_name)
	push_error("[GFArchitecture][architecture.model_save_key_missing] A serializable Model has no stable identifier; declare class_name or override get_save_key().")
	return ""


# --- 内部类 ---

## 值树恢复的现场日志。每个位置只记原容器和浅副本，父副本中的边仍指向原来的子容器。
## 按采样顺序进入、从叶到根修复，保留仍可用的边，无需建立身份索引。
## [br]
## @api private
class _ValueTreeRollback:
	extends RefCounted


	# --- 私有变量 ---

	## 按值树遍历顺序记录的原容器引用。
	## [br]
	## @api private
	var _originals: Array = []

	## 与每个原容器对应的浅副本，保留恢复前的子引用。
	## [br]
	## @api private
	var _saved: Array = []

	## 同一位置在两次采样中都借出了同一个容器时为真。
	## [br]
	## @api private
	var _borrowed: Array[bool] = []

	## 用独立的标记保留原可写性，不能事后从原引用推断。
	## [br]
	## @api private
	var _read_only: Array[bool] = []

	## 恢复或回读校验时的下一个容器位置。
	## [br]
	## @api private
	var _position: int = 0


	# --- 框架内部方法 ---

	## 保存已验证的现场。只比较同一位置，两次都由模型借出的引用需要在回滚后复核。
	## [br]
	## @api framework_internal
	## [br]
	## @param value: 已验证的现场值。
	## [br]
	## @schema value: Validated snapshot value or nested container.
	## [br]
	## @param observed: 独立采样中同一位置的值，缺失时为 null。
	## [br]
	## @schema observed: Corresponding value from the second observation, or null.
	func remember(value: Variant, observed: Variant) -> void:
		if not _is_container(value):
			return
		_borrowed.append(is_same(value, observed))
		_originals.append(value)
		_read_only.append(_is_read_only(value))
		_saved.append(
			_GF_VARIANT_ACCESS_SCRIPT.duplicate_graph(
				value,
				_GF_VARIANT_ACCESS_SCRIPT._is_packed_array_type(typeof(value))
			)
		)
		if value is Dictionary:
			var fields: Dictionary = value
			var other: Dictionary = _GF_VARIANT_ACCESS_SCRIPT.as_dictionary(observed)
			for key: Variant in fields:
				remember(
					fields[key],
					other.get(key)
				)
		elif value is Array:
			var items: Array = value
			var other: Array = _GF_VARIANT_ACCESS_SCRIPT.as_array(observed)
			for i: int in items.size():
				remember(
					items[i],
					other[i] if i < other.size() else null
				)


	## 先修复子容器，再将修复后的边接回原根。
	## [br]
	## @api framework_internal
	## [br]
	## @return 用于恢复 Model 的根字典。
	## [br]
	## @schema return: Dictionary with the original model fields and mutability.
	func restore() -> Dictionary:
		_position = 0
		return _restore_container()


	## 值校验已经通过，再沿日志中的原始形状确认借出的引用没有被拆散。
	## [br]
	## @api framework_internal
	## [br]
	## @param readback: 回滚后重新读取的模型状态。
	## [br]
	## @schema readback: Dictionary with the same validated model fields as the saved state.
	## [br]
	## @return 形状、类型及借用的容器引用均匹配时为真。
	func matches_borrowed(readback: Dictionary) -> bool:
		_position = 0
		return _match(readback) and _position == _saved.size()


	# --- 私有/辅助方法 ---

	## 已冻结的容器不可解冻。仅在自身或子边必须更换时使用保留类型的浅副本。
	## [br]
	## @api private
	func _restore_container() -> Variant:
		var i: int = _position
		_position += 1
		var original: Variant = _originals[i]
		var saved: Variant = _saved[i]
		var replaced: bool = false
		if original is Dictionary:
			var fields: Dictionary = saved
			replaced = _repair_edges(fields, fields)
			var target: Dictionary = original
			if not target.is_read_only():
				target.assign(fields)
				return original
			if _read_only[i]:
				fields.make_read_only()
		elif original is Array:
			var items: Array = saved
			replaced = _repair_edges(
				items,
				items.size()
			)
			var target: Array = original
			if not target.is_read_only():
				target.assign(items)
				return original
			if _read_only[i]:
				items.make_read_only()
		else:
			if original != saved:
				_restore_packed(original, saved)
			return original
		if _read_only[i] and not replaced:
			return original
		# 借出的根不可替换。子容器更换后复核其类型、内容和可写性。
		if i > 0:
			_borrowed[i] = false
		return saved


	## 字典遍历键，数组遍历下标，均与记录时的顺序一致。
	## [br]
	## @api private
	func _repair_edges(saved: Variant, keys: Variant) -> bool:
		var changed: bool = false
		for key: Variant in keys:
			if _is_container(saved[key]):
				var child: Variant = _restore_container()
				if not is_same(
					child,
					saved[key]
				):
					saved[key] = child
					changed = true
		return changed


	## Packed 数组没有只读标志。
	## [br]
	## @api private
	func _is_read_only(value: Variant) -> bool:
		if value is Dictionary:
			var fields: Dictionary = value
			return fields.is_read_only()
		if value is Array:
			var items: Array = value
			return items.is_read_only()
		return false


	## 按原有键和下标递归复核借用位置、类型和可写性。
	## [br]
	## @api private
	func _match(value: Variant) -> bool:
		if not _is_container(value):
			return true
		var i: int = _position
		_position += 1
		if i >= _saved.size() or typeof(value) != typeof(_saved[i]):
			return false
		if _read_only[i] != _is_read_only(value):
			return false
		if _borrowed[i] and not is_same(
			value,
			_originals[i]
		):
			return false
		if value is Dictionary:
			var fields: Dictionary = value
			var saved: Dictionary = _saved[i]
			if not fields.is_same_typed(saved):
				return false
			for key: Variant in saved:
				if not fields.has(key) or not _match(fields[key]):
					return false
		elif value is Array:
			var items: Array = value
			var saved: Array = _saved[i]
			if not items.is_same_typed(saved):
				return false
			for item: Variant in items:
				if not _match(item):
					return false
		return true


	## 只为具有可观察引用语义的容器记录现场。
	## [br]
	## @api private
	func _is_container(value: Variant) -> bool:
		if value is Dictionary or value is Array:
			return true
		return _GF_VARIANT_ACCESS_SCRIPT._is_packed_array_type(typeof(value))


	## 各种 Packed 数组没有共同的可写基类。按原类型还原长度和内容，保留原对象。
	## [br]
	## @api private
	func _restore_packed(original: Variant, saved: Variant) -> void:
		if original is PackedByteArray:
			var target: PackedByteArray = original
			var values: PackedByteArray = saved
			target.clear()
			target.append_array(values)
		elif original is PackedInt32Array:
			var target: PackedInt32Array = original
			var values: PackedInt32Array = saved
			target.clear()
			target.append_array(values)
		elif original is PackedInt64Array:
			var target: PackedInt64Array = original
			var values: PackedInt64Array = saved
			target.clear()
			target.append_array(values)
		elif original is PackedFloat32Array:
			var target: PackedFloat32Array = original
			var values: PackedFloat32Array = saved
			target.clear()
			target.append_array(values)
		elif original is PackedFloat64Array:
			var target: PackedFloat64Array = original
			var values: PackedFloat64Array = saved
			target.clear()
			target.append_array(values)
		elif original is PackedStringArray:
			var target: PackedStringArray = original
			var values: PackedStringArray = saved
			target.clear()
			target.append_array(values)
		elif original is PackedVector2Array:
			var target: PackedVector2Array = original
			var values: PackedVector2Array = saved
			target.clear()
			target.append_array(values)
		elif original is PackedVector3Array:
			var target: PackedVector3Array = original
			var values: PackedVector3Array = saved
			target.clear()
			target.append_array(values)
		elif original is PackedVector4Array:
			var target: PackedVector4Array = original
			var values: PackedVector4Array = saved
			target.clear()
			target.append_array(values)
		elif original is PackedColorArray:
			var target: PackedColorArray = original
			var values: PackedColorArray = saved
			target.clear()
			target.append_array(values)
