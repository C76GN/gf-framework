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
