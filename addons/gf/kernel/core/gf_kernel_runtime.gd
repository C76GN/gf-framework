## GFKernelRuntime: GFArchitecture 的内核运行时状态机。
##
## 该类型只承载架构主生命周期、generation 和事务上下文，不直接认识 Model、
## System、Utility 或项目业务对象。
## [br]
## @api framework_internal
## [br]
## @category internal_helper
## [br]
## @since 8.0.0
## [br]
## @layer kernel/core
class_name GFKernelRuntime
extends RefCounted


# --- 枚举 ---

## 架构主生命周期状态。
## [br]
## @api framework_internal
## [br]
## @layer kernel/core
enum LifecycleState {
	## 尚未初始化。
	NEW,
	## 正在推进模块生命周期。
	INITIALIZING,
	## 模块已完成初始化，正在显式激活运行期能力。
	ACTIVATING,
	## 已完成第四阶段 activation，并开放运行时准入。
	READY,
	## 初始化失败，注册表应保持失败边界。
	FAILED,
	## 已停止接纳新工作，正在排空已接纳工作。
	QUIESCING,
	## 正在释放运行时。
	DISPOSING,
	## 已释放，进入终态。
	DISPOSED,
}


# --- 私有变量 ---

## 当前架构主生命周期状态。
## [br]
## @api private
var _state: LifecycleState = LifecycleState.NEW

## 当前生命周期代次；初始化、失败和释放边界会推进此值。
## [br]
## @api private
var _lifecycle_generation: int = 0

## 尚未从运行时登记表移除的事务上下文。
## [br]
## @api private
var _transactions: Dictionary[Transaction, bool] = {}


# --- 框架内部方法 ---

## 返回当前主生命周期状态。
## [br]
## @api framework_internal
## [br]
## @layer kernel/core
## [br]
## @return 当前 LifecycleState 值。
func get_state() -> LifecycleState:
	return _state


## 返回当前主生命周期状态名称。
## [br]
## @api framework_internal
## [br]
## @layer kernel/core
## [br]
## @return 适合诊断输出的状态名称。
func get_state_name() -> String:
	match _state:
		LifecycleState.NEW:
			return "new"
		LifecycleState.INITIALIZING:
			return "initializing"
		LifecycleState.ACTIVATING:
			return "activating"
		LifecycleState.READY:
			return "ready"
		LifecycleState.FAILED:
			return "failed"
		LifecycleState.QUIESCING:
			return "quiescing"
		LifecycleState.DISPOSING:
			return "disposing"
		LifecycleState.DISPOSED:
			return "disposed"
		_:
			return "unknown"


## 返回当前生命周期 generation。
## [br]
## @api framework_internal
## [br]
## @layer kernel/core
## [br]
## @return 当前 generation。
func get_lifecycle_generation() -> int:
	return _lifecycle_generation


## 检查指定 generation 是否仍为当前 generation。
## [br]
## @api framework_internal
## [br]
## @layer kernel/core
## [br]
## @param lifecycle_generation: 待检查的 generation。
## [br]
## @return generation 匹配时返回 true。
func is_generation_current(lifecycle_generation: int) -> bool:
	return _lifecycle_generation == lifecycle_generation


## 检查架构是否处于 ready 状态。
## [br]
## @api framework_internal
## [br]
## @layer kernel/core
## [br]
## @return ready 状态返回 true。
func is_ready() -> bool:
	return _state == LifecycleState.READY


## 检查架构是否正在初始化。
## [br]
## @api framework_internal
## [br]
## @layer kernel/core
## [br]
## @return initializing 状态返回 true。
func is_initializing() -> bool:
	return _state == LifecycleState.INITIALIZING


## 检查架构是否正在激活。
## [br]
## @api framework_internal
## [br]
## @layer kernel/core
## [br]
## @return activating 状态返回 true。
func is_activating() -> bool:
	return _state == LifecycleState.ACTIVATING


## 检查架构是否已失败。
## [br]
## @api framework_internal
## [br]
## @layer kernel/core
## [br]
## @return failed 状态返回 true。
func has_failed() -> bool:
	return _state == LifecycleState.FAILED


## 检查架构是否正在静默并排空已接纳工作。
## [br]
## @api framework_internal
## [br]
## @layer kernel/core
## [br]
## @return quiescing 状态返回 true。
func is_quiescing() -> bool:
	return _state == LifecycleState.QUIESCING


## 检查架构是否正在释放。
## [br]
## @api framework_internal
## [br]
## @layer kernel/core
## [br]
## @return disposing 状态返回 true。
func is_disposing() -> bool:
	return _state == LifecycleState.DISPOSING


## 检查架构是否已释放。
## [br]
## @api framework_internal
## [br]
## @layer kernel/core
## [br]
## @return disposed 状态返回 true。
func is_disposed() -> bool:
	return _state == LifecycleState.DISPOSED


## 检查当前生命周期是否允许异步写回继续提交。
## [br]
## @api framework_internal
## [br]
## @layer kernel/core
## [br]
## @return initializing、activating、ready 或 quiescing 状态返回 true。
func is_lifecycle_active() -> bool:
	return (
		_state
		in [
			LifecycleState.INITIALIZING,
			LifecycleState.ACTIVATING,
			LifecycleState.READY,
			LifecycleState.QUIESCING,
		]
	)


## 开始一次初始化流程并推进 generation。
## [br]
## @api framework_internal
## [br]
## @layer kernel/core
## [br]
## @return 新初始化流程的 generation；正在或已经 dispose 时返回 -1。
func begin_initialization() -> int:
	if _state != LifecycleState.NEW:
		return -1
	_lifecycle_generation += 1
	_state = LifecycleState.INITIALIZING
	return _lifecycle_generation


## 从初始化阶段进入显式激活阶段。
## [br]
## @api framework_internal
## [br]
## @layer kernel/core
## [br]
## @param lifecycle_generation: 当前生命周期流程持有的 generation。
## [br]
## @return generation 仍有效且正在初始化时返回 true。
func begin_activation(lifecycle_generation: int) -> bool:
	if not is_generation_current(lifecycle_generation):
		return false
	if _state != LifecycleState.INITIALIZING:
		return false
	_state = LifecycleState.ACTIVATING
	return true


## 完成显式激活并进入 ready 状态。
## [br]
## @api framework_internal
## [br]
## @layer kernel/core
## [br]
## @param lifecycle_generation: 当前生命周期流程持有的 generation。
## [br]
## @return generation 仍有效且正在激活时返回 true。
func finish_activation(lifecycle_generation: int) -> bool:
	if not is_generation_current(lifecycle_generation):
		return false
	if _state != LifecycleState.ACTIVATING:
		return false
	_state = LifecycleState.READY
	return true


## 将当前初始化流程标记为失败并推进 generation。
## [br]
## @api framework_internal
## [br]
## @layer kernel/core
## [br]
## @param lifecycle_generation: 触发失败的流程 generation。
## [br]
## @return 首次进入 failed 状态时返回 true。
func fail_initialization(lifecycle_generation: int) -> bool:
	if (
		_state == LifecycleState.FAILED
		or _state == LifecycleState.QUIESCING
		or _state == LifecycleState.DISPOSING
		or _state == LifecycleState.DISPOSED
	):
		return false
	if not is_generation_current(lifecycle_generation):
		return false
	_lifecycle_generation += 1
	_state = LifecycleState.FAILED
	_mark_transactions_failed()
	return true


## 将失败状态清回 NEW，供安全重试使用。
## [br]
## @api framework_internal
## [br]
## @layer kernel/core
## [br]
## @return 状态发生改变时返回 true。
func clear_failure() -> bool:
	if _state != LifecycleState.FAILED:
		return false
	_state = LifecycleState.NEW
	return true


## 开始静默流程，不推进 generation，也不使活动事务失效。
##
## 已接纳 continuation 可在该状态继续提交；新工作应由架构组合层拒绝。
## [br]
## @api framework_internal
## [br]
## @layer kernel/core
## [br]
## @return 本次调用成功进入 quiescing 状态时返回 true。
func begin_quiesce() -> bool:
	if (
		_state == LifecycleState.QUIESCING
		or _state == LifecycleState.DISPOSING
		or _state == LifecycleState.DISPOSED
	):
		return false
	_state = LifecycleState.QUIESCING
	return true


## 开始释放流程并推进 generation。
##
## 正常异步关闭会从 quiescing 进入该状态；同步或强制释放也可以从其他非终态
## 直接进入该状态。
## [br]
## @api framework_internal
## [br]
## @layer kernel/core
## [br]
## @return 本次调用成功进入 disposing 状态时返回 true。
func begin_dispose() -> bool:
	if _state == LifecycleState.DISPOSING or _state == LifecycleState.DISPOSED:
		return false
	_lifecycle_generation += 1
	_state = LifecycleState.DISPOSING
	return true


## 完成释放流程并进入 disposed 终态。
## [br]
## @api framework_internal
## [br]
## @layer kernel/core
func finish_dispose() -> void:
	if _state != LifecycleState.DISPOSING:
		return
	_state = LifecycleState.DISPOSED
	_transactions.clear()


## 开始一个运行时事务上下文。
## [br]
## @api framework_internal
## [br]
## @layer kernel/core
## [br]
## @param label: 事务诊断名称。
## [br]
## @return 仅由此运行时登记的事务句柄。
func begin_transaction(label: String) -> Transaction:
	var transaction: Transaction = Transaction.new(
		get_instance_id(),
		_lifecycle_generation,
		label
	)
	_transactions[transaction] = true
	return transaction


## 移除本实例登记的事务；重复完成或传入其他实例的句柄无副作用。
## [br]
## @api framework_internal
## [br]
## @layer kernel/core
## [br]
## @param transaction: begin_transaction() 返回的事务。
func finish_transaction(transaction: Transaction) -> void:
	if transaction != null:
		var _removed: bool = _transactions.erase(transaction)


## 只有本实例仍登记且属于当前代际的事务可以继续。
## [br]
## @api framework_internal
## [br]
## @layer kernel/core
## [br]
## @param transaction: 待检查的事务。
## [br]
## @return 事务无效、已完成、属于其他运行时或代际过期时返回 true。
func is_transaction_invalidated(transaction: Transaction) -> bool:
	return (
		transaction == null
		or not _transactions.has(transaction)
		or transaction._generation != _lifecycle_generation
	)


## 检查本实例是否在初始化失败时标记了该事务；完成后仍保留失败原因。
## [br]
## @api framework_internal
## [br]
## @layer kernel/core
## [br]
## @param transaction: 待检查的事务。
## [br]
## @return 本运行时曾将该事务标记为失败时返回 true。
func is_transaction_failed(transaction: Transaction) -> bool:
	return (
		transaction != null
		and transaction._owner_id == get_instance_id()
		and transaction._failed
	)


# --- 私有/辅助方法 ---

## 将当前登记的所有事务标记为初始化失败。
## [br]
## @api private
func _mark_transactions_failed() -> void:
	for transaction: Transaction in _transactions:
		transaction._failed = true


# --- 内部类 ---

## Transaction: 由创建方运行时按对象身份登记的生命周期事务。
## [br]
## @api framework_internal
## [br]
## @layer kernel/core
class Transaction:
	extends RefCounted


	# --- 私有变量 ---

	## 创建方实例 ID，用于在事务结束后识别失败归属。
	## [br]
	## @api private
	var _owner_id: int

	## 开始事务时的生命周期代际。
	## [br]
	## @api private
	var _generation: int

	## 调试器中显示的操作名称。
	## [br]
	## @api private
	var _label: String

	## 初始化失败时由所属运行时标记。
	## [br]
	## @api private
	var _failed: bool = false


	# --- Godot 生命周期方法 ---

	## 记录事务归属和诊断信息。
	## [br]
	## @api framework_internal
	## [br]
	## @param owner_id: 创建方运行时实例 ID。
	## [br]
	## @param generation: 开始时的生命周期代际。
	## [br]
	## @param label: 操作名称。
	func _init(
		owner_id: int,
		generation: int,
		label: String
	) -> void:
		_owner_id = owner_id
		_generation = generation
		_label = label
