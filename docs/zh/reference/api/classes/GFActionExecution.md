# GFActionExecution

[API Reference](../index.md) / [Action Queue](../extensions-action-queue.md) / [类索引](index.md)

- 路径：`addons/gf/extensions/action_queue/core/gf_action_execution.gd`
- 模块：`Action Queue`
- 继承：`GFAsyncCompletion`
- API：`public`
- 类别：运行时句柄 (`runtime_handle`)
- 首次版本：`unreleased`

一次表现动作的执行句柄。取消请求和实际停写可分别确认。组合执行可通过 has_stopped_writing() 查询所有写入者。

## 成员概览

| 类型 | 名称 | 签名 |
|---|---|---|
| 方法 | [`succeed`](#member-gfactionexecution-methods-succeed) | `func succeed(result: Variant = null, metadata: Dictionary = {}) -> bool:` |
| 方法 | [`fail`](#member-gfactionexecution-methods-fail) | `func fail(error: String = "", metadata: Dictionary = {}) -> bool:` |
| 方法 | [`cancel`](#member-gfactionexecution-methods-cancel) | `func cancel( reason: StringName = &"cancelled", metadata: Dictionary = {}, result: Variant = null ) -> bool:` |
| 方法 | [`wait`](#member-gfactionexecution-methods-wait) | `func wait() -> GFActionExecution:` |
| 方法 | [`was_inapplicable`](#member-gfactionexecution-methods-was_inapplicable) | `func was_inapplicable() -> bool:` |
| 方法 | [`success`](#member-gfactionexecution-methods-success) | `static func success() -> GFActionExecution:` |
| 方法 | [`failure`](#member-gfactionexecution-methods-failure) | `static func failure(reason: String) -> GFActionExecution:` |
| 方法 | [`request_cancel`](#member-gfactionexecution-methods-request_cancel) | `func request_cancel(reason: StringName = &"cancelled", _request_metadata: Dictionary = {}) -> void:` |
| 方法 | [`request_pause`](#member-gfactionexecution-methods-request_pause) | `func request_pause() -> void:` |
| 方法 | [`request_resume`](#member-gfactionexecution-methods-request_resume) | `func request_resume() -> void:` |
| 方法 | [`request_finish`](#member-gfactionexecution-methods-request_finish) | `func request_finish() -> void:` |
| 方法 | [`confirm_writes_stopped`](#member-gfactionexecution-methods-confirm_writes_stopped) | `func confirm_writes_stopped() -> void:` |
| 方法 | [`has_stopped_writing`](#member-gfactionexecution-methods-has_stopped_writing) | `func has_stopped_writing() -> bool:` |
| 方法 | [`cancel_on_tree_exit`](#member-gfactionexecution-methods-cancel_on_tree_exit) | `func cancel_on_tree_exit(node: Node) -> void:` |

## 方法

<a id="member-gfactionexecution-methods-succeed"></a>

### `succeed`

- API：`public`
- 首次版本：`7.0.0`

```gdscript
func succeed(result: Variant = null, metadata: Dictionary = {}) -> bool:
```

标记成功完成。

参数：

| 名称 | 说明 |
|---|---|
| `result` | 成功结果。 |
| `metadata` | 终态元数据。 |

返回：主线程首次进入终态时返回 true；非主线程或已有终态时返回 false。

结构：

- `result`: Variant，调用方定义的成功结果。
- `metadata`: Dictionary，调用方定义的终态元数据。

<a id="member-gfactionexecution-methods-fail"></a>

### `fail`

- API：`public`
- 首次版本：`7.0.0`

```gdscript
func fail(error: String = "", metadata: Dictionary = {}) -> bool:
```

标记失败完成。

参数：

| 名称 | 说明 |
|---|---|
| `error` | 失败说明。 |
| `metadata` | 终态元数据。 |

返回：主线程首次进入终态时返回 true；非主线程或已有终态时返回 false。

结构：

- `metadata`: Dictionary，调用方定义的终态元数据。

<a id="member-gfactionexecution-methods-cancel"></a>

### `cancel`

- API：`public`
- 首次版本：`7.0.0`

```gdscript
func cancel( reason: StringName = &"cancelled", metadata: Dictionary = {}, result: Variant = null ) -> bool:
```

标记取消完成。

参数：

| 名称 | 说明 |
|---|---|
| `reason` | 取消原因。 |
| `metadata` | 终态元数据。 |
| `result` | 可选取消结果。 |

返回：主线程首次进入终态时返回 true；非主线程或已有终态时返回 false。

结构：

- `metadata`: Dictionary，调用方定义的终态元数据。
- `result`: Variant，调用方定义的取消结果。

<a id="member-gfactionexecution-methods-wait"></a>

### `wait`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func wait() -> GFActionExecution:
```

等本次执行结束。已经结算时立即返回，便于先完成后等待。

返回：本次已结算的句柄。

<a id="member-gfactionexecution-methods-was_inapplicable"></a>

### `was_inapplicable`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func was_inapplicable() -> bool:
```

查询本次执行是否因前置条件或无可执行分支而跳过。执行中取消和超时有各自的结果。

返回：本次执行或透明转发的结果未参与编排时为 true。

<a id="member-gfactionexecution-methods-success"></a>

### `success`

- API：`public`
- 首次版本：`unreleased`

```gdscript
static func success() -> GFActionExecution:
```

创建当场成功的执行结果。

返回：本次执行独有的成功句柄。

<a id="member-gfactionexecution-methods-failure"></a>

### `failure`

- API：`public`
- 首次版本：`unreleased`

```gdscript
static func failure(reason: String) -> GFActionExecution:
```

创建带明确原因的启动失败结果。

参数：

| 名称 | 说明 |
|---|---|
| `reason` | 失败原因。 |

返回：本次执行独有的失败句柄。

<a id="member-gfactionexecution-methods-request_cancel"></a>

### `request_cancel`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func request_cancel(reason: StringName = &"cancelled", _request_metadata: Dictionary = {}) -> void:
```

请求生产者停止本次执行。即使请求方已释放句柄，框架也会保管本次执行，直到它和已登记的子执行都已停写。

参数：

| 名称 | 说明 |
|---|---|
| `reason` | 请求停止的原因，空值使用 cancelled。 |
| `_request_metadata` | 请求方提供的上下文。动作的终态数据由实际生产者提交。 |

结构：

- `_request_metadata`: Dictionary，调用方定义的取消请求上下文。

<a id="member-gfactionexecution-methods-request_pause"></a>

### `request_pause`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func request_pause() -> void:
```

暂停本次执行，保留运行状态。

<a id="member-gfactionexecution-methods-request_resume"></a>

### `request_resume`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func request_resume() -> void:
```

继续本次执行。

<a id="member-gfactionexecution-methods-request_finish"></a>

### `request_finish`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func request_finish() -> void:
```

请求生产者落实终点，成功或失败由生产者确认。

<a id="member-gfactionexecution-methods-confirm_writes_stopped"></a>

### `confirm_writes_stopped`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func confirm_writes_stopped() -> void:
```

生产者确认自己已永久放弃对目标的写权限。已登记的子执行须各自确认停写或提交终态。

<a id="member-gfactionexecution-methods-has_stopped_writing"></a>

### `has_stopped_writing`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func has_stopped_writing() -> bool:
```

检查是否可以安全接管原执行写入的目标。

返回：本次执行已终结或已明确停写，且所有已登记子执行均已停写时返回 true。

<a id="member-gfactionexecution-methods-cancel_on_tree_exit"></a>

### `cancel_on_tree_exit`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func cancel_on_tree_exit(node: Node) -> void:
```

将本次原生写入的生命周期绑定到节点。节点离树时请求取消。

参数：

| 名称 | 说明 |
|---|---|
| `node` | 实际承载本次写入的节点。 |
