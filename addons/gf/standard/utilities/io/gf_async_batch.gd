## GFAsyncBatch: 通用异步结果批处理器。
##
## 通过 from_inputs 提交完整输入，或在动态登记 GFHttpResponse、GFAsyncCompletion 和手动条目后 seal。
## 结束登记时固定本轮策略。用 wait 读取本轮成功、失败、取消、超时和逐项结果。
## [br]
## @api public
## [br]
## @category runtime_handle
## [br]
## @since 3.17.0
class_name GFAsyncBatch
extends RefCounted


# --- 信号 ---

## 单个条目成功完成后发出。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @param key: 条目标识。
## [br]
## @param result: 条目结果。
## [br]
## @schema key: Variant，调用方持有的条目标识，会作为结果字典的键。
## [br]
## @schema result: Variant，已完成条目的结果。
signal item_completed(key: Variant, result: Variant)

## 单个条目进入任意终态后发出。
## [br]
## @api public
## [br]
## @since 7.0.0
## [br]
## @param key: 条目标识。
## [br]
## @param result: 条目结果。
## [br]
## @param state: 条目终态。
## [br]
## @schema key: Variant，调用方持有的条目标识。
## [br]
## @schema result: Variant，调用方定义的条目结果。
signal item_settled(
	key: Variant,
	result: Variant,
	state: StringName
)

## 批处理进入终态后发出结构化报告。
## [br]
## @api public
## [br]
## @since 7.0.0
## [br]
## @param report: 批处理终态报告。
## [br]
## @schema report: Dictionary，包含 policy、success、cancelled、timed_out、counts、items、results、completion_order 和 first_completed_key。
signal settled(report: Dictionary)

## 批处理被外部取消时发出。
## [br]
## @api public
## [br]
## @since 7.0.0
## [br]
## @param reason: 取消原因。
## [br]
## @param metadata: 取消上下文。
## [br]
## @schema metadata: Dictionary，调用方定义的取消上下文。
signal cancelled(reason: StringName, metadata: Dictionary)


# --- 枚举 ---

## 批处理完成策略。
## [br]
## @api public
## [br]
## @since 7.0.0
enum CompletionPolicy {
	## 所有条目都成功时批处理成功，出现失败或取消即结束。
	ALL,
	## 任一条目成功时批处理成功；所有条目都失败或取消时批处理失败。
	ANY,
	## 等待每个条目进入任意终态，适合 all-settled 汇总。
	EACH,
}


## 条目状态。
## [br]
## @api public
## [br]
## @since 7.0.0
enum ItemState {
	## 条目仍在等待。
	PENDING,
	## 条目成功完成。
	SUCCEEDED,
	## 条目失败。
	FAILED,
	## 条目被取消。
	CANCELLED,
}


# --- 公共变量 ---

## 批处理完成策略。
## [br]
## @api public
## [br]
## @since 7.0.0
var completion_policy: CompletionPolicy = CompletionPolicy.ALL:
	set(value):
		if _is_collecting_inputs():
			completion_policy = value

## 批处理终态确定后是否取消仍在等待的条目。
## [br]
## @api public
## [br]
## @since 7.0.0
var cancel_remaining_on_finish: bool = false:
	set(value):
		if _is_collecting_inputs():
			cancel_remaining_on_finish = value


# --- 私有变量 ---

## 按调用方 key 保存条目状态、结果、错误、元数据及取消回调。
## [br]
## @api private
## [br]
var _items: Dictionary = {}

## 标记批处理是否已经发出终态报告与结果。
## [br]
## @api private
## [br]
var _completed: bool = false

## 保存每个仍在监听的 GFHttpResponse 及其完成信号回调。
## [br]
## @api private
## [br]
var _watched_responses: Dictionary = {}

## 保存每个仍在监听的 GFAsyncCompletion 及其完成信号回调。
## [br]
## @api private
## [br]
var _watched_completions: Dictionary = {}

## 按条目进入终态的顺序保存 key。
## [br]
## @api private
## [br]
var _completion_order: Array = []

## 首个进入任意终态的条目 key。
## [br]
## @api private
## [br]
var _first_completed_key: Variant = null

## 首个成功完成的条目 key。
## [br]
## @api private
## [br]
var _first_success_key: Variant = null

## 首个成功键已经记录，允许该键本身为 null。
## [br]
## @api private
var _has_first_success: bool = false

## 按取消 token 实例 ID 保存用于断开的 token 与回调。
## [br]
## @api private
## [br]
var _cancel_token_callbacks: Dictionary = {}

## 当前由批处理持有并负责 dispose 的超时取消源。
## [br]
## @api private
## [br]
var _timeout_source: GFCancellationSource = null

## 标记整个批处理是否经 cancel() 进入取消终态。
## [br]
## @api private
## [br]
var _cancelled: bool = false

## 标记整批取消原因是否恰为 timeout。
## [br]
## @api private
## [br]
var _timed_out: bool = false

## 保存整批取消的规范化原因。
## [br]
## @api private
## [br]
var _cancel_reason: StringName = &""

## 保存整批取消上下文，并在写入时复制调用方字典。
## [br]
## @api private
## [br]
var _cancel_metadata: Dictionary = {}

## 暂停终态就绪检查，避免取消剩余条目时递归结束批处理。
## [br]
## @api private
## [br]
var _finalizing: bool = false

## 清空后递增，防止旧回调继续操作新批次。
## [br]
## @api private
var _generation: int = 0

## 登记结束后才能依据完整成员集合结算。
## [br]
## @api private
var _sealed: bool = false

## 仅在有等待者时保留本轮报告的接收句柄。
## [br]
## @api private
var _waiter: GFAsyncCompletion

## 每轮终态提交时固定通知及其载荷。同步重用批处理时仍按轮次发出。
## [br]
## @api private
var _terminal_publications: Array[Array] = []


# --- 公共方法 ---

## 按完整输入集合创建已结束登记的批次。已完成的输入也计入本轮。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param inputs: 条目标识到生产者的映射。
## [br]
## @schema inputs: Dictionary，非 null 键对应 GFAsyncCompletion 或 GFHttpResponse。
## [br]
## @param policy: 决定整批终态的策略。
## [br]
## @param cancel_remaining: 整批结算时是否请求取消尚在运行的条目。
## [br]
## @return 已封口的批次。输入或策略无效时返回 null。
static func from_inputs(
	inputs: Dictionary,
	policy: CompletionPolicy = CompletionPolicy.ALL,
	cancel_remaining: bool = false
) -> GFAsyncBatch:
	if policy not in CompletionPolicy.values():
		return null
	var sources: Dictionary = {}
	for key: Variant in inputs:
		var value: Variant = inputs[key]
		if (
			key == null
			or not (
				value is GFAsyncCompletion
				or value is GFHttpResponse
			)
		):
			return null
		sources[GFVariantData.duplicate_graph(key)] = value
	var batch: GFAsyncBatch = GFAsyncBatch.new()
	batch.completion_policy = policy
	batch.cancel_remaining_on_finish = cancel_remaining
	for key: Variant in sources:
		var value: Variant = sources[key]
		if value is GFAsyncCompletion:
			var completion: GFAsyncCompletion = value
			var _watched: bool = batch.watch_completion(completion, key)
		else:
			var response: GFHttpResponse = value
			var _watched: bool = batch.watch_response(response, key)
	var _sealed_inputs: bool = batch.seal()
	return batch


## 结束本轮条目登记，并按完整集合评估是否可以结算。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @return 本次成功关闭登记时为 true。
func seal() -> bool:
	if not _is_collecting_inputs():
		return false
	_sealed = true
	_emit_completed_if_ready()
	return true


## 等待本次调用所属批次的报告。已结算时立即返回，活动批次被 clear 时返回原批次的 cleared 报告。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @return 本轮隔离的结果报告。
## [br]
## @schema return: Dictionary，字段与 get_report 相同。
func wait() -> Dictionary:
	if _completed:
		return get_report()
	if _waiter == null:
		_waiter = GFAsyncCompletion.new()
	var receipt: GFAsyncCompletion = _waiter
	await receipt.completed
	return GFVariantData.as_dictionary(receipt.get_result())


## 添加一个等待条目。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @param key: 条目标识。
## [br]
## @param metadata: 条目元数据。
## [br]
## @return 是否添加成功。
## [br]
## @schema key: Variant，调用方持有的条目标识，会作为结果字典的键。
## [br]
## @schema metadata: Dictionary，调用方持有并关联到该条目的元数据。
func add_item(key: Variant, metadata: Dictionary = {}) -> bool:
	return _add_item(
		GFVariantData.duplicate_graph(key),
		metadata
	)


## 为条目设置取消回调。
## [br]
## @api public
## [br]
## @since 7.0.0
## [br]
## @param key: 条目标识。
## [br]
## @param callback: 取消回调，签名推荐为 func(key: Variant, reason: StringName)。
## [br]
## @return 设置成功时返回 true。
## [br]
## @schema key: Variant，调用方持有的条目标识。
func set_item_cancel_callback(key: Variant, callback: Callable) -> bool:
	if (
		not _items.has(key)
		or _completed
		or _finalizing
	):
		return false
	var item: Dictionary = _get_item(key)
	item["cancel_callback"] = callback
	_items[key] = item
	return true


## 监听 GFHttpResponse。
## [br]
## @api public
## [br]
## @param response: 响应对象。
## [br]
## @param key: 条目标识；为空时使用响应 URL。
## [br]
## @return 是否开始监听。
## [br]
## @schema key: Variant，调用方持有的条目标识；为 null 时使用 response.url。
func watch_response(response: GFHttpResponse, key: Variant = null) -> bool:
	if response == null:
		return false

	var item_key: Variant = GFVariantData.duplicate_graph(key)
	if item_key == null:
		item_key = response.url
	if not _add_item(item_key, response.metadata):
		return false

	var _cancel_callback_result: bool = set_item_cancel_callback(
		item_key,
		func(cancel_key: Variant, reason: StringName) -> void:
			var _unused_key: Variant = cancel_key
			if response.is_pending():
				response.cancel(String(reason))
	)

	if response.is_finished():
		_mark_response_completed(response, item_key)
	else:
		var callback: Callable = _on_response_completed.bind(item_key, _generation)
		_watched_responses[item_key] = { "response": response, "callback": callback, }
		var _connect_error: Error = response.completed.connect(
			callback,
			CONNECT_ONE_SHOT as Object.ConnectFlags
		) as Error
	return true


## 监听 GFAsyncCompletion。
## [br]
## @api public
## [br]
## @since 8.0.0
## [br]
## @param completion: 完成源。
## [br]
## @param key: 条目标识；为空时使用 completion 的 instance_id。
## [br]
## @param metadata: 条目元数据。
## [br]
## @return 是否开始监听。
## [br]
## @schema key: Variant，调用方持有的条目标识；为 null 时使用 completion.get_instance_id()。
## [br]
## @schema metadata: Dictionary，调用方持有并关联到该条目的元数据。
func watch_completion(
	completion: GFAsyncCompletion,
	key: Variant = null,
	metadata: Dictionary = {}
) -> bool:
	if completion == null:
		return false

	var item_key: Variant = GFVariantData.duplicate_graph(key)
	if item_key == null:
		item_key = completion.get_instance_id()
	if not _add_item(item_key, metadata):
		return false

	var _cancel_callback_result: bool = set_item_cancel_callback(
		item_key,
		func(cancel_key: Variant, reason: StringName) -> void:
			var _unused_key: Variant = cancel_key
			if completion.is_pending():
				completion.request_cancel(reason)
	)

	if completion.is_completed():
		_mark_completion_completed(completion, item_key)
	else:
		var callback: Callable = _on_completion_completed.bind(item_key, _generation)
		_watched_completions[item_key] = { "completion": completion, "callback": callback, }
		var _connect_error: Error = completion.completed.connect(
			callback,
			CONNECT_ONE_SHOT as Object.ConnectFlags
		) as Error
	return true


## 手动标记条目成功完成。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @param key: 条目标识。
## [br]
## @param result: 条目结果。
## [br]
## @return 是否成功标记。
## [br]
## @schema key: Variant，调用方持有的条目标识，会作为结果字典的键。
## [br]
## @schema result: Variant，已完成条目的结果。
func mark_completed(key: Variant, result: Variant = null) -> bool:
	return _mark_item_terminal(
		key,
		ItemState.SUCCEEDED,
		result,
		"",
		&""
	)


## 手动标记条目失败。
## [br]
## @api public
## [br]
## @since 7.0.0
## [br]
## @param key: 条目标识。
## [br]
## @param error: 失败说明。
## [br]
## @param result: 可选失败结果。
## [br]
## @return 是否成功标记。
## [br]
## @schema key: Variant，调用方持有的条目标识。
## [br]
## @schema result: Variant，调用方定义的失败载荷。
func mark_failed(
	key: Variant,
	error: String = "",
	result: Variant = null
) -> bool:
	return _mark_item_terminal(
		key,
		ItemState.FAILED,
		result,
		error,
		&""
	)


## 手动标记条目取消。
## [br]
## @api public
## [br]
## @since 7.0.0
## [br]
## @param key: 条目标识。
## [br]
## @param reason: 取消原因。
## [br]
## @param result: 可选取消结果。
## [br]
## @return 是否成功标记。
## [br]
## @schema key: Variant，调用方持有的条目标识。
## [br]
## @schema result: Variant，调用方定义的取消载荷。
func mark_cancelled(
	key: Variant,
	reason: StringName = &"cancelled",
	result: Variant = null
) -> bool:
	return _mark_item_terminal(
		key,
		ItemState.CANCELLED,
		result,
		"",
		reason
	)


## 取消整个批处理，并取消仍在等待的条目。
## [br]
## @api public
## [br]
## @since 7.0.0
## [br]
## @param reason: 取消原因。
## [br]
## @param metadata: 取消上下文。
## [br]
## @return 首次取消批处理时返回 true。
## [br]
## @schema metadata: Dictionary，调用方定义的取消上下文。
func cancel(reason: StringName = &"cancelled", metadata: Dictionary = {}) -> bool:
	if _completed or _finalizing:
		return false

	_cancelled = true
	_timed_out = reason == &"timeout"
	_cancel_reason = reason if reason != &"" else &"cancelled"
	_cancel_metadata = metadata.duplicate(true)
	_finalizing = true
	var generation: int = _generation
	_cancel_pending_items(_cancel_reason)
	if generation == _generation:
		_publish_terminal()
	return true


## 绑定取消 token；token 取消时取消整个批处理。
## [br]
## @api public
## [br]
## @since 7.0.0
## [br]
## @param token: 取消 token。
## [br]
## @return 成功绑定或 token 已触发取消时返回 true。
func bind_cancel_token(token: GFCancellationToken) -> bool:
	if (
		token == null
		or _completed
		or _finalizing
	):
		return false
	var token_key: int = token.get_instance_id()
	if _cancel_token_callbacks.has(token_key):
		return true
	if token.is_cancel_requested():
		var _cancelled_now: bool = cancel(
			token.get_cancel_reason(),
			token.get_cancel_metadata()
		)
		return true

	var generation: int = _generation
	var callback: Callable = func(reason: StringName) -> void:
		if generation != _generation:
			return
		var _cancelled_from_token: bool = cancel(
			reason,
			token.get_cancel_metadata()
		)
	var connect_error: Error = token.cancel_requested.connect(
		callback,
		CONNECT_ONE_SHOT as Object.ConnectFlags
	) as Error
	if connect_error != OK:
		return false
	_cancel_token_callbacks[token_key] = { "token": token, "callback": callback, }
	return true


## 设置批处理超时。
## [br]
## @api public
## [br]
## @since 7.0.0
## [br]
## @param seconds: 超时时间；小于等于 0 时立即取消。
## [br]
## @param tree: 可选 SceneTree；为空时使用当前主循环。
## [br]
## @param reason: 超时取消原因。
## [br]
## @param metadata: 取消上下文。
## [br]
## @return 成功安排或立即触发取消时返回 true。
## [br]
## @schema metadata: Dictionary，调用方定义的取消上下文。
func set_timeout(
	seconds: float,
	tree: SceneTree = null,
	reason: StringName = &"timeout",
	metadata: Dictionary = {}
) -> bool:
	if _completed or _finalizing:
		return false
	_dispose_timeout_source()
	_timeout_source = GFCancellationSource.new()
	if not bind_cancel_token(_timeout_source.get_token()):
		_timeout_source = null
		return false
	return _timeout_source.cancel_after_seconds(
		seconds,
		tree,
		reason,
		metadata
	)


## 是否批处理已经进入终态。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @return 批处理完成、失败或取消时返回 true。
func is_completed() -> bool:
	return _completed


## 批处理是否以成功状态结束。
## [br]
## @api public
## [br]
## @since 7.0.0
## [br]
## @return 成功结束时返回 true。
func is_successful() -> bool:
	return _completed and _compute_success()


## 获取条目数量。
## [br]
## @api public
## [br]
## @return 当前批处理中的条目数量。
func get_count() -> int:
	return _items.size()


## 获取已进入终态的条目数量。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @return 已进入终态的条目数量。
func get_completed_count() -> int:
	var count: int = 0
	for item_variant: Variant in _items.values():
		var item: Dictionary = GFVariantData.as_dictionary(item_variant)
		if _is_item_done(item):
			count += 1
	return count


## 获取等待中的条目数量。
## [br]
## @api public
## [br]
## @since 7.0.0
## [br]
## @return 等待中的条目数量。
func get_pending_count() -> int:
	return get_count() - get_completed_count()


## 获取失败条目数量。
## [br]
## @api public
## [br]
## @since 7.0.0
## [br]
## @return 失败条目数量。
func get_failed_count() -> int:
	return _count_items_with_state(ItemState.FAILED)


## 获取取消条目数量。
## [br]
## @api public
## [br]
## @since 7.0.0
## [br]
## @return 取消条目数量。
func get_cancelled_count() -> int:
	return _count_items_with_state(ItemState.CANCELLED)


## 获取结果字典。
## [br]
## @api public
## [br]
## @return key -> result 的字典副本。
## [br]
## @schema return: Dictionary，将每个被等待的 key 映射到对应完成结果或 null。
func get_results() -> Dictionary:
	var result: Dictionary = {}
	for key: Variant in _items.keys():
		var item: Dictionary = _get_item(key)
		result[GFVariantData.duplicate_graph(key)] = _get_item_result(item)
	return result


## 获取结构化批处理报告。
## [br]
## @api public
## [br]
## @since 7.0.0
## [br]
## @return 批处理报告。
## [br]
## @schema return: Dictionary，包含 policy、completed、success、cancelled、timed_out、counts、items、results、completion_order、first_completed_key、first_success_key、cancel_reason 和 cancel_metadata。
func get_report() -> Dictionary:
	return {
		"policy": completion_policy,
		"policy_name": CompletionPolicy.keys()[completion_policy],
		"completed": _completed,
		"success": _completed and _compute_success(),
		"cancelled": _cancelled,
		"timed_out": _timed_out,
		"count": get_count(),
		"completed_count": get_completed_count(),
		"pending_count": get_pending_count(),
		"succeeded_count": _count_items_with_state(ItemState.SUCCEEDED),
		"failed_count": get_failed_count(),
		"cancelled_count": get_cancelled_count(),
		"results": get_results(),
		"items": _get_items_report(),
		"completion_order": GFVariantData.duplicate_graph(_completion_order),
		"first_completed_key": GFVariantData.duplicate_graph(_first_completed_key),
		"first_success_key": GFVariantData.duplicate_graph(_first_success_key),
		"cancel_reason": _cancel_reason,
		"cancel_metadata": _cancel_metadata.duplicate(true),
	}


## 清空批处理。
## [br]
## @api public
func clear() -> void:
	var generation: int = _generation
	if _completed and not _terminal_publications.is_empty():
		_emit_terminal_notifications(_terminal_publications[-1])
	if generation != _generation:
		return
	var waiter: GFAsyncCompletion = _waiter
	var abandoned: Dictionary = {}
	if waiter != null:
		abandoned = get_report()
		abandoned.merge(
			{
				"completed": true,
				"success": false,
				"cancelled": true,
				"cancel_reason": &"cleared",
			},
			true
		)
	_waiter = null
	_generation += 1
	_sealed = false
	_disconnect_all_watched_responses()
	_disconnect_all_watched_completions()
	_disconnect_cancel_token()
	_dispose_timeout_source()
	_items.clear()
	_completion_order.clear()
	_first_completed_key = null
	_first_success_key = null
	_has_first_success = false
	_completed = false
	_cancelled = false
	_timed_out = false
	_cancel_reason = &""
	_cancel_metadata.clear()
	_finalizing = false
	if waiter != null:
		var _released: bool = waiter.succeed(abandoned)


## 获取调试快照。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @return 调试信息字典。
## [br]
## @schema return: Dictionary，包含 count、completed_count、completed、success、policy_name、keys 和 counts。
func get_debug_snapshot() -> Dictionary:
	return {
		"count": get_count(),
		"completed_count": get_completed_count(),
		"pending_count": get_pending_count(),
		"failed_count": get_failed_count(),
		"cancelled_count": get_cancelled_count(),
		"completed": _completed,
		"success": _completed and _compute_success(),
		"policy": completion_policy,
		"policy_name": CompletionPolicy.keys()[completion_policy],
		"cancelled": _cancelled,
		"timed_out": _timed_out,
		"keys": GFVariantData.duplicate_graph(_items.keys()),
	}


# --- 私有/辅助方法 ---

## 当前代次仍允许添加输入或配置策略。
## [br]
## @api private
func _is_collecting_inputs() -> bool:
	return (
		not _sealed
		and not _completed
		and not _finalizing
	)


## 登记已捕获的条目标识，监听与状态表共用本轮拥有的键。
## [br]
## @api private
func _add_item(key: Variant, metadata: Dictionary) -> bool:
	if not _is_collecting_inputs() or _items.has(key):
		return false

	_items[key] = {
		"state": ItemState.PENDING,
		"done": false,
		"result": null,
		"error": "",
		"cancel_reason": &"",
		"metadata": metadata.duplicate(true),
		"cancel_callback": Callable(),
	}
	return true


## 只接受已登记且仍待处理的 key，更新状态、清理监听并发出条目终态通知。
## [br]
## @api private
## [br]
func _mark_item_terminal(
	key: Variant,
	state: ItemState,
	result: Variant,
	error: String,
	cancel_reason: StringName,
	terminal_metadata: Dictionary = {},
	finalizing_item: bool = false
) -> bool:
	if (
		_completed
		or (
			_finalizing
			and not finalizing_item
		)
		or not _items.has(key)
	):
		return false

	var item: Dictionary = _get_item(key)
	if _is_item_done(item):
		return false

	item["state"] = state
	item["done"] = true
	item["result"] = GFVariantData.duplicate_graph(result)
	item["error"] = error
	item["cancel_reason"] = cancel_reason
	if not terminal_metadata.is_empty():
		item["metadata"] = _merge_item_metadata(item, terminal_metadata)
	_items[key] = item
	_disconnect_watched_response(key)
	_disconnect_watched_completion(key)
	if _completion_order.is_empty():
		_first_completed_key = GFVariantData.duplicate_graph(key)
	if state == ItemState.SUCCEEDED and not _has_first_success:
		_has_first_success = true
		_first_success_key = GFVariantData.duplicate_graph(key)
	_completion_order.append(GFVariantData.duplicate_graph(key))

	var generation: int = _generation
	if state == ItemState.CANCELLED:
		_call_item_cancel_callback(key, cancel_reason)
		if generation != _generation:
			return true
	if state == ItemState.SUCCEEDED:
		item_completed.emit(
			GFVariantData.duplicate_graph(key),
			result
		)
		if generation != _generation:
			return true
	item_settled.emit(
		GFVariantData.duplicate_graph(key),
		result,
		_state_to_name(state)
	)
	if generation == _generation:
		_emit_completed_if_ready()
	return true


## 按批次策略判断是否已能确定结论。
## [br]
## @api private
## [br]
func _emit_completed_if_ready() -> void:
	if (
		not _sealed
		or _completed
		or _finalizing
	):
		return

	var terminal_count: int = get_completed_count()
	if terminal_count == get_count():
		_finalize_batch()
	elif completion_policy == CompletionPolicy.ANY and _count_items_with_state(ItemState.SUCCEEDED) > 0:
		_finalize_batch()
	elif completion_policy == CompletionPolicy.ALL and _has_failed_or_cancelled_item():
		_finalize_batch()


## 只结束一次；可先取消剩余项，再断开外部监听并发布本轮 settled 报告。
## [br]
## @api private
## [br]
func _finalize_batch() -> void:
	if _completed:
		return
	var generation: int = _generation
	_finalizing = true
	if cancel_remaining_on_finish:
		_cancel_pending_items(&"batch_completed")
	if generation == _generation:
		_publish_terminal()


## 固定本轮状态并释放订阅。外部监听可以同步清空并启动下一轮。
## [br]
## @api private
func _publish_terminal() -> void:
	_finalizing = false
	_completed = true
	_disconnect_all_watched_responses()
	_disconnect_all_watched_completions()
	for key: Variant in _items:
		var item: Dictionary = _get_item(key)
		item["cancel_callback"] = Callable()
		_items[key] = item
	_disconnect_cancel_token()
	_dispose_timeout_source()
	var notifications: Array[Callable] = []
	if _cancelled:
		var reason: StringName = _cancel_reason
		var metadata: Dictionary = _cancel_metadata.duplicate(true)
		var publish_cancelled: Callable = func() -> void:
			cancelled.emit(reason, metadata)
		notifications.append(publish_cancelled)
	var report: Dictionary = get_report()
	var waiter: GFAsyncCompletion = _waiter
	_waiter = null
	var publish_settled: Callable = func() -> void:
		var public_report: Dictionary = GFVariantData.duplicate_graph(report) if waiter != null else report
		settled.emit(public_report)
		if waiter != null:
			var _delivered: bool = waiter.succeed(report)
	notifications.append(publish_settled)
	_terminal_publications.append(notifications)
	if _terminal_publications.size() > 1:
		return
	while not _terminal_publications.is_empty():
		_emit_terminal_notifications(_terminal_publications[0])
		_terminal_publications.pop_front()


## 先取走本条通知，再调用监听者，允许 clear 在切换轮次前发完当前轮的剩余通知。
## [br]
## @api private
func _emit_terminal_notifications(notifications: Array) -> void:
	while not notifications.is_empty():
		var notify: Callable = notifications.pop_front()
		notify.call()


## 将仍待处理的所有条目标记为同一取消原因。
## [br]
## @api private
## [br]
func _cancel_pending_items(reason: StringName) -> void:
	var generation: int = _generation
	for key: Variant in _items.keys():
		if generation != _generation:
			return
		var item: Dictionary = _get_item(key)
		if _is_item_done(item):
			continue
		if _watched_completions.has(key):
			_call_item_cancel_callback(key, reason)
			continue
		var _cancelled_item: bool = _mark_item_terminal(
			key,
			ItemState.CANCELLED,
			null,
			"",
			reason,
			{},
			true
		)


## 按 GFHttpResponse 的取消、失败或成功状态映射到对应条目终态。
## [br]
## @api private
## [br]
func _mark_response_completed(response: GFHttpResponse, key: Variant) -> void:
	if response.state == GFHttpResponse.State.CANCELLED:
		var _cancelled_item: bool = mark_cancelled(
			key,
			StringName(response.error),
			response
		)
		return
	if response.state == GFHttpResponse.State.FAILED or not response.is_successful():
		var _failed_item: bool = mark_failed(
			key,
			response.error,
			response
		)
		return
	var _completed_item: bool = mark_completed(key, response)


## 将 GFAsyncCompletion 的取消、失败或成功结果及终态元数据写入条目。
## [br]
## @api private
## [br]
func _mark_completion_completed(completion: GFAsyncCompletion, key: Variant) -> void:
	var terminal_metadata: Dictionary = completion.get_metadata()
	if completion.is_cancelled():
		var _cancelled_item: bool = _mark_item_terminal(
			key,
			ItemState.CANCELLED,
			completion.get_result(),
			"",
			completion.get_cancel_reason(),
			terminal_metadata,
			_finalizing
		)
		return
	if completion.is_failed():
		var _failed_item: bool = _mark_item_terminal(
			key,
			ItemState.FAILED,
			completion.get_result(),
			completion.get_error(),
			&"",
			terminal_metadata,
			_finalizing
		)
		return
	var _completed_item: bool = _mark_item_terminal(
		key,
		ItemState.SUCCEEDED,
		completion.get_result(),
		"",
		&"",
		terminal_metadata,
		_finalizing
	)


## 整批已取消时返回 false；ANY 看首个成功项，其它策略要求全部成功。
## [br]
## @api private
## [br]
func _compute_success() -> bool:
	if _cancelled:
		return false
	match completion_policy:
		CompletionPolicy.ANY:
			return _count_items_with_state(ItemState.SUCCEEDED) > 0
		_:
			return (get_completed_count() == get_count() and not _has_failed_or_cancelled_item())


## 检查是否存在失败或取消状态的条目。
## [br]
## @api private
## [br]
func _has_failed_or_cancelled_item() -> bool:
	return get_failed_count() > 0 or get_cancelled_count() > 0


## 统计状态规范化后与目标 ItemState 相同的条目数。
## [br]
## @api private
## [br]
func _count_items_with_state(state: ItemState) -> int:
	var count: int = 0
	for item_variant: Variant in _items.values():
		var item: Dictionary = GFVariantData.as_dictionary(item_variant)
		if _get_item_state(item) == state:
			count += 1
	return count


## 为每个 key 生成包含状态、结果、错误、取消原因和元数据的报告项。
## [br]
## @api private
## [br]
func _get_items_report() -> Dictionary:
	var result: Dictionary = {}
	for key: Variant in _items.keys():
		var item: Dictionary = _get_item(key)
		var state: ItemState = _get_item_state(item)
		result[GFVariantData.duplicate_graph(key)] = {
			"state": state,
			"state_name": _state_to_name(state),
			"done": _is_item_done(item),
			"success": state == ItemState.SUCCEEDED,
			"result": _get_item_result(item),
			"error": GFVariantData.get_option_string(item, "error"),
			"cancel_reason": GFVariantData.get_option_string_name(item, "cancel_reason"),
			"metadata": GFVariantData.get_option_dictionary(item, "metadata"),
		}
	return result


## 移除指定响应的监听记录，并在回调仍连接时断开 completed 信号。
## [br]
## @api private
## [br]
func _disconnect_watched_response(key: Variant) -> void:
	var entry: Dictionary = _get_watched_response_entry(key)
	var _erase_result: bool = _watched_responses.erase(key)
	if entry.is_empty():
		return

	var response: GFHttpResponse = _get_entry_response(entry)
	var callback: Callable = _get_entry_callback(entry)
	if (
		response != null
		and callback.is_valid()
		and response.completed.is_connected(callback)
	):
		response.completed.disconnect(callback)


## 移除指定完成源的监听记录，并在回调仍连接时断开 completed 信号。
## [br]
## @api private
## [br]
func _disconnect_watched_completion(key: Variant) -> void:
	var entry: Dictionary = _get_watched_completion_entry(key)
	var _erase_result: bool = _watched_completions.erase(key)
	if entry.is_empty():
		return

	var completion: GFAsyncCompletion = _get_entry_completion(entry)
	var callback: Callable = _get_entry_callback(entry)
	if (
		completion != null
		and callback.is_valid()
		and completion.completed.is_connected(callback)
	):
		completion.completed.disconnect(callback)


## 断开并清空所有仍登记的 GFHttpResponse 监听。
## [br]
## @api private
## [br]
func _disconnect_all_watched_responses() -> void:
	for key: Variant in _watched_responses.keys():
		_disconnect_watched_response(key)
	_watched_responses.clear()


## 断开并清空所有仍登记的 GFAsyncCompletion 监听。
## [br]
## @api private
## [br]
func _disconnect_all_watched_completions() -> void:
	for key: Variant in _watched_completions.keys():
		_disconnect_watched_completion(key)
	_watched_completions.clear()


## 断开所有已登记取消 token 的回调并清空关联表。
## [br]
## @api private
## [br]
func _disconnect_cancel_token() -> void:
	for entry_value: Variant in _cancel_token_callbacks.values():
		var entry: Dictionary = GFVariantData.as_dictionary(entry_value)
		var token: GFCancellationToken = _variant_to_cancel_token(GFVariantData.get_option_value(entry, "token"))
		var callback: Callable = _variant_to_callable(
			GFVariantData.get_option_value(
				entry,
				"callback",
				Callable()
			)
		)
		if (
			token != null
			and callback.is_valid()
			and token.cancel_requested.is_connected(callback)
		):
			token.cancel_requested.disconnect(callback)
	_cancel_token_callbacks.clear()


## 释放当前超时取消源并将引用清空。
## [br]
## @api private
## [br]
func _dispose_timeout_source() -> void:
	if _timeout_source != null:
		_timeout_source.dispose()
	_timeout_source = null


## 若条目取消回调有效，则以 key 和原因调用。
## [br]
## @api private
## [br]
func _call_item_cancel_callback(key: Variant, reason: StringName) -> void:
	var item: Dictionary = _get_item(key)
	var callback: Callable = _get_item_cancel_callback(item)
	if callback.is_valid():
		item["cancel_callback"] = Callable()
		_items[key] = item
		callback.call(
			GFVariantData.duplicate_graph(key),
			reason
		)


## 从条目表读取并转换记录；key 不存在时返回空字典。
## [br]
## @api private
## [br]
func _get_item(key: Variant) -> Dictionary:
	return GFVariantData.as_dictionary(
		GFVariantData.get_option_value(
			_items,
			key,
			{}
		)
	)


## 读取条目 done 标记，缺失时按 false 处理。
## [br]
## @api private
## [br]
func _is_item_done(item: Dictionary) -> bool:
	return GFVariantData.get_option_bool(
		item,
		"done",
		false
	)


## 将记录中的状态整数收窄为已知 ItemState，未知值回退到 PENDING。
## [br]
## @api private
## [br]
func _get_item_state(item: Dictionary) -> ItemState:
	var state_value: int = GFVariantData.get_option_int(
		item,
		"state",
		ItemState.PENDING
	)
	match state_value:
		ItemState.SUCCEEDED:
			return ItemState.SUCCEEDED
		ItemState.FAILED:
			return ItemState.FAILED
		ItemState.CANCELLED:
			return ItemState.CANCELLED
		_:
			return ItemState.PENDING


## 读取条目 result 字段，缺失时返回 Variant 默认值。
## [br]
## @api private
## [br]
func _get_item_result(item: Dictionary) -> Variant:
	return GFVariantData.duplicate_graph(GFVariantData.get_option_value(item, "result"))


## 将条目取消回调字段收窄为 Callable，其他值返回空 Callable。
## [br]
## @api private
## [br]
func _get_item_cancel_callback(item: Dictionary) -> Callable:
	return _variant_to_callable(
		GFVariantData.get_option_value(
			item,
			"cancel_callback",
			Callable()
		)
	)


## 读取响应监听记录；缺失或类型不符时返回空字典。
## [br]
## @api private
## [br]
func _get_watched_response_entry(key: Variant) -> Dictionary:
	return GFVariantData.as_dictionary(
		GFVariantData.get_option_value(
			_watched_responses,
			key,
			{}
		)
	)


## 读取完成源监听记录；缺失或类型不符时返回空字典。
## [br]
## @api private
## [br]
func _get_watched_completion_entry(key: Variant) -> Dictionary:
	return GFVariantData.as_dictionary(
		GFVariantData.get_option_value(
			_watched_completions,
			key,
			{}
		)
	)


## 将监听记录的 response 字段收窄为 GFHttpResponse。
## [br]
## @api private
## [br]
func _get_entry_response(entry: Dictionary) -> GFHttpResponse:
	return _variant_to_http_response(GFVariantData.get_option_value(entry, "response"))


## 将监听记录的 completion 字段收窄为 GFAsyncCompletion。
## [br]
## @api private
## [br]
func _get_entry_completion(entry: Dictionary) -> GFAsyncCompletion:
	return _variant_to_async_completion(GFVariantData.get_option_value(entry, "completion"))


## 将监听记录的 callback 字段收窄为 Callable。
## [br]
## @api private
## [br]
func _get_entry_callback(entry: Dictionary) -> Callable:
	return _variant_to_callable(
		GFVariantData.get_option_value(
			entry,
			"callback",
			Callable()
		)
	)


## 将终态元数据逐键合并进条目元数据，同名键由终态值覆盖。
## [br]
## @api private
## [br]
func _merge_item_metadata(item: Dictionary, terminal_metadata: Dictionary) -> Dictionary:
	var result: Dictionary = GFVariantData.get_option_dictionary(item, "metadata")
	for metadata_key: Variant in terminal_metadata.keys():
		result[metadata_key] = GFVariantData.duplicate_graph(terminal_metadata[metadata_key])
	return result


## 将 GFHttpResponse Variant 收窄为目标类型，其余值返回 null。
## [br]
## @api private
## [br]
func _variant_to_http_response(value: Variant) -> GFHttpResponse:
	if value is GFHttpResponse:
		var response: GFHttpResponse = value
		return response
	return null


## 将 GFAsyncCompletion Variant 收窄为目标类型，其余值返回 null。
## [br]
## @api private
## [br]
func _variant_to_async_completion(value: Variant) -> GFAsyncCompletion:
	if value is GFAsyncCompletion:
		var completion: GFAsyncCompletion = value
		return completion
	return null


## 将 GFCancellationToken Variant 收窄为目标类型，其余值返回 null。
## [br]
## @api private
## [br]
func _variant_to_cancel_token(value: Variant) -> GFCancellationToken:
	if value is GFCancellationToken:
		var token: GFCancellationToken = value
		return token
	return null


## 将 Callable Variant 收窄为 Callable，其余值返回空 Callable。
## [br]
## @api private
## [br]
func _variant_to_callable(value: Variant) -> Callable:
	if value is Callable:
		var callback: Callable = value
		return callback
	return Callable()


## 将终态枚举映射为稳定的 succeeded、failed、cancelled 或 pending 名称。
## [br]
## @api private
## [br]
func _state_to_name(state: ItemState) -> StringName:
	match state:
		ItemState.SUCCEEDED:
			return &"succeeded"
		ItemState.FAILED:
			return &"failed"
		ItemState.CANCELLED:
			return &"cancelled"
		_:
			return &"pending"


# --- 信号处理函数 ---

## 响应完成信号处理器：先清理监听，再按响应状态写入条目终态。
## [br]
## @api private
## [br]
func _on_response_completed(
	response: GFHttpResponse,
	key: Variant,
	generation: int
) -> void:
	if generation != _generation:
		return
	_disconnect_watched_response(key)
	_mark_response_completed(response, key)


## 通用完成信号处理器：先清理监听，再复制完成源的终态数据到条目。
## [br]
## @api private
## [br]
func _on_completion_completed(
	completion: GFAsyncCompletion,
	key: Variant,
	generation: int
) -> void:
	if generation != _generation:
		return
	_disconnect_watched_completion(key)
	_mark_completion_completed(completion, key)
