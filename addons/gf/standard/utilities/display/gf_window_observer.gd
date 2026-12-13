## GFWindowObserver: 主线程按窗口共享采样和订阅，可早于 Gf 初始化使用。
## [br]
## @api public
## [br]
## @category runtime_service
## [br]
## @since unreleased
class_name GFWindowObserver
extends RefCounted


# --- 私有变量 ---

## 仅持有具有活动订阅的观测器。
## [br]
## @api private
static var _sources: Dictionary[int, GFWindowObserver] = {}

## 本次绑定的窗口。
## [br]
## @api private
var _window: Window

## 释放登记与待采样回调时不再依赖窗口仍然有效或仍在树中。
## [br]
## @api private
var _window_id: int = 0

## 登记下一帧回调的场景树。
## [br]
## @api private
var _tree: SceneTree

## 活动句柄对应的接收函数。
## [br]
## @api private
var _listeners: Dictionary[GFLifetimeSubscription, Callable] = {}

## 最近一次采样，包含失败状态。
## [br]
## @api private
var _current: Dictionary = {}

## 首次有效样本。
## [br]
## @api private
var _first: Dictionary = {}

## 最近一次有效样本。
## [br]
## @api private
var _last_valid: Dictionary = {}

## 绑定期内的修订号。
## [br]
## @api private
var _revision: int = 0

## 即使窗口几何不变也需要重采样平台数据。
## [br]
## @api private
var _forced: bool = false


# --- 公共方法 ---

## 每窗只连接一次 size_changed。订阅后用 snapshot 读取初值，后续变化在下一帧合并通知。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param window: 已入树的目标窗口。
## [br]
## @param owner: 已入树的使用者，退出时自动取消。
## [br]
## @param callback: 接收一份独立快照的同步回调。
## [br]
## @schema callback: Callable(snapshot: Dictionary) -> void。字段同 snapshot()。
## [br]
## @return 重复订阅返回同一令牌。无效输入返回 null。隐藏而不退树时主动 cancel。
static func subscribe(
	window: Window,
	owner: Node,
	callback: Callable
) -> GFLifetimeSubscription:
	if (
		not is_instance_valid(window)
		or not window.is_inside_tree()
		or window.is_queued_for_deletion()
		or not is_instance_valid(owner)
		or not owner.is_inside_tree()
		or owner.is_queued_for_deletion()
		or not callback.is_valid()
	):
		return null
	var id: int = window.get_instance_id()
	var source: GFWindowObserver = _sources.get(id)
	if source == null:
		source = GFWindowObserver.new()
		source._window = window
		source._window_id = id
		source._tree = window.get_tree()
		_sources[id] = source
		var _resize: int = window.size_changed.connect(source._schedule)
		# tree_exiting 期间窗口仍在树中，此时的新订阅也要随本次离树结束。
		var _exit: int = window.tree_exited.connect(source._close)
		source._sample()
	for token: GFLifetimeSubscription in source._listeners:
		if token.get_owner() == owner and source._listeners[token] == callback:
			return token
	var handle: GFLifetimeSubscription = GFLifetimeSubscription.new(owner, source._remove_inactive)
	source._listeners[handle] = callback
	return handle


## 返回当前已提交样本，不同步触发新的窗口读取。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param window: 当前有订阅的窗口。
## [br]
## @return 首次绑定时记录首次有效样本。未绑定时返回 ok 为 false。
## [br]
## @schema return: Dictionary，绑定后含 ok、revision、first、current、last_valid。三个样本均为 GFWindowLayout.measure 的结果或空字典。
static func snapshot(window: Window) -> Dictionary:
	if not is_instance_valid(window):
		return { "ok": false }
	var source: GFWindowObserver = _sources.get(window.get_instance_id())
	if source == null:
		return { "ok": false }
	return source._report()


## 窗口几何以外的系统边距或项目策略变化时，请求一次合并通知。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param window: 已订阅的窗口。
static func invalidate(window: Window) -> void:
	if not is_instance_valid(window):
		return
	var source: GFWindowObserver = _sources.get(window.get_instance_id())
	if source != null:
		source._forced = true
		source._schedule()


# --- 私有/辅助方法 ---

## 同帧多次变化只挂一次下一帧回调。
## [br]
## @api private
func _schedule() -> void:
	if not is_instance_valid(_window) or not _window.is_inside_tree():
		return
	if not _tree.process_frame.is_connected(_sample):
		var _pending: int = _tree.process_frame.connect(_sample, CONNECT_ONE_SHOT)


## 提交后才通知。旧代次和已取消的回调不会继续执行。
## [br]
## @api private
func _sample() -> void:
	if not is_instance_valid(_window) or not _window.is_inside_tree():
		_close()
		return
	var next: Dictionary = GFWindowLayout.measure(_window)
	if not _forced and _current == next:
		return
	_forced = false
	_current = next
	_revision += 1
	if _current.ok:
		_last_valid = _current
		if _first.is_empty():
			_first = _current
	for handle: GFLifetimeSubscription in _listeners.keys():
		if not _listeners.has(handle):
			continue
		var callback: Callable = _listeners[handle]
		if handle.is_active() and callback.is_valid():
			callback.call(_report())
		else:
			var _cancelled: bool = handle.cancel()


## 隔离订阅者看到的历史数据。
## [br]
## @api private
func _report() -> Dictionary:
	return {
		"ok": _current.ok,
		"revision": _revision,
		"first": _first.duplicate(),
		"current": _current.duplicate(),
		"last_valid": _last_valid.duplicate(),
	}


## 移除当前已失活的令牌。
## [br]
## @api private
func _remove_inactive() -> void:
	for token: GFLifetimeSubscription in _listeners.keys():
		if not token.is_active():
			var _removed: bool = _listeners.erase(token)
	if _listeners.is_empty():
		_close()


## 断开所有宿主和窗口回调。
## [br]
## @api private
func _close() -> void:
	if _window_id == 0:
		return
	var _removed: bool = _sources.erase(_window_id)
	_window_id = 0
	if is_instance_valid(_window):
		_window.size_changed.disconnect(_schedule)
		_window.tree_exited.disconnect(_close)
	_window = null
	if is_instance_valid(_tree) and _tree.process_frame.is_connected(_sample):
		_tree.process_frame.disconnect(_sample)
	_tree = null
	for token: GFLifetimeSubscription in _listeners.keys():
		var _ended: bool = token._deactivate_from_source()
	_listeners.clear()
