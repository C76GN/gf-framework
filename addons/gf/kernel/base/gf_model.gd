## GFModel: 数据层抽象基类。
##
## 负责管理应用数据和业务状态。
## 子类可以实现 'init'、'async_init'、'ready'、'begin_activation'、
## 'begin_quiesce'、'dispose' 来管理其生命周期。
##
## 四阶段启动与关闭约定：
##   - 'init'       阶段：只允许初始化自身内部变量，禁止跨模块获取依赖。
##   - 'async_init' 阶段：可使用 await，用于异步资源加载等操作。
##   - 'ready'      阶段：当前模块声明的依赖已按 DAG 完成 ready，可完成同步装配。
##   - 'begin_activation' 阶段：显式启动运行期能力，并返回一次性完成源。
##   - 'begin_quiesce' 阶段：停止接纳新工作并排空已接纳工作。
##   - 'dispose'    阶段：按激活顺序的严格逆序同步释放资源。
## [br]
## @api public
## [br]
## @category protocol
## [br]
## @since 3.17.0
class_name GFModel


# --- 信号 ---

## 该 Model 参与的架构恢复已整体提交。此时其他 Model 和命令历史均处于新时间线。
## [br]
## @api public
## [br]
## @since 13.0.0
signal snapshot_restored


# --- 常量 ---

## 提供本类依赖作用域的创建、绑定、查询与释放实现。
## [br]
## @api private
const _DEPENDENCY_SCOPE_SUPPORT = preload("res://addons/gf/kernel/base/gf_dependency_scope_support.gd")


# --- 公共变量 ---

## 生命周期优先级。声明依赖 DAG 始终优先；仅在同一 ready frontier 内，数值越大
## 越早执行 init/async_init/ready/activation，关闭时越晚 quiesce 与释放。
## 默认 0 表示同一 frontier 内按稳定注册顺序执行。
## [br]
## @api public
## [br]
## @since 1.31.0
var lifecycle_priority: int = 0


# --- 私有变量 ---

## 仅应用与回滚期间由架构设置，和整组 Model 共用一个通知队列。
## [br]
## @api private
var _snapshot_notifications: Array[Callable] = []

## 事务不得覆盖业务原先设置的信号屏蔽状态。
## [br]
## @api private
var _snapshot_applying: bool = false

## 进入提交阶段前的信号屏蔽状态。
## [br]
## @api private
var _signals_were_blocked: bool = false

## 当前模型实例的架构引用、释放状态和可选生命周期代次。
## [br]
## @api private
var _dependency_scope: Dictionary = _DEPENDENCY_SCOPE_SUPPORT._make_scope()


# --- GF 生命周期方法 ---

## 返回此模型声明依赖的 Model 类型。
## 返回值必须保持纯函数语义，并在同一模块拓扑事务内保持稳定。
## [br]
## @api public
## [br]
## @since 11.0.0
## [br]
## @return 此模型激活前必须可解析的 Model 脚本。
func get_required_models() -> Array[Script]:
	return []


## 返回此模型声明依赖的 System 类型。
## 返回值必须保持纯函数语义，并在同一模块拓扑事务内保持稳定。
## [br]
## @api public
## [br]
## @since 11.0.0
## [br]
## @return 此模型激活前必须可解析的 System 脚本。
func get_required_systems() -> Array[Script]:
	return []


## 返回此模型声明依赖的 Utility 类型。
## 返回值必须保持纯函数语义，并在同一模块拓扑事务内保持稳定。
## [br]
## @api public
## [br]
## @since 11.0.0
## [br]
## @return 此模型激活前必须可解析的 Utility 脚本。
func get_required_utilities() -> Array[Script]:
	return []


## 返回此模型声明依赖的 Factory 绑定类型。
## Factory 依赖只校验绑定可用性，不参与模块生命周期 DAG。
## [br]
## @api public
## [br]
## @since 11.0.0
## [br]
## @return 此模型激活前必须可解析的 Factory 脚本。
func get_required_factories() -> Array[Script]:
	return []


## 第一阶段初始化。子类可以重写此方法。
## 约束：只允许初始化自身内部变量，不得跨模块获取依赖。
## [br]
## @api public
func init() -> void:
	pass


## 异步初始化阶段。子类可以重写此方法并在其中使用 await。
## Godot 4 支持在 void 函数内部使用 await，框架的 Gf.init() 会串行且安全地 await 每个模块的 async_init()。
## 约束：在 init() 之后、ready() 之前执行；首个 await 前仍运行在主线程，
## 不应放入长同步工作。需要耗时处理时应在 await 或外部回调之间检查 scope。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @param _scope: 当前模块异步初始化的取消作用域。
func async_init(_scope: GFAsyncScope) -> void:
	pass


## 第三阶段初始化。子类可以重写此方法。
## 约束：当前模块声明的依赖已按 DAG 完成 ready，可安全获取并缓存这些依赖；
## 未声明依赖没有可用性保证。
## [br]
## @api public
## [br]
## @since 11.0.0
func ready() -> void:
	pass


## 开始激活模型的运行期能力。
##
## 重写实现应立即返回非空完成源，并在激活成功、失败或取消时只提交一次终态。
## 基类返回已经成功的完成源。
## [br]
## @api public
## [br]
## @since 11.0.0
## [br]
## @param _scope: 当前模型激活阶段的取消作用域。
## [br]
## @return 当前激活阶段的一次性完成源。
func begin_activation(_scope: GFAsyncScope) -> GFAsyncCompletion:
	var completion: GFAsyncCompletion = GFAsyncCompletion.new()
	var _succeeded: bool = completion.succeed()
	return completion


## 开始静默模型并排空已经接纳的工作。
##
## 重写实现不得在该阶段接纳新工作，也不得提前释放仍被已接纳工作使用的状态。
## 基类返回已经成功的完成源。
## [br]
## @api public
## [br]
## @since 11.0.0
## [br]
## @param _scope: 当前模型静默阶段的取消作用域。
## [br]
## @return 当前静默阶段的一次性完成源。
func begin_quiesce(_scope: GFAsyncScope) -> GFAsyncCompletion:
	var completion: GFAsyncCompletion = GFAsyncCompletion.new()
	var _succeeded: bool = completion.succeed()
	return completion


## 销毁模型。子类可以重写此方法。
## [br]
## @api public
func dispose() -> void:
	pass


## 释放架构注入作用域和模块缓存的外部依赖引用。
## 架构会在 dispose() 之后调用该方法；子类重写时应先释放自身缓存的 Model/System/Utility 引用，再调用 super.release_dependencies()。
## [br]
## @api public
## [br]
## @since 4.4.0
func release_dependencies() -> void:
	_release_dependency_scope()


## 获取架构级存档使用的稳定键。
## 默认返回空字符串，表示由 GFArchitecture 使用 class_name。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @return 稳定存档键；为空时使用框架默认规则。
func get_save_key() -> StringName:
	return &""


## 为有帧预算的捕获取得常数成本的只读视图。默认不支持，不调用 to_dict()。
## [br]
## 每个具体脚本须显式覆写此方法。仅增加行为的子类可以转调父类。
## 项目须保证视图与 to_dict() 的持久化字段一致。不可变视图在整个捕获期间保持不变。
## 可变视图的单调版本必须覆盖全部相关写入，包括嵌套原地修改和改后改回。此回调不得复制整棵树。
## [br]
## @api public
## [br]
## @since 13.0.0
## [br]
## @return 空字典表示不支持，其他情况返回视图及其一致性凭证。
## [br]
## @schema return: Empty or {view: Dictionary, revision: nonnegative int} or {view: Dictionary, immutable: true}.
func get_snapshot_source() -> Dictionary:
	return {}


## 显式选择值树投影。默认保留单个模型内的容器共享关系。捕获和恢复期间不得改变策略。
## [br]
## @api public
## [br]
## @since 13.0.0
## [br]
## @return 仅当持久化和恢复均无需容器共享时返回 true。
func uses_snapshot_value_tree() -> bool:
	return false


## 将此模型的状态序列化为字典，用于存档、状态快照等。
## 子类应重写此方法以包含所有需要持久化的字段。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @return 包含模型状态数据的字典。
## [br]
## @schema return: {"type": "Dictionary", "additional_properties": true}
func to_dict() -> Dictionary:
	return {}


## 从字典反序列化并恢复此模型的状态。
## 子类应重写此方法以恢复所有相关字段。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @param _data: 包含状态数据的字典（通常来自 to_dict() 的结果）。
## [br]
## @schema _data: {"type": "Dictionary", "additional_properties": true}
func from_dict(_data: Dictionary) -> void:
	pass


# --- 公共方法 ---

## 检查所属架构生命周期是否仍可安全继续异步写回。
## async_init() 或其他 await 之后提交已接纳工作的结果前建议检查该值。
## QUIESCING 期间该值仍可为 true；它不代表允许接纳新工作，新请求还必须通过
## GFArchitecture.is_accepting_runtime_work() 检查。
## [br]
## @api public
## [br]
## @since 3.0.0
## [br]
## @return 所属架构仍处于活动生命周期时返回 true。
func is_lifecycle_active() -> bool:
	return _DEPENDENCY_SCOPE_SUPPORT._is_lifecycle_active(_dependency_scope, "GFModel")


## 检查当前模块是否已经完成 ready 阶段。
## [br]
## @api public
## [br]
## @return 当前模块完成 ready 阶段时返回 true。
func is_ready_in_architecture() -> bool:
	var architecture: GFArchitecture = _get_architecture_or_null()
	return architecture != null and architecture.is_module_ready(self)


## 通过类型获取 Utility 实例。
## [br]
## @api public
## [br]
## @param utility_type: 工具的脚本类型。
## [br]
## @param require_ready: 为 true 时，仅返回已完成 ready 阶段的实例。
## [br]
## @return 工具实例。
func get_utility(utility_type: Script, require_ready: bool = false) -> Object:
	var architecture: GFArchitecture = _get_architecture_or_null()
	if architecture == null:
		return null
	return architecture.get_utility(utility_type, require_ready)


## 向架构发送事件。
## [br]
## @api public
## [br]
## @param event_instance: 要分发的事件实例。
func send_event(event_instance: Object) -> void:
	var architecture: GFArchitecture = _get_architecture_or_null()
	if architecture != null:
		if _snapshot_applying:
			_snapshot_notifications.append(architecture.send_event.bind(event_instance))
		else:
			architecture.send_event(event_instance)


## 发送轻量级 StringName 事件，避免高频 new() 带来的 GC 压力。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @param event_id: StringName 事件标识符。
## [br]
## @param payload: 可选的事件附加数据。
## [br]
## @schema payload: {"type": "Variant", "description": "事件附加数据；由事件消费者约定结构。"}
func send_simple_event(event_id: StringName, payload: Variant = null) -> void:
	var architecture: GFArchitecture = _get_architecture_or_null()
	if architecture != null:
		if _snapshot_applying:
			_snapshot_notifications.append(architecture.send_simple_event.bind(event_id, payload))
		else:
			architecture.send_simple_event(event_id, payload)


## 发布依赖模型状态的通知。日常修改立即执行，读档期间按调用顺序延至整组提交后执行。回滚时丢弃。
## [br]
## @api public
## [br]
## @since 13.0.0
## [br]
## @param callback: 不需要参数的变更回调，可以用 bind 绑定信号参数。
func notify_after_restore(callback: Callable) -> void:
	if not callback.is_valid():
		return
	if _snapshot_applying:
		_snapshot_notifications.append(callback)
	else:
		callback.call()


# --- 框架内部方法 ---

## 在首个 Model 应用前暂存业务通知，阻止直接发射的信号公开中间状态。
## [br]
## @api framework_internal
## [br]
## @param notifications: 整组 Model 的待发布变更。
## [br]
## @schema notifications: Ordered callbacks queued during model application.
func begin_snapshot_apply_for_framework(notifications: Array[Callable]) -> void:
	_snapshot_notifications = notifications
	_signals_were_blocked = is_blocking_signals()
	_snapshot_applying = true
	set_block_signals(true)


## 解除应用阶段的隔离。所有 Model 都解除后方可通知。
## [br]
## @api framework_internal
func end_snapshot_apply_for_framework() -> void:
	_snapshot_applying = false
	_snapshot_notifications = []
	set_block_signals(_signals_were_blocked)


## 整组状态与历史提交后，由协调器发布一次恢复通知。
## [br]
## @api framework_internal
func publish_snapshot_for_framework() -> void:
	snapshot_restored.emit()


## 注入当前模块所属的架构实例。由 GFArchitecture 在注册模块时自动调用。
## [br]
## @api framework_internal
## [br]
## @param architecture: 当前注册该模块的架构。
func inject_dependencies(architecture: GFArchitecture) -> void:
	_gf_set_dependency_scope(architecture)


## 由架构绑定或清除本实例的依赖作用域，弱引用不会延长架构生命周期。
## [br]
## @api framework_internal
## [br]
## @param architecture: 所属架构；null 释放已有绑定。
## [br]
## @param lifecycle_serial: 非负值限定架构代次；-1 沿用共享作用域的默认绑定规则。
func _gf_set_dependency_scope(architecture: GFArchitecture, lifecycle_serial: int = -1) -> void:
	_DEPENDENCY_SCOPE_SUPPORT._bind_scope(
		_dependency_scope,
		architecture,
		lifecycle_serial
	)


## 清除架构引用并保留已释放标记，阻止曾绑定对象重新回退全局架构。
## [br]
## @api framework_internal
func _release_dependency_scope() -> void:
	_DEPENDENCY_SCOPE_SUPPORT._release_scope(_dependency_scope)


# --- 私有/辅助方法 ---

## 读取依赖作用域中的架构；仅在作用域从未绑定且未释放时允许回退全局架构。
## [br]
## @api private
func _get_architecture() -> GFArchitecture:
	var raw_architecture: Variant = _DEPENDENCY_SCOPE_SUPPORT._get_architecture_or_global(_dependency_scope, "GFModel")
	if raw_architecture is GFArchitecture:
		return raw_architecture
	return null


## 读取依赖作用域中的架构；已绑定但失效或已释放时返回 null，不回退全局架构。
## [br]
## @api private
func _get_architecture_or_null() -> GFArchitecture:
	var raw_architecture: Variant = _DEPENDENCY_SCOPE_SUPPORT._get_architecture_or_null(_dependency_scope, "GFModel")
	if raw_architecture is GFArchitecture:
		return raw_architecture
	return null
