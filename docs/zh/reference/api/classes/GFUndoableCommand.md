# GFUndoableCommand

[API Reference](../index.md) / [Standard](../standard.md) / [类索引](index.md)

- 路径：`addons/gf/standard/command/gf_undoable_command.gd`
- 模块：`Standard`
- 继承：`GFCommand`
- API：`public`
- 类别：协议与扩展点 (`protocol`)
- 首次版本：`3.17.0`

可撤销命令的抽象基类。 继承自 GFCommand，在标准命令的基础上新增撤销能力。 子类可在修改业务数据前同步或分步保存快照， 并在 undo(context) 中借助 context.get_snapshot() 取回条目快照， 从而支持编辑器操作、运行时流程回放和项目自定义撤销功能。

## 成员概览

| 类型 | 名称 | 签名 |
|---|---|---|
| 常量 | [`MAX_SNAPSHOT_BYTES`](#member-gfundoablecommand-constants-max_snapshot_bytes) | `const MAX_SNAPSHOT_BYTES: int = 16 * 1024 * 1024` |
| 属性 | [`action_name`](#member-gfundoablecommand-properties-action_name) | `var action_name: String = ""` |
| 方法 | [`execute`](#member-gfundoablecommand-methods-execute) | `func execute(_context: HistoryContext = null) -> Variant:` |
| 方法 | [`undo`](#member-gfundoablecommand-methods-undo) | `func undo(_context: HistoryContext) -> Variant:` |
| 方法 | [`should_record`](#member-gfundoablecommand-methods-should_record) | `func should_record(_execute_result: Variant, _context: HistoryContext) -> bool:` |
| 方法 | [`is_undo_successful`](#member-gfundoablecommand-methods-is_undo_successful) | `func is_undo_successful(_undo_result: Variant, _context: HistoryContext) -> bool:` |
| 方法 | [`is_redo_successful`](#member-gfundoablecommand-methods-is_redo_successful) | `func is_redo_successful(_execute_result: Variant, _context: HistoryContext) -> bool:` |
| 方法 | [`check_snapshot`](#member-gfundoablecommand-methods-check_snapshot) | `static func check_snapshot(data: Variant) -> Dictionary:` |
| 方法 | [`try_set_snapshot`](#member-gfundoablecommand-methods-try_set_snapshot) | `func try_set_snapshot(data: Variant, budget: GFExecutionBudget) -> Dictionary:` |
| 方法 | [`try_set_snapshot_blocking`](#member-gfundoablecommand-methods-try_set_snapshot_blocking) | `func try_set_snapshot_blocking(data: Variant) -> Dictionary:` |
| 方法 | [`begin_set_snapshot`](#member-gfundoablecommand-methods-begin_set_snapshot) | `func begin_set_snapshot(source: GFUndoSnapshotSource, total_budget: GFExecutionBudget = null) -> GFUndoSnapshotOperation:` |
| 方法 | [`mark_custom_undo_ready`](#member-gfundoablecommand-methods-mark_custom_undo_ready) | `func mark_custom_undo_ready() -> void:` |
| 方法 | [`get_snapshot`](#member-gfundoablecommand-methods-get_snapshot) | `func get_snapshot() -> Variant:` |

## 常量

<a id="member-gfundoablecommand-constants-max_snapshot_bytes"></a>

### `MAX_SNAPSHOT_BYTES`

- API：`public`
- 首次版本：`11.0.0`

```gdscript
const MAX_SNAPSHOT_BYTES: int = 16 * 1024 * 1024
```

单个命令快照允许的最大保守内存成本估算，单位字节。 估算覆盖容器节点、String/StringName/NodePath 和全部 PackedArray 载荷， 防止少量超大 Variant 绕过节点预算。

## 属性

<a id="member-gfundoablecommand-properties-action_name"></a>

### `action_name`

- API：`public`

```gdscript
var action_name: String = ""
```

可选命令标签，供项目历史面板、日志或调试工具显示。默认为空，框架不生成用户可见文案。

## 方法

<a id="member-gfundoablecommand-methods-execute"></a>

### `execute`

- API：`public`

```gdscript
func execute(_context: HistoryContext = null) -> Variant:
```

执行命令逻辑。子类必须重写此方法，并在编辑生效前准备好所需的撤销数据。

参数：

| 名称 | 说明 |
|---|---|
| `_context` | 首次执行时为 null，重做时提供本条目的只读上下文。 |

返回：同步命令直接返回结果。异步命令返回本次 Completion.completed 并在返回后调用 finish()。

结构：

- `return`: Direct result or a fresh GFUndoableCommand.Completion.completed Signal.

<a id="member-gfundoablecommand-methods-undo"></a>

### `undo`

- API：`public`

```gdscript
func undo(_context: HistoryContext) -> Variant:
```

撤销命令。子类使用 context.get_snapshot() 或命令自有的撤销数据还原状态。

参数：

| 名称 | 说明 |
|---|---|
| `_context` | 本次历史操作的只读上下文。 |

返回：同步命令直接返回结果。异步命令返回本次 Completion.completed 并在返回后调用 finish()。

结构：

- `return`: Direct result or a fresh GFUndoableCommand.Completion.completed Signal.

<a id="member-gfundoablecommand-methods-should_record"></a>

### `should_record`

- API：`public`
- 首次版本：`1.14.3`

```gdscript
func should_record(_execute_result: Variant, _context: HistoryContext) -> bool:
```

判断 execute() 返回后是否应该写入命令历史。

参数：

| 名称 | 说明 |
|---|---|
| `_execute_result` | 同步返回值或本次 Completion.finish() 提交的结果。 |
| `_context` | 执行完成时的只读快照。 |

返回：返回 false 时不记录。快照未成功时，返回 true 仍需先调用 mark_custom_undo_ready() 确认替代数据。

结构：

- `_execute_result`: Direct execute() result, or the value submitted to Completion.finish() (null if omitted).

<a id="member-gfundoablecommand-methods-is_undo_successful"></a>

### `is_undo_successful`

- API：`public`
- 首次版本：`10.0.0`

```gdscript
func is_undo_successful(_undo_result: Variant, _context: HistoryContext) -> bool:
```

判断一次 undo() 的终态结果是否成功。 该 hook 运行在非重入历史操作内，不得执行、记录、清空、调整容量或恢复历史。

参数：

| 名称 | 说明 |
|---|---|
| `_undo_result` | 同步返回值或本次 Completion.finish() 提交的结果。 |
| `_context` | 本次历史操作的只读上下文。 |

返回：返回 false 时，GFCommandHistoryUtility 会保留原撤销栈位置并报告失败。

结构：

- `_undo_result`: Direct undo() result, or the value submitted to Completion.finish() (null if omitted).

<a id="member-gfundoablecommand-methods-is_redo_successful"></a>

### `is_redo_successful`

- API：`public`
- 首次版本：`10.0.0`

```gdscript
func is_redo_successful(_execute_result: Variant, _context: HistoryContext) -> bool:
```

判断一次重做 execute() 的终态结果是否成功。 该 hook 运行在非重入历史操作内，不得执行、记录、清空、调整容量或恢复历史。

参数：

| 名称 | 说明 |
|---|---|
| `_execute_result` | 同步返回值或本次 Completion.finish() 提交的结果。 |
| `_context` | 与重做 execute() 共用的原条目上下文。新捕获仅在重做提交后用于撤销。 |

返回：返回 false 或新捕获未就绪时保留原重做栈位置。改用自有撤销数据须调用 mark_custom_undo_ready()。

结构：

- `_execute_result`: Direct execute() result, or the value submitted to Completion.finish() (null if omitted).

<a id="member-gfundoablecommand-methods-check_snapshot"></a>

### `check_snapshot`

- API：`public`
- 首次版本：`13.0.0`

```gdscript
static func check_snapshot(data: Variant) -> Dictionary:
```

只检查候选快照。不生成副本、不输出错误、不修改命令或历史。

参数：

| 名称 | 说明 |
|---|---|
| `data` | 调用期间保持稳定的候选数据。根深度为零，共享子容器按出现次数计算。 |

返回：首次失败的类型与路径。失败计量只包含已处理部分，observed 表示触发限制的下界。

结构：

- `data`: Acyclic pure data, at most 128 levels, 100000 visits and MAX_SNAPSHOT_BYTES estimated bytes. Dictionary keys must remain unique and searchable, with at most 50 nested Arrays or Dictionaries per key.
- `return`: Dictionary with ok, error_kind, error_path, limit_kind, limit, observed, counts_complete, items, packed_items, estimated_bytes and maximum_depth.

<a id="member-gfundoablecommand-methods-try_set_snapshot"></a>

### `try_set_snapshot`

- API：`public`
- 首次版本：`13.0.0`

```gdscript
func try_set_snapshot(data: Variant, budget: GFExecutionBudget) -> Dictionary:
```

限制整次写入的工作量。失败保留旧快照，独立预检可直接调用 check_snapshot()。

参数：

| 名称 | 说明 |
|---|---|
| `data` | 调用期间保持稳定的无环纯数据。 |
| `budget` | 必须设置正数的 max_steps 或 max_elapsed_msec，可同时绑定取消令牌。 |

返回：准入与写入结果，取消或超过执行预算时 error_kind 为 execution_interrupted。

结构：

- `data`: Acyclic pure data with shared containers.
- `return`: Dictionary with ok, error_kind, error_path, limit_kind, limit, observed, counts_complete, items, packed_items, estimated_bytes and maximum_depth.

<a id="member-gfundoablecommand-methods-try_set_snapshot_blocking"></a>

### `try_set_snapshot_blocking`

- API：`public`
- 首次版本：`13.0.0`

```gdscript
func try_set_snapshot_blocking(data: Variant) -> Dictionary:
```

显式允许本次同步写入持续阻塞调用线程，适合离线工具。

参数：

| 名称 | 说明 |
|---|---|
| `data` | 调用期间保持稳定的无环纯数据。 |

返回：完整复制成功后才替换旧快照。

结构：

- `data`: Acyclic pure data with shared containers.
- `return`: Dictionary with ok, error_kind, error_path, limit_kind, limit, observed, counts_complete, items, packed_items, estimated_bytes and maximum_depth.

<a id="member-gfundoablecommand-methods-begin_set_snapshot"></a>

### `begin_set_snapshot`

- API：`public`
- 首次版本：`13.0.0`

```gdscript
func begin_set_snapshot(source: GFUndoSnapshotSource, total_budget: GFExecutionBudget = null) -> GFUndoSnapshotOperation:
```

发起可分步的捕获，取代此命令尚未完成的请求。调用方在成功后决定何时应用编辑并记录历史。

参数：

| 名称 | 说明 |
|---|---|
| `source` | 一次性独占来源，保护所有嵌套引用。恢复编辑前调用 reclaim()。 |
| `total_budget` | 跨所有推进累计的可选整次预算。 |

返回：由调用方使用独立预算推进的操作。

<a id="member-gfundoablecommand-methods-mark_custom_undo_ready"></a>

### `mark_custom_undo_ready`

- API：`public`
- 首次版本：`13.0.0`

```gdscript
func mark_custom_undo_ready() -> void:
```

确认命令已准备好自有撤销数据，撤销未完成的捕获并清除旧快照。 仅在差量或逆操作已能独立撤销本次编辑时调用。已入栈的命令须在请求撤销或重做前准备就绪。 此方法不会写入历史。should_record() 和 is_redo_successful() 仍可拒绝提交。 再次请求快照会重新要求捕获成功或显式确认新的自有撤销数据。

<a id="member-gfundoablecommand-methods-get_snapshot"></a>

### `get_snapshot`

- API：`public`
- 首次版本：`13.0.0`

```gdscript
func get_snapshot() -> Variant:
```

获取独立的快照副本。单次读回保留数组、字典及 Packed 数组的共享引用。 始终读取命令最近提交的捕获。历史回调通过传入的 HistoryContext 读取条目。

返回：之前保存的快照数据，不存在则返回 null。

结构：

- `return`: Variant snapshot value or null.

## 内部类概览

| 内部类 | 类别 | 继承 | 成员 |
|---|---|---|---:|
| [`GFUndoableCommand.Completion`](#gfundoablecommandcompletion) | 协议与扩展点 (`protocol`) | `RefCounted` | 2 |
| [`GFUndoableCommand.HistoryContext`](#gfundoablecommandhistorycontext) | 协议与扩展点 (`protocol`) | `RefCounted` | 1 |

## 内部类详情

### GFUndoableCommand.Completion

- 路径：`addons/gf/standard/command/gf_undoable_command.gd`
- 模块：`Standard`
- 继承：`RefCounted`
- API：`public`
- 类别：协议与扩展点 (`protocol`)
- 首次版本：`13.0.0`

一次异步执行或撤销的完成凭证。每次调用新建，返回 completed，工作结束时调用 finish。

#### 成员概览

| 类型 | 名称 | 签名 |
|---|---|---|
| 信号 | [`completed`](#member-gfundoablecommand-completion-signals-completed) | `signal completed(result: Variant)` |
| 方法 | [`finish`](#member-gfundoablecommand-completion-methods-finish) | `func finish(result: Variant = null) -> bool:` |

#### 信号

<a id="member-gfundoablecommand-completion-signals-completed"></a>

##### `completed`

- API：`public`
- 首次版本：`13.0.0`

```gdscript
signal completed(result: Variant)
```

框架固定本次结果和撤销依据之后发给业务的通知。

参数：

| 名称 | 说明 |
|---|---|
| `result` | 实际结果。共享对象沿用原引用语义。 |

结构：

- `result`: The result supplied to finish(), including null.

#### 方法

<a id="member-gfundoablecommand-completion-methods-finish"></a>

##### `finish`

- API：`public`
- 首次版本：`13.0.0`

```gdscript
func finish(result: Variant = null) -> bool:
```

在执行线程提交终态，先交付框架再通知监听器。多个返回值作为一个 Array 传入。 取消或超时后也须在停止写入时调用一次，以释放运行占用。此时不再交付结果。

参数：

| 名称 | 说明 |
|---|---|
| `result` | 命令的实际结果，省略时为 null。 |

返回：首次完成为 true，重复完成或等待已结束为 false。

结构：

- `result`: Command result, including null, an Array or a Dictionary.

### GFUndoableCommand.HistoryContext

- 路径：`addons/gf/standard/command/gf_undoable_command.gd`
- 模块：`Standard`
- 继承：`RefCounted`
- API：`public`
- 类别：协议与扩展点 (`protocol`)
- 首次版本：`13.0.0`

单次撤销、重做、结果检查或导出的只读上下文。每次读取都返回独立副本。

#### 成员概览

| 类型 | 名称 | 签名 |
|---|---|---|
| 方法 | [`get_snapshot`](#member-gfundoablecommand-historycontext-methods-get_snapshot) | `func get_snapshot() -> Variant:` |

#### 方法

<a id="member-gfundoablecommand-historycontext-methods-get_snapshot"></a>

##### `get_snapshot`

- API：`public`
- 首次版本：`13.0.0`

```gdscript
func get_snapshot() -> Variant:
```

读取本次调用的快照。修改返回值不影响条目或下一次读取。

返回：独立副本，自定义撤销或显式保存 null 时为空。

结构：

- `return`: Isolated snapshot value or null.
