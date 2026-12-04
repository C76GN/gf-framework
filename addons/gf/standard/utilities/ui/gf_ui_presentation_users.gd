# 导航与表现共享的页面使用登记。每个页面独立等待其最后一个绑定归还。
extends RefCounted


# --- 常量 ---

## 仅在页面仍有使用者时保存登记。
## [br]
## @api private
const _PRESENTATION_USERS: StringName = &"_gf_ui_presentation_users"


# --- 框架内部方法 ---

## 为使用页面的目标或输入登记实际归还时间。
## [br]
## @api framework_internal
## [br]
## @param panel: 项目表现仍在使用的页面。
## [br]
## @param released: 绑定完成清理时结算的句柄。
static func retain(panel: Control, released: GFAsyncCompletion) -> void:
	if (
		not is_instance_valid(panel)
		or released == null
		or released.is_completed()
	):
		return
	var users: _PanelUsers
	if panel.has_meta(_PRESENTATION_USERS):
		users = panel.get_meta(_PRESENTATION_USERS)
	else:
		users = _PanelUsers.new()
		users._panel = weakref(panel)
		panel.set_meta(_PRESENTATION_USERS, users)
	users._retain(released)


## 查询页面是否仍有表现绑定等待归还。
## [br]
## @api framework_internal
## [br]
## @param panel: 当前导航准备移除或换父的面板。
## [br]
## @return 页面上有未归还的绑定时返回 true。
static func has_users(panel: Node) -> bool:
	return panel.has_meta(_PRESENTATION_USERS)


## 将当前导航的实际退场操作留到最后一次归还。
## [br]
## @api framework_internal
## [br]
## @param panel: 准备退出的页面。
## [br]
## @param release: 无参数的退场回调，调用时由导航复核身份。
## [br]
## @return 有使用者接管回调时返回 true。
static func defer_release(panel: Control, release: Callable) -> bool:
	if not has_users(panel):
		return false
	var users: _PanelUsers = panel.get_meta(_PRESENTATION_USERS)
	users._when_unused = release
	return true


# --- 内部类 ---

## 单个页面的表现使用者，共同决定何时允许物理退场。
## [br]
## @api private
class _PanelUsers extends RefCounted:


	# --- 私有变量 ---

	## 登记这些使用者的页面。
	## [br]
	## @api private
	var _panel: WeakRef

	## 尚未归还的绑定；每个句柄只登记一次。
	## [br]
	## @api private
	var _pending: Dictionary[GFAsyncCompletion, bool] = {}

	## 最近一轮要求物理退场的导航，在最后一次归还时复核身份。
	## [br]
	## @api private
	var _when_unused: Callable


	# --- 私有/辅助方法 ---

	## 登记绑定并在实际归还时接收通知。
	## [br]
	## @api private
	func _retain(released: GFAsyncCompletion) -> void:
		if _pending.has(released):
			return
		_pending[released] = true
		var _connected: int = released.completed.connect(
			_on_returned,
			CONNECT_ONE_SHOT as Object.ConnectFlags
		)


	# --- 信号处理函数 ---

	## 先解除页面登记，使退场回调中的再次导航可以持有新的绑定。
	## [br]
	## @api private
	func _on_returned(released: GFAsyncCompletion) -> void:
		var _removed: bool = _pending.erase(released)
		if not _pending.is_empty():
			return
		var panel: Control = _panel.get_ref()
		if is_instance_valid(panel):
			panel.remove_meta(_PRESENTATION_USERS)
		if _when_unused.is_valid():
			_when_unused.call()
