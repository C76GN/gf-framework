# GFCommandHistoryUtility

[API Reference](../index.md) / [Standard](../standard.md) / [类索引](index.md)

- 路径：`addons/gf/standard/utilities/history/gf_command_history_utility.gd`
- 模块：`Standard`
- 继承：`GFUtility`
- API：`public`
- 类别：运行时服务 (`runtime_service`)
- 首次版本：`3.17.0`

可撤销命令历史管理器。 负责维护 `GFUndoableCommand` 的撤销栈与重做栈， 并提供同步/异步重放与历史序列化能力。

## 成员概览

| 类型 | 名称 | 签名 |
|---|---|---|
| 信号 | [`history_changed`](#member-gfcommandhistoryutility-signals-history_changed) | `signal history_changed(snapshot: Dictionary)` |
| 属性 | [`max_history_size`](#member-gfcommandhistoryutility-properties-max_history_size) | `var max_history_size: int:` |
| 属性 | [`undo_count`](#member-gfcommandhistoryutility-properties-undo_count) | `var undo_count: int:` |
| 属性 | [`redo_count`](#member-gfcommandhistoryutility-properties-redo_count) | `var redo_count: int:` |
| 属性 | [`async_stall_warning_seconds`](#member-gfcommandhistoryutility-properties-async_stall_warning_seconds) | `var async_stall_warning_seconds: float = 30.0:` |
| 属性 | [`is_processing_async`](#member-gfcommandhistoryutility-properties-is_processing_async) | `var is_processing_async: bool:` |
| 属性 | [`is_processing_operation`](#member-gfcommandhistoryutility-properties-is_processing_operation) | `var is_processing_operation: bool:` |
| 方法 | [`init`](#member-gfcommandhistoryutility-methods-init) | `func init() -> void:` |
| 方法 | [`dispose`](#member-gfcommandhistoryutility-methods-dispose) | `func dispose() -> void:` |
| 方法 | [`bind_state_owner`](#member-gfcommandhistoryutility-methods-bind_state_owner) | `func bind_state_owner(architecture: GFArchitecture) -> bool:` |
| 方法 | [`record`](#member-gfcommandhistoryutility-methods-record) | `func record(cmd: GFUndoableCommand) -> void:` |
| 方法 | [`execute_command`](#member-gfcommandhistoryutility-methods-execute_command) | `func execute_command(cmd: GFUndoableCommand) -> Variant:` |
| 方法 | [`undo_last`](#member-gfcommandhistoryutility-methods-undo_last) | `func undo_last() -> bool:` |
| 方法 | [`undo_last_async`](#member-gfcommandhistoryutility-methods-undo_last_async) | `func undo_last_async() -> bool:` |
| 方法 | [`redo`](#member-gfcommandhistoryutility-methods-redo) | `func redo() -> bool:` |
| 方法 | [`redo_async`](#member-gfcommandhistoryutility-methods-redo_async) | `func redo_async() -> bool:` |
| 方法 | [`clear`](#member-gfcommandhistoryutility-methods-clear) | `func clear() -> void:` |
| 方法 | [`get_history_state`](#member-gfcommandhistoryutility-methods-get_history_state) | `func get_history_state() -> Dictionary:` |
| 方法 | [`can_undo`](#member-gfcommandhistoryutility-methods-can_undo) | `func can_undo() -> bool:` |
| 方法 | [`can_redo`](#member-gfcommandhistoryutility-methods-can_redo) | `func can_redo() -> bool:` |
| 方法 | [`get_undo_history`](#member-gfcommandhistoryutility-methods-get_undo_history) | `func get_undo_history() -> Array[GFUndoableCommand]:` |
| 方法 | [`get_redo_history`](#member-gfcommandhistoryutility-methods-get_redo_history) | `func get_redo_history() -> Array[GFUndoableCommand]:` |
| 方法 | [`serialize_history`](#member-gfcommandhistoryutility-methods-serialize_history) | `func serialize_history(budget: GFExecutionBudget) -> Dictionary:` |
| 方法 | [`serialize_full_history`](#member-gfcommandhistoryutility-methods-serialize_full_history) | `func serialize_full_history(budget: GFExecutionBudget) -> Dictionary:` |
| 方法 | [`deserialize_history`](#member-gfcommandhistoryutility-methods-deserialize_history) | `func deserialize_history( data_array: Array, command_builder: Callable, budget: GFExecutionBudget ) -> Dictionary:` |
| 方法 | [`deserialize_full_history`](#member-gfcommandhistoryutility-methods-deserialize_full_history) | `func deserialize_full_history( data: Dictionary, command_builder: Callable, budget: GFExecutionBudget ) -> Dictionary:` |
| 方法 | [`begin_serialize_history`](#member-gfcommandhistoryutility-methods-begin_serialize_history) | `func begin_serialize_history(full: bool = false, total_budget: GFExecutionBudget = null) -> GFUndoSnapshotOperation:` |
| 方法 | [`begin_deserialize_history`](#member-gfcommandhistoryutility-methods-begin_deserialize_history) | `func begin_deserialize_history( source: GFUndoSnapshotSource, command_builder: Callable, full: bool = false, total_budget: GFExecutionBudget = null ) -> GFUndoSnapshotOperation:` |
| 方法 | [`bind_history_buttons`](#member-gfcommandhistoryutility-methods-bind_history_buttons) | `func bind_history_buttons(undo_button: BaseButton, redo_button: BaseButton) -> GFLifetimeSubscription:` |

## 信号

<a id="member-gfcommandhistoryutility-signals-history_changed"></a>

### `history_changed`

- API：`public`
- 首次版本：`12.0.0`

```gdscript
signal history_changed(snapshot: Dictionary)
```

历史内容、容量或操作状态变化时同步发布只读快照。架构恢复只同步最终历史，期间忙碌状态请读取 is_processing_operation。 监听器只能观察；历史修改请求会被拒绝，init/dispose 仍可使当前生命周期失效。

参数：

| 名称 | 说明 |
|---|---|
| `snapshot` | 与 get_history_state() 相同的只读状态，revision 按发布顺序递增。 |

结构：

- `snapshot`: Dictionary with revision, undo_count, redo_count, max_history_size, can_undo, can_redo, is_processing_operation, and is_processing_async scalar values; no command references.

## 属性

<a id="member-gfcommandhistoryutility-properties-max_history_size"></a>

### `max_history_size`

- API：`public`
- 首次版本：`3.17.0`

```gdscript
var max_history_size: int:
```

命令历史栈的最大容量；为 0 时表示不限制。该上限分别约束撤销栈和重做栈。

<a id="member-gfcommandhistoryutility-properties-undo_count"></a>

### `undo_count`

- API：`public`

```gdscript
var undo_count: int:
```

当前撤销栈深度。

<a id="member-gfcommandhistoryutility-properties-redo_count"></a>

### `redo_count`

- API：`public`

```gdscript
var redo_count: int:
```

当前重做栈深度。

<a id="member-gfcommandhistoryutility-properties-async_stall_warning_seconds"></a>

### `async_stall_warning_seconds`

- API：`public`
- 首次版本：`8.0.0`

```gdscript
var async_stall_warning_seconds: float = 30.0:
```

异步命令等待告警阈值（秒）。超过阈值只告警并继续持有历史锁，直到命令进入真实终态。

<a id="member-gfcommandhistoryutility-properties-is_processing_async"></a>

### `is_processing_async`

- API：`public`
- 首次版本：`3.17.0`

```gdscript
var is_processing_async: bool:
```

当前是否正在处理一条异步命令的等待、终态判断或历史栈提交。

<a id="member-gfcommandhistoryutility-properties-is_processing_operation"></a>

### `is_processing_operation`

- API：`public`
- 首次版本：`12.0.0`

```gdscript
var is_processing_operation: bool:
```

当前是否占用历史写入权。架构恢复自预检至完成均为 true，跨帧期间可据此禁用按钮。

## 方法

<a id="member-gfcommandhistoryutility-methods-init"></a>

### `init`

- API：`public`

```gdscript
func init() -> void:
```

初始化命令历史并清空撤销、重做栈。

<a id="member-gfcommandhistoryutility-methods-dispose"></a>

### `dispose`

- API：`public`

```gdscript
func dispose() -> void:
```

释放命令历史并取消等待中的异步历史操作。

<a id="member-gfcommandhistoryutility-methods-bind_state_owner"></a>

### `bind_state_owner`

- API：`public`
- 首次版本：`13.0.0`

```gdscript
func bind_state_owner(architecture: GFArchitecture) -> bool:
```

将独立历史关联到其实际写入的 Model 所属架构。注册为本级工具时自动建立关系。

参数：

| 名称 | 说明 |
|---|---|
| `architecture` | 该历史操作的状态所属架构。应在记录或执行命令前指定。 |

返回：历史已有条目、正在执行或架构正在恢复时返回 false。

<a id="member-gfcommandhistoryutility-methods-record"></a>

### `record`

- API：`public`
- 首次版本：`13.0.0`

```gdscript
func record(cmd: GFUndoableCommand) -> void:
```

记录一条已经执行完成的命令。仍在任一历史双栈中的命令不能再次记录。 拒绝时保留双栈，业务层自行处理调用前已经发生的写入。

参数：

| 名称 | 说明 |
|---|---|
| `cmd` | 已执行的命令实例。 |

<a id="member-gfcommandhistoryutility-methods-execute_command"></a>

### `execute_command`

- API：`public`
- 首次版本：`1.6.2`

```gdscript
func execute_command(cmd: GFUndoableCommand) -> Variant:
```

执行命令，按 should_record() 的判断记录到撤销栈。异步完成参数与重做采用相同的规范化规则。 同一实例只允许一个活动条目。已被预留或仍在任一历史栈中时，执行前返回 null。

参数：

| 名称 | 说明 |
|---|---|
| `cmd` | 要执行的命令实例。 |

返回：`execute()` 的原始返回值；异步命令可由调用方自行 `await`。

结构：

- `return`: Variant returned by GFUndoableCommand.execute(), including null or Signal.

<a id="member-gfcommandhistoryutility-methods-undo_last"></a>

### `undo_last`

- API：`public`
- 首次版本：`3.17.0`

```gdscript
func undo_last() -> bool:
```

撤销最后一条命令，并仅在结果 hook 成功时提交历史栈移动。 `is_undo_successful()` 返回 `false` 时，命令保留在撤销栈原位置，重做栈不变。

返回：成功提交撤销历史时返回 `true`，否则返回 `false`。

<a id="member-gfcommandhistoryutility-methods-undo_last_async"></a>

### `undo_last_async`

- API：`public`
- 首次版本：`3.17.0`

```gdscript
func undo_last_async() -> bool:
```

异步撤销最后一条命令，并仅在结果 hook 成功时提交历史栈移动。 Signal 完成参数会规范化后传入 `is_undo_successful()`：无参数为 null，一个参数为该值， 两个至 16 个参数为保持发射顺序的 Array；超过 16 个时告警并只保留前 16 个。 结果 hook 返回 `false` 时，命令保留在撤销栈原位置，重做栈不变。

返回：成功提交撤销历史时返回 `true`，否则返回 `false`。

<a id="member-gfcommandhistoryutility-methods-redo"></a>

### `redo`

- API：`public`
- 首次版本：`3.17.0`

```gdscript
func redo() -> bool:
```

重做最近被撤销的命令，并仅在结果 hook 成功时提交历史栈移动。 `is_redo_successful()` 返回 `false` 时，命令保留在重做栈原位置，撤销栈不变。

返回：成功提交重做历史时返回 `true`，否则返回 `false`。

<a id="member-gfcommandhistoryutility-methods-redo_async"></a>

### `redo_async`

- API：`public`
- 首次版本：`3.17.0`

```gdscript
func redo_async() -> bool:
```

异步重做最近被撤销的命令，并仅在结果 hook 成功时提交历史栈移动。 Signal 完成参数会规范化后传入 `is_redo_successful()`：无参数为 null，一个参数为该值， 两个至 16 个参数为保持发射顺序的 Array；超过 16 个时告警并只保留前 16 个。 结果 hook 返回 `false` 时，命令保留在重做栈原位置，撤销栈不变。

返回：成功提交重做历史时返回 `true`，否则返回 `false`。

<a id="member-gfcommandhistoryutility-methods-clear"></a>

### `clear`

- API：`public`

```gdscript
func clear() -> void:
```

清空所有历史记录。

<a id="member-gfcommandhistoryutility-methods-get_history_state"></a>

### `get_history_state`

- API：`public`
- 首次版本：`12.0.0`

```gdscript
func get_history_state() -> Dictionary:
```

返回独立的有界历史状态快照，仅包含标量，不遍历历史或公开命令实例。 完成通知表示操作锁已经释放；操作失败也会发布从 busy 回到可用状态的变化。

返回：当前计数、容量、操作状态和通知版本。

结构：

- `return`: Dictionary with revision, undo_count, redo_count, max_history_size, can_undo, can_redo, is_processing_operation, and is_processing_async scalar values.

<a id="member-gfcommandhistoryutility-methods-can_undo"></a>

### `can_undo`

- API：`public`

```gdscript
func can_undo() -> bool:
```

检查当前是否允许撤销。

返回：空闲且栈顶有可用的撤销方案时返回 `true`。当前执行已绑定的快照可在额外捕获失败后继续用于撤销。

<a id="member-gfcommandhistoryutility-methods-can_redo"></a>

### `can_redo`

- API：`public`

```gdscript
func can_redo() -> bool:
```

检查当前是否允许重做。

返回：空闲且栈顶已为下一次执行准备好撤销方案时返回 `true`。

<a id="member-gfcommandhistoryutility-methods-get_undo_history"></a>

### `get_undo_history`

- API：`public`

```gdscript
func get_undo_history() -> Array[GFUndoableCommand]:
```

获取撤销栈副本。

返回：撤销历史的浅拷贝。

<a id="member-gfcommandhistoryutility-methods-get_redo_history"></a>

### `get_redo_history`

- API：`public`

```gdscript
func get_redo_history() -> Array[GFUndoableCommand]:
```

获取重做栈副本。

返回：重做历史的浅拷贝。

<a id="member-gfcommandhistoryutility-methods-serialize_history"></a>

### `serialize_history`

- API：`public`

```gdscript
func serialize_history(budget: GFExecutionBudget) -> Dictionary:
```

同步保存撤销栈。只有成功时才提供 data，合法空栈也会成功。

参数：

| 名称 | 说明 |
|---|---|
| `budget` | 必须显式提供整次操作的步数或时间限制，或传 null 允许同步阻塞至结束。 |

返回：保存结果。失败时包含错误类型、栈名、条目下标与路径。

结构：

- `return`: Dictionary with ok, error_kind, stack, index and error_path. Success includes data, a Array of serialized command dictionaries.

<a id="member-gfcommandhistoryutility-methods-serialize_full_history"></a>

### `serialize_full_history`

- API：`public`

```gdscript
func serialize_full_history(budget: GFExecutionBudget) -> Dictionary:
```

同步保存撤销栈和重做栈。只有成功时才提供 data，合法空栈也会成功。

参数：

| 名称 | 说明 |
|---|---|
| `budget` | 必须显式提供整次操作的步数或时间限制，或传 null 允许同步阻塞至结束。 |

返回：保存结果。失败时包含错误类型、栈名、条目下标与路径。

结构：

- `return`: Dictionary with ok, error_kind, stack, index and error_path. Success includes data, a Dictionary with undo and redo arrays of serialized commands.

<a id="member-gfcommandhistoryutility-methods-deserialize_history"></a>

### `deserialize_history`

- API：`public`
- 首次版本：`1.1.0`

```gdscript
func deserialize_history( data_array: Array, command_builder: Callable, budget: GFExecutionBudget ) -> Dictionary:
```

同步恢复撤销栈。失败时保留原双栈。

参数：

| 名称 | 说明 |
|---|---|
| `data_array` | 成功保存结果中的 data。 |
| `command_builder` | 从独立条目副本构建命令的同步函数。 |
| `budget` | 必须显式提供整次操作的步数或时间限制，或传 null 允许同步阻塞至结束。 |

返回：独立恢复允许按容量裁剪，成功时报告裁剪数。失败时包含错误类型、栈名、条目下标与路径。

结构：

- `data_array`: Array of serialized command dictionaries.
- `return`: Dictionary with ok, error_kind, stack, index and error_path. Success includes trimmed_count, trimmed_undo and trimmed_redo.

<a id="member-gfcommandhistoryutility-methods-deserialize_full_history"></a>

### `deserialize_full_history`

- API：`public`
- 首次版本：`1.6.3`

```gdscript
func deserialize_full_history( data: Dictionary, command_builder: Callable, budget: GFExecutionBudget ) -> Dictionary:
```

同步恢复撤销栈和重做栈。失败时保留原双栈。

参数：

| 名称 | 说明 |
|---|---|
| `data` | 成功保存结果中的 data。 |
| `command_builder` | 从独立条目副本构建命令的同步函数。 |
| `budget` | 必须显式提供整次操作的步数或时间限制，或传 null 允许同步阻塞至结束。 |

返回：独立恢复允许按容量裁剪，成功时报告裁剪数。失败时包含错误类型、栈名、条目下标与路径。

结构：

- `data`: Dictionary with undo and redo arrays of serialized commands.
- `return`: Dictionary with ok, error_kind, stack, index and error_path. Success includes trimmed_count, trimmed_undo and trimmed_redo.

<a id="member-gfcommandhistoryutility-methods-begin_serialize_history"></a>

### `begin_serialize_history`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func begin_serialize_history(full: bool = false, total_budget: GFExecutionBudget = null) -> GFUndoSnapshotOperation:
```

分步保存当前已提交的历史。历史版本或生命周期变化会使本次保存失效。

参数：

| 名称 | 说明 |
|---|---|
| `full` | 同时保存重做栈。 |
| `total_budget` | 可选整次限制，与每次 step 的额度分开。 |

返回：调用方驱动的操作。成功后从 get_result().data 获取保存数据。

<a id="member-gfcommandhistoryutility-methods-begin_deserialize_history"></a>

### `begin_deserialize_history`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func begin_deserialize_history( source: GFUndoSnapshotSource, command_builder: Callable, full: bool = false, total_budget: GFExecutionBudget = null ) -> GFUndoSnapshotOperation:
```

分步恢复历史，直至提交、取消或失败期间独占历史写入权。收回来源时放弃恢复。

参数：

| 名称 | 说明 |
|---|---|
| `source` | 独占的已保存 data，含嵌套引用。 |
| `command_builder` | 从独立条目副本构建命令的同步函数。 |
| `full` | 输入包含撤销与重做两栈。单栈成功时清空重做栈。 |
| `total_budget` | 可选整次限制。 |

返回：由调用方推进或取消的恢复操作。

<a id="member-gfcommandhistoryutility-methods-bind_history_buttons"></a>

### `bind_history_buttons`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func bind_history_buttons(undo_button: BaseButton, redo_button: BaseButton) -> GFLifetimeSubscription:
```

绑定同一对撤销重做按钮，忙碌时禁用。任一按钮离树、手动取消或服务释放后解除绑定。

参数：

| 名称 | 说明 |
|---|---|
| `undo_button` | 已入树的撤销按钮。 |
| `redo_button` | 已入树的重做按钮。 |

返回：可取消的订阅。按钮无效或已经绑定本服务时返回 null。
