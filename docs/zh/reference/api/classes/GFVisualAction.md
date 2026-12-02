# GFVisualAction

[API Reference](../index.md) / [Action Queue](../extensions-action-queue.md) / [类索引](index.md)

- 路径：`addons/gf/extensions/action_queue/actions/gf_visual_action.gd`
- 模块：`Action Queue`
- 继承：`RefCounted`
- API：`public`
- 类别：协议与扩展点 (`protocol`)
- 首次版本：`3.17.0`

视觉表现动作的抽象基类。 继承自 RefCounted，代表一个具体的、可 await 的表现动作单元， 如移动动画、卡牌翻面、粒子爆炸等。 通过将每个视觉动作封装为独立对象，GFActionQueueSystem 可以严格按序 或并行地消费它们，从而彻底隔离底层逻辑时序与 UI 表现时序。 子类的 execute() 为每次执行返回独立的 GFActionExecution。 立即完成的动作报告成功；异步动作在真正到达终点时结算。

## 成员概览

| 类型 | 名称 | 签名 |
|---|---|---|
| 方法 | [`execute`](#member-gfvisualaction-methods-execute) | `func execute() -> GFActionExecution:` |
| 方法 | [`is_valid`](#member-gfvisualaction-methods-is_valid) | `func is_valid() -> bool:` |
| 方法 | [`can_execute`](#member-gfvisualaction-methods-can_execute) | `func can_execute() -> bool:` |
| 方法 | [`cancel`](#member-gfvisualaction-methods-cancel) | `func cancel() -> void:` |
| 方法 | [`pause`](#member-gfvisualaction-methods-pause) | `func pause() -> void:` |
| 方法 | [`resume`](#member-gfvisualaction-methods-resume) | `func resume() -> void:` |
| 方法 | [`finish`](#member-gfvisualaction-methods-finish) | `func finish() -> void:` |
| 方法 | [`get_wait_guard_node`](#member-gfvisualaction-methods-get_wait_guard_node) | `func get_wait_guard_node() -> Node:` |
| 方法 | [`control_action_execution`](#member-gfvisualaction-methods-control_action_execution) | `func control_action_execution( execution: GFActionExecution, operation: StringName, reason: StringName ) -> void:` |
| 方法 | [`_begin_execution`](#member-gfvisualaction-methods-_begin_execution) | `func _begin_execution(controller: Object = null) -> GFActionExecution:` |
| 方法 | [`_current_execution`](#member-gfvisualaction-methods-_current_execution) | `func _current_execution() -> GFActionExecution:` |
| 方法 | [`_confirm_success`](#member-gfvisualaction-methods-_confirm_success) | `func _confirm_success() -> void:` |
| 方法 | [`_confirm_cancelled`](#member-gfvisualaction-methods-_confirm_cancelled) | `func _confirm_cancelled() -> void:` |

## 方法

<a id="member-gfvisualaction-methods-execute"></a>

### `execute`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func execute() -> GFActionExecution:
```

启动一次执行，动作作者负责在终点确认成功、失败或取消。

返回：只属于本次执行的句柄。执行可在返回前完成。

<a id="member-gfvisualaction-methods-is_valid"></a>

### `is_valid`

- API：`public`

```gdscript
func is_valid() -> bool:
```

判断动作在入队消费时是否仍然有效。 子类可根据目标节点、战斗目标或运行时状态决定是否跳过。

返回：有效返回 true。

<a id="member-gfvisualaction-methods-can_execute"></a>

### `can_execute`

- API：`public`

```gdscript
func can_execute() -> bool:
```

判断动作是否可以执行。默认委托 is_valid()，便于子类覆盖更明确的语义。

返回：可以执行返回 true。

<a id="member-gfvisualaction-methods-cancel"></a>

### `cancel`

- API：`public`

```gdscript
func cancel() -> void:
```

请求取消动作。基础实现不做处理；持有 Tween、Timer、信号连接或外部任务的自定义动作应重写。

<a id="member-gfvisualaction-methods-pause"></a>

### `pause`

- API：`public`

```gdscript
func pause() -> void:
```

请求暂停动作。基础实现不做处理；可暂停动作应重写。

<a id="member-gfvisualaction-methods-resume"></a>

### `resume`

- API：`public`

```gdscript
func resume() -> void:
```

请求恢复动作。基础实现不做处理；可暂停动作应重写。

<a id="member-gfvisualaction-methods-finish"></a>

### `finish`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func finish() -> void:
```

请求立即完成动作。基础实现由动作作者定义终点；需要区分取消和完成的动作应重写。

<a id="member-gfvisualaction-methods-get_wait_guard_node"></a>

### `get_wait_guard_node`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func get_wait_guard_node() -> Node:
```

返回实际承载本次动效的节点。 原生 Tween 在该节点离树时停止写入并确认取消。

返回：等待保护节点；没有时返回 null。

<a id="member-gfvisualaction-methods-control_action_execution"></a>

### `control_action_execution`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func control_action_execution( execution: GFActionExecution, operation: StringName, reason: StringName ) -> void:
```

将控制请求限制在指定的这次执行。

参数：

| 名称 | 说明 |
|---|---|
| `execution` | 要控制的执行。 |
| `operation` | cancel、pause、resume 或 finish。 |
| `reason` | 取消原因。 |

<a id="member-gfvisualaction-methods-_begin_execution"></a>

### `_begin_execution`

- API：`protected`
- 首次版本：`unreleased`

```gdscript
func _begin_execution(controller: Object = null) -> GFActionExecution:
```

建立本次执行的身份。复用同一动作时先请求上一次执行停止。

参数：

| 名称 | 说明 |
|---|---|
| `controller` | 为本轮管理组合子执行的控制器，省略时由动作本身控制。 |

返回：可启动的句柄，或上次执行仍持有目标时的失败结果。

<a id="member-gfvisualaction-methods-_current_execution"></a>

### `_current_execution`

- API：`protected`
- 首次版本：`unreleased`

```gdscript
func _current_execution() -> GFActionExecution:
```

读取此定义当前所控制的执行。

返回：当前执行，尚未启动或句柄已释放时返回 null。

<a id="member-gfvisualaction-methods-_confirm_success"></a>

### `_confirm_success`

- API：`protected`
- 首次版本：`unreleased`

```gdscript
func _confirm_success() -> void:
```

在生产者已落实终点时结算本次执行。

<a id="member-gfvisualaction-methods-_confirm_cancelled"></a>

### `_confirm_cancelled`

- API：`protected`
- 首次版本：`unreleased`

```gdscript
func _confirm_cancelled() -> void:
```

在生产者已经停止写入后确认本次取消。
