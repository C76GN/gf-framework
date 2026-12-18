# GFModel

[API Reference](../index.md) / [Kernel](../kernel.md) / [类索引](index.md)

- 路径：`addons/gf/kernel/base/gf_model.gd`
- 模块：`Kernel`
- 继承：`Object`
- API：`public`
- 类别：协议与扩展点 (`protocol`)
- 首次版本：`3.17.0`

数据层抽象基类。 负责管理应用数据和业务状态。 子类可以实现 'init'、'async_init'、'ready'、'begin_activation'、 'begin_quiesce'、'dispose' 来管理其生命周期。 四阶段启动与关闭约定： - 'init'       阶段：只允许初始化自身内部变量，禁止跨模块获取依赖。 - 'async_init' 阶段：可使用 await，用于异步资源加载等操作。 - 'ready'      阶段：当前模块声明的依赖已按 DAG 完成 ready，可完成同步装配。 - 'begin_activation' 阶段：显式启动运行期能力，并返回一次性完成源。 - 'begin_quiesce' 阶段：停止接纳新工作并排空已接纳工作。 - 'dispose'    阶段：按激活顺序的严格逆序同步释放资源。

## 成员概览

| 类型 | 名称 | 签名 |
|---|---|---|
| 信号 | [`snapshot_restored`](#member-gfmodel-signals-snapshot_restored) | `signal snapshot_restored` |
| 属性 | [`lifecycle_priority`](#member-gfmodel-properties-lifecycle_priority) | `var lifecycle_priority: int = 0` |
| 方法 | [`get_required_models`](#member-gfmodel-methods-get_required_models) | `func get_required_models() -> Array[Script]:` |
| 方法 | [`get_required_systems`](#member-gfmodel-methods-get_required_systems) | `func get_required_systems() -> Array[Script]:` |
| 方法 | [`get_required_utilities`](#member-gfmodel-methods-get_required_utilities) | `func get_required_utilities() -> Array[Script]:` |
| 方法 | [`get_required_factories`](#member-gfmodel-methods-get_required_factories) | `func get_required_factories() -> Array[Script]:` |
| 方法 | [`init`](#member-gfmodel-methods-init) | `func init() -> void:` |
| 方法 | [`async_init`](#member-gfmodel-methods-async_init) | `func async_init(_scope: GFAsyncScope) -> void:` |
| 方法 | [`ready`](#member-gfmodel-methods-ready) | `func ready() -> void:` |
| 方法 | [`begin_activation`](#member-gfmodel-methods-begin_activation) | `func begin_activation(_scope: GFAsyncScope) -> GFAsyncCompletion:` |
| 方法 | [`begin_quiesce`](#member-gfmodel-methods-begin_quiesce) | `func begin_quiesce(_scope: GFAsyncScope) -> GFAsyncCompletion:` |
| 方法 | [`dispose`](#member-gfmodel-methods-dispose) | `func dispose() -> void:` |
| 方法 | [`release_dependencies`](#member-gfmodel-methods-release_dependencies) | `func release_dependencies() -> void:` |
| 方法 | [`get_save_key`](#member-gfmodel-methods-get_save_key) | `func get_save_key() -> StringName:` |
| 方法 | [`get_snapshot_source`](#member-gfmodel-methods-get_snapshot_source) | `func get_snapshot_source() -> Dictionary:` |
| 方法 | [`uses_snapshot_value_tree`](#member-gfmodel-methods-uses_snapshot_value_tree) | `func uses_snapshot_value_tree() -> bool:` |
| 方法 | [`to_dict`](#member-gfmodel-methods-to_dict) | `func to_dict() -> Dictionary:` |
| 方法 | [`from_dict`](#member-gfmodel-methods-from_dict) | `func from_dict(_data: Dictionary) -> void:` |
| 方法 | [`is_lifecycle_active`](#member-gfmodel-methods-is_lifecycle_active) | `func is_lifecycle_active() -> bool:` |
| 方法 | [`is_ready_in_architecture`](#member-gfmodel-methods-is_ready_in_architecture) | `func is_ready_in_architecture() -> bool:` |
| 方法 | [`get_utility`](#member-gfmodel-methods-get_utility) | `func get_utility(utility_type: Script, require_ready: bool = false) -> Object:` |
| 方法 | [`send_event`](#member-gfmodel-methods-send_event) | `func send_event(event_instance: Object) -> void:` |
| 方法 | [`send_simple_event`](#member-gfmodel-methods-send_simple_event) | `func send_simple_event(event_id: StringName, payload: Variant = null) -> void:` |
| 方法 | [`notify_after_restore`](#member-gfmodel-methods-notify_after_restore) | `func notify_after_restore(notification: Callable) -> void:` |

## 信号

<a id="member-gfmodel-signals-snapshot_restored"></a>

### `snapshot_restored`

- API：`public`
- 首次版本：`13.0.0`

```gdscript
signal snapshot_restored
```

该 Model 参与的架构恢复已整体提交。此时其他 Model 和命令历史均处于新时间线。

## 属性

<a id="member-gfmodel-properties-lifecycle_priority"></a>

### `lifecycle_priority`

- API：`public`
- 首次版本：`1.31.0`

```gdscript
var lifecycle_priority: int = 0
```

生命周期优先级。声明依赖 DAG 始终优先；仅在同一 ready frontier 内，数值越大 越早执行 init/async_init/ready/activation，关闭时越晚 quiesce 与释放。 默认 0 表示同一 frontier 内按稳定注册顺序执行。

## 方法

<a id="member-gfmodel-methods-get_required_models"></a>

### `get_required_models`

- API：`public`
- 首次版本：`11.0.0`

```gdscript
func get_required_models() -> Array[Script]:
```

返回此模型声明依赖的 Model 类型。 返回值必须保持纯函数语义，并在同一模块拓扑事务内保持稳定。

返回：此模型激活前必须可解析的 Model 脚本。

<a id="member-gfmodel-methods-get_required_systems"></a>

### `get_required_systems`

- API：`public`
- 首次版本：`11.0.0`

```gdscript
func get_required_systems() -> Array[Script]:
```

返回此模型声明依赖的 System 类型。 返回值必须保持纯函数语义，并在同一模块拓扑事务内保持稳定。

返回：此模型激活前必须可解析的 System 脚本。

<a id="member-gfmodel-methods-get_required_utilities"></a>

### `get_required_utilities`

- API：`public`
- 首次版本：`11.0.0`

```gdscript
func get_required_utilities() -> Array[Script]:
```

返回此模型声明依赖的 Utility 类型。 返回值必须保持纯函数语义，并在同一模块拓扑事务内保持稳定。

返回：此模型激活前必须可解析的 Utility 脚本。

<a id="member-gfmodel-methods-get_required_factories"></a>

### `get_required_factories`

- API：`public`
- 首次版本：`11.0.0`

```gdscript
func get_required_factories() -> Array[Script]:
```

返回此模型声明依赖的 Factory 绑定类型。 Factory 依赖只校验绑定可用性，不参与模块生命周期 DAG。

返回：此模型激活前必须可解析的 Factory 脚本。

<a id="member-gfmodel-methods-init"></a>

### `init`

- API：`public`

```gdscript
func init() -> void:
```

第一阶段初始化。子类可以重写此方法。 约束：只允许初始化自身内部变量，不得跨模块获取依赖。

<a id="member-gfmodel-methods-async_init"></a>

### `async_init`

- API：`public`
- 首次版本：`3.17.0`

```gdscript
func async_init(_scope: GFAsyncScope) -> void:
```

异步初始化阶段。子类可以重写此方法并在其中使用 await。 Godot 4 支持在 void 函数内部使用 await，框架的 Gf.init() 会串行且安全地 await 每个模块的 async_init()。 约束：在 init() 之后、ready() 之前执行；首个 await 前仍运行在主线程， 不应放入长同步工作。需要耗时处理时应在 await 或外部回调之间检查 scope。

参数：

| 名称 | 说明 |
|---|---|
| `_scope` | 当前模块异步初始化的取消作用域。 |

<a id="member-gfmodel-methods-ready"></a>

### `ready`

- API：`public`
- 首次版本：`11.0.0`

```gdscript
func ready() -> void:
```

第三阶段初始化。子类可以重写此方法。 约束：当前模块声明的依赖已按 DAG 完成 ready，可安全获取并缓存这些依赖； 未声明依赖没有可用性保证。

<a id="member-gfmodel-methods-begin_activation"></a>

### `begin_activation`

- API：`public`
- 首次版本：`11.0.0`

```gdscript
func begin_activation(_scope: GFAsyncScope) -> GFAsyncCompletion:
```

开始激活模型的运行期能力。 重写实现应立即返回非空完成源，并在激活成功、失败或取消时只提交一次终态。 基类返回已经成功的完成源。

参数：

| 名称 | 说明 |
|---|---|
| `_scope` | 当前模型激活阶段的取消作用域。 |

返回：当前激活阶段的一次性完成源。

<a id="member-gfmodel-methods-begin_quiesce"></a>

### `begin_quiesce`

- API：`public`
- 首次版本：`11.0.0`

```gdscript
func begin_quiesce(_scope: GFAsyncScope) -> GFAsyncCompletion:
```

开始静默模型并排空已经接纳的工作。 重写实现不得在该阶段接纳新工作，也不得提前释放仍被已接纳工作使用的状态。 基类返回已经成功的完成源。

参数：

| 名称 | 说明 |
|---|---|
| `_scope` | 当前模型静默阶段的取消作用域。 |

返回：当前静默阶段的一次性完成源。

<a id="member-gfmodel-methods-dispose"></a>

### `dispose`

- API：`public`

```gdscript
func dispose() -> void:
```

销毁模型。子类可以重写此方法。

<a id="member-gfmodel-methods-release_dependencies"></a>

### `release_dependencies`

- API：`public`
- 首次版本：`4.4.0`

```gdscript
func release_dependencies() -> void:
```

释放架构注入作用域和模块缓存的外部依赖引用。 架构会在 dispose() 之后调用该方法；子类重写时应先释放自身缓存的 Model/System/Utility 引用，再调用 super.release_dependencies()。

<a id="member-gfmodel-methods-get_save_key"></a>

### `get_save_key`

- API：`public`
- 首次版本：`3.17.0`

```gdscript
func get_save_key() -> StringName:
```

获取架构级存档使用的稳定键。 默认返回空字符串，表示由 GFArchitecture 使用 class_name。

返回：稳定存档键；为空时使用框架默认规则。

<a id="member-gfmodel-methods-get_snapshot_source"></a>

### `get_snapshot_source`

- API：`public`
- 首次版本：`13.0.0`

```gdscript
func get_snapshot_source() -> Dictionary:
```

为有帧预算的捕获取得常数成本的只读视图。默认不支持，不调用 to_dict()。 每个具体脚本须显式覆写此方法。仅增加行为的子类可以转调父类。 项目须保证视图与 to_dict() 的持久化字段一致。不可变视图在整个捕获期间保持不变。 可变视图的单调版本必须覆盖全部相关写入，包括嵌套原地修改和改后改回。此回调不得复制整棵树。

返回：空字典表示不支持，其他情况返回视图及其一致性凭证。

结构：

- `return`: Empty or {view: Dictionary, revision: nonnegative int} or {view: Dictionary, immutable: true}.

<a id="member-gfmodel-methods-uses_snapshot_value_tree"></a>

### `uses_snapshot_value_tree`

- API：`public`
- 首次版本：`13.0.0`

```gdscript
func uses_snapshot_value_tree() -> bool:
```

显式选择值树投影。默认保留单个模型内的容器共享关系。捕获和恢复期间不得改变策略。

返回：仅当持久化和恢复均无需容器共享时返回 true。

<a id="member-gfmodel-methods-to_dict"></a>

### `to_dict`

- API：`public`
- 首次版本：`3.17.0`

```gdscript
func to_dict() -> Dictionary:
```

将此模型的状态序列化为字典，用于存档、状态快照等。 子类应重写此方法以包含所有需要持久化的字段。

返回：包含模型状态数据的字典。

结构：

- `return`: {"type": "Dictionary", "additional_properties": true}

<a id="member-gfmodel-methods-from_dict"></a>

### `from_dict`

- API：`public`
- 首次版本：`3.17.0`

```gdscript
func from_dict(_data: Dictionary) -> void:
```

从字典反序列化并恢复此模型的状态。 子类应重写此方法以恢复所有相关字段。

参数：

| 名称 | 说明 |
|---|---|
| `_data` | 包含状态数据的字典（通常来自 to_dict() 的结果）。 |

结构：

- `_data`: {"type": "Dictionary", "additional_properties": true}

<a id="member-gfmodel-methods-is_lifecycle_active"></a>

### `is_lifecycle_active`

- API：`public`
- 首次版本：`3.0.0`

```gdscript
func is_lifecycle_active() -> bool:
```

检查所属架构生命周期是否仍可安全继续异步写回。 async_init() 或其他 await 之后提交已接纳工作的结果前建议检查该值。 QUIESCING 期间该值仍可为 true；它不代表允许接纳新工作，新请求还必须通过 GFArchitecture.is_accepting_runtime_work() 检查。

返回：所属架构仍处于活动生命周期时返回 true。

<a id="member-gfmodel-methods-is_ready_in_architecture"></a>

### `is_ready_in_architecture`

- API：`public`

```gdscript
func is_ready_in_architecture() -> bool:
```

检查当前模块是否已经完成 ready 阶段。

返回：当前模块完成 ready 阶段时返回 true。

<a id="member-gfmodel-methods-get_utility"></a>

### `get_utility`

- API：`public`

```gdscript
func get_utility(utility_type: Script, require_ready: bool = false) -> Object:
```

通过类型获取 Utility 实例。

参数：

| 名称 | 说明 |
|---|---|
| `utility_type` | 工具的脚本类型。 |
| `require_ready` | 为 true 时，仅返回已完成 ready 阶段的实例。 |

返回：工具实例。

<a id="member-gfmodel-methods-send_event"></a>

### `send_event`

- API：`public`

```gdscript
func send_event(event_instance: Object) -> void:
```

向架构发送事件。

参数：

| 名称 | 说明 |
|---|---|
| `event_instance` | 要分发的事件实例。 |

<a id="member-gfmodel-methods-send_simple_event"></a>

### `send_simple_event`

- API：`public`
- 首次版本：`3.17.0`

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

- `payload`: {"type": "Variant", "description": "事件附加数据；由事件消费者约定结构。"}

<a id="member-gfmodel-methods-notify_after_restore"></a>

### `notify_after_restore`

- API：`public`
- 首次版本：`13.0.0`

```gdscript
func notify_after_restore(notification: Callable) -> void:
```

发布依赖模型状态的通知。日常修改立即执行，读档期间按调用顺序延至整组提交后执行。回滚时丢弃。

参数：

| 名称 | 说明 |
|---|---|
| `notification` | 不需要参数的变更回调，可以用 bind 绑定信号参数。 |
