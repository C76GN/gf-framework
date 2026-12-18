## GFCommand: 命令抽象基类。
##
## 子类必须实现 'execute' 方法来定义命令逻辑。
## 'execute' 可返回 null（同步命令）或一个 Signal（异步命令）。
## 调用方可使用 'await send_command(MyCommand.new())' 等待异步命令完成。
## 提供对 Model、System、Utility 的访问以及发送命令和事件的能力。
## [br]
## @api public
## [br]
## @category protocol
## [br]
## @since 3.17.0
class_name GFCommand


# --- 常量 ---

## 不阻塞发送方，独立观察执行终态。
## [br]
## @api private
const _ASYNC = preload("res://addons/gf/kernel/core/gf_async_call.gd")

## 未继承 GFCommand 的 execute 对象只在运行时带有标记。
## [br]
## @api private
const _RUNNING_META: StringName = &"_gf_running_command"

## 提供本类依赖作用域的创建、绑定、查询与释放实现。
## [br]
## @api private
const _DEPENDENCY_SCOPE_SUPPORT = preload("res://addons/gf/kernel/base/gf_dependency_scope_support.gd")


# --- 私有变量 ---

## 当前命令实例的架构引用、释放状态和可选生命周期代次。
## [br]
## @api private
var _dependency_scope: Dictionary = _DEPENDENCY_SCOPE_SUPPORT._make_scope()

## 首次成功进入执行作用域后保持为 true，阻止同一命令实例再次提交。
## [br]
## @api private
var _execution_started: bool = false

## 只覆盖执行本身。直接发送的一次性作用域和历史栈的所有权各自管理。
## [br]
## @api private
var _running: _Run


# --- 公共方法 ---

## 执行命令逻辑。子类必须重写此方法。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @return 同步命令返回 null；异步命令可返回一个 Signal 供外部 await。
## [br]
## @schema return: {"type": "Variant", "description": "同步命令返回 null；异步命令可返回 Signal。"}
func execute() -> Variant:
	return null


## 检查命令所属架构生命周期是否仍可安全继续异步写回。
## [br]
## @api public
## [br]
## @return 所属架构仍处于活动生命周期时返回 true。
func is_lifecycle_active() -> bool:
	return _DEPENDENCY_SCOPE_SUPPORT._is_lifecycle_active(_dependency_scope, "GFCommand")


## 通过类型获取 Model 实例。
## [br]
## @api public
## [br]
## @param model_type: 模型的脚本类型。
## [br]
## @param require_ready: 为 true 时，仅返回已完成 ready 阶段的实例。
## [br]
## @return 模型实例。
func get_model(model_type: Script, require_ready: bool = false) -> Object:
	var architecture: GFArchitecture = _get_architecture_or_null()
	if architecture == null:
		return null
	return architecture.get_model(model_type, require_ready)


## 通过类型获取 System 实例。
## [br]
## @api public
## [br]
## @param system_type: 系统的脚本类型。
## [br]
## @param require_ready: 为 true 时，仅返回已完成 ready 阶段的实例。
## [br]
## @return 系统实例。
func get_system(system_type: Script, require_ready: bool = false) -> Object:
	var architecture: GFArchitecture = _get_architecture_or_null()
	if architecture == null:
		return null
	return architecture.get_system(system_type, require_ready)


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


## 向架构发送命令。支持 await：'await send_command(MyCommand.new())'。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @param command: 要发送的命令实例。
## [br]
## @return 命令的执行结果（null 或 Signal）。
## [br]
## @schema return: {"type": "Variant", "description": "命令执行结果；异步命令可返回 Signal。"}
func send_command(command: Object) -> Variant:
	var architecture: GFArchitecture = _get_architecture_or_null()
	if architecture == null:
		return null
	return architecture.send_command(command)


## 向架构发送类型事件。
## [br]
## @api public
## [br]
## @param event_instance: 要分发的事件实例。
func send_event(event_instance: Object) -> void:
	var architecture: GFArchitecture = _get_architecture_or_null()
	if architecture != null:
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
		architecture.send_simple_event(event_id, payload)


# --- 框架内部方法 ---

## 注入当前命令执行所在的架构实例。
## [br]
## @api framework_internal
## [br]
## @param architecture: 当前执行命令的架构。
func inject_dependencies(architecture: GFArchitecture) -> void:
	_gf_set_dependency_scope(architecture)


## 统一检查直接发送、序列和历史正在执行的命令，独立于历史条目的持有期。
## [br]
## @api framework_internal
## [br]
## @param command: 即将执行或记录的对象。
## [br]
## @return 是否尚未确认上一次执行终止。
static func is_running_for_framework(command: Object) -> bool:
	return _current_run(command) != null


## 登记已完成操作、构建导入候选和新的执行共用同一运行检查。
## [br]
## @api framework_internal
## [br]
## @param command: 即将接管的命令。
## [br]
## @return 正在运行时报告拒绝。
static func check_idle_for_framework(command: Object) -> bool:
	if not is_running_for_framework(command):
		return true
	push_error("[GFCommand][command.running] This command instance is still running.")
	return false


## 在任何注入和业务回调之前取得本次运行资格。
## [br]
## @api framework_internal
## [br]
## @param command: 将要执行的实例。
## [br]
## @param owner: 本次写入的状态所属架构。没有显式入口时沿用该命令已绑定的作用域。
## [br]
## @return 同一实例运行中或所属架构正恢复时拒绝提交。
static func begin_run_for_framework(command: Object, owner: GFArchitecture) -> bool:
	if not is_instance_valid(command) or not check_idle_for_framework(command):
		return false
	var typed: GFCommand
	if command is GFCommand:
		typed = command
	if owner == null and typed != null:
		owner = typed._get_architecture_or_null()
	var run: _Run = _Run.new()
	if owner != null:
		if not owner.begin_command_write_for_framework():
			return false
		run._owner = weakref(owner)
	run._command = weakref(command)
	if typed != null:
		typed._running = run
	else:
		command.set_meta(_RUNNING_META, run)
	return true


## 业务调用返回时交还同步占用或把释放交给实际终态。未进入业务时传 null。
## [br]
## @api framework_internal
## [br]
## @param command: 持有运行资格的实例。
## [br]
## @param result: 执行或撤销的原始返回值。
## [br]
## @schema result: Original command result, including a completion signal or null.
## [br]
## @return 原样返回结果，使直接发送仍可由调用者等待。
## [br]
## @schema return: Unmodified result of the invocation.
static func returned_for_framework(command: Object, result: Variant = null) -> Variant:
	var run: _Run = _current_run(command)
	if run == null:
		return result
	if result is Signal:
		var event: Signal = result
		if not event.is_null():
			var done: Callable = _release_run.bind(run)
			if command is GFCommand:
				var typed: GFCommand = command
				typed._gf_track_completion(event, done)
			else:
				_ASYNC.run_detached(
					_watch_signal,
					[event, done]
				)
			return result
	_release_run(run)
	return result


## 普通信号由独立的终态观察者持有释放动作，不依赖等待方是否超时。
## [br]
## @api framework_internal
## [br]
## @param event: 业务返回的终态信号。
## [br]
## @param done: 仅可在实际完成后调用一次的释放动作。
func _gf_track_completion(event: Signal, done: Callable) -> void:
	_ASYNC.run_detached(
		_watch_signal,
		[event, done]
	)


## 由架构在执行前占用一次性执行资格；资格一经占用不因作用域释放而恢复。
## [br]
## @api framework_internal
## [br]
## @param architecture: 本次执行所属架构。
## [br]
## @param lifecycle_serial: 用于拒绝过期异步访问的架构生命周期代次。
## [br]
## @return: 首次进入返回 true；重复提交记录错误并返回 false。
func _gf_begin_execution_scope(architecture: GFArchitecture, lifecycle_serial: int) -> bool:
	if _execution_started:
		push_error("[GFCommand][command.already_executed] A command instance can only enter one execution scope; create a new command for each send.")
		return false
	_execution_started = true
	_gf_set_dependency_scope(architecture, lifecycle_serial)
	return true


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
	var raw_architecture: Variant = _DEPENDENCY_SCOPE_SUPPORT._get_architecture_or_global(_dependency_scope, "GFCommand")
	if raw_architecture is GFArchitecture:
		return raw_architecture
	return null


## 读取依赖作用域中的架构；已绑定但失效或已释放时返回 null，不回退全局架构。
## [br]
## @api private
func _get_architecture_or_null() -> GFArchitecture:
	var raw_architecture: Variant = _DEPENDENCY_SCOPE_SUPPORT._get_architecture_or_null(_dependency_scope, "GFCommand")
	if raw_architecture is GFArchitecture:
		return raw_architecture
	return null


## 异步入口只保留实例弱引用。停止等待不等价于执行结束。
## [br]
## @api private
static func _watch_signal(event: Signal, done: Callable) -> void:
	await event
	done.call()


## 对普通 Object 也验证标记所属实例，资源副本不能继承运行权。
## [br]
## @api private
static func _current_run(command: Object) -> _Run:
	if not is_instance_valid(command):
		return null
	if command is GFCommand:
		var typed: GFCommand = command
		return typed._running
	if not command.has_meta(_RUNNING_META):
		return null
	var metadata: Variant = command.get_meta(_RUNNING_META)
	if not metadata is _Run:
		return null
	var run: _Run = metadata
	return run if run != null and run._command.get_ref() == command else null


## 只交还本次取得的令牌。晚到的旧信号不能撤掉下一轮的占用。
## [br]
## @api private
static func _release_run(run: _Run) -> void:
	if run._command == null:
		return
	var command: Object = run._command.get_ref()
	if _current_run(command) == run:
		if command is GFCommand:
			var typed: GFCommand = command
			typed._running = null
		else:
			command.remove_meta(_RUNNING_META)
	run._command = null
	if run._owner != null:
		var owner: GFArchitecture = run._owner.get_ref()
		if owner != null:
			owner.end_command_write_for_framework()


# --- 内部类 ---

## 每次执行的身份独立于等待方和历史栈。弱引用避免延长命令或架构的生命周期。
## [br]
## @api private
class _Run extends RefCounted:


	# --- 私有变量 ---

	## 本次执行的命令，释放前复查占用身份。
	## [br]
	## @api private
	var _command: WeakRef

	## 仅在本次执行登记了架构写入时赋值。
	## [br]
	## @api private
	var _owner: WeakRef
