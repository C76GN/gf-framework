# 连接作用域内的 GF 简单事件，把有效载荷转换为整数进度输入。
extends RefCounted


# --- 私有变量 ---

## 订阅令牌绑定原始事件源，并随所有者清理而失效。
## [br]
## @api private
var _subscriptions: Dictionary[StringName, GFSubscriptionToken] = {}


# --- 框架内部方法 ---

## 把显式发布送到当前作用域的所有监听者。
## [br]
## @api framework_internal
## [br]
## @since unreleased
## [br]
## @param architecture: 当前发布作用域。
## [br]
## @param event_id: 事件标识。
## [br]
## @param amount: 整数进度。
## [br]
## @return: 是否通过总线发送。
func publish_for_framework(
	architecture: GFArchitecture,
	event_id: StringName,
	amount: int
) -> bool:
	if architecture == null:
		return false
	architecture.send_simple_event(event_id, amount)
	return true


## 为首个对此事件感兴趣的活动任务建立一个所有者订阅。
## [br]
## @api framework_internal
## [br]
## @since unreleased
## [br]
## @param architecture: 订阅所属架构。
## [br]
## @param owner: 用于 GF 生命周期清理的宿主。
## [br]
## @param event_id: 订阅标识。
## [br]
## @param receiver: 接收事件标识和整数增量的规则入口。
func subscribe_for_framework(
	architecture: GFArchitecture,
	owner: GFUtility,
	event_id: StringName,
	receiver: Callable
) -> void:
	if architecture == null or _subscriptions.has(event_id):
		return
	var listener: GFEventListener = GFEventListener.from_callable(
		_on_event.bind(event_id, receiver),
		1,
		"quest_event"
	)
	var token: GFSubscriptionToken = architecture.subscribe_simple_event(
		event_id,
		listener.with_owner(owner)
	)
	if token.is_active():
		_subscriptions[event_id] = token


## 从注册时的同一架构注销监听器。
## [br]
## @api framework_internal
## [br]
## @since unreleased
## [br]
## @param event_id: 退订标识。
func unsubscribe_for_framework(event_id: StringName) -> void:
	if not _subscriptions.has(event_id):
		return
	var token: GFSubscriptionToken = _subscriptions[event_id]
	var _removed: bool = _subscriptions.erase(event_id)
	var _cancelled: bool = token.cancel()


## 在恢复快照或释放服务时退订全部事件。
## [br]
## @api framework_internal
## [br]
## @since unreleased
func clear_for_framework() -> void:
	for event_id: StringName in _subscriptions.keys():
		unsubscribe_for_framework(event_id)


# --- 信号处理函数 ---

## 接受整数及带 amount 整数字段的消息，忽略其他载荷。
## [br]
## @api private
func _on_event(
	payload: Variant,
	event_id: StringName,
	receiver: Callable
) -> void:
	var amount: Variant = payload
	if payload is Dictionary:
		var record: Dictionary = payload
		amount = record.get("amount")
	if amount is int and receiver.is_valid():
		var _applied: Variant = receiver.call(event_id, amount)
