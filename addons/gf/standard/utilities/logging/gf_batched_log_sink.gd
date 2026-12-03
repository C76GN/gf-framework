## GFBatchedLogSink: 结构化日志批量转发 sink。
##
## 该 sink 只负责清洗、缓冲和分批，把获准发送的批次交给项目指定的接收方。
## 它不绑定任何远端服务、HTTP 协议或业务字段。
## [br]
## @api public
## [br]
## @category runtime_service
## [br]
## @since 3.17.0
class_name GFBatchedLogSink
extends GFLogSink


# --- 导出变量 ---

## 每批最多包含的日志条数。
## [br]
## @api public
@export var batch_size: int = 20:
	set(value):
		batch_size = maxi(value, 1)

## 队列最多保留的日志条数，超出时丢弃最旧条目。
## [br]
## @api public
@export var max_queue_size: int = 500:
	set(value):
		max_queue_size = maxi(value, 1)
		_trim_queue()

## 自动 flush 间隔。设为 0 时只按 batch_size 或显式 flush。
## [br]
## @api public
@export var flush_interval_msec: int = 1000:
	set(value):
		flush_interval_msec = maxi(value, 0)

## 是否在转发前移除 text 字段，减少重复载荷。
## [br]
## @api public
@export var omit_formatted_text: bool = false

## 发送时附加到批次外层的元数据。
## [br]
## @api public
## [br]
## @schema metadata: Dictionary[String, Variant] copied into each outgoing payload.
@export var metadata: Dictionary = {}


# --- 私有变量 ---

## 当前接收批次的项目回调。
## [br]
## @api private
var _sender: Callable

## 当前绑定下待交付的刷新请求和上游授权，换绑或撤销后失效。
## [br]
## @api private
var _flush_request: _FlushRequest

## 正在检查授权或调用接收方，重入只能登记后续工作。
## [br]
## @api private
var _sending: bool = false

## 只允许当前接收方处理 log_batch 用途。
## [br]
## @api private
var _grant: GFReportDeliveryGrant

## 等待发送的脱敏日志条目队列。
## [br]
## @api private
## [br]
var _queue: Array[_PendingEntry] = []

## 因容量限制、撤权或显式丢弃而清除的待发日志累计数。
## [br]
## @api private
## [br]
var _dropped_count: int = 0

## 最近一次 flush 开始时的单调毫秒 tick。
## [br]
## @api private
## [br]
var _last_flush_msec: int = 0

## 由 tick 累加的自动 flush 毫秒数。
## [br]
## @api private
## [br]
var _elapsed_since_flush_msec: float = 0.0

## sender 返回无效结果或失败的累计次数。
## [br]
## @api private
## [br]
var _failed_send_count: int = 0

## 最近一次发送失败记录的文本。
## [br]
## @api private
## [br]
var _last_error: String = ""


# --- 公共方法 ---

## 将批次交给获准的接收方。更换接收方或授权时丢弃旧批次。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param receiver: 接收脱敏日志批次的项目回调。
## [br]
## @schema receiver: Callable(payload: Dictionary) 返回含 ok: bool 和可选 accepted: int 的字典。
## [br]
## @param grant: 项目为接收方和 log_batch 用途签发的授权，null 关闭交付。
func set_sender(receiver: Callable, grant: GFReportDeliveryGrant) -> void:
	if receiver != _sender or grant != _grant:
		discard_pending()
	_sender = receiver
	_grant = grant


## 使用外发批量日志所需的 privacy 脱敏 profile。
## [br]
## @api public
## [br]
## @since 8.0.0
## [br]
## @return privacy profile 名称。
## [br]
## @schema return: String naming GFReportValueCodec.REDACTION_PROFILE_PRIVACY.
func get_report_redaction_profile() -> String:
	return GFReportValueCodec.REDACTION_PROFILE_PRIVACY


## 初始化 sink。
## [br]
## @api public
## [br]
## @param _owner: 持有该 sink 的日志工具。
func init(_owner: Object) -> void:
	_last_flush_msec = Time.get_ticks_msec()
	_elapsed_since_flush_msec = 0.0


## 写入一条结构化日志。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @param entry: 日志条目字典。
## [br]
## @schema entry: Dictionary log entry produced by GFLogUtility.
## [br]
## @param source_grant: 来源按用途核准的授权。缓冲、重试期间保留原授权，实际交付前复核。null 表示来源未附加授权条件。
func write(entry: Dictionary, source_grant: GFReportDeliveryGrant = null) -> void:
	if _sender.is_null():
		return
	if not _is_authorized():
		discard_pending()
		return
	if source_grant != null and not source_grant.remains_valid_for(write):
		_dropped_count += 1
		return
	var sanitized: Dictionary = GFReportValueCodec.to_report_dictionary(
		entry,
		_make_external_report_options()
	)
	if sanitized.is_empty() and not entry.is_empty():
		return
	var safe_context: Dictionary = GFVariantData.get_option_dictionary(sanitized, "context")
	var safe_tag: String = GFVariantData.get_option_string(sanitized, "tag")
	var safe_message: String = GFVariantData.get_option_string(sanitized, "message")
	sanitized["tag"] = safe_tag
	sanitized["message"] = safe_message
	sanitized["context"] = safe_context
	sanitized["text"] = _format_sanitized_text(
		GFVariantData.get_option_string(sanitized, "timestamp"),
		GFVariantData.get_option_string(sanitized, "level_name"),
		safe_tag,
		safe_message,
		safe_context
	)
	if omit_formatted_text:
		var _erase_result_102: Variant = sanitized.erase("text")

	_queue.append(_PendingEntry.new(sanitized, source_grant))
	_trim_queue()
	if _queue.size() >= batch_size or _should_flush_by_interval():
		flush()


## 推进间隔计时和发送回调留下的刷新请求。
## [br]
## @api public
## [br]
## @since 11.0.0
## [br]
## @param delta: 本帧时间增量（秒）；非有限或非正数不会推进状态。
func tick(delta: float) -> void:
	if not is_finite(delta) or delta <= 0.0:
		return
	if _flush_request != null and _flush_request._has_work():
		_run_pending_flush()
		return
	if flush_interval_msec <= 0 or _queue.is_empty():
		return
	_elapsed_since_flush_msec += delta * 1000.0
	if _elapsed_since_flush_msec >= float(flush_interval_msec):
		flush()


## 发送一批日志。回调中请求的后续刷新按有限批次处理，每批重新检查授权。
## [br]
## @api public
func flush() -> void:
	_request_flush(
		false,
		Callable()
	)


## 在授权有效且同步发送持续取得进展时排空批次。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param can_deliver: 每个批次调用接收方前重新检查的授权。
func flush_pending(can_deliver: Callable = Callable()) -> void:
	_request_flush(true, can_deliver)


## 关闭当前发送绑定。持续有进展的批次跨帧排空后释放资源；失败或零确认会停止并保留待处理数量。
## [br]
## @api public
## [br]
## @since 11.0.0
func shutdown() -> void:
	_request_flush(
		true,
		Callable(),
		true
	)


## 释放发送回调和授权，保留已授权排空失败后的待处理数量。
## [br]
## @api public
## [br]
## @since unreleased
func release_resources() -> void:
	_flush_request = null
	_sender = Callable()
	_grant = null
	for record: _PendingEntry in _queue.duplicate():
		record._retry_guards.clear()


## 撤权后丢弃尚未发送的批次。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param source_grant: 只清除此授权下的待发记录。null 清空整个接收器。
func discard_pending(source_grant: GFReportDeliveryGrant = null) -> void:
	if source_grant != null:
		for index: int in range(
			_queue.size() - 1,
			-1,
			-1
		):
			if _queue[index]._grant == source_grant:
				_queue.remove_at(index)
				_dropped_count += 1
		return
	_dropped_count += _queue.size()
	_queue.clear()
	_finish_flush(_flush_request)


## 获取队列中的日志数量。
## [br]
## @api public
## [br]
## @return 待发送日志数量。
func get_pending_count() -> int:
	return _queue.size()


## 获取因队列容量、授权撤销或显式清理而丢弃的待发日志累计数。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @return 丢弃数量。
func get_dropped_count() -> int:
	return _dropped_count


## 获取调试快照。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @return sink 状态字典。
## [br]
## @schema return: Dictionary with pending_count, dropped_count, failed_send_count, last_error, batch_size, max_queue_size, flush_interval_msec, and has_sender_callback.
func get_debug_snapshot() -> Dictionary:
	return {
		"pending_count": _queue.size(),
		"dropped_count": _dropped_count,
		"failed_send_count": _failed_send_count,
		"last_error": _last_error,
		"batch_size": batch_size,
		"max_queue_size": max_queue_size,
		"flush_interval_msec": flush_interval_msec,
		"has_sender_callback": _is_authorized(),
	}


# --- 私有/辅助方法 ---

## 合并发送期间的请求，沿用外层交付条件。
## [br]
## @api private
func _request_flush(
	drain: bool,
	guard: Callable,
	closing: bool = false
) -> void:
	if _sender.is_null():
		return
	if _flush_request == null:
		_flush_request = _FlushRequest.new()
	elif closing and _flush_request._closing:
		return
	_flush_request._closing = _flush_request._closing or closing
	_flush_request._batches += 1
	_flush_request._drain = _flush_request._drain or drain
	if not guard.is_null() and not _flush_request._guards.has(guard):
		_flush_request._guards.append(guard)
	if not _sending:
		_run_pending_flush()


## 每次发送都完成确认再继续，达到本轮预算的请求留到下一帧。
## [br]
## @api private
func _run_pending_flush(_keep_alive: GFBatchedLogSink = null) -> void:
	var request: _FlushRequest = _flush_request
	if (
		request == null
		or _sending
		or not request._has_work()
	):
		return
	_sending = true
	var budget: int = _queue.size() + 1 if request._drain else 2
	while budget > 0 and request._has_work():
		if _queue.is_empty():
			_last_flush_msec = Time.get_ticks_msec()
			_elapsed_since_flush_msec = 0.0
			_finish_flush(request)
			break
		request._batches = maxi(
			0,
			request._batches - 1
		)
		budget -= 1
		var progressed: bool = _send_batch(request)
		if _flush_request != request:
			break
		if _queue.is_empty():
			_finish_flush(request)
			break
		if not progressed:
			if not request._closing and not request._guards.is_empty():
				for record: _PendingEntry in _queue:
					for guard: Callable in request._guards:
						if not record._retry_guards.has(guard):
							record._retry_guards.append(guard)
			_finish_flush(request)
			break
	_sending = false
	if _flush_request != null and _flush_request._has_work():
		var tree: SceneTree = Engine.get_main_loop() as SceneTree
		if tree == null:
			return
		# 接收器的所有者可以已离开；下一帧仍须持有这次排空。
		var resume_flush: Callable = _run_pending_flush.bind(self)
		if not tree.process_frame.is_connected(resume_flush):
			var _connected: int = tree.process_frame.connect(
				resume_flush,
				CONNECT_ONE_SHOT as Object.ConnectFlags
			)


## 只结束当前批次所属的绑定；重入替换产生的新请求继续独立处理。
## [br]
## @api private
func _finish_flush(request: _FlushRequest) -> void:
	if request == null or _flush_request != request:
		return
	_flush_request = null
	if request._closing:
		release_resources()


## 授权检查可以重入。只有原绑定仍然有效时，才可以交付或丢弃原批次。
## [br]
## @api private
func _can_deliver_request(request: _FlushRequest) -> bool:
	if _flush_request != request:
		return false
	for guard: Callable in request._guards:
		if not _can_flush(guard):
			if _flush_request == request:
				discard_pending()
			return false
	if _flush_request != request:
		return false
	if not _is_authorized():
		discard_pending()
		return false
	return true


## 交付或清理一批记录。有确认或仅清除了失效记录时可继续，接收方失败或零确认时停止。
## [br]
## @api private
func _send_batch(request: _FlushRequest) -> bool:
	var safe_metadata: Dictionary = GFVariantData.as_dictionary(
		GFReportValueCodec.to_json_compatible(
			metadata.duplicate(true),
			_make_external_report_options()
		)
	)
	if not _can_deliver_request(request):
		return false
	var batch: Array[_PendingEntry] = []
	var remaining: int = _queue.size()
	var retry_checks: Dictionary[Callable, bool] = {}
	while (
		remaining > 0
		and not _queue.is_empty()
		and batch.size() < batch_size
	):
		remaining -= 1
		var record: _PendingEntry = _queue.pop_front()
		var allowed: bool = _can_deliver_record(
			record,
			request,
			retry_checks
		)
		if _flush_request != request:
			_dropped_count += batch.size() + 1
			return false
		if not allowed:
			_dropped_count += 1
			continue
		batch.append(record)

	_last_flush_msec = Time.get_ticks_msec()
	_elapsed_since_flush_msec = 0.0
	if not retry_checks.is_empty():
		if not _can_deliver_request(request):
			_dropped_count += batch.size()
			return false
		# 重试检查可关闭先前已选中记录的来源。
		for index: int in range(
			batch.size() - 1,
			-1,
			-1
		):
			var grant: GFReportDeliveryGrant = batch[index]._grant
			if grant != null and not grant.remains_valid_for(write):
				batch.remove_at(index)
				_dropped_count += 1
	if batch.is_empty():
		return true
	var logs: Array[Dictionary] = []
	for record: _PendingEntry in batch:
		logs.append(record._entry)
	var payload: Dictionary = {
		"logs": logs,
		"metadata": safe_metadata,
		"dropped_count": _dropped_count,
	}
	var send_result: Variant = _sender.call(payload.duplicate(true))
	var accepted: int = _acknowledged_count(
		request,
		send_result,
		batch.size()
	)
	if not _can_deliver_request(request):
		_dropped_count += batch.size() - accepted
		return false
	if accepted < batch.size():
		_requeue_front(
			request,
			batch,
			accepted
		)
	return accepted > 0


## 对已经交付的原批次解释回执。接收方在回调中换绑也要归账。
## [br]
## @api private
func _acknowledged_count(
	request: _FlushRequest,
	send_result: Variant,
	batch_size_sent: int
) -> int:
	if not (send_result is Dictionary):
		_record_send_failure(request, "sender_callback must return Dictionary")
		return 0
	var send_dictionary: Dictionary = send_result
	if not send_dictionary.has("ok") or not (send_dictionary["ok"] is bool):
		_record_send_failure(request, "sender_callback result requires ok: bool")
		return 0
	if not GFVariantData.get_option_bool(send_dictionary, "ok"):
		_record_send_failure(
			request,
			GFVariantData.get_option_string(
				send_dictionary,
				"error",
				"sender_callback reported failure"
			)
		)
		return 0
	if send_dictionary.has("accepted") and not (send_dictionary["accepted"] is int):
		_record_send_failure(request, "sender_callback result requires accepted: int")
		return 0
	if _flush_request == request:
		_last_error = ""
	return clampi(
		GFVariantData.get_option_int(
			send_dictionary,
			"accepted",
			batch_size_sent
		),
		0,
		batch_size_sent
	)


## 在每次交付时使用当前接收方与用途验证项目授权。
## [br]
## @api private
func _is_authorized() -> bool:
	return _grant != null and _grant.allows(_sender, &"log_batch")


## 移除超出队列上限的队首日志，并逐条增加 dropped_count。
## [br]
## @api private
## [br]
func _trim_queue() -> void:
	while _queue.size() > max_queue_size:
		_queue.pop_front()
		_dropped_count += 1


## 按原顺序将失败批次副本放回队首，再应用队列上限。
## [br]
## @api private
## [br]
func _requeue_front(
	request: _FlushRequest,
	batch: Array[_PendingEntry],
	accepted: int
) -> void:
	var retry_checks: Dictionary[Callable, bool] = {}
	for index: int in range(
		batch.size() - 1,
		accepted - 1,
		-1
	):
		var record: _PendingEntry = batch[index]
		var allowed: bool = _can_deliver_record(
			record,
			request,
			retry_checks
		)
		if _flush_request != request:
			_dropped_count += index - accepted + 1
			return
		if not allowed:
			_dropped_count += 1
			continue
		_queue.push_front(record)
	_trim_queue()


## 每次尝试交付或重排未确认的记录时验证该记录的来源与历次排空条件。
## [br]
## @api private
func _can_deliver_record(
	record: _PendingEntry,
	request: _FlushRequest,
	retry_checks: Dictionary[Callable, bool]
) -> bool:
	for guard: Callable in record._retry_guards:
		if not retry_checks.has(guard):
			retry_checks[guard] = _can_flush(guard)
		if not retry_checks[guard] or _flush_request != request:
			return false
	return record._grant == null or record._grant.remains_valid_for(write)


## 增加发送失败计数并保存最近的错误文本。
## [br]
## @api private
## [br]
func _record_send_failure(request: _FlushRequest, message: String) -> void:
	_failed_send_count += 1
	if _flush_request == request:
		_last_error = message


## 创建 privacy 脱敏配置，并限制深度、文本、集合、节点与字节预算。
## [br]
## @api private
## [br]
func _make_external_report_options() -> Dictionary:
	return GFReportValueCodec.make_redaction_options(
		GFReportValueCodec.REDACTION_PROFILE_PRIVACY,
		{
			"max_depth": 12,
			"max_string_length": 4096,
			"max_collection_items": 256,
			"max_packed_length": 256,
			"max_total_nodes": 8192,
			"max_total_bytes": 256 * 1024,
			"encode_dictionary_keys": false,
		}
	)


## 组合时间、级别、标签和消息；上下文非空时追加其 JSON 文本。
## [br]
## @api private
## [br]
func _format_sanitized_text(
	timestamp: String,
	level_name: String,
	tag: String,
	message: String,
	context: Dictionary
) -> String:
	var text: String = (
		"[%s][%s][%s] %s"
		% [
			timestamp,
			level_name,
			tag,
			message,
		]
	)
	if not context.is_empty():
		text += " " + JSON.stringify(context)
	return text


## 自动间隔大于 0 且距上次 flush 的单调毫秒数达到阈值时返回 true。
## [br]
## @api private
## [br]
func _should_flush_by_interval() -> bool:
	if flush_interval_msec <= 0:
		return false
	return Time.get_ticks_msec() - _last_flush_msec >= flush_interval_msec


# --- 内部类 ---

## 单条脱敏日志及其来源已验收的交付授权。
## [br]
## @api private
class _PendingEntry extends RefCounted:


	# --- 私有变量 ---

	## 可以放入批次的脱敏数据。
	## [br]
	## @api private
	var _entry: Dictionary

	## 此记录从接收到确认所使用的原授权。
	## [br]
	## @api private
	var _grant: GFReportDeliveryGrant

	## 此记录在停止取得进展的排空中尚未确认，重试时仍须满足当时的检查。
	## [br]
	## @api private
	var _retry_guards: Array[Callable] = []


	# --- Godot 生命周期方法 ---

	func _init(entry: Dictionary, grant: GFReportDeliveryGrant) -> void:
		_entry = entry
		_grant = grant


## 本次或下一次刷新需要排空的范围和接收方授权条件。
## [br]
## @api private
class _FlushRequest extends RefCounted:


	# --- 私有变量 ---

	## 逐批重新验证的交付权限。
	## [br]
	## @api private
	var _guards: Array[Callable] = []

	## 是否继续排空本轮开始时已缓冲的数据。
	## [br]
	## @api private
	var _drain: bool = false

	## 此绑定完成排空或停止取得进展后释放发送资源。
	## [br]
	## @api private
	var _closing: bool = false

	## 已提出而尚未执行的单批刷新次数。
	## [br]
	## @api private
	var _batches: int = 0


	# --- 私有/辅助方法 ---

	## 本次绑定仍有已请求的交付工作。
	## [br]
	## @api private
	func _has_work() -> bool:
		return _drain or _batches > 0
