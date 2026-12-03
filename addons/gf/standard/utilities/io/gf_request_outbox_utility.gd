## GFRequestOutboxUtility: 通用离线请求队列。
##
## 负责把项目提交的请求描述持久化、按重试策略重放，并通过 transport_callback
## 交给项目自己的网络、SDK 或工具链发送。它不内置任何账号、云服务或业务协议。
## [br]
## @api public
## [br]
## @category runtime_service
## [br]
## @since 3.17.0
class_name GFRequestOutboxUtility
extends GFUtility


# --- 信号 ---

## 请求成功进入队列。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @param envelope: 请求描述的隔离副本；监听器修改不会写回内部队列。
signal request_enqueued(envelope: GFRequestEnvelope)

## 请求开始重放。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @param envelope: 请求描述的隔离副本；监听器修改不会写回内部队列。
signal request_started(envelope: GFRequestEnvelope)

## 请求成功完成。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @param envelope: 请求描述的隔离副本；监听器修改不会写回内部队列。
## [br]
## @param result: transport 返回结果的隔离副本；监听器修改不会写回内部状态。
## [br]
## @schema result: Dictionary，transport_callback 的回执含布尔 ok，true 表示已接受。
signal request_completed(envelope: GFRequestEnvelope, result: Dictionary)

## 请求失败。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @param envelope: 请求描述的隔离副本；监听器修改不会写回内部队列。
## [br]
## @param result: transport 返回结果的隔离副本；监听器修改不会写回内部状态。
## [br]
## @schema result: Dictionary，由 transport_callback 返回，包含 error 或 reason 字段。
signal request_failed(envelope: GFRequestEnvelope, result: Dictionary)

## 队列快照变化。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @param snapshot: 隔离的调试快照。
## [br]
## @schema snapshot: Dictionary，由 get_debug_snapshot() 返回的调试快照。
signal queue_changed(snapshot: Dictionary)

## 队列持久化操作失败。
## [br]
## @api public
## [br]
## @since 9.0.0
## [br]
## @param operation: 失败操作，当前为 save 或 load；load 包含恢复候选提升。
## [br]
## @param error: Godot 错误码。
## [br]
## @param path: 队列持久化路径。
signal persistence_failed(
	operation: StringName,
	error: Error,
	path: String
)


# --- 常量 ---

## 读取项目接收方的同步回执。
## [br]
## @api private
const _TRANSPORT_RECEIPT = preload("res://addons/gf/standard/utilities/io/gf_transport_receipt.gd")

## 持久化队列文件使用的格式版本号。
## [br]
## @api private
## [br]
const _STORAGE_VERSION: int = 3

## 持久化写入临时文件使用的后缀。
## [br]
## @api private
## [br]
const _TEMP_SUFFIX: String = ".tmp"

## 持久化事务备份文件使用的后缀。
## [br]
## @api private
## [br]
const _BACKUP_SUFFIX: String = ".bak"

## max_storage_bytes 的默认值（16 MiB）。
## [br]
## @api private
## [br]
const _DEFAULT_MAX_STORAGE_BYTES: int = 16 * 1024 * 1024

## 编码前值图允许的最大嵌套深度。
## [br]
## @api private
## [br]
const _PERSISTENCE_MAX_DEPTH: int = 64

## 编码前单个集合允许的最大元素数。
## [br]
## @api private
## [br]
const _PERSISTENCE_MAX_COLLECTION_ITEMS: int = 65_536

## 编码前字符串允许的最大字符数。
## [br]
## @api private
## [br]
const _PERSISTENCE_MAX_STRING_LENGTH: int = 65_536

## 编码前值图允许累计的最大节点数。
## [br]
## @api private
## [br]
const _PERSISTENCE_MAX_TOTAL_NODES: int = 1_000_000

## 编码前值图允许的最大估算工作量字节数。
## [br]
## @api private
## [br]
const _PERSISTENCE_MAX_ESTIMATED_BYTES: int = 64 * 1024 * 1024

## 值图预算中每个标量节点的固定估算字节数。
## [br]
## @api private
## [br]
const _PERSISTENCE_SCALAR_ESTIMATED_BYTES: int = 32

## 值图预算中每个集合节点的固定估算开销。
## [br]
## @api private
## [br]
const _PERSISTENCE_COLLECTION_ESTIMATED_BYTES: int = 64

## 将编码前结构预算放宽为 JSON 表示预算时使用的倍数。
## [br]
## @api private
## [br]
const _PERSISTENCE_JSON_CODEC_EXPANSION_FACTOR: int = 8

## JSON 编码标记校验采用的最大递归深度。
## [br]
## @api private
## [br]
const _PERSISTENCE_JSON_MAX_DEPTH: int = _PERSISTENCE_MAX_DEPTH * _PERSISTENCE_JSON_CODEC_EXPANSION_FACTOR + 32

## JSON 编码标记校验采用的最大累计节点数。
## [br]
## @api private
## [br]
const _PERSISTENCE_JSON_MAX_TOTAL_NODES: int = _PERSISTENCE_MAX_TOTAL_NODES * _PERSISTENCE_JSON_CODEC_EXPANSION_FACTOR

## JSON 编码标记校验采用的最大估算工作量字节数。
## [br]
## @api private
## [br]
const _PERSISTENCE_JSON_MAX_ESTIMATED_BYTES: int = (_PERSISTENCE_MAX_ESTIMATED_BYTES * _PERSISTENCE_JSON_CODEC_EXPANSION_FACTOR)

## max_storage_bytes 关闭时仍强制执行的原始存储文件上限（512 MiB）。
## [br]
## @api private
## [br]
const _PERSISTENCE_MAX_RAW_STORAGE_BYTES: int = _PERSISTENCE_JSON_MAX_ESTIMATED_BYTES


# --- 公共变量 ---

## 队列持久化路径。
## [br]
## @api public
var storage_path: String = "user://gf_request_outbox.json"

## init() 时是否自动读取持久化队列。
## [br]
## @api public
var auto_load_on_init: bool = true

## 队列变化后是否自动写入 storage_path。
## [br]
## @api public
var auto_persist: bool = true

## 最大等待队列长度；小于等于 0 表示不限制。
## [br]
## @api public
var max_queue_size: int = 128

## 新入队请求默认最大尝试次数；小于等于 0 表示不限制。
## [br]
## @api public
var default_max_attempts: int = 3

## 重试延迟序列，单位毫秒；超过长度后复用最后一个值。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @schema retry_delays_msec: Array，按毫秒记录的重试延迟列表。
var retry_delays_msec: Array[int] = [
	500,
	1000,
	2000,
	5000,
]

## 请求耗尽尝试次数后是否保留在失败列表中。
## [br]
## @api public
var keep_failed_requests: bool = true

## 失败列表最多保留数量；小于等于 0 表示不保留。
## [br]
## @api public
var max_failed_requests: int = 32

## 持久化事务允许的最大 UTF-8 JSON 字节数，默认 16 MiB。
##
## 保存和恢复候选都会执行该限制；小于等于 0 表示关闭可配置文件字节限制，但仍有
## 不可关闭的 512 MiB 原始恢复/编码安全上限。
## 保存结果超限时返回 ERR_OUT_OF_MEMORY，且不会提交临时事务或替换之前的
## 有效文件。JSON 编码前仍固定限制递归深度 64、单集合 65_536 项、单字符串
## 65_536 字符、累计 1_000_000 个值节点和 64 MiB 估算工作量；这些结构安全
## 上限不受 max_storage_bytes 是否关闭影响。
## [br]
## @api public
## [br]
## @since 10.0.0
var max_storage_bytes: int = _DEFAULT_MAX_STORAGE_BYTES

## 传输回调取得信封，返回含布尔 ok 的 Dictionary，或发出该字典作为唯一参数的 Signal。
## envelope 是隔离副本，回调修改不会写回内部队列。
## [br]
## @api public
## [br]
## @since 3.17.0
var transport_callback: Callable = Callable()

## 可选重放过滤回调，签名为 func(envelope: GFRequestEnvelope) -> bool。
## envelope 是隔离副本，回调修改不会写回内部队列。
## [br]
## @api public
## [br]
## @since 3.17.0
var replay_filter: Callable = Callable()


# --- 私有变量 ---

## 绑定当前传输回调与接收方的用途授权，仅在本次进程内有效。
## [br]
## @api private
var _delivery_grants: Dictionary = {}

## 内存中的待重放请求列表。
## [br]
## @api private
## [br]
var _queue: Array[GFRequestEnvelope] = []

## 按配置保留的失败请求列表。
## [br]
## @api private
## [br]
var _failed_requests: Array[GFRequestEnvelope] = []

## 防止同时启动多个 replay() 调用的运行状态标记。
## [br]
## @api private
## [br]
var _is_replaying: bool = false

## 标记工具已释放；释放后入队会被拒绝，等待中的重放会中断。
## [br]
## @api private
## [br]
var _disposed: bool = false

## 重放失效代数；重放挂起期间变化时，返回后的续段会停止处理。
## [br]
## @api private
## [br]
var _replay_generation: int = 0

## 最近一次保存或读取记录的 Godot 错误码。
## [br]
## @api private
## [br]
var _last_persistence_error: Error = OK

## 每次内存队列状态变更时递增的版本号。
## [br]
## @api private
## [br]
var _queue_revision: int = 0

## 最近一次持久化证明对应的队列版本号。
## [br]
## @api private
## [br]
var _persisted_revision: int = 0

## 最近一次持久化证明对应的 storage_path。
## [br]
## @api private
## [br]
var _persisted_storage_path: String = "user://gf_request_outbox.json"

## 最近一次保存或读取证明采用的规范化状态文本。
## [br]
## @api private
## [br]
var _persisted_state_text: String = ""

## 防止 persistence_failed 信号监听器递归触发同一信号。
## [br]
## @api private
## [br]
var _is_emitting_persistence_failure: bool = false

## 在组合操作期间暂时抑制 persistence_failed 信号的状态标记。
## [br]
## @api private
## [br]
var _suppress_persistence_failure_signal: bool = false


# --- GF 生命周期方法 ---

## 初始化请求 Outbox，并按配置读取持久化队列。
## [br]
## @api public
func init() -> void:
	ignore_pause = true
	_disposed = false
	if auto_load_on_init:
		var _load_error: Error = load_queue()


## 按配置保存队列并清理运行时状态。
## [br]
## @api public
func dispose() -> void:
	_delivery_grants.clear()
	_invalidate_replay()
	_disposed = true
	if auto_persist:
		var _save_error: Error = save_queue()
	_queue.clear()
	_failed_requests.clear()
	_mark_queue_changed()
	_is_replaying = false


# --- 公共方法 ---

## 将指定用途的待发送信封绑定到当前传输和授权接收方。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param purpose: 信封要求的发送用途。
## [br]
## @param grant: 项目签发的授权，传入 null 时解除绑定。
## [br]
## @param receiver: 当前传输转交的最终接收方，省略时使用传输回调本身。
func set_delivery_grant(
	purpose: StringName,
	grant: GFReportDeliveryGrant,
	receiver: Callable = Callable()
) -> void:
	if grant == null:
		var _removed: bool = _delivery_grants.erase(purpose)
	else:
		_delivery_grants[purpose] = {
			"route": transport_callback,
			"receiver": receiver if receiver.is_valid() else transport_callback,
			"grant": grant,
		}


## 创建并入队一个请求。
## [br]
## @api public
## [br]
## @param method: HTTPClient.Method 数值。
## [br]
## @param url: 请求目标地址或项目自定义端点。
## [br]
## @param body: 请求载荷。
## [br]
## @param headers: 请求 Header。
## [br]
## @param metadata: 项目自定义元数据。
## [br]
## @return 入队成功时返回请求描述；失败返回 null。
## [br]
## @schema body: Dictionary，项目传输层持有的请求载荷。
## [br]
## @schema metadata: Dictionary，随请求持久化的项目侧元数据。
func enqueue_request(
	method: int,
	url: String,
	body: Dictionary = {},
	headers: PackedStringArray = PackedStringArray(),
	metadata: Dictionary = {}
) -> GFRequestEnvelope:
	var envelope: GFRequestEnvelope = GFRequestEnvelope.new(
		method,
		url,
		body,
		headers,
		metadata
	)
	envelope.max_attempts = default_max_attempts
	return envelope if enqueue(envelope) else null


## 入队时捕获请求快照。调用方可以继续修改自己的信封，队列持有本次已接受的内容与交付约束。
## [br]
## @api public
## [br]
## @since 2.6.0
## [br]
## @param envelope: 请求描述。
## [br]
## @return 入队成功返回 true。
func enqueue(envelope: GFRequestEnvelope) -> bool:
	if _disposed:
		return false
	if envelope == null or not envelope.is_valid():
		return false
	if max_queue_size > 0 and _queue.size() >= max_queue_size:
		return false

	_prepare_envelope_identity(envelope)
	var queued: GFRequestEnvelope = envelope.duplicate_request()
	_queue.append(queued)
	request_enqueued.emit(queued.duplicate_request())
	_persist_and_emit_changed()
	return true


## 以隔离快照入队请求，并返回内存与持久化结果。
##
## 该入口不会把调用方持有的 envelope 直接放入内部队列。require_persistence=true 时，
## 会先验证 body 与 metadata 可由 GFVariantJsonCodec 无损往返；Object、Callable、
## Signal、RID、循环集合、超过固定结构安全预算和其他不支持值会在修改队列前被
## 拒绝。保存失败会回滚本次入队；false 时保持普通 enqueue() 的内存接受语义。
## [br]
## 通知监听器返回后会复核精确请求仍由队列持有且可靠状态有效。本次事务固定使用
## 调用开始时的 storage_path，同步通知中的路径改写不会改变事务目标；同步清空、
## 移除、释放或重新加载导致交接失效时返回 ok=false、reason=enqueue_invalidated，
## 并补偿保存当前队列状态。
## [br]
## @api public
## [br]
## @since 10.0.0
## [br]
## @param envelope: 请求描述；内部只保存它的深副本。
## [br]
## @param require_persistence: 是否要求本次请求可靠写入 storage_path。
## [br]
## @return 入队报告。
## [br]
## @schema return: Dictionary，包含 ok、status、reason、envelope、persisted 和 persistence_error。
func enqueue_with_report(envelope: GFRequestEnvelope, require_persistence: bool = false) -> Dictionary:
	if _disposed:
		return _make_enqueue_report(
			false,
			&"rejected",
			&"disposed"
		)
	if envelope == null or not envelope.is_valid():
		return _make_enqueue_report(
			false,
			&"rejected",
			&"invalid_envelope"
		)
	if max_queue_size > 0 and _queue.size() >= max_queue_size:
		return _make_enqueue_report(
			false,
			&"rejected",
			&"queue_full"
		)
	if (
		require_persistence
		and not _validate_persistable_envelope(
			envelope,
			_make_persistence_validation_state()
		)
	):
		return _make_enqueue_report(
			false,
			&"rejected",
			&"non_persistable_envelope"
		)

	var receipt_storage_path: String = storage_path
	var persist_on_enqueue: bool = require_persistence or auto_persist
	var queued_envelope: GFRequestEnvelope = envelope.duplicate_request()
	_prepare_envelope_identity(queued_envelope)
	var previous_queue_revision: int = _queue_revision
	var previous_persisted_revision: int = _persisted_revision
	var previous_persisted_storage_path: String = _persisted_storage_path
	var previous_persisted_state_text: String = _persisted_state_text
	_queue.append(queued_envelope)
	_mark_queue_changed()

	var persistence_error: Error = OK
	if require_persistence:
		var previous_suppression: bool = _suppress_persistence_failure_signal
		_suppress_persistence_failure_signal = true
		persistence_error = save_queue()
		_suppress_persistence_failure_signal = previous_suppression
	elif auto_persist:
		persistence_error = save_queue()
	if require_persistence and persistence_error != OK:
		var queued_index: int = _find_queue_index(queued_envelope)
		if queued_index >= 0:
			_queue.remove_at(queued_index)
		_queue_revision = previous_queue_revision
		_persisted_revision = previous_persisted_revision
		_persisted_storage_path = previous_persisted_storage_path
		_persisted_state_text = previous_persisted_state_text
		if not _suppress_persistence_failure_signal:
			_emit_persistence_failure(&"save", persistence_error)
		return _make_enqueue_report(
			false,
			&"rejected",
			&"persistence_failed",
			null,
			persistence_error
		)

	request_enqueued.emit(queued_envelope.duplicate_request())
	queue_changed.emit(get_debug_snapshot())
	if persist_on_enqueue and storage_path != receipt_storage_path:
		storage_path = receipt_storage_path
	if (
		_disposed
		or _find_queue_index(queued_envelope) < 0
		or (
			require_persistence
			and not _has_current_persistence_proof(receipt_storage_path)
		)
	):
		var compensation_error: Error = OK
		if persist_on_enqueue and persistence_error == OK:
			compensation_error = _checkpoint_enqueue_state_at(receipt_storage_path)
		if (
			compensation_error == OK
			and not _disposed
			and storage_path == receipt_storage_path
			and _find_queue_index(queued_envelope) >= 0
			and (
				not require_persistence
				or _has_current_persistence_proof(receipt_storage_path)
			)
		):
			return _make_enqueue_report(
				true,
				&"enqueued",
				&"",
				queued_envelope,
				OK
			)
		return _make_enqueue_report(
			false,
			&"rejected",
			&"enqueue_invalidated",
			null,
			compensation_error
		)
	return _make_enqueue_report(
		true,
		&"enqueued",
		&"",
		queued_envelope,
		persistence_error
	)


## 重放可尝试的请求；恢复出的已耗尽 pending 会直接迁移到失败列表而不再次发送。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @param max_count: 最多处理数量；小于等于 0 表示不限制。
## [br]
## @return 重放报告。
## [br]
## @schema return: Dictionary，包含 ok、processed、succeeded、failed、recovered_exhausted、skipped、pending、failed_stored、reason 和 persistence_error。
func replay(max_count: int = 0) -> Dictionary:
	var report: Dictionary = {
		"ok": true,
		"processed": 0,
		"succeeded": 0,
		"failed": 0,
		"recovered_exhausted": 0,
		"skipped": 0,
		"pending": _queue.size(),
		"failed_stored": _failed_requests.size(),
		"reason": "",
		"persistence_error": OK,
	}
	if not transport_callback.is_valid():
		report["ok"] = false
		report["reason"] = "missing_transport"
		return report
	if _is_replaying:
		report["ok"] = false
		report["reason"] = "replay_in_progress"
		return report

	_is_replaying = true
	var replay_generation: int = _replay_generation
	var index: int = 0
	while index < _queue.size():
		if _is_replay_invalid(replay_generation):
			return _make_interrupted_replay_report(report, replay_generation)
		if max_count > 0 and _get_report_count(report, "processed") >= max_count:
			break

		var envelope: GFRequestEnvelope = _queue[index]
		if envelope != null and envelope.is_exhausted():
			_queue.remove_at(index)
			_store_failed_request(envelope)
			_mark_queue_changed()
			_increment_report_count(report, "recovered_exhausted")
			if not _checkpoint_replay_state(report):
				return _make_persistence_failed_replay_report(report)
			continue
		var can_replay: bool = _can_replay_envelope(
			envelope,
			_get_unix_time_msec()
		)
		if _is_replay_invalid(replay_generation):
			return _make_interrupted_replay_report(report, replay_generation)
		var filtered_queue_index: int = _find_queue_index(envelope)
		if filtered_queue_index < 0:
			index = mini(
				index,
				_queue.size()
			)
			continue
		if not can_replay or not _may_deliver(envelope):
			_increment_report_count(report, "skipped")
			index = filtered_queue_index + 1
			continue

		request_started.emit(envelope.duplicate_request())
		if _is_replay_invalid(replay_generation):
			return _make_interrupted_replay_report(report, replay_generation)
		var started_queue_index: int = _find_queue_index(envelope)
		if started_queue_index < 0:
			index = mini(
				index,
				_queue.size()
			)
			continue
		index = started_queue_index
		if not _may_deliver(envelope):
			_increment_report_count(report, "skipped")
			index += 1
			continue
		_increment_report_count(report, "processed")
		envelope.mark_attempt()
		_mark_queue_changed()
		var result: Dictionary = await _call_transport(envelope)
		if _is_replay_invalid(replay_generation):
			return _make_interrupted_replay_report(report, replay_generation)
		var queue_index: int = _find_queue_index(envelope)
		if GFVariantData.get_option_bool(result, "ok"):
			envelope.mark_success()
			if queue_index >= 0:
				_queue.remove_at(queue_index)
				index = queue_index
			else:
				index = mini(
					index,
					_queue.size()
				)
			_mark_queue_changed()
			_increment_report_count(report, "succeeded")
			var success_checkpoint_ok: bool = _checkpoint_replay_state(report)
			request_completed.emit(
				envelope.duplicate_request(),
				result.duplicate(true)
			)
			if _is_replay_invalid(replay_generation):
				return _make_interrupted_replay_report(report, replay_generation)
			if not success_checkpoint_ok:
				return _make_persistence_failed_replay_report(report)
			continue

		_increment_report_count(report, "failed")
		envelope.mark_failure(
			_get_result_error_text(result),
			_get_retry_delay_msec(envelope.attempt_count)
		)
		var exhausted: bool = envelope.is_exhausted()
		if exhausted and queue_index >= 0:
			_queue.remove_at(queue_index)
			index = queue_index
			_store_failed_request(envelope)
		elif queue_index >= 0:
			index = queue_index + 1
		else:
			index = mini(
				index,
				_queue.size()
			)
		if queue_index >= 0:
			_mark_queue_changed()
		var failure_checkpoint_ok: bool = true
		if queue_index >= 0:
			failure_checkpoint_ok = _checkpoint_replay_state(report)
		request_failed.emit(
			envelope.duplicate_request(),
			result.duplicate(true)
		)
		if _is_replay_invalid(replay_generation):
			return _make_interrupted_replay_report(report, replay_generation)
		if not failure_checkpoint_ok:
			return _make_persistence_failed_replay_report(report)
		if exhausted:
			continue
		var current_queue_index: int = _find_queue_index(envelope)
		if current_queue_index >= 0:
			index = current_queue_index + 1
		elif queue_index >= 0:
			index = mini(
				queue_index,
				_queue.size()
			)
		else:
			index = mini(
				index,
				_queue.size()
			)

	report["pending"] = _queue.size()
	report["failed_stored"] = _failed_requests.size()
	_is_replaying = false
	queue_changed.emit(get_debug_snapshot())
	return report


## 移除指定请求。
## [br]
## @api public
## [br]
## @param request_id: 请求标识。
## [br]
## @return 移除成功返回 true。
func remove_request(request_id: StringName) -> bool:
	for index: int in range(_queue.size()):
		if _queue[index].request_id == request_id:
			_queue.remove_at(index)
			_persist_and_emit_changed()
			return true
	return false


## 清空等待队列。
## [br]
## @api public
func clear_queue() -> void:
	_invalidate_replay()
	_queue.clear()
	_persist_and_emit_changed()


## 清空失败请求列表。
## [br]
## @api public
func clear_failed_requests() -> void:
	_failed_requests.clear()
	_persist_and_emit_changed()


## 获取等待队列长度。
## [br]
## @api public
## [br]
## @return 队列长度。
func get_queue_size() -> int:
	return _queue.size()


## 获取失败请求数量。
## [br]
## @api public
## [br]
## @return 失败请求数量。
func get_failed_request_count() -> int:
	return _failed_requests.size()


## 获取等待请求副本。
## [br]
## @api public
## [br]
## @return 请求副本数组。
## [br]
## @schema return: Array，当前等待重放的 GFRequestEnvelope 副本。
func get_pending_requests() -> Array[GFRequestEnvelope]:
	var result: Array[GFRequestEnvelope] = []
	for envelope: GFRequestEnvelope in _queue:
		result.append(envelope.duplicate_request())
	return result


## 获取失败请求副本。
## [br]
## @api public
## [br]
## @return 失败请求副本数组。
## [br]
## @schema return: Array，重试耗尽后保存的 GFRequestEnvelope 副本。
func get_failed_requests() -> Array[GFRequestEnvelope]:
	var result: Array[GFRequestEnvelope] = []
	for envelope: GFRequestEnvelope in _failed_requests:
		result.append(envelope.duplicate_request())
	return result


## 以同目录临时文件校验、旧文件备份和原子替换保存队列到 storage_path。
## 不可无损编码的值图返回 ERR_INVALID_DATA；超过 max_storage_bytes 返回
## ERR_OUT_OF_MEMORY；两者都不会替换之前的有效事务。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @return Godot 错误码。
func save_queue() -> Error:
	if storage_path.is_empty():
		return _record_persistence_result(&"save", ERR_INVALID_PARAMETER)
	if not _is_allowed_storage_path(storage_path):
		return _record_persistence_result(&"save", ERR_UNAUTHORIZED)
	if not _validate_persistable_queue():
		return _record_persistence_result(&"save", ERR_INVALID_DATA)

	var base_dir: String = storage_path.get_base_dir()
	if not base_dir.is_empty() and base_dir != "user://":
		var dir_error: Error = DirAccess.make_dir_recursive_absolute(base_dir)
		if dir_error != OK:
			return _record_persistence_result(&"save", dir_error)

	var data: Variant = GFVariantJsonCodec.variant_to_json_compatible(_to_storage_dict())
	var text: String = JSON.stringify(data, "\t") + "\n"
	var text_bytes: int = text.to_utf8_buffer().size()
	if (
		text_bytes > _PERSISTENCE_MAX_RAW_STORAGE_BYTES
		or (
			max_storage_bytes > 0
			and text_bytes > max_storage_bytes
		)
	):
		return _record_persistence_result(&"save", ERR_OUT_OF_MEMORY)
	return _record_persistence_result(
		&"save",
		_write_storage_transaction(text),
		text
	)


## 从 storage_path 读取队列；正式文件缺失或损坏时会尝试有效临时文件与备份。
## 所有候选都受 max_storage_bytes 与不可关闭的原始输入上限限制；读取长度变化、
## 非规范 typed marker、解析或预算失败都不会替换当前内存状态。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @return Godot 错误码。
func load_queue() -> Error:
	if storage_path.is_empty():
		return _record_persistence_result(&"load", ERR_INVALID_PARAMETER)
	if not _is_allowed_storage_path(storage_path):
		return _record_persistence_result(&"load", ERR_UNAUTHORIZED)

	var recovery_report: Dictionary = _load_storage_with_recovery()
	if not GFVariantData.get_option_bool(recovery_report, "found"):
		_commit_loaded_state([], [])
		_last_persistence_error = OK
		_set_persistence_proof(
			storage_path,
			_serialize_current_queue_state()
		)
		queue_changed.emit(get_debug_snapshot())
		return OK
	if not GFVariantData.get_option_bool(recovery_report, "ok"):
		var recovery_error: Error = GFVariantData.get_option_int(
			recovery_report,
			"error",
			ERR_PARSE_ERROR
		) as Error
		return _record_persistence_result(&"load", recovery_error)

	var pending: Array[GFRequestEnvelope] = _get_parsed_envelopes(recovery_report, "pending")
	var failed: Array[GFRequestEnvelope] = _get_parsed_envelopes(recovery_report, "failed")
	_commit_loaded_state(pending, failed)
	_last_persistence_error = OK
	_set_persistence_proof(
		storage_path,
		_serialize_current_queue_state()
	)
	queue_changed.emit(get_debug_snapshot())
	return OK


## 获取调试快照。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @return 调试快照。
## [br]
## @schema return: Dictionary，包含存储设置、队列计数、传输可用性、last_persistence_error、is_persisted 和请求 ID 列表。
func get_debug_snapshot() -> Dictionary:
	return {
		"storage_path": storage_path,
		"auto_persist": auto_persist,
		"max_queue_size": max_queue_size,
		"max_storage_bytes": max_storage_bytes,
		"default_max_attempts": default_max_attempts,
		"pending_count": _queue.size(),
		"failed_count": _failed_requests.size(),
		"last_persistence_error": _last_persistence_error,
		"is_persisted": _has_current_persistence_proof(),
		"has_transport": transport_callback.is_valid(),
		"pending_request_ids": _get_request_ids(_queue),
		"failed_request_ids": _get_request_ids(_failed_requests),
	}


# --- 私有/辅助方法 ---

## 读取报告计数字段；字段缺失或无法转为整数时由访问器返回默认值 0。
## [br]
## @api private
## [br]
func _get_report_count(report: Dictionary, key: String) -> int:
	return GFVariantData.get_option_int(report, key)


## 增加重放代数并清除当前重放标记，使挂起调用返回后识别失效。
## [br]
## @api private
## [br]
func _invalidate_replay() -> void:
	_replay_generation += 1
	_is_replaying = false


## 当前已释放或捕获的重放代数已变化时返回 true。
## [br]
## @api private
## [br]
func _is_replay_invalid(replay_generation: int) -> bool:
	return _disposed or replay_generation != _replay_generation


## 将报告标为释放或重放失效，并刷新待处理数与失败保存数。
## [br]
## @api private
## [br]
func _make_interrupted_replay_report(report: Dictionary, replay_generation: int) -> Dictionary:
	report["ok"] = false
	report["pending"] = _queue.size()
	report["failed_stored"] = _failed_requests.size()
	report["reason"] = "disposed" if _disposed else "replay_invalidated"
	if replay_generation == _replay_generation:
		_is_replaying = false
	return report


## 将报告标为持久化失败，附上最近错误并结束重放状态。
## [br]
## @api private
## [br]
func _make_persistence_failed_replay_report(report: Dictionary) -> Dictionary:
	report["ok"] = false
	report["pending"] = _queue.size()
	report["failed_stored"] = _failed_requests.size()
	report["reason"] = "persistence_failed"
	report["persistence_error"] = _last_persistence_error
	_is_replaying = false
	return report


## 将报告中指定计数字段递增一。
## [br]
## @api private
## [br]
func _increment_report_count(report: Dictionary, key: String) -> void:
	report[key] = _get_report_count(report, key) + 1


## 读取 error 文本；缺少时使用 reason，再缺少时使用 request_failed。
## [br]
## @api private
## [br]
func _get_result_error_text(result: Dictionary) -> String:
	var fallback: String = GFVariantData.get_option_string(
		result,
		"reason",
		"request_failed"
	)
	return GFVariantData.get_option_string(
		result,
		"error",
		fallback
	)


## 先检查请求重试时间与次数，再用隔离副本调用可选重放过滤器。
## [br]
## @api private
## [br]
func _can_replay_envelope(envelope: GFRequestEnvelope, now_unix_msec: int) -> bool:
	if envelope == null or not envelope.can_attempt(now_unix_msec):
		return false
	if replay_filter.is_valid():
		return GFVariantData.to_bool(replay_filter.call(envelope.duplicate_request()))
	return true


## 读取信封要求的用途。授权来自当前项目，磁盘上仅保存用途和报告标识。
## [br]
## @api private
func _may_deliver(envelope: GFRequestEnvelope) -> bool:
	if envelope == null or not envelope.is_valid():
		return false
	var purpose: StringName = envelope.delivery_purpose
	if purpose == &"":
		return true
	var binding: Dictionary = GFVariantData.get_option_dictionary(_delivery_grants, purpose)
	var grant: Variant = binding.get("grant")
	var receiver: Variant = binding.get("receiver")
	if (
		not grant is GFReportDeliveryGrant
		or not receiver is Callable
		or binding.get("route") != transport_callback
	):
		return false
	var live_grant: GFReportDeliveryGrant = grant
	var destination: Callable = receiver
	return live_grant.allows(
		destination,
		purpose,
		envelope.delivery_id
	)


## 将请求副本交给 transport；返回 Signal 时等待其发出值，再统一规范化。
## [br]
## @api private
## [br]
func _call_transport(envelope: GFRequestEnvelope) -> Dictionary:
	var value: Variant = transport_callback.call(envelope.duplicate_request())
	if value is Signal:
		var transport_signal: Signal = value
		value = await transport_signal
	return _TRANSPORT_RECEIPT.read(value)


## 按对象身份查找队列中同一个请求实例，不按字段值匹配。
## [br]
## @api private
## [br]
func _find_queue_index(envelope: GFRequestEnvelope) -> int:
	for index: int in range(_queue.size()):
		if is_same(
			_queue[index],
			envelope
		):
			return index
	return -1


## 补齐缺失的请求 ID、幂等键和创建时间，不覆盖已有值。
## [br]
## @api private
## [br]
func _prepare_envelope_identity(envelope: GFRequestEnvelope) -> void:
	if envelope.request_id == &"":
		envelope.request_id = StringName(_generate_request_id())
	if envelope.idempotency_key.is_empty():
		envelope.idempotency_key = String(envelope.request_id)
	if envelope.created_at_unix <= 0:
		envelope.created_at_unix = int(Time.get_unix_time_from_system())


## 构造入队报告，并附上 envelope 副本及当前持久化证明状态。
## [br]
## @api private
## [br]
func _make_enqueue_report(
	ok: bool,
	status: StringName,
	reason: StringName,
	envelope: GFRequestEnvelope = null,
	persistence_error: Error = OK
) -> Dictionary:
	return {
		"ok": ok,
		"status": status,
		"reason": reason,
		"envelope": envelope.duplicate_request() if envelope != null else null,
		"persisted": ok and _has_current_persistence_proof(),
		"persistence_error": persistence_error,
	}


## 暂时将保存目标切到指定路径并抑制失败信号，保存后恢复原配置。
## [br]
## @api private
## [br]
func _checkpoint_enqueue_state_at(path: String) -> Error:
	var configured_path: String = storage_path
	var previous_suppression: bool = _suppress_persistence_failure_signal
	storage_path = path
	_suppress_persistence_failure_signal = true
	var checkpoint_error: Error = save_queue()
	_suppress_persistence_failure_signal = previous_suppression
	storage_path = configured_path
	return checkpoint_error


## 创建累计节点、估算字节数、活动集合与预算上限的校验状态字典。
## [br]
## @api private
## [br]
func _make_persistence_validation_state(
	max_depth: int = _PERSISTENCE_MAX_DEPTH,
	max_total_nodes: int = _PERSISTENCE_MAX_TOTAL_NODES,
	max_estimated_bytes: int = _PERSISTENCE_MAX_ESTIMATED_BYTES
) -> Dictionary:
	return {
		"nodes": 0,
		"estimated_bytes": 0,
		"active": [],
		"max_depth": max_depth,
		"max_total_nodes": max_total_nodes,
		"max_estimated_bytes": max_estimated_bytes,
	}


## 使用同一组安全预算检查等待队列和失败列表中的所有请求。
## [br]
## @api private
## [br]
func _validate_persistable_queue() -> bool:
	return _validate_persistable_envelope_arrays(_queue, _failed_requests)


## 从根集合预算开始，累计校验 pending 与 failed 中的每个请求。
## [br]
## @api private
## [br]
func _validate_persistable_envelope_arrays(pending: Array[GFRequestEnvelope], failed: Array[GFRequestEnvelope]) -> bool:
	var state: Dictionary = _make_persistence_validation_state()
	if not _reserve_persistence_budget(
		state,
		1,
		_PERSISTENCE_COLLECTION_ESTIMATED_BYTES
	):
		return false
	for envelope: GFRequestEnvelope in pending:
		if not _validate_persistable_envelope(envelope, state):
			return false
	for envelope: GFRequestEnvelope in failed:
		if not _validate_persistable_envelope(envelope, state):
			return false
	return true


## 检查请求非空、文本字段预算及 headers、body、metadata 的可编码值。
## [br]
## @api private
## [br]
func _validate_persistable_envelope(envelope: GFRequestEnvelope, state: Dictionary) -> bool:
	if envelope == null:
		return false
	if not _reserve_persistence_budget(
		state,
		1,
		_PERSISTENCE_COLLECTION_ESTIMATED_BYTES
	):
		return false
	for text: String in [
		String(envelope.request_id),
		envelope.url,
		envelope.idempotency_key,
		String(envelope.request_kind),
		String(envelope.delivery_purpose),
		envelope.delivery_id,
		envelope.last_error,
	]:
		if not _validate_persistence_text(text, state):
			return false
	if not _validate_persistable_value(
		envelope.headers,
		0,
		state
	):
		return false
	if not _validate_persistable_value(
		envelope.body,
		0,
		state
	):
		return false
	return _validate_persistable_value(
		envelope.metadata,
		0,
		state
	)


## 递归限制持久化值的类型、深度、集合大小、循环引用、节点数与估算字节数。
## 字典键不能是集合或 packed 数组；不支持的 Variant 类型返回 false。
## [br]
## @api private
## [br]
func _validate_persistable_value(
	value: Variant,
	depth: int,
	state: Dictionary,
	is_dictionary_key: bool = false
) -> bool:
	if (
		depth
		> (
			GFVariantData.get_option_int(
				state,
				"max_depth",
				_PERSISTENCE_MAX_DEPTH
			)
		)
	):
		return false
	var value_type: int = typeof(value)
	match value_type:
		TYPE_NIL, TYPE_BOOL, TYPE_INT, TYPE_FLOAT:
			return _reserve_persistence_budget(
				state,
				1,
				_PERSISTENCE_SCALAR_ESTIMATED_BYTES
			)
		TYPE_STRING, TYPE_STRING_NAME, TYPE_NODE_PATH:
			return _validate_persistence_text(
				str(value),
				state
			)
		TYPE_VECTOR2, \
		TYPE_VECTOR2I, \
		TYPE_VECTOR3, \
		TYPE_VECTOR3I, \
		TYPE_VECTOR4, \
		TYPE_VECTOR4I, \
		TYPE_RECT2, \
		TYPE_RECT2I, \
		TYPE_COLOR, \
		TYPE_PLANE, \
		TYPE_QUATERNION, \
		TYPE_AABB, \
		TYPE_BASIS, \
		TYPE_TRANSFORM2D, \
		TYPE_TRANSFORM3D:
			return _reserve_persistence_budget(
				state,
				1,
				_PERSISTENCE_SCALAR_ESTIMATED_BYTES
			)
		TYPE_ARRAY:
			if is_dictionary_key:
				return false
			var array: Array = value
			if array.size() > _PERSISTENCE_MAX_COLLECTION_ITEMS:
				return false
			if _is_active_persistence_collection(array, state):
				return false
			if not _reserve_persistence_budget(
				state,
				1,
				_PERSISTENCE_COLLECTION_ESTIMATED_BYTES
			):
				return false
			_push_active_persistence_collection(array, state)
			for item: Variant in array:
				if not _validate_persistable_value(
					item,
					depth + 1,
					state
				):
					_pop_active_persistence_collection(state)
					return false
			_pop_active_persistence_collection(state)
			return true
		TYPE_DICTIONARY:
			if is_dictionary_key:
				return false
			var dictionary: Dictionary = value
			if dictionary.size() > _PERSISTENCE_MAX_COLLECTION_ITEMS:
				return false
			if _is_active_persistence_collection(dictionary, state):
				return false
			if not _reserve_persistence_budget(
				state,
				1,
				_PERSISTENCE_COLLECTION_ESTIMATED_BYTES
			):
				return false
			_push_active_persistence_collection(dictionary, state)
			for key: Variant in dictionary.keys():
				if (
					not _validate_persistable_value(
						key,
						depth + 1,
						state,
						true
					)
					or not _validate_persistable_value(
						dictionary[key],
						depth + 1,
						state
					)
				):
					_pop_active_persistence_collection(state)
					return false
			_pop_active_persistence_collection(state)
			return true
		TYPE_PACKED_STRING_ARRAY:
			if is_dictionary_key:
				return false
			var string_values: PackedStringArray = value
			if string_values.size() > _PERSISTENCE_MAX_COLLECTION_ITEMS:
				return false
			if not _reserve_persistence_budget(
				state,
				1,
				_PERSISTENCE_COLLECTION_ESTIMATED_BYTES
			):
				return false
			for item: String in string_values:
				if not _validate_persistence_text(item, state):
					return false
			return true
		TYPE_PACKED_BYTE_ARRAY, \
		TYPE_PACKED_INT32_ARRAY, \
		TYPE_PACKED_INT64_ARRAY, \
		TYPE_PACKED_FLOAT32_ARRAY, \
		TYPE_PACKED_FLOAT64_ARRAY, \
		TYPE_PACKED_VECTOR2_ARRAY, \
		TYPE_PACKED_VECTOR3_ARRAY, \
		TYPE_PACKED_COLOR_ARRAY, \
		TYPE_PACKED_VECTOR4_ARRAY:
			if is_dictionary_key:
				return false
			var packed_size: int = len(value)
			if packed_size > _PERSISTENCE_MAX_COLLECTION_ITEMS:
				return false
			return _reserve_persistence_budget(
				state,
				1 + packed_size,
				_PERSISTENCE_COLLECTION_ESTIMATED_BYTES + packed_size * _get_persistence_packed_element_bytes(value_type)
			)
	return false


## 限制文本字符数，并将其节点数及 UTF-8 字节数计入累计预算。
## [br]
## @api private
## [br]
func _validate_persistence_text(value: String, state: Dictionary) -> bool:
	if value.length() > _PERSISTENCE_MAX_STRING_LENGTH:
		return false
	return _reserve_persistence_budget(
		state,
		1,
		_PERSISTENCE_SCALAR_ESTIMATED_BYTES + value.to_utf8_buffer().size()
	)


## 检查累计节点数和估算字节数是否超限；通过时才写回新计数。
## [br]
## @api private
## [br]
func _reserve_persistence_budget(
	state: Dictionary,
	node_count: int,
	estimated_bytes: int
) -> bool:
	if node_count < 0 or estimated_bytes < 0:
		return false
	var next_nodes: int = GFVariantData.get_option_int(state, "nodes") + node_count
	if (
		next_nodes
		> (
			GFVariantData.get_option_int(
				state,
				"max_total_nodes",
				_PERSISTENCE_MAX_TOTAL_NODES
			)
		)
	):
		return false
	var next_estimated_bytes: int = GFVariantData.get_option_int(state, "estimated_bytes") + estimated_bytes
	if (
		next_estimated_bytes
		> (
			GFVariantData.get_option_int(
				state,
				"max_estimated_bytes",
				_PERSISTENCE_MAX_ESTIMATED_BYTES
			)
		)
	):
		return false
	state["nodes"] = next_nodes
	state["estimated_bytes"] = next_estimated_bytes
	return true


## 返回各 packed 数组元素的估算字节数，未列出的类型使用标量预算。
## [br]
## @api private
## [br]
func _get_persistence_packed_element_bytes(value_type: int) -> int:
	match value_type:
		TYPE_PACKED_BYTE_ARRAY:
			return 1
		TYPE_PACKED_INT32_ARRAY, TYPE_PACKED_FLOAT32_ARRAY:
			return 4
		TYPE_PACKED_INT64_ARRAY, TYPE_PACKED_FLOAT64_ARRAY:
			return 8
		TYPE_PACKED_VECTOR2_ARRAY:
			return 16
		TYPE_PACKED_VECTOR3_ARRAY:
			return 24
		TYPE_PACKED_VECTOR4_ARRAY, TYPE_PACKED_COLOR_ARRAY:
			return 32
	return _PERSISTENCE_SCALAR_ESTIMATED_BYTES


## 按对象身份检查集合是否已在当前递归路径的活动集合栈中。
## [br]
## @api private
## [br]
func _is_active_persistence_collection(value: Variant, state: Dictionary) -> bool:
	var active_value: Variant = GFVariantData.get_option_value(
		state,
		"active",
		[]
	)
	if not (active_value is Array):
		return false
	var active: Array = active_value
	for candidate: Variant in active:
		if is_same(candidate, value):
			return true
	return false


## 将当前递归访问的集合压入预算状态中的活动集合栈。
## [br]
## @api private
## [br]
func _push_active_persistence_collection(value: Variant, state: Dictionary) -> void:
	var active: Array = _get_active_persistence_collections(state)
	active.append(value)
	state["active"] = active


## 从活动集合栈移除末项；栈为空时不作修改。
## [br]
## @api private
## [br]
func _pop_active_persistence_collection(state: Dictionary) -> void:
	var active: Array = _get_active_persistence_collections(state)
	if not active.is_empty():
		var _removed: Variant = active.pop_back()
	state["active"] = active


## 返回预算状态中的活动集合数组；字段无效时创建并存回空数组。
## [br]
## @api private
## [br]
func _get_active_persistence_collections(state: Dictionary) -> Array:
	var active_value: Variant = GFVariantData.get_option_value(
		state,
		"active",
		[]
	)
	if active_value is Array:
		var active: Array = active_value
		return active
	var fallback: Array = []
	state["active"] = fallback
	return fallback


## 按尝试次数选取重试延迟；空序列返回 0，索引夹在首末项且结果不小于 0。
## [br]
## @api private
## [br]
func _get_retry_delay_msec(attempt_count: int) -> int:
	if retry_delays_msec.is_empty():
		return 0
	var index: int = clampi(
		attempt_count - 1,
		0,
		retry_delays_msec.size() - 1
	)
	return maxi(
		retry_delays_msec[index],
		0
	)


## 按保留配置追加失败请求，并从队首移除超出上限的最旧项。
## [br]
## @api private
## [br]
func _store_failed_request(envelope: GFRequestEnvelope) -> void:
	if not keep_failed_requests or max_failed_requests <= 0:
		return
	_failed_requests.append(envelope)
	while _failed_requests.size() > max_failed_requests:
		_failed_requests.pop_front()


## 增加队列版本，按配置保存，然后发出当前调试快照。
## [br]
## @api private
## [br]
func _persist_and_emit_changed() -> void:
	_mark_queue_changed()
	if auto_persist:
		var _save_error: Error = save_queue()
	queue_changed.emit(get_debug_snapshot())


## 自动持久化关闭时直接成功；否则保存状态、更新报告并发出快照。
## [br]
## @api private
## [br]
func _checkpoint_replay_state(report: Dictionary) -> bool:
	if not auto_persist:
		return true
	var save_error: Error = save_queue()
	report["persistence_error"] = save_error
	queue_changed.emit(get_debug_snapshot())
	return save_error == OK


## 将等待和失败请求转换为带格式版本号的存储字典。
## [br]
## @api private
## [br]
func _to_storage_dict() -> Dictionary:
	var pending: Array[Dictionary] = []
	for envelope: GFRequestEnvelope in _queue:
		pending.append(_envelope_to_storage_dict(envelope))

	var failed: Array[Dictionary] = []
	for envelope: GFRequestEnvelope in _failed_requests:
		failed.append(_envelope_to_storage_dict(envelope))

	return {
		"version": _STORAGE_VERSION,
		"pending": pending,
		"failed": failed,
	}


## 将请求转成字典，并用 JSON codec 编码 body、metadata 及字典键。
## [br]
## @api private
## [br]
func _envelope_to_storage_dict(envelope: GFRequestEnvelope) -> Dictionary:
	var result: Dictionary = envelope.to_dict()
	var codec_options: Dictionary = { "encode_dictionary_keys": true, }
	result["body"] = GFVariantJsonCodec.variant_to_json_compatible(envelope.body, codec_options)
	result["metadata"] = GFVariantJsonCodec.variant_to_json_compatible(envelope.metadata, codec_options)
	return result


## 校验存储根字典的精确版本与字段，再解析两组请求并拒绝重复 ID 或超预算数据。
## [br]
## @api private
## [br]
func _parse_storage_dict(data: Dictionary) -> Dictionary:
	if (
		data.size() != 3
		or not data.has("version")
		or not data.has("pending")
		or not data.has("failed")
		or not _is_exact_json_integer(data["version"])
	):
		return { "ok": false }
	var version: int = GFVariantData.to_exact_int(
		data["version"],
		-1
	)
	if version != 2 and version != _STORAGE_VERSION:
		return { "ok": false }
	var pending_report: Dictionary = _parse_envelope_array(
		data["pending"],
		version,
		max_queue_size if max_queue_size > 0 else -1
	)
	if not GFVariantData.get_option_bool(pending_report, "ok"):
		return { "ok": false }
	var failed_report: Dictionary = _parse_envelope_array(
		data["failed"],
		version,
		maxi(max_failed_requests, 0)
	)
	if not GFVariantData.get_option_bool(failed_report, "ok"):
		return { "ok": false }
	var pending: Array[GFRequestEnvelope] = _get_parsed_envelopes(pending_report, "requests")
	var failed: Array[GFRequestEnvelope] = _get_parsed_envelopes(failed_report, "requests")
	if _has_duplicate_request_ids(pending, failed):
		return { "ok": false }
	if not _validate_persistable_envelope_arrays(pending, failed):
		return { "ok": false }
	return {
		"ok": true,
		"pending": pending,
		"failed": failed,
	}


## 解析有数量上限的请求数组，并验证每项结构、字段约束与方法名称一致性。
## [br]
## @api private
## [br]
func _parse_envelope_array(
	value: Variant,
	version: int,
	max_count: int
) -> Dictionary:
	if not (value is Array):
		return { "ok": false }
	var entries: Array = value
	if max_count >= 0 and entries.size() > max_count:
		return { "ok": false }
	var requests: Array[GFRequestEnvelope] = []
	for entry_value: Variant in entries:
		if not (entry_value is Dictionary):
			return { "ok": false }
		var entry: Dictionary = entry_value
		if version == 2 and not _migrate_v2_delivery(entry):
			return { "ok": false }
		if not _is_exact_stored_envelope(entry):
			return { "ok": false }
		var envelope: GFRequestEnvelope = GFRequestEnvelope.from_dict(entry)
		if (
			not envelope.is_valid()
			or envelope.request_id == &""
			or envelope.idempotency_key.is_empty()
			or envelope.attempt_count < 0
			or envelope.next_attempt_at_unix_msec < 0
			or envelope.get_method_name() != entry["method_name"]
		):
			return { "ok": false }
		requests.append(envelope)
	return { "ok": true, "requests": requests }


## 仅在解码旧存档时，把 v2 已生效的交付约束迁移到独立字段。
## [br]
## @api private
func _migrate_v2_delivery(entry: Dictionary) -> bool:
	if (
		entry.has("request_kind")
		or entry.has("delivery_purpose")
		or entry.has("delivery_id")
		or not entry.get("metadata") is Dictionary
	):
		return false
	var metadata: Dictionary = entry["metadata"]
	var kind: Variant = metadata.get("request_kind", "")
	if not (kind is String or kind is StringName):
		return false
	var purpose: Variant = metadata.get("delivery_purpose", "")
	if not (purpose is String or purpose is StringName):
		return false
	var delivery_id: Variant = ""
	if GFVariantData.to_text(kind) == "support_report":
		purpose = "support_report"
		var body: Dictionary = GFVariantData.get_option_dictionary(entry, "body")
		var report: Dictionary = GFVariantData.get_option_dictionary(body, "report")
		delivery_id = report.get("report_id")
		if not (delivery_id is String or delivery_id is StringName):
			return false
		var old_id: Variant = metadata.get("report_id", delivery_id)
		if not (old_id is String or old_id is StringName):
			return false
		if GFVariantData.to_text(delivery_id).is_empty() or GFVariantData.to_text(old_id) != GFVariantData.to_text(delivery_id):
			return false
	elif GFVariantData.to_text(purpose) != "":
		delivery_id = metadata.get("report_id", "")
		if not (delivery_id is String or delivery_id is StringName):
			return false
	entry["request_kind"] = GFVariantData.to_text(kind)
	entry["delivery_purpose"] = GFVariantData.to_text(purpose)
	entry["delivery_id"] = GFVariantData.to_text(delivery_id)
	var _old_kind: bool = metadata.erase("request_kind")
	var _old_purpose: bool = metadata.erase("delivery_purpose")
	return true


## 要求请求字典字段集合和 JSON 类型完全匹配，并检查必填值及 Header 类型。
## [br]
## @api private
## [br]
func _is_exact_stored_envelope(data: Dictionary) -> bool:
	var required_fields: PackedStringArray = PackedStringArray(
		[
			"request_id",
			"method",
			"method_name",
			"url",
			"body",
			"headers",
			"idempotency_key",
			"request_kind",
			"delivery_purpose",
			"delivery_id",
			"created_at_unix",
			"attempt_count",
			"max_attempts",
			"next_attempt_at_unix_msec",
			"last_error",
			"metadata",
		]
	)
	if data.size() != required_fields.size():
		return false
	for field_name: String in required_fields:
		if not data.has(field_name):
			return false
	if (
		typeof(data["request_id"]) != TYPE_STRING
		or typeof(data["method_name"]) != TYPE_STRING
		or typeof(data["url"]) != TYPE_STRING
		or not (data["body"] is Dictionary)
		or not (data["headers"] is Array)
		or typeof(data["request_kind"]) != TYPE_STRING
		or typeof(data["delivery_purpose"]) != TYPE_STRING
		or typeof(data["delivery_id"]) != TYPE_STRING
		or typeof(data["idempotency_key"]) != TYPE_STRING
		or typeof(data["last_error"]) != TYPE_STRING
		or not (data["metadata"] is Dictionary)
	):
		return false
	for integer_field: String in [
		"method",
		"created_at_unix",
		"attempt_count",
		"max_attempts",
		"next_attempt_at_unix_msec",
	]:
		if not _is_exact_json_integer(data[integer_field]):
			return false
	var request_id: String = data["request_id"]
	var url: String = data["url"]
	var idempotency_key: String = data["idempotency_key"]
	if (
		request_id.is_empty()
		or url.is_empty()
		or idempotency_key.is_empty()
		or GFVariantData.to_exact_int(
			data["created_at_unix"],
			0
		) <= 0
		or GFVariantData.to_exact_int(
			data["attempt_count"],
			-1
		) < 0
		or GFVariantData.to_exact_int(
			data["next_attempt_at_unix_msec"],
			-1
		) < 0
	):
		return false
	var headers: Array = data["headers"]
	for header: Variant in headers:
		if typeof(header) != TYPE_STRING:
			return false
	return true


## 接受整数，或有限、无小数且处于 JSON 安全整数范围内的浮点数。
## [br]
## @api private
## [br]
func _is_exact_json_integer(value: Variant) -> bool:
	if value is int:
		return true
	if not (value is float):
		return false
	var numeric_value: float = value
	return (
		is_finite(numeric_value)
		and numeric_value == floor(numeric_value)
		and absf(numeric_value) <= 9_007_199_254_740_991.0
	)


## 从报告字段中筛出 GFRequestEnvelope 实例并返回类型化数组。
## [br]
## @api private
## [br]
func _get_parsed_envelopes(report: Dictionary, key: String) -> Array[GFRequestEnvelope]:
	var result: Array[GFRequestEnvelope] = []
	var values: Variant = GFVariantData.get_option_value(
		report,
		key,
		[]
	)
	if not (values is Array):
		return result
	for value: Variant in values:
		if value is GFRequestEnvelope:
			result.append(value)
	return result


## 检查 pending 与 failed 两组请求之间是否有重复 request_id。
## [br]
## @api private
## [br]
func _has_duplicate_request_ids(pending: Array[GFRequestEnvelope], failed: Array[GFRequestEnvelope]) -> bool:
	var request_ids: Dictionary = {}
	for envelope: GFRequestEnvelope in pending:
		if request_ids.has(envelope.request_id):
			return true
		request_ids[envelope.request_id] = true
	for envelope: GFRequestEnvelope in failed:
		if request_ids.has(envelope.request_id):
			return true
		request_ids[envelope.request_id] = true
	return false


## 使旧重放失效后，用解析结果替换两组内存请求并递增队列版本。
## [br]
## @api private
## [br]
func _commit_loaded_state(pending: Array[GFRequestEnvelope], failed: Array[GFRequestEnvelope]) -> void:
	_invalidate_replay()
	_queue.clear()
	_failed_requests.clear()
	_queue.append_array(pending)
	_failed_requests.append_array(failed)
	_mark_queue_changed()


## 按输入顺序收集请求 ID 的字符串表示。
## [br]
## @api private
## [br]
func _get_request_ids(requests: Array[GFRequestEnvelope]) -> PackedStringArray:
	var result: PackedStringArray = PackedStringArray()
	for envelope: GFRequestEnvelope in requests:
		var _appended: bool = result.append(String(envelope.request_id))
	return result


## 组合 Unix 微秒、进程 ID 和随机整数生成 req_ 前缀请求 ID。
## [br]
## @api private
## [br]
func _generate_request_id() -> String:
	return (
		"req_%d_%d_%d"
		% [
			int(Time.get_unix_time_from_system() * 1000000.0),
			OS.get_process_id(),
			randi(),
		]
	)


## 仅接受非空 user:// 相对路径，并拒绝任一 .. 路径片段。
## [br]
## @api private
## [br]
func _is_allowed_storage_path(path: String) -> bool:
	var normalized_path: String = path.replace("\\", "/").strip_edges()
	if not normalized_path.begins_with("user://"):
		return false
	var relative_path: String = normalized_path.substr("user://".length())
	if relative_path.is_empty():
		return false
	for segment: String in relative_path.split("/", false):
		if segment == "..":
			return false
	return true


## 将文本交给 FileAccess.store_string；文件错误由调用方读取检查。
## [br]
## @api private
## [br]
func _store_string_checked(file: FileAccess, value: String) -> void:
	var store_result: Variant = file.store_string(value)
	if store_result != null:
		return


## 返回系统 Unix 时间的毫秒整数值。
## [br]
## @api private
## [br]
func _get_unix_time_msec() -> int:
	return int(Time.get_unix_time_from_system() * 1000.0)


## 将内存队列版本号递增一。
## [br]
## @api private
## [br]
func _mark_queue_changed() -> void:
	_queue_revision += 1


## 记录当前队列版本、存储路径和状态文本作为持久化证明。
## [br]
## @api private
## [br]
func _set_persistence_proof(path: String, state_text: String) -> void:
	_persisted_revision = _queue_revision
	_persisted_storage_path = path
	_persisted_state_text = state_text


## 将持久化版本设为 -1，并清空证明路径和状态文本。
## [br]
## @api private
## [br]
func _clear_persistence_proof() -> void:
	_persisted_revision = -1
	_persisted_storage_path = ""
	_persisted_state_text = ""


## 校验配置路径、已保存路径、队列版本、可编码性及序列化文本是否全部匹配。
## [br]
## @api private
## [br]
func _has_current_persistence_proof(path: String = storage_path) -> bool:
	if not (
		not path.is_empty()
		and storage_path == path
		and _persisted_storage_path == path
		and _persisted_revision == _queue_revision
	):
		return false
	if not _validate_persistable_queue():
		return false
	return _serialize_current_queue_state() == _persisted_state_text


## 将当前存储字典编码为缩进 JSON，并附加换行符。
## [br]
## @api private
## [br]
func _serialize_current_queue_state() -> String:
	var data: Variant = GFVariantJsonCodec.variant_to_json_compatible(_to_storage_dict())
	return JSON.stringify(data, "\t") + "\n"


## 更新最近错误；失败时清除证明并按抑制状态发信号，保存成功时记录证明。
## [br]
## @api private
## [br]
func _record_persistence_result(
	operation: StringName,
	error: Error,
	persisted_state_text: String = ""
) -> Error:
	_last_persistence_error = error
	if error != OK:
		_clear_persistence_proof()
		if not _suppress_persistence_failure_signal:
			_emit_persistence_failure(operation, error)
	elif operation == &"save":
		_set_persistence_proof(storage_path, persisted_state_text)
	return error


## 发出持久化失败信号，并以重入标记阻止监听器递归发信号。
## [br]
## @api private
## [br]
func _emit_persistence_failure(operation: StringName, error: Error) -> void:
	if _is_emitting_persistence_failure:
		return
	_is_emitting_persistence_failure = true
	persistence_failed.emit(
		operation,
		error,
		storage_path
	)
	_is_emitting_persistence_failure = false


## 写入并校验临时文件，再备份旧文件并重命名提交；失败时清理临时文件并尝试恢复备份。
## [br]
## @api private
## [br]
func _write_storage_transaction(text: String) -> Error:
	var temp_path: String = storage_path + _TEMP_SUFFIX
	var backup_path: String = storage_path + _BACKUP_SUFFIX
	var temp_cleanup_error: Error = _remove_file_if_exists(temp_path)
	if temp_cleanup_error != OK:
		return temp_cleanup_error

	var file: FileAccess = FileAccess.open(temp_path, FileAccess.WRITE)
	if file == null:
		return FileAccess.get_open_error()
	_store_string_checked(file, text)
	file.flush()
	var write_error: Error = file.get_error()
	file.close()
	if write_error != OK:
		var _failed_temp_cleanup: Error = _remove_file_if_exists(temp_path)
		return write_error

	var validation_report: Dictionary = _parse_storage_path(temp_path)
	if not GFVariantData.get_option_bool(validation_report, "ok"):
		var _invalid_temp_cleanup: Error = _remove_file_if_exists(temp_path)
		return ERR_FILE_CORRUPT

	var backed_up: bool = false
	if FileAccess.file_exists(storage_path):
		var backup_cleanup_error: Error = _remove_file_if_exists(backup_path)
		if backup_cleanup_error != OK:
			var _backup_cleanup_temp: Error = _remove_file_if_exists(temp_path)
			return backup_cleanup_error
		var backup_error: Error = DirAccess.rename_absolute(storage_path, backup_path)
		if backup_error != OK:
			var _backup_failed_temp_cleanup: Error = _remove_file_if_exists(temp_path)
			return backup_error
		backed_up = true

	var commit_error: Error = DirAccess.rename_absolute(temp_path, storage_path)
	if commit_error != OK:
		if backed_up and FileAccess.file_exists(backup_path):
			var _restore_error: Error = DirAccess.rename_absolute(backup_path, storage_path)
		var _commit_failed_temp_cleanup: Error = _remove_file_if_exists(temp_path)
		return commit_error

	var _stale_backup_cleanup: Error = _remove_file_if_exists(backup_path)
	return OK


## 按正式文件、临时文件、备份文件顺序读取首个有效候选并处理旧候选清理。
## 找到的候选均无效时返回解析失败；候选不存在时报告 found=false。
## [br]
## @api private
## [br]
func _load_storage_with_recovery() -> Dictionary:
	var temp_path: String = storage_path + _TEMP_SUFFIX
	var backup_path: String = storage_path + _BACKUP_SUFFIX
	var candidates: PackedStringArray = PackedStringArray()
	for path: String in [
		storage_path,
		temp_path,
		backup_path,
	]:
		if FileAccess.file_exists(path):
			var _appended: bool = candidates.append(path)
	if candidates.is_empty():
		return { "found": false, "ok": true }

	for candidate_path: String in candidates:
		var parse_report: Dictionary = _parse_storage_path(candidate_path)
		if not GFVariantData.get_option_bool(parse_report, "ok"):
			continue
		if candidate_path != storage_path:
			var recover_error: Error = _promote_recovery_candidate(candidate_path)
			if recover_error != OK:
				return {
					"found": true,
					"ok": false,
					"error": recover_error,
				}
		else:
			var _temp_cleanup: Error = _remove_file_if_exists(temp_path)
			var _backup_cleanup: Error = _remove_file_if_exists(backup_path)
		parse_report["found"] = true
		return parse_report
	return {
		"found": true,
		"ok": false,
		"error": ERR_PARSE_ERROR,
	}


## 按字节预算精确读取 UTF-8 JSON，校验结构预算与 codec 标记后解析请求状态。
## [br]
## @api private
## [br]
func _parse_storage_path(path: String) -> Dictionary:
	var file: FileAccess = FileAccess.open(path, FileAccess.READ)
	if file == null:
		return { "ok": false, "error": FileAccess.get_open_error() }
	var initial_length: int = file.get_length()
	var read_limit: int = (mini(max_storage_bytes, _PERSISTENCE_MAX_RAW_STORAGE_BYTES) if max_storage_bytes > 0 else _PERSISTENCE_MAX_RAW_STORAGE_BYTES)
	if initial_length < 0 or initial_length > read_limit:
		file.close()
		return { "ok": false, "error": ERR_OUT_OF_MEMORY }
	var raw_bytes: PackedByteArray = file.get_buffer(initial_length)
	var read_error: Error = file.get_error()
	var final_length: int = file.get_length()
	file.close()
	if read_error != OK:
		return { "ok": false, "error": read_error }
	if raw_bytes.size() != initial_length or final_length != initial_length:
		return { "ok": false, "error": ERR_PARSE_ERROR }
	var text: String = raw_bytes.get_string_from_utf8()
	if text.to_utf8_buffer() != raw_bytes:
		return { "ok": false, "error": ERR_PARSE_ERROR }

	var json: JSON = JSON.new()
	if json.parse(text) != OK:
		return { "ok": false, "error": ERR_PARSE_ERROR }
	var json_validation_state: Dictionary = _make_persistence_validation_state(
		_PERSISTENCE_JSON_MAX_DEPTH,
		_PERSISTENCE_JSON_MAX_TOTAL_NODES,
		_PERSISTENCE_JSON_MAX_ESTIMATED_BYTES
	)
	if not _validate_persistable_value(
		json.data,
		0,
		json_validation_state
	):
		return { "ok": false, "error": ERR_OUT_OF_MEMORY }
	if not _validate_canonical_json_codec_markers(json.data):
		return { "ok": false, "error": ERR_PARSE_ERROR }
	var data_value: Variant = GFVariantJsonCodec.json_compatible_to_variant(json.data)
	if not data_value is Dictionary:
		return { "ok": false, "error": ERR_PARSE_ERROR }
	var parse_report: Dictionary = _parse_storage_dict(GFVariantData.as_dictionary(data_value))
	if not GFVariantData.get_option_bool(parse_report, "ok"):
		return { "ok": false, "error": ERR_PARSE_ERROR }
	return parse_report


## 递归检查 JSON codec 标记；单键标记字典必须解码后重新编码为相同值。
## [br]
## @api private
## [br]
func _validate_canonical_json_codec_markers(value: Variant) -> bool:
	if value is Array:
		var array: Array = value
		for item: Variant in array:
			if not _validate_canonical_json_codec_markers(item):
				return false
		return true
	if not (value is Dictionary):
		return true
	var dictionary: Dictionary = value
	if dictionary.size() == 1 and dictionary.has(GFVariantJsonCodec.JSON_MARKER_KEY):
		var decoded: Variant = GFVariantJsonCodec.json_compatible_to_variant(dictionary)
		var canonical: Variant = GFVariantJsonCodec.variant_to_json_compatible(
			decoded,
			{ "encode_dictionary_keys": true, }
		)
		return _json_compatible_values_match(dictionary, canonical)
	for key: Variant in dictionary.keys():
		if not _validate_canonical_json_codec_markers(dictionary[key]):
			return false
	return true


## 深度受限地比较 JSON 值；数组按顺序比较，字典按键和值比较，有限数值跨 int/float 对比。
## [br]
## @api private
## [br]
func _json_compatible_values_match(
	left: Variant,
	right: Variant,
	depth: int = 0
) -> bool:
	if depth > _PERSISTENCE_JSON_MAX_DEPTH:
		return false
	if (
		(
			left is int
			or left is float
		)
		and (
			right is int
			or right is float
		)
	):
		var left_number: float = GFVariantData.to_float(left, NAN)
		var right_number: float = GFVariantData.to_float(right, NAN)
		return (
			is_finite(left_number)
			and is_finite(right_number)
			and left_number == right_number
		)
	if typeof(left) != typeof(right):
		return false
	if left is Array:
		var left_array: Array = left
		var right_array: Array = right
		if left_array.size() != right_array.size():
			return false
		for index: int in range(left_array.size()):
			if not _json_compatible_values_match(
				left_array[index],
				right_array[index],
				depth + 1
			):
				return false
		return true
	if left is Dictionary:
		var left_dictionary: Dictionary = left
		var right_dictionary: Dictionary = right
		if left_dictionary.size() != right_dictionary.size():
			return false
		for key: Variant in left_dictionary.keys():
			if (
				not right_dictionary.has(key)
				or not _json_compatible_values_match(
					left_dictionary[key],
					right_dictionary[key],
					depth + 1
				)
			):
				return false
		return true
	return left == right


## 删除现有正式文件后提升恢复候选，并清理其他临时及备份文件。
## [br]
## @api private
## [br]
func _promote_recovery_candidate(candidate_path: String) -> Error:
	var temp_path: String = storage_path + _TEMP_SUFFIX
	var backup_path: String = storage_path + _BACKUP_SUFFIX
	if FileAccess.file_exists(storage_path):
		var remove_error: Error = _remove_file_if_exists(storage_path)
		if remove_error != OK:
			return remove_error
	var promote_error: Error = DirAccess.rename_absolute(candidate_path, storage_path)
	if promote_error != OK:
		return promote_error
	if temp_path != candidate_path:
		var _temp_cleanup: Error = _remove_file_if_exists(temp_path)
	if backup_path != candidate_path:
		var _backup_cleanup: Error = _remove_file_if_exists(backup_path)
	return OK


## 文件不存在时返回 OK，否则删除绝对路径并返回 Godot 错误码。
## [br]
## @api private
## [br]
func _remove_file_if_exists(path: String) -> Error:
	if not FileAccess.file_exists(path):
		return OK
	return DirAccess.remove_absolute(path)
