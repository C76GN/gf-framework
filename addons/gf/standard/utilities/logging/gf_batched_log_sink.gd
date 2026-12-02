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

## 发送回调可以同步请求刷新；当前批次返回后再继续排空。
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
var _queue: Array[Dictionary] = []

## 因 max_queue_size 限制被移除的最旧日志累计数。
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
## @param entry: 日志条目字典。
## [br]
## @schema entry: Dictionary log entry produced by GFLogUtility.
func write(entry: Dictionary) -> void:
	if not _is_authorized():
		discard_pending()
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

	_queue.append(sanitized)
	_trim_queue()
	if _queue.size() >= batch_size or _should_flush_by_interval():
		flush()


## 推进自动 flush 计时；由持有该 sink 的 GFLogUtility 调用。
## [br]
## @api public
## [br]
## @since 11.0.0
## [br]
## @param delta: 本帧时间增量（秒）；非有限或非正数不会推进状态。
func tick(delta: float) -> void:
	if (
		not is_finite(delta)
		or delta <= 0.0
		or flush_interval_msec <= 0
		or _queue.is_empty()
	):
		return
	_elapsed_since_flush_msec += delta * 1000.0
	if _elapsed_since_flush_msec >= float(flush_interval_msec):
		flush()


## 发送当前队列中的一批日志。
## [br]
## @api public
func flush() -> void:
	if _sending:
		return
	if not _is_authorized():
		discard_pending()
		return
	if _queue.is_empty():
		_last_flush_msec = Time.get_ticks_msec()
		_elapsed_since_flush_msec = 0.0
		return

	var take_count: int = mini(
		batch_size,
		_queue.size()
	)
	var batch: Array[Dictionary] = []
	for _index: int in range(take_count):
		batch.append(_queue.pop_front())

	_last_flush_msec = Time.get_ticks_msec()
	_elapsed_since_flush_msec = 0.0
	var payload: Dictionary = {
		"logs": batch,
		"metadata": GFVariantData.as_dictionary(
			GFReportValueCodec.to_json_compatible(
				metadata.duplicate(true),
				_make_external_report_options()
			)
		),
		"dropped_count": _dropped_count,
	}
	var accepted_grant: GFReportDeliveryGrant = _grant
	_sending = true
	var send_result: Variant = _sender.call(payload.duplicate(true))
	_sending = false
	if _grant != accepted_grant or not _is_authorized():
		return
	if not (send_result is Dictionary):
		_record_send_failure("sender_callback must return Dictionary")
		_requeue_front(batch)
		return
	var send_dictionary: Dictionary = send_result
	if not send_dictionary.has("ok") or not (send_dictionary["ok"] is bool):
		_record_send_failure("sender_callback result requires ok: bool")
		_requeue_front(batch)
		return
	if not GFVariantData.get_option_bool(send_dictionary, "ok"):
		_record_send_failure(
			GFVariantData.get_option_string(
				send_dictionary,
				"error",
				"sender_callback reported failure"
			)
		)
		_requeue_front(batch)
		return
	if send_dictionary.has("accepted") and not (send_dictionary["accepted"] is int):
		_record_send_failure("sender_callback result requires accepted: int")
		_requeue_front(batch)
		return
	var accepted_count: int = clampi(
		GFVariantData.get_option_int(
			send_dictionary,
			"accepted",
			batch.size()
		),
		0,
		batch.size()
	)
	if accepted_count < batch.size():
		var remaining: Array[Dictionary] = []
		for index: int in range(
			accepted_count,
			batch.size()
		):
			remaining.append(batch[index])
		_requeue_front(remaining)
	_last_error = ""


## 在授权有效且同步发送持续取得进展时排空批次。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param can_deliver: 每个批次调用接收方前重新检查的授权。
func flush_pending(can_deliver: Callable = Callable()) -> void:
	var remaining_attempt_budget: int = _queue.size() + 1
	while not _queue.is_empty() and remaining_attempt_budget > 0:
		if not _can_flush(can_deliver):
			discard_pending()
			return
		var pending_before_flush: int = _queue.size()
		flush()
		remaining_attempt_budget -= 1
		if _queue.size() >= pending_before_flush:
			break


## 释放发送回调和授权，保留已授权排空失败后的待处理数量。
## [br]
## @api public
## [br]
## @since unreleased
func release_resources() -> void:
	_sender = Callable()
	_grant = null


## 撤权后丢弃尚未发送的批次。
## [br]
## @api public
## [br]
## @since unreleased
func discard_pending() -> void:
	_dropped_count += _queue.size()
	_queue.clear()


## 获取队列中的日志数量。
## [br]
## @api public
## [br]
## @return 待发送日志数量。
func get_pending_count() -> int:
	return _queue.size()


## 获取因队列上限丢弃的日志数量。
## [br]
## @api public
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
func _requeue_front(batch: Array[Dictionary]) -> void:
	for index: int in range(
		batch.size() - 1,
		-1,
		-1
	):
		_queue.push_front(batch[index].duplicate(true))
	_trim_queue()


## 增加发送失败计数并保存最近的错误文本。
## [br]
## @api private
## [br]
func _record_send_failure(message: String) -> void:
	_failed_send_count += 1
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
