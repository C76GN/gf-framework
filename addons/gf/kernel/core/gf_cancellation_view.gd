## 供预算和纯数据复制在工作检查点轮询的只读取消状态。
##
## 实现应保留首次取消原因和时间，不向读取者授予取消权。跨线程读取需要实现明确保证线程安全。
## 需要订阅取消信号或读取附加元数据时使用 [GFCancellationToken]。
## [br]
## @api public
## [br]
## @category protocol
## [br]
## @since unreleased
@abstract
class_name GFCancellationView
extends RefCounted


# --- 私有变量 ---

## 只串行化取消登记与提交裁决，不在锁内轮询视图、发信号或执行业务代码。
## [br]
## @api private
static var _publication_mutex: Mutex = Mutex.new()

## 主动来源在对外报告取消前置位。纯轮询实现保持默认值。
## [br]
## @api private
var _registered: bool = false


# --- 公共方法 ---

## 查询是否收到取消请求，已取消的视图不会恢复为未取消。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @return 已请求取消时返回 true。
@abstract
func is_cancel_requested() -> bool


## 读取首次取消的原因。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @return 提供者定义的稳定名称，未取消时为空。
@abstract
func get_cancel_reason() -> StringName


## 读取首次取消的单调时钟时间。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @return 请求时的 Time.get_ticks_msec()，未取消时为 0。请用 is_cancel_requested() 判断是否取消。
@abstract
func get_cancel_requested_msec() -> int


# --- 框架内部方法 ---

## 换绑时以这次读作为旧来源解除关联的时点。与取消登记和提交裁决共用锁，不调用项目轮询代码。
## [br]
## @api framework_internal
## [br]
## @param previous: 即将解绑的非空视图。
## [br]
## @return 该来源在解绑前是否已主动登记取消。
static func registered_before_detach_for_framework(previous: GFCancellationView) -> bool:
	_publication_mutex.lock()
	var registered: bool = previous._registered
	_publication_mutex.unlock()
	return registered


# --- 私有/辅助方法 ---

## 由支持主动通知的实现调用。与自身的取消写入同步，并先于回调。
## [br]
## @api private
func _register_cancellation() -> void:
	_publication_mutex.lock()
	_registered = true
	_publication_mutex.unlock()


# --- 内部类 ---

## 每次发布持有独立的一次性裁决。直接读取两个来源的登记位，不订阅信号或保留来源。
## [br]
## @api framework_internal
class Publication extends RefCounted:


	# --- 私有变量 ---

	## 首次取消或提交胜出后不可重用。
	## [br]
	## @api private
	var _decided: bool = false


	# --- 框架内部方法 ---

	## 由操作拥有线程取消尚未取得提交资格的操作。
	## [br]
	## @api framework_internal
	## [br]
	## @return 取消先于提交时返回 true。
	func cancel() -> bool:
		GFCancellationView._publication_mutex.lock()
		var accepted: bool = not _decided
		_decided = true
		GFCancellationView._publication_mutex.unlock()
		return accepted


	## 在暂停和发布前同步检查取消登记。正常暂停仍可恢复。锁内不调用项目代码。
	## [br]
	## @api framework_internal
	## [br]
	## @param total: 整次操作的取消视图，可以为 null。
	## [br]
	## @param frame: 当前推进的取消视图，可以为 null。
	## [br]
	## @param publish: 为真时本次检查同时申请发布资格。
	## [br]
	## @return pending 表示可继续推进，granted 表示取得资格，total 或 frame 表示对应来源已取消，closed 表示已有裁决。
	func decide(
		total: GFCancellationView,
		frame: GFCancellationView,
		publish: bool
	) -> StringName:
		GFCancellationView._publication_mutex.lock()
		var result: StringName = &"granted"
		if _decided:
			result = &"closed"
		elif total != null and total._registered:
			result = &"total"
		elif frame != null and frame._registered:
			result = &"frame"
		elif not publish:
			result = &"pending"
		_decided = result != &"pending"
		GFCancellationView._publication_mutex.unlock()
		return result
