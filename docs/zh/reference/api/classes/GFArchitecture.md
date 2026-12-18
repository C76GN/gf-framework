# GFArchitecture

[API Reference](../index.md) / [Kernel](../kernel.md) / [类索引](index.md)

- 路径：`addons/gf/kernel/core/gf_architecture.gd`
- 模块：`Kernel`
- 继承：`Object`
- API：`public`
- 类别：运行时服务 (`runtime_service`)
- 首次版本：`3.17.0`

管理 Model、System 和 Utility 的注册与生命周期的容器。 生命周期遵循四阶段初始化协议： 阶段一 (init)       ：各模块按声明依赖 DAG 执行自身内部变量初始化。 阶段二 (async_init) ：按同一 DAG 串行执行异步准备（可使用 await）。 阶段三 (ready)      ：当前模块的声明依赖已 ready，可完成同步装配。 阶段四 (activation) ：按依赖顺序完成异步启动，全部成功后才开放运行时准入。

## 成员概览

| 类型 | 名称 | 签名 |
|---|---|---|
| 信号 | [`initialization_finished`](#member-gfarchitecture-signals-initialization_finished) | `signal initialization_finished` |
| 信号 | [`initialization_failed`](#member-gfarchitecture-signals-initialization_failed) | `signal initialization_failed(reason: String)` |
| 信号 | [`shutdown_finished`](#member-gfarchitecture-signals-shutdown_finished) | `signal shutdown_finished(result: GFArchitectureShutdownResult)` |
| 信号 | [`project_installers_finished`](#member-gfarchitecture-signals-project_installers_finished) | `signal project_installers_finished` |
| 枚举 | [`ModuleKind`](#member-gfarchitecture-enums-modulekind) | `enum ModuleKind` |
| 枚举 | [`ModuleLookupScope`](#member-gfarchitecture-enums-modulelookupscope) | `enum ModuleLookupScope` |
| 常量 | [`SERVICE_COMMAND_HISTORY_STORE`](#member-gfarchitecture-constants-service_command_history_store) | `const SERVICE_COMMAND_HISTORY_STORE: StringName = &"gf.kernel.command_history_store"` |
| 常量 | [`DEFAULT_SNAPSHOT_MODELS_PER_FRAME`](#member-gfarchitecture-constants-default_snapshot_models_per_frame) | `const DEFAULT_SNAPSHOT_MODELS_PER_FRAME: int = 8` |
| 属性 | [`module_async_init_timeout_seconds`](#member-gfarchitecture-properties-module_async_init_timeout_seconds) | `var module_async_init_timeout_seconds: float = 0.0:` |
| 属性 | [`strict_dependency_lookup`](#member-gfarchitecture-properties-strict_dependency_lookup) | `var strict_dependency_lookup: bool = false` |
| 属性 | [`activation_timeout_seconds`](#member-gfarchitecture-properties-activation_timeout_seconds) | `var activation_timeout_seconds: float = 30.0:` |
| 属性 | [`shutdown_timeout_seconds`](#member-gfarchitecture-properties-shutdown_timeout_seconds) | `var shutdown_timeout_seconds: float = 10.0:` |
| 属性 | [`last_initialization_error`](#member-gfarchitecture-properties-last_initialization_error) | `var last_initialization_error: String = ""` |
| 方法 | [`_init`](#member-gfarchitecture-methods-_init) | `func _init(parent_architecture: GFArchitecture = null) -> void:` |
| 方法 | [`is_inited`](#member-gfarchitecture-methods-is_inited) | `func is_inited() -> bool:` |
| 方法 | [`has_initialization_failed`](#member-gfarchitecture-methods-has_initialization_failed) | `func has_initialization_failed() -> bool:` |
| 方法 | [`is_lifecycle_active`](#member-gfarchitecture-methods-is_lifecycle_active) | `func is_lifecycle_active() -> bool:` |
| 方法 | [`is_activating`](#member-gfarchitecture-methods-is_activating) | `func is_activating() -> bool:` |
| 方法 | [`is_quiescing`](#member-gfarchitecture-methods-is_quiescing) | `func is_quiescing() -> bool:` |
| 方法 | [`is_accepting_runtime_work`](#member-gfarchitecture-methods-is_accepting_runtime_work) | `func is_accepting_runtime_work() -> bool:` |
| 方法 | [`is_disposed`](#member-gfarchitecture-methods-is_disposed) | `func is_disposed() -> bool:` |
| 方法 | [`is_disposing`](#member-gfarchitecture-methods-is_disposing) | `func is_disposing() -> bool:` |
| 方法 | [`get_lifecycle_generation`](#member-gfarchitecture-methods-get_lifecycle_generation) | `func get_lifecycle_generation() -> int:` |
| 方法 | [`is_lifecycle_generation_active`](#member-gfarchitecture-methods-is_lifecycle_generation_active) | `func is_lifecycle_generation_active(lifecycle_generation: int) -> bool:` |
| 方法 | [`is_module_ready`](#member-gfarchitecture-methods-is_module_ready) | `func is_module_ready(instance: Object) -> bool:` |
| 方法 | [`is_module_active`](#member-gfarchitecture-methods-is_module_active) | `func is_module_active(instance: Object) -> bool:` |
| 方法 | [`get_last_shutdown_result`](#member-gfarchitecture-methods-get_last_shutdown_result) | `func get_last_shutdown_result() -> GFArchitectureShutdownResult:` |
| 方法 | [`fail_initialization`](#member-gfarchitecture-methods-fail_initialization) | `func fail_initialization(reason: String) -> void:` |
| 方法 | [`get_parent_architecture`](#member-gfarchitecture-methods-get_parent_architecture) | `func get_parent_architecture() -> GFArchitecture:` |
| 方法 | [`set_parent_architecture`](#member-gfarchitecture-methods-set_parent_architecture) | `func set_parent_architecture(parent_architecture: GFArchitecture) -> void:` |
| 方法 | [`has_project_installers_applied`](#member-gfarchitecture-methods-has_project_installers_applied) | `func has_project_installers_applied() -> bool:` |
| 方法 | [`is_project_installers_running`](#member-gfarchitecture-methods-is_project_installers_running) | `func is_project_installers_running() -> bool:` |
| 方法 | [`begin_project_installers`](#member-gfarchitecture-methods-begin_project_installers) | `func begin_project_installers() -> bool:` |
| 方法 | [`mark_project_installers_applied`](#member-gfarchitecture-methods-mark_project_installers_applied) | `func mark_project_installers_applied() -> void:` |
| 方法 | [`finish_project_installers`](#member-gfarchitecture-methods-finish_project_installers) | `func finish_project_installers() -> void:` |
| 方法 | [`create_binder`](#member-gfarchitecture-methods-create_binder) | `func create_binder() -> GFBinder:` |
| 方法 | [`init`](#member-gfarchitecture-methods-init) | `func init(cancellation_token: GFCancellationToken = null) -> bool:` |
| 方法 | [`shutdown_async`](#member-gfarchitecture-methods-shutdown_async) | `func shutdown_async(cancellation_token: GFCancellationToken = null, timeout_seconds: float = -1.0) -> GFArchitectureShutdownResult:` |
| 方法 | [`dispose`](#member-gfarchitecture-methods-dispose) | `func dispose() -> void:` |
| 方法 | [`tick`](#member-gfarchitecture-methods-tick) | `func tick(delta: float) -> void:` |
| 方法 | [`physics_tick`](#member-gfarchitecture-methods-physics_tick) | `func physics_tick(delta: float) -> void:` |
| 方法 | [`send_command`](#member-gfarchitecture-methods-send_command) | `func send_command(command: Object) -> Variant:` |
| 方法 | [`send_query`](#member-gfarchitecture-methods-send_query) | `func send_query(query: Object) -> Variant:` |
| 方法 | [`send_event`](#member-gfarchitecture-methods-send_event) | `func send_event(event_instance: Object) -> void:` |
| 方法 | [`register_event`](#member-gfarchitecture-methods-register_event) | `func register_event( event_type: Script, listener: GFEventListener, priority: int = 0 ) -> void:` |
| 方法 | [`register_event_owned`](#member-gfarchitecture-methods-register_event_owned) | `func register_event_owned( owner: Object, event_type: Script, listener: GFEventListener, priority: int = 0 ) -> void:` |
| 方法 | [`subscribe_event`](#member-gfarchitecture-methods-subscribe_event) | `func subscribe_event( event_type: Script, listener: GFEventListener, priority: int = 0, once: bool = false ) -> GFSubscriptionToken:` |
| 方法 | [`register_assignable_event`](#member-gfarchitecture-methods-register_assignable_event) | `func register_assignable_event( base_event_type: Script, listener: GFEventListener, priority: int = 0 ) -> void:` |
| 方法 | [`register_assignable_event_owned`](#member-gfarchitecture-methods-register_assignable_event_owned) | `func register_assignable_event_owned( owner: Object, base_event_type: Script, listener: GFEventListener, priority: int = 0 ) -> void:` |
| 方法 | [`subscribe_assignable_event`](#member-gfarchitecture-methods-subscribe_assignable_event) | `func subscribe_assignable_event( base_event_type: Script, listener: GFEventListener, priority: int = 0, once: bool = false ) -> GFSubscriptionToken:` |
| 方法 | [`unregister_event`](#member-gfarchitecture-methods-unregister_event) | `func unregister_event(event_type: Script, listener: GFEventListener) -> void:` |
| 方法 | [`unregister_event_owned`](#member-gfarchitecture-methods-unregister_event_owned) | `func unregister_event_owned( owner: Object, event_type: Script, listener: GFEventListener ) -> void:` |
| 方法 | [`unregister_assignable_event`](#member-gfarchitecture-methods-unregister_assignable_event) | `func unregister_assignable_event(base_event_type: Script, listener: GFEventListener) -> void:` |
| 方法 | [`unregister_assignable_event_owned`](#member-gfarchitecture-methods-unregister_assignable_event_owned) | `func unregister_assignable_event_owned( owner: Object, base_event_type: Script, listener: GFEventListener ) -> void:` |
| 方法 | [`register_simple_event`](#member-gfarchitecture-methods-register_simple_event) | `func register_simple_event(event_id: StringName, listener: GFEventListener) -> void:` |
| 方法 | [`register_simple_event_owned`](#member-gfarchitecture-methods-register_simple_event_owned) | `func register_simple_event_owned( owner: Object, event_id: StringName, listener: GFEventListener ) -> void:` |
| 方法 | [`subscribe_simple_event`](#member-gfarchitecture-methods-subscribe_simple_event) | `func subscribe_simple_event( event_id: StringName, listener: GFEventListener, once: bool = false ) -> GFSubscriptionToken:` |
| 方法 | [`unregister_simple_event`](#member-gfarchitecture-methods-unregister_simple_event) | `func unregister_simple_event(event_id: StringName, listener: GFEventListener) -> void:` |
| 方法 | [`unregister_simple_event_owned`](#member-gfarchitecture-methods-unregister_simple_event_owned) | `func unregister_simple_event_owned( owner: Object, event_id: StringName, listener: GFEventListener ) -> void:` |
| 方法 | [`unregister_owner_events`](#member-gfarchitecture-methods-unregister_owner_events) | `func unregister_owner_events(owner: Object) -> void:` |
| 方法 | [`send_simple_event`](#member-gfarchitecture-methods-send_simple_event) | `func send_simple_event(event_id: StringName, payload: Variant = null) -> void:` |
| 方法 | [`get_event_debug_stats`](#member-gfarchitecture-methods-get_event_debug_stats) | `func get_event_debug_stats() -> Dictionary:` |
| 方法 | [`get_event_listener_diagnostics`](#member-gfarchitecture-methods-get_event_listener_diagnostics) | `func get_event_listener_diagnostics(options: Dictionary = {}) -> Dictionary:` |
| 方法 | [`compact_event_listeners`](#member-gfarchitecture-methods-compact_event_listeners) | `func compact_event_listeners() -> int:` |
| 方法 | [`configure_event_debugging`](#member-gfarchitecture-methods-configure_event_debugging) | `func configure_event_debugging(options: Dictionary) -> bool:` |
| 方法 | [`get_event_dispatch_trace`](#member-gfarchitecture-methods-get_event_dispatch_trace) | `func get_event_dispatch_trace() -> Array[Dictionary]:` |
| 方法 | [`clear_event_dispatch_trace`](#member-gfarchitecture-methods-clear_event_dispatch_trace) | `func clear_event_dispatch_trace() -> void:` |
| 方法 | [`register_system`](#member-gfarchitecture-methods-register_system) | `func register_system(script_cls: Script, instance: Object) -> bool:` |
| 方法 | [`register_model`](#member-gfarchitecture-methods-register_model) | `func register_model(script_cls: Script, instance: Object) -> bool:` |
| 方法 | [`register_utility`](#member-gfarchitecture-methods-register_utility) | `func register_utility(script_cls: Script, instance: Object) -> bool:` |
| 方法 | [`replace_system`](#member-gfarchitecture-methods-replace_system) | `func replace_system(script_cls: Script, instance: Object) -> bool:` |
| 方法 | [`replace_model`](#member-gfarchitecture-methods-replace_model) | `func replace_model(script_cls: Script, instance: Object) -> bool:` |
| 方法 | [`replace_utility`](#member-gfarchitecture-methods-replace_utility) | `func replace_utility(script_cls: Script, instance: Object) -> bool:` |
| 方法 | [`register_factory`](#member-gfarchitecture-methods-register_factory) | `func register_factory( script_cls: Script, factory: Callable, lifetime: int = GFBindingLifetimesBase.Lifetime.TRANSIENT ) -> bool:` |
| 方法 | [`register_factory_instance`](#member-gfarchitecture-methods-register_factory_instance) | `func register_factory_instance(script_cls: Script, instance: Object) -> bool:` |
| 方法 | [`replace_factory`](#member-gfarchitecture-methods-replace_factory) | `func replace_factory( script_cls: Script, factory: Callable, lifetime: int = GFBindingLifetimesBase.Lifetime.TRANSIENT ) -> bool:` |
| 方法 | [`replace_factory_instance`](#member-gfarchitecture-methods-replace_factory_instance) | `func replace_factory_instance(script_cls: Script, instance: Object) -> bool:` |
| 方法 | [`unregister_factory`](#member-gfarchitecture-methods-unregister_factory) | `func unregister_factory(script_cls: Script) -> bool:` |
| 方法 | [`has_factory`](#member-gfarchitecture-methods-has_factory) | `func has_factory(script_cls: Script) -> bool:` |
| 方法 | [`register_service`](#member-gfarchitecture-methods-register_service) | `func register_service(service_key: StringName, provider: Object) -> bool:` |
| 方法 | [`unregister_service`](#member-gfarchitecture-methods-unregister_service) | `func unregister_service(service_key: StringName, provider: Object = null) -> bool:` |
| 方法 | [`get_service`](#member-gfarchitecture-methods-get_service) | `func get_service(service_key: StringName, include_parent: bool = true) -> Object:` |
| 方法 | [`has_service`](#member-gfarchitecture-methods-has_service) | `func has_service(service_key: StringName, include_parent: bool = true) -> bool:` |
| 方法 | [`register_system_alias`](#member-gfarchitecture-methods-register_system_alias) | `func register_system_alias(alias_cls: Script, target_cls: Script) -> void:` |
| 方法 | [`register_model_alias`](#member-gfarchitecture-methods-register_model_alias) | `func register_model_alias(alias_cls: Script, target_cls: Script) -> void:` |
| 方法 | [`register_utility_alias`](#member-gfarchitecture-methods-register_utility_alias) | `func register_utility_alias(alias_cls: Script, target_cls: Script) -> void:` |
| 方法 | [`unregister_system_alias`](#member-gfarchitecture-methods-unregister_system_alias) | `func unregister_system_alias(alias_cls: Script) -> void:` |
| 方法 | [`unregister_model_alias`](#member-gfarchitecture-methods-unregister_model_alias) | `func unregister_model_alias(alias_cls: Script) -> void:` |
| 方法 | [`unregister_utility_alias`](#member-gfarchitecture-methods-unregister_utility_alias) | `func unregister_utility_alias(alias_cls: Script) -> void:` |
| 方法 | [`register_system_instance`](#member-gfarchitecture-methods-register_system_instance) | `func register_system_instance(instance: Object) -> bool:` |
| 方法 | [`register_model_instance`](#member-gfarchitecture-methods-register_model_instance) | `func register_model_instance(instance: Object) -> bool:` |
| 方法 | [`register_utility_instance`](#member-gfarchitecture-methods-register_utility_instance) | `func register_utility_instance(instance: Object) -> bool:` |
| 方法 | [`register_system_instance_as`](#member-gfarchitecture-methods-register_system_instance_as) | `func register_system_instance_as(instance: Object, alias_cls: Script) -> bool:` |
| 方法 | [`register_model_instance_as`](#member-gfarchitecture-methods-register_model_instance_as) | `func register_model_instance_as(instance: Object, alias_cls: Script) -> bool:` |
| 方法 | [`register_utility_instance_as`](#member-gfarchitecture-methods-register_utility_instance_as) | `func register_utility_instance_as(instance: Object, alias_cls: Script) -> bool:` |
| 方法 | [`unregister_system`](#member-gfarchitecture-methods-unregister_system) | `func unregister_system(script_cls: Script) -> bool:` |
| 方法 | [`unregister_model`](#member-gfarchitecture-methods-unregister_model) | `func unregister_model(script_cls: Script) -> bool:` |
| 方法 | [`unregister_utility`](#member-gfarchitecture-methods-unregister_utility) | `func unregister_utility(script_cls: Script) -> bool:` |
| 方法 | [`resolve_module_access`](#member-gfarchitecture-methods-resolve_module_access) | `func resolve_module_access( module_kind: ModuleKind, script_cls: Script, lookup_scope: ModuleLookupScope = ModuleLookupScope.INHERITED, required: bool = true, require_ready: bool = false ) -> Object:` |
| 方法 | [`get_system`](#member-gfarchitecture-methods-get_system) | `func get_system(script_cls: Script, require_ready: bool = false) -> Object:` |
| 方法 | [`get_model`](#member-gfarchitecture-methods-get_model) | `func get_model(script_cls: Script, require_ready: bool = false) -> Object:` |
| 方法 | [`get_utility`](#member-gfarchitecture-methods-get_utility) | `func get_utility(script_cls: Script, require_ready: bool = false) -> Object:` |
| 方法 | [`find_system`](#member-gfarchitecture-methods-find_system) | `func find_system(script_cls: Script, require_ready: bool = false) -> Object:` |
| 方法 | [`find_model`](#member-gfarchitecture-methods-find_model) | `func find_model(script_cls: Script, require_ready: bool = false) -> Object:` |
| 方法 | [`find_utility`](#member-gfarchitecture-methods-find_utility) | `func find_utility(script_cls: Script, require_ready: bool = false) -> Object:` |
| 方法 | [`get_local_system`](#member-gfarchitecture-methods-get_local_system) | `func get_local_system(script_cls: Script, require_ready: bool = false) -> Object:` |
| 方法 | [`get_local_model`](#member-gfarchitecture-methods-get_local_model) | `func get_local_model(script_cls: Script, require_ready: bool = false) -> Object:` |
| 方法 | [`get_local_utility`](#member-gfarchitecture-methods-get_local_utility) | `func get_local_utility(script_cls: Script, require_ready: bool = false) -> Object:` |
| 方法 | [`create_instance`](#member-gfarchitecture-methods-create_instance) | `func create_instance(script_cls: Script) -> Object:` |
| 方法 | [`inject_object`](#member-gfarchitecture-methods-inject_object) | `func inject_object(instance: Object) -> void:` |
| 方法 | [`inject_node_tree`](#member-gfarchitecture-methods-inject_node_tree) | `func inject_node_tree(node: Node) -> void:` |
| 方法 | [`get_all_models_state`](#member-gfarchitecture-methods-get_all_models_state) | `func get_all_models_state() -> Dictionary:` |
| 方法 | [`get_all_models_state_async`](#member-gfarchitecture-methods-get_all_models_state_async) | `func get_all_models_state_async(options: Dictionary = {}) -> Dictionary:` |
| 方法 | [`restore_all_models_state`](#member-gfarchitecture-methods-restore_all_models_state) | `func restore_all_models_state(data: Dictionary, options: Dictionary = {}) -> Dictionary:` |
| 方法 | [`restore_all_models_state_async`](#member-gfarchitecture-methods-restore_all_models_state_async) | `func restore_all_models_state_async(data: Dictionary, options: Dictionary = {}) -> Dictionary:` |
| 方法 | [`configure_model_snapshot_limits`](#member-gfarchitecture-methods-configure_model_snapshot_limits) | `func configure_model_snapshot_limits(limits: Dictionary) -> bool:` |
| 方法 | [`configure_global_history_limits`](#member-gfarchitecture-methods-configure_global_history_limits) | `func configure_global_history_limits(limits: Dictionary) -> bool:` |
| 方法 | [`get_global_snapshot`](#member-gfarchitecture-methods-get_global_snapshot) | `func get_global_snapshot() -> Dictionary:` |
| 方法 | [`get_global_snapshot_async`](#member-gfarchitecture-methods-get_global_snapshot_async) | `func get_global_snapshot_async(options: Dictionary = {}) -> Dictionary:` |
| 方法 | [`restore_global_snapshot`](#member-gfarchitecture-methods-restore_global_snapshot) | `func restore_global_snapshot( data: Dictionary, command_builder: Callable = Callable(), options: Dictionary = {} ) -> Dictionary:` |
| 方法 | [`restore_global_snapshot_async`](#member-gfarchitecture-methods-restore_global_snapshot_async) | `func restore_global_snapshot_async( data: Dictionary, command_builder: Callable = Callable(), options: Dictionary = {} ) -> Dictionary:` |
| 方法 | [`get_debug_lifecycle_state`](#member-gfarchitecture-methods-get_debug_lifecycle_state) | `func get_debug_lifecycle_state() -> Dictionary:` |
| 方法 | [`get_binding_diagnostics`](#member-gfarchitecture-methods-get_binding_diagnostics) | `func get_binding_diagnostics(options: Dictionary = {}) -> Dictionary:` |
| 方法 | [`get_dependency_diagnostics`](#member-gfarchitecture-methods-get_dependency_diagnostics) | `func get_dependency_diagnostics() -> Dictionary:` |
| 方法 | [`_on_init`](#member-gfarchitecture-methods-_on_init) | `func _on_init() -> void:` |
| 方法 | [`_on_dispose`](#member-gfarchitecture-methods-_on_dispose) | `func _on_dispose() -> void:` |

## 信号

<a id="member-gfarchitecture-signals-initialization_finished"></a>

### `initialization_finished`

- API：`public`

```gdscript
signal initialization_finished
```

当一次初始化流程完成或被 dispose() 中断后发出。

<a id="member-gfarchitecture-signals-initialization_failed"></a>

### `initialization_failed`

- API：`public`

```gdscript
signal initialization_failed(reason: String)
```

当一次初始化流程因为框架级保护失败后发出。

参数：

| 名称 | 说明 |
|---|---|
| `reason` | 初始化失败原因。 |

<a id="member-gfarchitecture-signals-shutdown_finished"></a>

### `shutdown_finished`

- API：`public`
- 首次版本：`11.0.0`

```gdscript
signal shutdown_finished(result: GFArchitectureShutdownResult)
```

当异步关闭流程或同步强制释放发布类型化终态时发出。

参数：

| 名称 | 说明 |
|---|---|
| `result` | 类型化关闭结果快照。 |

<a id="member-gfarchitecture-signals-project_installers_finished"></a>

### `project_installers_finished`

- API：`public`
- 首次版本：`1.14.1`

```gdscript
signal project_installers_finished
```

当一轮项目级 Installer 成功提交、失败回滚完成或被 dispose() 中断后发出。

## 枚举

<a id="member-gfarchitecture-enums-modulekind"></a>

### `ModuleKind`

- API：`public`
- 首次版本：`11.0.0`

```gdscript
enum ModuleKind {
	## Model 模块。
	MODEL,
	## System 模块。
	SYSTEM,
	## Utility 模块。
	UTILITY,
}
```

可由架构访问策略解析的模块类型。

<a id="member-gfarchitecture-enums-modulelookupscope"></a>

### `ModuleLookupScope`

- API：`public`
- 首次版本：`11.0.0`

```gdscript
enum ModuleLookupScope {
	## 按当前架构的父级回退与 strict_dependency_lookup 规则解析。
	INHERITED,
	## 只解析当前架构，不回退父级。
	LOCAL,
}
```

模块访问的架构作用域。

## 常量

<a id="member-gfarchitecture-constants-service_command_history_store"></a>

### `SERVICE_COMMAND_HISTORY_STORE`

- API：`public`
- 首次版本：`8.0.0`

```gdscript
const SERVICE_COMMAND_HISTORY_STORE: StringName = &"gf.kernel.command_history_store"
```

命令历史服务 capability key。

<a id="member-gfarchitecture-constants-default_snapshot_models_per_frame"></a>

### `DEFAULT_SNAPSHOT_MODELS_PER_FRAME`

- API：`public`
- 首次版本：`5.0.0`

```gdscript
const DEFAULT_SNAPSHOT_MODELS_PER_FRAME: int = 8
```

分帧快照 API 默认每帧处理的 Model 数量。

## 属性

<a id="member-gfarchitecture-properties-module_async_init_timeout_seconds"></a>

### `module_async_init_timeout_seconds`

- API：`public`
- 首次版本：`1.23.0`

```gdscript
var module_async_init_timeout_seconds: float = 0.0:
```

单个模块 async_init() 的最长等待时间。0 时不启用超时。 默认关闭；项目可按自身加载预算显式启用。

<a id="member-gfarchitecture-properties-strict_dependency_lookup"></a>

### `strict_dependency_lookup`

- API：`public`
- 首次版本：`1.23.0`

```gdscript
var strict_dependency_lookup: bool = false
```

严格依赖查询模式。开启后本架构查询不到本地模块时不会回退父级架构。

<a id="member-gfarchitecture-properties-activation_timeout_seconds"></a>

### `activation_timeout_seconds`

- API：`public`
- 首次版本：`11.0.0`

```gdscript
var activation_timeout_seconds: float = 30.0:
```

架构激活阶段的总等待上限（秒）。 0 时不启用 deadline；默认 30 秒。

<a id="member-gfarchitecture-properties-shutdown_timeout_seconds"></a>

### `shutdown_timeout_seconds`

- API：`public`
- 首次版本：`11.0.0`

```gdscript
var shutdown_timeout_seconds: float = 10.0:
```

架构 quiesce 阶段的总等待上限（秒）。 0 时不启用 deadline；默认 10 秒。

<a id="member-gfarchitecture-properties-last_initialization_error"></a>

### `last_initialization_error`

- API：`public`

```gdscript
var last_initialization_error: String = ""
```

最近一次初始化失败原因；没有失败时为空字符串。

## 方法

<a id="member-gfarchitecture-methods-_init"></a>

### `_init`

- API：`public`

```gdscript
func _init(parent_architecture: GFArchitecture = null) -> void:
```

创建架构容器，可选择指定父级架构作为依赖回退来源。

参数：

| 名称 | 说明 |
|---|---|
| `parent_architecture` | 父级架构；为空时不启用回退。 |

<a id="member-gfarchitecture-methods-is_inited"></a>

### `is_inited`

- API：`public`
- 首次版本：`11.0.0`

```gdscript
func is_inited() -> bool:
```

检查架构是否已完成四阶段启动并提交 READY。

返回：四阶段启动全部完成且 activation 已提交时返回 true，否则返回 false。

<a id="member-gfarchitecture-methods-has_initialization_failed"></a>

### `has_initialization_failed`

- API：`public`

```gdscript
func has_initialization_failed() -> bool:
```

检查最近一次初始化是否因为框架级保护失败。

返回：最近一次初始化失败返回 true。

<a id="member-gfarchitecture-methods-is_lifecycle_active"></a>

### `is_lifecycle_active`

- API：`public`
- 首次版本：`1.23.2`

```gdscript
func is_lifecycle_active() -> bool:
```

检查当前架构生命周期是否仍处于可安全继续已接纳异步写回的活动状态。 QUIESCING 期间该值仍可为 true；它不代表允许接纳新工作，新请求还必须通过 is_accepting_runtime_work() 检查。

返回：正在初始化、已完成初始化或正在收敛已接纳工作，且未被 dispose() 或失败保护中断时返回 true。

<a id="member-gfarchitecture-methods-is_activating"></a>

### `is_activating`

- API：`public`
- 首次版本：`11.0.0`

```gdscript
func is_activating() -> bool:
```

检查架构是否正在执行第四阶段激活。

返回：架构正在执行第四阶段激活时返回 true。

<a id="member-gfarchitecture-methods-is_quiescing"></a>

### `is_quiescing`

- API：`public`
- 首次版本：`11.0.0`

```gdscript
func is_quiescing() -> bool:
```

检查架构是否已经关闭新工作、正在等待已接纳工作收敛。

返回：架构正在 quiesce 且尚未进入同步释放阶段时返回 true。

<a id="member-gfarchitecture-methods-is_accepting_runtime_work"></a>

### `is_accepting_runtime_work`

- API：`public`
- 首次版本：`11.0.0`

```gdscript
func is_accepting_runtime_work() -> bool:
```

检查架构是否仍接纳新的运行时工作。

返回：仅在完整激活并处于 READY 时返回 true。

<a id="member-gfarchitecture-methods-is_disposed"></a>

### `is_disposed`

- API：`public`
- 首次版本：`10.0.0`

```gdscript
func is_disposed() -> bool:
```

检查架构是否已经完成释放并进入不可恢复终态。

返回：dispose() 已完成时返回 true。

<a id="member-gfarchitecture-methods-is_disposing"></a>

### `is_disposing`

- API：`public`
- 首次版本：`10.0.0`

```gdscript
func is_disposing() -> bool:
```

检查架构是否正在执行释放回调。

返回：dispose() 已开始但尚未完成时返回 true。

<a id="member-gfarchitecture-methods-get_lifecycle_generation"></a>

### `get_lifecycle_generation`

- API：`public`
- 首次版本：`5.0.0`

```gdscript
func get_lifecycle_generation() -> int:
```

获取当前架构生命周期 generation。 每次 init()、dispose() 或初始化失败都会推进 generation，用于异步流程判断自身是否仍属于当前生命周期。

返回：当前生命周期 generation。

<a id="member-gfarchitecture-methods-is_lifecycle_generation_active"></a>

### `is_lifecycle_generation_active`

- API：`public`
- 首次版本：`5.0.0`

```gdscript
func is_lifecycle_generation_active(lifecycle_generation: int) -> bool:
```

检查指定生命周期 generation 是否仍是当前活动生命周期。

参数：

| 名称 | 说明 |
|---|---|
| `lifecycle_generation` | 由 get_lifecycle_generation() 读取到的 generation。 |

返回：generation 匹配且架构生命周期仍活动时返回 true。

<a id="member-gfarchitecture-methods-is_module_ready"></a>

### `is_module_ready`

- API：`public`

```gdscript
func is_module_ready(instance: Object) -> bool:
```

检查指定模块实例是否已经完成 ready 阶段。

参数：

| 名称 | 说明 |
|---|---|
| `instance` | 由当前架构注册的模块实例。 |

返回：模块完成 ready 阶段时返回 true。

<a id="member-gfarchitecture-methods-is_module_active"></a>

### `is_module_active`

- API：`public`
- 首次版本：`11.0.0`

```gdscript
func is_module_active(instance: Object) -> bool:
```

检查模块是否已经完成第四阶段激活。

参数：

| 名称 | 说明 |
|---|---|
| `instance` | 由当前架构本地注册的模块实例。 |

返回：模块属于当前架构且已完成第四阶段激活时返回 true。

<a id="member-gfarchitecture-methods-get_last_shutdown_result"></a>

### `get_last_shutdown_result`

- API：`public`
- 首次版本：`11.0.0`

```gdscript
func get_last_shutdown_result() -> GFArchitectureShutdownResult:
```

获取最近一次关闭结果的隔离副本。

返回：尚未关闭时返回 null。

<a id="member-gfarchitecture-methods-fail_initialization"></a>

### `fail_initialization`

- API：`public`
- 首次版本：`1.23.2`

```gdscript
func fail_initialization(reason: String) -> void:
```

将当前架构标记为初始化失败，并唤醒等待初始化或 Installer 的调用方。 DISPOSING / DISPOSED 是不可恢复终态，迟到调用不会改写其状态或 generation。

参数：

| 名称 | 说明 |
|---|---|
| `reason` | 初始化失败原因。 |

<a id="member-gfarchitecture-methods-get_parent_architecture"></a>

### `get_parent_architecture`

- API：`public`

```gdscript
func get_parent_architecture() -> GFArchitecture:
```

获取父级架构。Scoped 架构会在本地未找到依赖时回退到父级架构查询。

返回：父级架构实例；未设置时返回 null。

<a id="member-gfarchitecture-methods-set_parent_architecture"></a>

### `set_parent_architecture`

- API：`public`

```gdscript
func set_parent_architecture(parent_architecture: GFArchitecture) -> void:
```

设置父级架构。不会接管父级生命周期。

参数：

| 名称 | 说明 |
|---|---|
| `parent_architecture` | 要作为依赖回退来源的父级架构。 |

<a id="member-gfarchitecture-methods-has_project_installers_applied"></a>

### `has_project_installers_applied`

- API：`public`

```gdscript
func has_project_installers_applied() -> bool:
```

检查项目级 Installer 是否已经应用到当前架构。

返回：已应用返回 true。

<a id="member-gfarchitecture-methods-is_project_installers_running"></a>

### `is_project_installers_running`

- API：`public`

```gdscript
func is_project_installers_running() -> bool:
```

检查项目级 Installer 是否正在应用。

返回：正在应用返回 true。

<a id="member-gfarchitecture-methods-begin_project_installers"></a>

### `begin_project_installers`

- API：`public`
- 首次版本：`1.14.1`

```gdscript
func begin_project_installers() -> bool:
```

标记项目级 Installer 已开始应用。 失败结算、迟到写屏障或 quiesce/dispose 期间会拒绝开始。

返回：成功开始返回 true；已经完成、正在运行或生命周期拒绝准入时返回 false。

<a id="member-gfarchitecture-methods-mark_project_installers_applied"></a>

### `mark_project_installers_applied`

- API：`public`
- 首次版本：`1.14.1`

```gdscript
func mark_project_installers_applied() -> void:
```

标记项目级 Installer 已应用。由 Gf 启动入口调用。失败结算、迟到写屏障、 初始化失败或 quiesce/dispose 期间保持 no-op。

<a id="member-gfarchitecture-methods-finish_project_installers"></a>

### `finish_project_installers`

- API：`public`
- 首次版本：`1.14.1`

```gdscript
func finish_project_installers() -> void:
```

标记项目级 Installer 应用完成并唤醒等待方；准入已关闭时保持 no-op。

<a id="member-gfarchitecture-methods-create_binder"></a>

### `create_binder`

- API：`public`

```gdscript
func create_binder() -> GFBinder:
```

创建一个声明式装配器，便于 Installer 使用 fluent API 注册模块与工厂。

返回：绑定到当前架构的装配器。

结构：

- `return`: GFBinder owned by this architecture.

<a id="member-gfarchitecture-methods-init"></a>

### `init`

- API：`public`
- 首次版本：`5.0.0`

```gdscript
func init(cancellation_token: GFCancellationToken = null) -> bool:
```

初始化架构及所有注册的组件（四阶段）。 阶段一：按声明依赖 DAG 调用模块的 init()，用于初始化自身内部变量。 阶段二：按同一 DAG 串行 await 模块的 async_init()，用于异步准备。 阶段三：调用模块的 ready()；当前模块声明的依赖已 ready，未声明依赖无可用保证。 阶段四：按声明依赖顺序调用 begin_activation()，全部成功后才提交 READY。 并发调用复用同一初始化事务；首个调用拥有共享流程的取消策略，后续调用的 token 只取消自身等待，不会中断共享初始化。架构已经 READY 时幂等成功优先于 调用方 token 的取消状态。初始化失败尚在回滚与终态通知期间时，同步重入会 返回 false，待结算完成后才允许安全重试。

参数：

| 名称 | 说明 |
|---|---|
| `cancellation_token` | 可选的初始化取消令牌。 |

返回：初始化完成且架构处于 ready 状态时返回 true。

<a id="member-gfarchitecture-methods-shutdown_async"></a>

### `shutdown_async`

- API：`public`
- 首次版本：`11.0.0`

```gdscript
func shutdown_async(cancellation_token: GFCancellationToken = null, timeout_seconds: float = -1.0) -> GFArchitectureShutdownResult:
```

异步关闭架构。 若活动子架构仍持有本架构的外部依赖租约，本方法会在改变任何生命周期 状态前返回失败；否则新工作准入会不可逆关闭，已接纳工作按激活计划逆序 quiesce，随后每个模块的同步 dispose/release hook 恰好执行一次。并发调用共享 同一流程；首个调用拥有共享流程的 cancellation token 与 deadline 策略，后续 调用在参数校验通过后只等待并复制同一终态结果。

参数：

| 名称 | 说明 |
|---|---|
| `cancellation_token` | 可选关闭取消令牌。 |
| `timeout_seconds` | cooperative quiesce 与异步等待预算；仅 -1 使用 shutdown_timeout_seconds。最终同步释放不承诺墙钟硬上限。 |

返回：类型化关闭结果。

<a id="member-gfarchitecture-methods-dispose"></a>

### `dispose`

- API：`public`
- 首次版本：`3.17.0`

```gdscript
func dispose() -> void:
```

强制同步销毁架构及所有注册组件。 该方法用于 SceneTree 退出等无法等待的终止路径；正常退出应优先 await shutdown_async()，以便已接纳工作先收敛。

<a id="member-gfarchitecture-methods-tick"></a>

### `tick`

- API：`public`

```gdscript
func tick(delta: float) -> void:
```

驱动所有参与 tick 的 System 与 Utility 的每帧更新。 在架构初始化完成后方可生效。 若已注册 GFTimeProvider，则自动将 delta 经过时间缩放/暂停处理后再传递给参与 tick 的模块。 设置了 ignore_pause 的模块在暂停时将接收原始 delta。 设置了 ignore_time_scale 的模块在未暂停时将跳过 time_scale。

参数：

| 名称 | 说明 |
|---|---|
| `delta` | 距上一帧的时间（秒）。 |

<a id="member-gfarchitecture-methods-physics_tick"></a>

### `physics_tick`

- API：`public`

```gdscript
func physics_tick(delta: float) -> void:
```

驱动所有参与 physics_tick 的 System 与 Utility 的每物理帧更新。 在架构初始化完成后方可生效。 若已注册 GFTimeProvider，则自动将 delta 经过时间缩放/暂停处理后再传递给参与 physics_tick 的模块。 设置了 ignore_pause 的模块在暂停时将接收原始 delta。 设置了 ignore_time_scale 的模块在未暂停时将跳过 time_scale。

参数：

| 名称 | 说明 |
|---|---|
| `delta` | 距上一物理帧的时间（秒）。 |

<a id="member-gfarchitecture-methods-send_command"></a>

### `send_command`

- API：`public`

```gdscript
func send_command(command: Object) -> Variant:
```

执行命令实例。支持 await：'await send_command(MyCommand.new())'。 同一命令实例运行时拒绝重复提交，包括历史和序列启动的执行。异步命令在实际完成后才释放运行占用。 command 缺少 execute() 方法时会输出 warning 并返回 null。

参数：

| 名称 | 说明 |
|---|---|
| `command` | 要执行的命令实例。 |

返回：命令 execute() 的返回值。命令缺少 execute() 或被拒绝时返回 null。

结构：

- `return`: Variant command result returned by command.execute().

<a id="member-gfarchitecture-methods-send_query"></a>

### `send_query`

- API：`public`

```gdscript
func send_query(query: Object) -> Variant:
```

执行查询实例并返回结果。 query 缺少 execute() 方法时会输出 warning 并返回 null。

参数：

| 名称 | 说明 |
|---|---|
| `query` | 要执行的查询实例。 |

返回：查询 execute() 的返回值；空对象或缺少 execute() 时返回 null。

结构：

- `return`: Variant query result returned by query.execute().

<a id="member-gfarchitecture-methods-send_event"></a>

### `send_event`

- API：`public`

```gdscript
func send_event(event_instance: Object) -> void:
```

通过事件系统发送类型事件实例。

参数：

| 名称 | 说明 |
|---|---|
| `event_instance` | 要分发的事件实例。 |

<a id="member-gfarchitecture-methods-register_event"></a>

### `register_event`

- API：`public`
- 首次版本：`8.0.0`

```gdscript
func register_event( event_type: Script, listener: GFEventListener, priority: int = 0 ) -> void:
```

为脚本类型注册事件监听器。

参数：

| 名称 | 说明 |
|---|---|
| `event_type` | 要监听的脚本类型。 |
| `listener` | 事件监听器契约。 |
| `priority` | 回调优先级，数值越大越先执行，默认为 0。 |

<a id="member-gfarchitecture-methods-register_event_owned"></a>

### `register_event_owned`

- API：`public`
- 首次版本：`8.0.0`

```gdscript
func register_event_owned( owner: Object, event_type: Script, listener: GFEventListener, priority: int = 0 ) -> void:
```

为脚本类型注册带拥有者的事件监听器。 拥有者注销或释放后，可通过 unregister_owner_events() 一次性清理相关监听。

参数：

| 名称 | 说明 |
|---|---|
| `owner` | 监听器拥有者。 |
| `event_type` | 要监听的脚本类型。 |
| `listener` | 事件监听器契约。 |
| `priority` | 回调优先级，数值越大越先执行，默认为 0。 |

<a id="member-gfarchitecture-methods-subscribe_event"></a>

### `subscribe_event`

- API：`public`
- 首次版本：`10.0.0`

```gdscript
func subscribe_event( event_type: Script, listener: GFEventListener, priority: int = 0, once: bool = false ) -> GFSubscriptionToken:
```

订阅脚本类型事件并返回可取消句柄。 listener 携带 owner 时返回的句柄会绑定该 owner 生命周期。`once` 订阅会在 首个回调开始前失效，保证嵌套事件派发不会重复进入同一订阅。

参数：

| 名称 | 说明 |
|---|---|
| `event_type` | 要订阅的脚本类型。 |
| `listener` | 事件监听器契约。 |
| `priority` | 回调优先级，数值越大越先执行，默认为 0。 |
| `once` | 是否在首个回调开始前自动取消订阅。 |

返回：可幂等取消的订阅句柄；架构不可修改或参数无效时返回非活动句柄。

<a id="member-gfarchitecture-methods-register_assignable_event"></a>

### `register_assignable_event`

- API：`public`
- 首次版本：`8.0.0`

```gdscript
func register_assignable_event( base_event_type: Script, listener: GFEventListener, priority: int = 0 ) -> void:
```

为脚本类型注册可赋值事件监听器。 监听基类事件时，也会收到继承自该脚本类型的事件实例。

参数：

| 名称 | 说明 |
|---|---|
| `base_event_type` | 要监听的基类脚本类型。 |
| `listener` | 事件监听器契约。 |
| `priority` | 回调优先级，数值越大越先执行，默认为 0。 |

<a id="member-gfarchitecture-methods-register_assignable_event_owned"></a>

### `register_assignable_event_owned`

- API：`public`
- 首次版本：`8.0.0`

```gdscript
func register_assignable_event_owned( owner: Object, base_event_type: Script, listener: GFEventListener, priority: int = 0 ) -> void:
```

为脚本类型注册带拥有者的可赋值事件监听器。

参数：

| 名称 | 说明 |
|---|---|
| `owner` | 监听器拥有者。 |
| `base_event_type` | 要监听的基类脚本类型。 |
| `listener` | 事件监听器契约。 |
| `priority` | 回调优先级，数值越大越先执行，默认为 0。 |

<a id="member-gfarchitecture-methods-subscribe_assignable_event"></a>

### `subscribe_assignable_event`

- API：`public`
- 首次版本：`10.0.0`

```gdscript
func subscribe_assignable_event( base_event_type: Script, listener: GFEventListener, priority: int = 0, once: bool = false ) -> GFSubscriptionToken:
```

订阅可赋值类型事件并返回可取消句柄。 listener 携带 owner 时返回的句柄会绑定该 owner 生命周期。监听基类脚本时， 订阅也会收到其派生脚本实例；`once` 在首个匹配回调开始前生效。

参数：

| 名称 | 说明 |
|---|---|
| `base_event_type` | 要订阅的基类脚本类型。 |
| `listener` | 事件监听器契约。 |
| `priority` | 回调优先级，数值越大越先执行，默认为 0。 |
| `once` | 是否在首个匹配回调开始前自动取消订阅。 |

返回：可幂等取消的订阅句柄；架构不可修改或参数无效时返回非活动句柄。

<a id="member-gfarchitecture-methods-unregister_event"></a>

### `unregister_event`

- API：`public`
- 首次版本：`8.0.0`

```gdscript
func unregister_event(event_type: Script, listener: GFEventListener) -> void:
```

为脚本类型注销事件监听器。

参数：

| 名称 | 说明 |
|---|---|
| `event_type` | 要注销的脚本类型。 |
| `listener` | 要移除的事件监听器契约。 |

<a id="member-gfarchitecture-methods-unregister_event_owned"></a>

### `unregister_event_owned`

- API：`public`
- 首次版本：`5.0.0`

```gdscript
func unregister_event_owned( owner: Object, event_type: Script, listener: GFEventListener ) -> void:
```

注销带拥有者的脚本类型事件监听器。 只移除 owner 与监听器回调都匹配的监听，不影响其它 owner 使用同一 Callable 注册的监听。

参数：

| 名称 | 说明 |
|---|---|
| `owner` | 注册监听时使用的拥有者。 |
| `event_type` | 要注销的脚本类型。 |
| `listener` | 要移除的事件监听器契约。 |

<a id="member-gfarchitecture-methods-unregister_assignable_event"></a>

### `unregister_assignable_event`

- API：`public`
- 首次版本：`8.0.0`

```gdscript
func unregister_assignable_event(base_event_type: Script, listener: GFEventListener) -> void:
```

注销可赋值类型事件监听器。

参数：

| 名称 | 说明 |
|---|---|
| `base_event_type` | 注册时使用的基类脚本类型。 |
| `listener` | 要移除的事件监听器契约。 |

<a id="member-gfarchitecture-methods-unregister_assignable_event_owned"></a>

### `unregister_assignable_event_owned`

- API：`public`
- 首次版本：`5.0.0`

```gdscript
func unregister_assignable_event_owned( owner: Object, base_event_type: Script, listener: GFEventListener ) -> void:
```

注销带拥有者的可赋值类型事件监听器。

参数：

| 名称 | 说明 |
|---|---|
| `owner` | 注册监听时使用的拥有者。 |
| `base_event_type` | 注册时使用的基类脚本类型。 |
| `listener` | 要移除的事件监听器契约。 |

<a id="member-gfarchitecture-methods-register_simple_event"></a>

### `register_simple_event`

- API：`public`
- 首次版本：`8.0.0`

```gdscript
func register_simple_event(event_id: StringName, listener: GFEventListener) -> void:
```

注册轻量级 StringName 事件监听器。

参数：

| 名称 | 说明 |
|---|---|
| `event_id` | StringName 事件标识符。 |
| `listener` | 简单事件监听器契约。 |

<a id="member-gfarchitecture-methods-register_simple_event_owned"></a>

### `register_simple_event_owned`

- API：`public`
- 首次版本：`8.0.0`

```gdscript
func register_simple_event_owned( owner: Object, event_id: StringName, listener: GFEventListener ) -> void:
```

注册带拥有者的轻量级 StringName 事件监听器。

参数：

| 名称 | 说明 |
|---|---|
| `owner` | 监听器拥有者。 |
| `event_id` | StringName 事件标识符。 |
| `listener` | 简单事件监听器契约。 |

<a id="member-gfarchitecture-methods-subscribe_simple_event"></a>

### `subscribe_simple_event`

- API：`public`
- 首次版本：`10.0.0`

```gdscript
func subscribe_simple_event( event_id: StringName, listener: GFEventListener, once: bool = false ) -> GFSubscriptionToken:
```

订阅轻量级 StringName 事件并返回可取消句柄。 listener 携带 owner 时返回的句柄会绑定该 owner 生命周期。`once` 订阅会在 首个回调开始前失效，保证嵌套事件派发不会重复进入同一订阅。

参数：

| 名称 | 说明 |
|---|---|
| `event_id` | StringName 事件标识符。 |
| `listener` | 简单事件监听器契约。 |
| `once` | 是否在首个回调开始前自动取消订阅。 |

返回：可幂等取消的订阅句柄；架构不可修改或参数无效时返回非活动句柄。

<a id="member-gfarchitecture-methods-unregister_simple_event"></a>

### `unregister_simple_event`

- API：`public`
- 首次版本：`8.0.0`

```gdscript
func unregister_simple_event(event_id: StringName, listener: GFEventListener) -> void:
```

注销轻量级 StringName 事件监听器。

参数：

| 名称 | 说明 |
|---|---|
| `event_id` | StringName 事件标识符。 |
| `listener` | 要移除的简单事件监听器契约。 |

<a id="member-gfarchitecture-methods-unregister_simple_event_owned"></a>

### `unregister_simple_event_owned`

- API：`public`
- 首次版本：`5.0.0`

```gdscript
func unregister_simple_event_owned( owner: Object, event_id: StringName, listener: GFEventListener ) -> void:
```

注销带拥有者的轻量级 StringName 事件监听器。

参数：

| 名称 | 说明 |
|---|---|
| `owner` | 注册监听时使用的拥有者。 |
| `event_id` | StringName 事件标识符。 |
| `listener` | 要移除的简单事件监听器契约。 |

<a id="member-gfarchitecture-methods-unregister_owner_events"></a>

### `unregister_owner_events`

- API：`public`

```gdscript
func unregister_owner_events(owner: Object) -> void:
```

注销某个拥有者注册过的所有事件监听器。

参数：

| 名称 | 说明 |
|---|---|
| `owner` | 要清理监听器的拥有者。 |

<a id="member-gfarchitecture-methods-send_simple_event"></a>

### `send_simple_event`

- API：`public`

```gdscript
func send_simple_event(event_id: StringName, payload: Variant = null) -> void:
```

发送轻量级 StringName 事件，避免高频 new() 带来的 GC 压力。

参数：

| 名称 | 说明 |
|---|---|
| `event_id` | StringName 事件标识符。 |
| `payload` | 可选的事件附加数据。 |

结构：

- `payload`: Variant payload passed unchanged to simple event listeners.

<a id="member-gfarchitecture-methods-get_event_debug_stats"></a>

### `get_event_debug_stats`

- API：`public`

```gdscript
func get_event_debug_stats() -> Dictionary:
```

获取事件系统诊断统计。

返回：包含各事件轨道监听数量与 pending 操作数量的字典。

结构：

- `return`: Dictionary produced by GFTypeEventSystem.get_debug_stats().

<a id="member-gfarchitecture-methods-get_event_listener_diagnostics"></a>

### `get_event_listener_diagnostics`

- API：`public`
- 首次版本：`7.0.0`

```gdscript
func get_event_listener_diagnostics(options: Dictionary = {}) -> Dictionary:
```

获取事件监听器诊断明细。

参数：

| 名称 | 说明 |
|---|---|
| `options` | 诊断选项，支持 include_entries。 |

返回：监听器诊断报告。

结构：

- `options`: Dictionary，可包含 include_entries。
- `return`: Dictionary produced by GFTypeEventSystem.get_listener_diagnostics().

<a id="member-gfarchitecture-methods-compact_event_listeners"></a>

### `compact_event_listeners`

- API：`public`
- 首次版本：`7.0.0`

```gdscript
func compact_event_listeners() -> int:
```

清理 owner 已释放的事件监听器。

返回：本次立即移除或排队清理的监听器数量。

<a id="member-gfarchitecture-methods-configure_event_debugging"></a>

### `configure_event_debugging`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func configure_event_debugging(options: Dictionary) -> bool:
```

修改明确指定的事件调试选项，保留其他设置与追踪记录。

参数：

| 名称 | 说明 |
|---|---|
| `options` | 本次需要修改的字段。 |

返回：全部选项均有效且已应用时返回 true。

结构：

- `options`: Dictionary with optional integer max_dispatch_depth, boolean trace_enabled and non-negative integer max_trace_entries.

<a id="member-gfarchitecture-methods-get_event_dispatch_trace"></a>

### `get_event_dispatch_trace`

- API：`public`

```gdscript
func get_event_dispatch_trace() -> Array[Dictionary]:
```

获取最近事件派发追踪条目。

返回：从旧到新的追踪条目副本。

结构：

- `return`: Array of Dictionary trace entries with event, listener, owner, and dispatch metadata.

<a id="member-gfarchitecture-methods-clear_event_dispatch_trace"></a>

### `clear_event_dispatch_trace`

- API：`public`

```gdscript
func clear_event_dispatch_trace() -> void:
```

清空事件派发追踪。

<a id="member-gfarchitecture-methods-register_system"></a>

### `register_system`

- API：`public`
- 首次版本：`5.0.0`

```gdscript
func register_system(script_cls: Script, instance: Object) -> bool:
```

注册 System 实例。

参数：

| 名称 | 说明 |
|---|---|
| `script_cls` | 系统的脚本类。 |
| `instance` | 系统实例。 |

返回：注册成功、且运行时热注册完成生命周期推进时返回 true。

<a id="member-gfarchitecture-methods-register_model"></a>

### `register_model`

- API：`public`
- 首次版本：`5.0.0`

```gdscript
func register_model(script_cls: Script, instance: Object) -> bool:
```

注册 Model 实例。

参数：

| 名称 | 说明 |
|---|---|
| `script_cls` | 模型的脚本类。 |
| `instance` | 模型实例。 |

返回：注册成功、且运行时热注册完成生命周期推进时返回 true。

<a id="member-gfarchitecture-methods-register_utility"></a>

### `register_utility`

- API：`public`
- 首次版本：`5.0.0`

```gdscript
func register_utility(script_cls: Script, instance: Object) -> bool:
```

注册 Utility 实例。

参数：

| 名称 | 说明 |
|---|---|
| `script_cls` | 工具的脚本类。 |
| `instance` | 工具实例。 |

返回：注册成功、且运行时热注册完成生命周期推进时返回 true。

<a id="member-gfarchitecture-methods-replace_system"></a>

### `replace_system`

- API：`public`
- 首次版本：`5.0.0`

```gdscript
func replace_system(script_cls: Script, instance: Object) -> bool:
```

替换 System 实例。新实例成功完成当前生命周期阶段后才会提交替换。

参数：

| 名称 | 说明 |
|---|---|
| `script_cls` | 系统的脚本类。 |
| `instance` | 新系统实例。 |

返回：替换成功时返回 true。

<a id="member-gfarchitecture-methods-replace_model"></a>

### `replace_model`

- API：`public`
- 首次版本：`5.0.0`

```gdscript
func replace_model(script_cls: Script, instance: Object) -> bool:
```

替换 Model 实例。新实例成功完成当前生命周期阶段后才会提交替换。

参数：

| 名称 | 说明 |
|---|---|
| `script_cls` | 模型的脚本类。 |
| `instance` | 新模型实例。 |

返回：替换成功时返回 true。

<a id="member-gfarchitecture-methods-replace_utility"></a>

### `replace_utility`

- API：`public`
- 首次版本：`5.0.0`

```gdscript
func replace_utility(script_cls: Script, instance: Object) -> bool:
```

替换 Utility 实例。新实例成功完成当前生命周期阶段后才会提交替换。

参数：

| 名称 | 说明 |
|---|---|
| `script_cls` | 工具的脚本类。 |
| `instance` | 新工具实例。 |

返回：替换成功时返回 true。

<a id="member-gfarchitecture-methods-register_factory"></a>

### `register_factory`

- API：`public`
- 首次版本：`5.0.0`

```gdscript
func register_factory( script_cls: Script, factory: Callable, lifetime: int = GFBindingLifetimesBase.Lifetime.TRANSIENT ) -> bool:
```

注册短生命周期对象工厂。

参数：

| 名称 | 说明 |
|---|---|
| `script_cls` | 要创建的脚本类型。 |
| `factory` | 返回对象实例的工厂回调。 |
| `lifetime` | 工厂生命周期，默认每次 create_instance() 都创建新对象。 |

返回：工厂注册成功时返回 true。

<a id="member-gfarchitecture-methods-register_factory_instance"></a>

### `register_factory_instance`

- API：`public`
- 首次版本：`5.0.0`

```gdscript
func register_factory_instance(script_cls: Script, instance: Object) -> bool:
```

注册已有实例作为短生命周期工厂入口。该实例以单例方式返回。

参数：

| 名称 | 说明 |
|---|---|
| `script_cls` | 要创建的脚本类型。 |
| `instance` | 要暴露的实例。 |

返回：工厂入口注册成功时返回 true。

<a id="member-gfarchitecture-methods-replace_factory"></a>

### `replace_factory`

- API：`public`
- 首次版本：`5.0.0`

```gdscript
func replace_factory( script_cls: Script, factory: Callable, lifetime: int = GFBindingLifetimesBase.Lifetime.TRANSIENT ) -> bool:
```

替换短生命周期对象工厂。

参数：

| 名称 | 说明 |
|---|---|
| `script_cls` | 要创建的脚本类型。 |
| `factory` | 新工厂回调。 |
| `lifetime` | 工厂生命周期。 |

返回：工厂替换成功时返回 true。

<a id="member-gfarchitecture-methods-replace_factory_instance"></a>

### `replace_factory_instance`

- API：`public`
- 首次版本：`5.0.0`

```gdscript
func replace_factory_instance(script_cls: Script, instance: Object) -> bool:
```

替换已有实例工厂入口。

参数：

| 名称 | 说明 |
|---|---|
| `script_cls` | 要创建的脚本类型。 |
| `instance` | 要暴露的实例。 |

返回：工厂入口替换成功时返回 true。

<a id="member-gfarchitecture-methods-unregister_factory"></a>

### `unregister_factory`

- API：`public`
- 首次版本：`5.0.0`

```gdscript
func unregister_factory(script_cls: Script) -> bool:
```

注销短生命周期对象工厂。

参数：

| 名称 | 说明 |
|---|---|
| `script_cls` | 要移除的脚本类型。 |

返回：存在并成功注销工厂时返回 true。

<a id="member-gfarchitecture-methods-has_factory"></a>

### `has_factory`

- API：`public`

```gdscript
func has_factory(script_cls: Script) -> bool:
```

检查当前架构或父级架构是否注册了指定工厂。

参数：

| 名称 | 说明 |
|---|---|
| `script_cls` | 要查询的脚本类型。 |

返回：工厂存在时返回 true。

<a id="member-gfarchitecture-methods-register_service"></a>

### `register_service`

- API：`public`
- 首次版本：`8.0.0`

```gdscript
func register_service(service_key: StringName, provider: Object) -> bool:
```

注册运行时服务 capability。 同一 service_key 在同一架构内只能有一个 provider；子架构可通过父级回退读取父级服务。

参数：

| 名称 | 说明 |
|---|---|
| `service_key` | 稳定服务键。 |
| `provider` | 服务提供对象。 |

返回：注册成功时返回 true。

<a id="member-gfarchitecture-methods-unregister_service"></a>

### `unregister_service`

- API：`public`
- 首次版本：`8.0.0`

```gdscript
func unregister_service(service_key: StringName, provider: Object = null) -> bool:
```

注销运行时服务 capability。

参数：

| 名称 | 说明 |
|---|---|
| `service_key` | 稳定服务键。 |
| `provider` | 可选的当前服务提供对象；传入时必须与已注册 provider 匹配。 |

返回：注销成功时返回 true。

<a id="member-gfarchitecture-methods-get_service"></a>

### `get_service`

- API：`public`
- 首次版本：`8.0.0`

```gdscript
func get_service(service_key: StringName, include_parent: bool = true) -> Object:
```

获取运行时服务 capability。

参数：

| 名称 | 说明 |
|---|---|
| `service_key` | 稳定服务键。 |
| `include_parent` | 为 true 时允许沿父级架构查找。 |

返回：服务提供对象；不存在时返回 null。

<a id="member-gfarchitecture-methods-has_service"></a>

### `has_service`

- API：`public`
- 首次版本：`8.0.0`

```gdscript
func has_service(service_key: StringName, include_parent: bool = true) -> bool:
```

检查运行时服务 capability 是否存在。

参数：

| 名称 | 说明 |
|---|---|
| `service_key` | 稳定服务键。 |
| `include_parent` | 为 true 时允许沿父级架构查找。 |

返回：服务存在时返回 true。

<a id="member-gfarchitecture-methods-register_system_alias"></a>

### `register_system_alias`

- API：`public`

```gdscript
func register_system_alias(alias_cls: Script, target_cls: Script) -> void:
```

为已注册 System 增加一个额外查询别名。 适合把具体实现以抽象基类或接口式脚本暴露给调用方。

参数：

| 名称 | 说明 |
|---|---|
| `alias_cls` | 调用 get_system() 时使用的别名脚本类。 |
| `target_cls` | 已注册 System 的实际脚本类。 |

<a id="member-gfarchitecture-methods-register_model_alias"></a>

### `register_model_alias`

- API：`public`

```gdscript
func register_model_alias(alias_cls: Script, target_cls: Script) -> void:
```

为已注册 Model 增加一个额外查询别名。

参数：

| 名称 | 说明 |
|---|---|
| `alias_cls` | 调用 get_model() 时使用的别名脚本类。 |
| `target_cls` | 已注册 Model 的实际脚本类。 |

<a id="member-gfarchitecture-methods-register_utility_alias"></a>

### `register_utility_alias`

- API：`public`

```gdscript
func register_utility_alias(alias_cls: Script, target_cls: Script) -> void:
```

为已注册 Utility 增加一个额外查询别名。

参数：

| 名称 | 说明 |
|---|---|
| `alias_cls` | 调用 get_utility() 时使用的别名脚本类。 |
| `target_cls` | 已注册 Utility 的实际脚本类。 |

<a id="member-gfarchitecture-methods-unregister_system_alias"></a>

### `unregister_system_alias`

- API：`public`
- 首次版本：`5.0.0`

```gdscript
func unregister_system_alias(alias_cls: Script) -> void:
```

注销 System 查询别名，不影响目标 System 实例。

参数：

| 名称 | 说明 |
|---|---|
| `alias_cls` | 要移除的别名脚本类。 |

<a id="member-gfarchitecture-methods-unregister_model_alias"></a>

### `unregister_model_alias`

- API：`public`
- 首次版本：`5.0.0`

```gdscript
func unregister_model_alias(alias_cls: Script) -> void:
```

注销 Model 查询别名，不影响目标 Model 实例。

参数：

| 名称 | 说明 |
|---|---|
| `alias_cls` | 要移除的别名脚本类。 |

<a id="member-gfarchitecture-methods-unregister_utility_alias"></a>

### `unregister_utility_alias`

- API：`public`
- 首次版本：`5.0.0`

```gdscript
func unregister_utility_alias(alias_cls: Script) -> void:
```

注销 Utility 查询别名，不影响目标 Utility 实例。

参数：

| 名称 | 说明 |
|---|---|
| `alias_cls` | 要移除的别名脚本类。 |

<a id="member-gfarchitecture-methods-register_system_instance"></a>

### `register_system_instance`

- API：`public`
- 首次版本：`5.0.0`

```gdscript
func register_system_instance(instance: Object) -> bool:
```

便捷注册 System 实例，自动从实例获取脚本类作为注册键。

参数：

| 名称 | 说明 |
|---|---|
| `instance` | 系统实例，必须附加有 GDScript 脚本。 |

返回：注册成功时返回 true。

<a id="member-gfarchitecture-methods-register_model_instance"></a>

### `register_model_instance`

- API：`public`
- 首次版本：`5.0.0`

```gdscript
func register_model_instance(instance: Object) -> bool:
```

便捷注册 Model 实例，自动从实例获取脚本类作为注册键。

参数：

| 名称 | 说明 |
|---|---|
| `instance` | 模型实例，必须附加有 GDScript 脚本。 |

返回：注册成功时返回 true。

<a id="member-gfarchitecture-methods-register_utility_instance"></a>

### `register_utility_instance`

- API：`public`
- 首次版本：`5.0.0`

```gdscript
func register_utility_instance(instance: Object) -> bool:
```

便捷注册 Utility 实例，自动从实例获取脚本类作为注册键。

参数：

| 名称 | 说明 |
|---|---|
| `instance` | 工具实例，必须附加有 GDScript 脚本。 |

返回：注册成功时返回 true。

<a id="member-gfarchitecture-methods-register_system_instance_as"></a>

### `register_system_instance_as`

- API：`public`
- 首次版本：`5.0.0`

```gdscript
func register_system_instance_as(instance: Object, alias_cls: Script) -> bool:
```

便捷注册 System，并同时以 alias_cls 作为额外查询键。

参数：

| 名称 | 说明 |
|---|---|
| `instance` | System 实例。 |
| `alias_cls` | 额外查询脚本类。 |

返回：注册成功并写入 alias 时返回 true。

<a id="member-gfarchitecture-methods-register_model_instance_as"></a>

### `register_model_instance_as`

- API：`public`
- 首次版本：`5.0.0`

```gdscript
func register_model_instance_as(instance: Object, alias_cls: Script) -> bool:
```

便捷注册 Model，并同时以 alias_cls 作为额外查询键。

参数：

| 名称 | 说明 |
|---|---|
| `instance` | Model 实例。 |
| `alias_cls` | 额外查询脚本类。 |

返回：注册成功并写入 alias 时返回 true。

<a id="member-gfarchitecture-methods-register_utility_instance_as"></a>

### `register_utility_instance_as`

- API：`public`
- 首次版本：`5.0.0`

```gdscript
func register_utility_instance_as(instance: Object, alias_cls: Script) -> bool:
```

便捷注册 Utility，并同时以 alias_cls 作为额外查询键。

参数：

| 名称 | 说明 |
|---|---|
| `instance` | Utility 实例。 |
| `alias_cls` | 额外查询脚本类。 |

返回：注册成功并写入 alias 时返回 true。

<a id="member-gfarchitecture-methods-unregister_system"></a>

### `unregister_system`

- API：`public`
- 首次版本：`11.0.0`

```gdscript
func unregister_system(script_cls: Script) -> bool:
```

注销 System 实例。

参数：

| 名称 | 说明 |
|---|---|
| `script_cls` | 系统的脚本类。 |

返回：模块完成 quiesce 并从活动拓扑移除时返回 true。

<a id="member-gfarchitecture-methods-unregister_model"></a>

### `unregister_model`

- API：`public`
- 首次版本：`11.0.0`

```gdscript
func unregister_model(script_cls: Script) -> bool:
```

注销 Model 实例。

参数：

| 名称 | 说明 |
|---|---|
| `script_cls` | 模型的脚本类。 |

返回：模块完成 quiesce 并从活动拓扑移除时返回 true。

<a id="member-gfarchitecture-methods-unregister_utility"></a>

### `unregister_utility`

- API：`public`
- 首次版本：`11.0.0`

```gdscript
func unregister_utility(script_cls: Script) -> bool:
```

注销 Utility 实例。

参数：

| 名称 | 说明 |
|---|---|
| `script_cls` | 工具的脚本类。 |

返回：模块完成 quiesce 并从活动拓扑移除时返回 true。

<a id="member-gfarchitecture-methods-resolve_module_access"></a>

### `resolve_module_access`

- API：`public`
- 首次版本：`11.0.0`

```gdscript
func resolve_module_access( module_kind: ModuleKind, script_cls: Script, lookup_scope: ModuleLookupScope = ModuleLookupScope.INHERITED, required: bool = true, require_ready: bool = false ) -> Object:
```

按冻结的作用域、必需性和 ready 策略解析已注册模块。 该入口供生成访问器与其他声明式依赖边界复用；required 只控制严格依赖缺失诊断， 不改变 strict_dependency_lookup 对父级回退的限制。

参数：

| 名称 | 说明 |
|---|---|
| `module_kind` | 要解析的 Model、System 或 Utility 类型。 |
| `script_cls` | 模块脚本类。 |
| `lookup_scope` | 父级可见或仅当前架构的查询作用域。 |
| `required` | 为 true 时，严格查询模式下缺失模块会输出 required miss。 |
| `require_ready` | 为 true 时，仅返回已完成 ready 阶段的实例。 |

返回：符合全部冻结策略的模块实例；未命中时返回 null。

<a id="member-gfarchitecture-methods-get_system"></a>

### `get_system`

- API：`public`

```gdscript
func get_system(script_cls: Script, require_ready: bool = false) -> Object:
```

通过脚本类获取 System 实例。

参数：

| 名称 | 说明 |
|---|---|
| `script_cls` | 脚本类。 |
| `require_ready` | 为 true 时，仅返回已完成 ready 阶段的实例。 |

返回：系统实例，如果未找到则返回 null。

<a id="member-gfarchitecture-methods-get_model"></a>

### `get_model`

- API：`public`

```gdscript
func get_model(script_cls: Script, require_ready: bool = false) -> Object:
```

通过脚本类获取 Model 实例。

参数：

| 名称 | 说明 |
|---|---|
| `script_cls` | 脚本类。 |
| `require_ready` | 为 true 时，仅返回已完成 ready 阶段的实例。 |

返回：模型实例，如果未找到则返回 null。

<a id="member-gfarchitecture-methods-get_utility"></a>

### `get_utility`

- API：`public`

```gdscript
func get_utility(script_cls: Script, require_ready: bool = false) -> Object:
```

通过脚本类获取 Utility 实例。

参数：

| 名称 | 说明 |
|---|---|
| `script_cls` | 脚本类。 |
| `require_ready` | 为 true 时，仅返回已完成 ready 阶段的实例。 |

返回：工具实例，如果未找到则返回 null。

<a id="member-gfarchitecture-methods-find_system"></a>

### `find_system`

- API：`public`
- 首次版本：`11.0.0`

```gdscript
func find_system(script_cls: Script, require_ready: bool = false) -> Object:
```

可选查找 System 实例，未找到时不输出严格依赖缺失错误。 非严格模式沿用普通查询的父级回退与 alias 遮蔽规则；严格模式只检查当前架构。

参数：

| 名称 | 说明 |
|---|---|
| `script_cls` | 脚本类。 |
| `require_ready` | 为 true 时，仅返回已完成 ready 阶段的实例。 |

返回：系统实例；可选依赖不存在或尚未 ready 时返回 null。

<a id="member-gfarchitecture-methods-find_model"></a>

### `find_model`

- API：`public`
- 首次版本：`11.0.0`

```gdscript
func find_model(script_cls: Script, require_ready: bool = false) -> Object:
```

可选查找 Model 实例，未找到时不输出严格依赖缺失错误。 非严格模式沿用普通查询的父级回退与 alias 遮蔽规则；严格模式只检查当前架构。

参数：

| 名称 | 说明 |
|---|---|
| `script_cls` | 脚本类。 |
| `require_ready` | 为 true 时，仅返回已完成 ready 阶段的实例。 |

返回：模型实例；可选依赖不存在或尚未 ready 时返回 null。

<a id="member-gfarchitecture-methods-find_utility"></a>

### `find_utility`

- API：`public`
- 首次版本：`11.0.0`

```gdscript
func find_utility(script_cls: Script, require_ready: bool = false) -> Object:
```

可选查找 Utility 实例，未找到时不输出严格依赖缺失错误。 非严格模式沿用普通查询的父级回退与 alias 遮蔽规则；严格模式只检查当前架构。

参数：

| 名称 | 说明 |
|---|---|
| `script_cls` | 脚本类。 |
| `require_ready` | 为 true 时，仅返回已完成 ready 阶段的实例。 |

返回：工具实例；可选依赖不存在或尚未 ready 时返回 null。

<a id="member-gfarchitecture-methods-get_local_system"></a>

### `get_local_system`

- API：`public`

```gdscript
func get_local_system(script_cls: Script, require_ready: bool = false) -> Object:
```

仅从当前架构获取 System，不回退父级架构。

参数：

| 名称 | 说明 |
|---|---|
| `script_cls` | 脚本类。 |
| `require_ready` | 为 true 时，仅返回已完成 ready 阶段的实例。 |

返回：当前架构中的系统实例，如果未找到则返回 null。

<a id="member-gfarchitecture-methods-get_local_model"></a>

### `get_local_model`

- API：`public`

```gdscript
func get_local_model(script_cls: Script, require_ready: bool = false) -> Object:
```

仅从当前架构获取 Model，不回退父级架构。

参数：

| 名称 | 说明 |
|---|---|
| `script_cls` | 脚本类。 |
| `require_ready` | 为 true 时，仅返回已完成 ready 阶段的实例。 |

返回：当前架构中的模型实例，如果未找到则返回 null。

<a id="member-gfarchitecture-methods-get_local_utility"></a>

### `get_local_utility`

- API：`public`

```gdscript
func get_local_utility(script_cls: Script, require_ready: bool = false) -> Object:
```

仅从当前架构获取 Utility，不回退父级架构。

参数：

| 名称 | 说明 |
|---|---|
| `script_cls` | 脚本类。 |
| `require_ready` | 为 true 时，仅返回已完成 ready 阶段的实例。 |

返回：当前架构中的工具实例，如果未找到则返回 null。

<a id="member-gfarchitecture-methods-create_instance"></a>

### `create_instance`

- API：`public`
- 首次版本：`1.9.0`

```gdscript
func create_instance(script_cls: Script) -> Object:
```

通过已注册工厂创建短生命周期对象。 仅在架构已经提交 READY 且没有热拓扑事务时接纳；其它生命周期状态会在 调用 provider 前返回 null。

参数：

| 名称 | 说明 |
|---|---|
| `script_cls` | 要创建的脚本类型。 |

返回：新对象实例；运行时未开放、没有工厂或工厂返回非对象时返回 null。

<a id="member-gfarchitecture-methods-inject_object"></a>

### `inject_object`

- API：`public`

```gdscript
func inject_object(instance: Object) -> void:
```

向任意对象注入当前架构依赖。

参数：

| 名称 | 说明 |
|---|---|
| `instance` | 需要注入的对象。 |

<a id="member-gfarchitecture-methods-inject_node_tree"></a>

### `inject_node_tree`

- API：`public`

```gdscript
func inject_node_tree(node: Node) -> void:
```

递归向节点树中实现注入 Hook 的节点注入当前架构。

参数：

| 名称 | 说明 |
|---|---|
| `node` | 节点树根节点。 |

<a id="member-gfarchitecture-methods-get_all_models_state"></a>

### `get_all_models_state`

- API：`public`
- 首次版本：`3.0.0`

```gdscript
func get_all_models_state() -> Dictionary:
```

收集所有已注册 Model 的状态快照。 捕获前会验证每个 Model 都有唯一稳定存档键；任一目标无效时整个捕获失败， 且失败 Result 不包含 `snapshot`，持久化层不得提交失败结果。

返回：显式捕获 Result；成功时需取 `result.snapshot` 交给存储或恢复接口。

结构：

- `return`: Dictionary with ok: bool, optional snapshot: Dictionary keyed by stable model save key, and error: String. A failed result never contains snapshot.

<a id="member-gfarchitecture-methods-get_all_models_state_async"></a>

### `get_all_models_state_async`

- API：`public`
- 首次版本：`5.0.0`

```gdscript
func get_all_models_state_async(options: Dictionary = {}) -> Dictionary:
```

分帧收集所有已注册 Model 的状态快照。 等待期间若 Model 注册表身份或稳定键发生变化，捕获会显式失败且不返回 snapshot。 默认仅接收 get_snapshot_source() 提供的有界视图。普通 to_dict() 需显式设置 allow_blocking_model_capture 为 true。 单个 Model 的投影和身份查找可暂停。模型预算跨所有模型和重试累计，超限失败且不交付存档。

参数：

| 名称 | 说明 |
|---|---|
| `options` | max_models_per_frame 控制 Model 之间的让帧，单个 Model 内仍按步数和时间推进。 |

返回：显式捕获 Result；成功时需取 `result.snapshot` 交给存储或恢复接口。

结构：

- `options`: Optional model_steps_per_frame: positive int (32768), model_frame_usec: positive int (4000), max_model_work: positive int (33554432), allow_blocking_model_capture: bool, include_model_metrics: bool, max_models_per_frame: int.
- `return`: Dictionary with ok: bool, optional snapshot: Dictionary keyed by stable model save key, and error: String. A failed result never contains snapshot. Optional model_metrics includes steps and identity_comparisons. Model failure phases include model_source_required, source_changed and work_limit_exceeded.

<a id="member-gfarchitecture-methods-restore_all_models_state"></a>

### `restore_all_models_state`

- API：`public`
- 首次版本：`3.0.0`

```gdscript
func restore_all_models_state(data: Dictionary, options: Dictionary = {}) -> Dictionary:
```

从状态字典恢复所有已注册 Model 的数据。 `data` 必须是成功捕获 Result 的 `snapshot` 字段，而不是 Result 外壳。 恢复会先验证全部目标并保存基线，再应用并核对每个 Model；任一步失败会回滚 本事务已应用的全部 Model。快照键集合必须与当前直接注册的 Model 精确匹配； 未知键或缺少任一已注册 Model 都会在写入前被拒绝。 失败时 `phase` 标记 validate/apply/commit；`rolled_back` 表示失败前的已应用状态 是否全部通过基线核对，validate 零写入失败固定为 false。

参数：

| 名称 | 说明 |
|---|---|
| `data` | 由 get_all_models_state() 成功 Result 的 \`snapshot\` 字段。 |
| `options` | 无历史字段且数据改变时默认拒绝覆盖本级非空历史。显式 start_new_timeline=true 使本级双栈与 Model 一起切换。 |

返回：原子恢复 Result；任一步失败时回滚已应用 Model。

结构：

- `data`: Inner snapshot Dictionary keyed by stable model save key, storing serialized model data; do not pass the outer capture Result.
- `options`: Optional start_new_timeline: bool. A supplied command_history always uses its own restore protocol.
- `return`: Dictionary with ok: bool, phase: StringName, rolled_back: bool, and error: String.

<a id="member-gfarchitecture-methods-restore_all_models_state_async"></a>

### `restore_all_models_state_async`

- API：`public`
- 首次版本：`5.0.0`

```gdscript
func restore_all_models_state_async(data: Dictionary, options: Dictionary = {}) -> Dictionary:
```

分帧恢复所有已注册 Model 的数据。 与同步版本使用相同的 validate/apply/commit 事务；Model 会按 `max_models_per_frame` 分帧应用和核对，失败时回滚本事务已应用的全部 Model。 快照键集合必须与当前直接注册的 Model 精确匹配。 失败时 `phase` 标记 validate/apply/commit；`rolled_back` 表示失败前的已应用状态 是否全部通过基线核对，validate 零写入失败固定为 false。

参数：

| 名称 | 说明 |
|---|---|
| `data` | 由 get_all_models_state() 或 get_all_models_state_async() 成功 Result 的 \`snapshot\` 字段。 |
| `options` | max_models_per_frame 小于等于 0 时不主动让帧。无历史字段时可显式设置 start_new_timeline=true，随 Model 一起切换本级历史。 |

返回：原子恢复 Result；任一步失败时回滚已应用 Model。

结构：

- `data`: Inner snapshot Dictionary keyed by stable model save key, storing serialized model data; do not pass the outer capture Result.
- `options`: Optional max_models_per_frame: int, start_new_timeline: bool. A supplied command_history always uses its own restore protocol.
- `return`: Dictionary with ok: bool, phase: StringName, rolled_back: bool, and error: String.

<a id="member-gfarchitecture-methods-configure_model_snapshot_limits"></a>

### `configure_model_snapshot_limits`

- API：`public`
- 首次版本：`13.0.0`

```gdscript
func configure_model_snapshot_limits(limits: Dictionary) -> bool:
```

为本架构的每个 Model 的快照配置 JSON 容量。保存、恢复、读回和回滚使用同一预算。 省略的字段使用默认值，空字典重置全部配置。不会改变全局命令历史、单条命令或普通 JSON 转换的限制。

参数：

| 名称 | 说明 |
|---|---|
| `limits` | 正整数上限。默认深度 48、节点和集合项各 131072、输出 4194304 字节。 |

返回：配置有效且没有正在进行的快照事务时生效并返回 true，否则保留原配置。

结构：

- `limits`: Optional max_depth (1..48), max_nodes, max_collection_items and max_bytes. Unknown keys are rejected.

<a id="member-gfarchitecture-methods-configure_global_history_limits"></a>

### `configure_global_history_limits`

- API：`public`
- 首次版本：`13.0.0`

```gdscript
func configure_global_history_limits(limits: Dictionary) -> bool:
```

为本架构的全局命令历史配置 JSON 容量。保存、恢复、读回和回滚使用同一预算。 省略的字段使用默认值，空字典重置全部配置。不会改变 Model、单条命令或普通 JSON 转换的限制。

参数：

| 名称 | 说明 |
|---|---|
| `limits` | 正整数上限。默认深度 32、节点和集合项各 131072、输出 4194304 字节。 |

返回：配置有效且没有正在进行的快照事务时生效并返回 true，否则保留原配置。

结构：

- `limits`: Optional max_depth (1..48), max_nodes, max_collection_items and max_bytes. Unknown keys are rejected.

<a id="member-gfarchitecture-methods-get_global_snapshot"></a>

### `get_global_snapshot`

- API：`public`
- 首次版本：`3.0.0`

```gdscript
func get_global_snapshot() -> Dictionary:
```

获取整个框架的全局快照，包含所有 Model 状态以及可选命令历史记录。 捕获成功的 snapshot 固定包含 `format_version` 与 `models`，注册完整命令历史 服务时还包含 Dictionary 形式的 `command_history`。任一捕获步骤失败时 Result 不包含 snapshot，持久化层不得提交失败结果。 注册历史服务时，捕获前后要求同一服务空闲且版本一致。历史忙碌时返回 busy。

返回：显式捕获 Result；成功时需取 `result.snapshot` 交给存储或恢复接口。

结构：

- `return`: Dictionary with ok: bool, optional snapshot: Dictionary with format_version: int, models: Dictionary, and optional command_history: Dictionary, and error: String. A failed result never contains snapshot. An optional phase: StringName identifies busy, validate or source_changed failures.

<a id="member-gfarchitecture-methods-get_global_snapshot_async"></a>

### `get_global_snapshot_async`

- API：`public`
- 首次版本：`5.0.0`

```gdscript
func get_global_snapshot_async(options: Dictionary = {}) -> Dictionary:
```

分帧获取整个框架的全局快照。 默认仅接收 get_snapshot_source() 提供的有界视图。普通 to_dict() 需显式设置 allow_blocking_model_capture 为 true。 单个 Model 的投影和身份查找可暂停。模型预算跨所有模型和重试累计，超限失败且不交付存档。

参数：

| 名称 | 说明 |
|---|---|
| `options` | 默认按 max_models_per_frame 物化。显式提供正整数 history_steps_per_frame 时采用分帧捕获并复核版本，capture_retries 指定来源变化后的重试次数，默认零。历史忙时默认拒绝。history_wait 可显式指定最大等待帧数及可选取消视图。 |

返回：显式捕获 Result；成功时需取 `result.snapshot` 交给存储或恢复接口。

结构：

- `options`: Optional model_steps_per_frame: positive int (32768), model_frame_usec: positive int (4000), max_model_work: positive int (33554432), allow_blocking_model_capture: bool, include_model_metrics: bool, max_models_per_frame: int, history_steps_per_frame: positive int, capture_retries: nonnegative int, history_wait: Dictionary with max_frames: positive int and optional cancel_token: GFCancellationView.
- `return`: Dictionary with ok: bool, optional snapshot: Dictionary with format_version: int, models: Dictionary, and optional command_history: Dictionary, and error: String. A failed result never contains snapshot. An optional phase: StringName identifies busy, validate, source_changed, timeout or cancelled failures. Optional model_metrics includes steps and identity_comparisons. Model failure phases include model_source_required, source_changed and work_limit_exceeded.

<a id="member-gfarchitecture-methods-restore_global_snapshot"></a>

### `restore_global_snapshot`

- API：`public`
- 首次版本：`3.0.0`

```gdscript
func restore_global_snapshot( data: Dictionary, command_builder: Callable = Callable(), options: Dictionary = {} ) -> Dictionary:
```

从全局快照中恢复整个框架的状态，包含 Model 状态以及可选命令历史记录。 `data` 必须是成功捕获 Result 的 `snapshot` 字段。仅接受当前 `format_version`、Dictionary `models` 与可选 Dictionary `command_history`； `models` 键集合必须与当前直接注册的 Model 精确匹配；不兼容旧式无版本快照、 缺项/未知 Model 键或 Array 命令历史。 恢复会先验证全部输入并保存 Model/历史基线，再应用 Model，最后提交并核对历史。 validate 不写入；apply 或 commit 失败时会回滚全部已应用 Model 与命令历史。 恢复命令历史必须传入可实例化具体业务命令的 `command_builder`。 `rolled_back` 表示失败前的已应用状态是否全部通过基线核对； validate 零写入失败固定为 false。

参数：

| 名称 | 说明 |
|---|---|
| `data` | 由 get_global_snapshot() 成功 Result 的 \`snapshot\` 字段。 |
| `command_builder` | 【可选】如果需要恢复历史记录，必须传入用于反序列化具体 Command 实例的 Callable。 |
| `options` | 无历史字段且数据改变时默认拒绝覆盖本级非空历史。显式 start_new_timeline=true 使本级双栈与 Model 一起切换。 |

返回：原子恢复 Result；validate、apply 或 commit 失败时回滚全部 Model 与命令历史。

结构：

- `data`: Inner snapshot Dictionary with the current format_version, models, and optional command_history fields; do not pass the outer capture Result.
- `options`: Optional start_new_timeline: bool. A supplied command_history always uses its own restore protocol.
- `return`: Dictionary with ok: bool, phase: StringName, rolled_back: bool, and error: String.

<a id="member-gfarchitecture-methods-restore_global_snapshot_async"></a>

### `restore_global_snapshot_async`

- API：`public`
- 首次版本：`5.0.0`

```gdscript
func restore_global_snapshot_async( data: Dictionary, command_builder: Callable = Callable(), options: Dictionary = {} ) -> Dictionary:
```

分帧恢复整个框架的全局快照。 与同步版本使用相同的 validate/apply/commit 事务；Model 会分帧应用并逐项核对， 命令历史只在全部 Model 成功后提交。任一阶段失败都会回滚全部已应用状态。 `models` 键集合必须与当前直接注册的 Model 精确匹配。 `rolled_back` 表示失败前的已应用状态是否全部通过基线核对； validate 零写入失败固定为 false。

参数：

| 名称 | 说明 |
|---|---|
| `data` | 由 get_global_snapshot() 或 get_global_snapshot_async() 成功 Result 的 \`snapshot\` 字段。 |
| `command_builder` | 【可选】如果需要恢复历史记录，必须传入用于反序列化具体 Command 实例的 Callable。 |
| `options` | max_models_per_frame 小于等于 0 时不主动让帧。无历史字段时可显式设置 start_new_timeline=true，随 Model 一起切换本级历史。 |

返回：原子恢复 Result；validate、apply 或 commit 失败时回滚全部 Model 与命令历史。

结构：

- `data`: Inner snapshot Dictionary with the current format_version, models, and optional command_history fields; do not pass the outer capture Result.
- `options`: Optional max_models_per_frame: int, start_new_timeline: bool. A supplied command_history always uses its own restore protocol.
- `return`: Dictionary with ok: bool, phase: StringName, rolled_back: bool, and error: String.

<a id="member-gfarchitecture-methods-get_debug_lifecycle_state"></a>

### `get_debug_lifecycle_state`

- API：`public`

```gdscript
func get_debug_lifecycle_state() -> Dictionary:
```

获取架构模块生命周期诊断快照。

返回：包含 Model、System、Utility、Factory、Alias 与 Tick 缓存状态的字典。

结构：

- `return`: Dictionary containing lifecycle flags, registered module summaries, factory summaries, alias counts, and tick cache counts.

<a id="member-gfarchitecture-methods-get_binding_diagnostics"></a>

### `get_binding_diagnostics`

- API：`public`
- 首次版本：`7.0.0`

```gdscript
func get_binding_diagnostics(options: Dictionary = {}) -> Dictionary:
```

获取架构绑定图诊断。 该报告只读取当前注册表、别名、工厂和父级链摘要，不触发依赖解析或生命周期推进。

参数：

| 名称 | 说明 |
|---|---|
| `options` | 可选参数，支持 include_entries、include_parent_chain 与 max_parent_depth。 |

返回：绑定图诊断报告。

结构：

- `options`: Dictionary with optional bool keys include_entries/include_parent_chain and int key max_parent_depth.
- `return`: Dictionary containing ok, registry counts, registry entries, factory bindings, parent_chain, parent_chain_cycle_detected, parent_chain_truncated, lifecycle flags, and issues.

<a id="member-gfarchitecture-methods-get_dependency_diagnostics"></a>

### `get_dependency_diagnostics`

- API：`public`
- 首次版本：`7.0.0`

```gdscript
func get_dependency_diagnostics() -> Dictionary:
```

获取架构中已注册模块的声明式依赖诊断报告。 模块通过 get_required_models/systems/utilities/factories() 分别声明依赖。

返回：统一诊断报告字典。

结构：

- `return`: Dictionary dependency diagnostics report with modules, resolved_dependencies, missing_dependencies, parent-chain cycle issue records, issue counts, and next_action.

<a id="member-gfarchitecture-methods-_on_init"></a>

### `_on_init`

- API：`protected`

```gdscript
func _on_init() -> void:
```

内部初始化回调，子类可重写。

<a id="member-gfarchitecture-methods-_on_dispose"></a>

### `_on_dispose`

- API：`protected`

```gdscript
func _on_dispose() -> void:
```

内部销毁回调，子类可重写。
