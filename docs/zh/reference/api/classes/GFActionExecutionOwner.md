# GFActionExecutionOwner

[API Reference](../index.md) / [Action Queue](../extensions-action-queue.md) / [类索引](index.md)

- 路径：`addons/gf/extensions/action_queue/core/gf_action_execution_owner.gd`
- 模块：`Action Queue`
- 继承：`RefCounted`
- API：`public`
- 类别：运行时服务 (`runtime_service`)
- 首次版本：`unreleased`

保管启动后继续运行的表现动作，由项目在场景或所属服务结束时请求清理。

## 成员概览

| 类型 | 名称 | 签名 |
|---|---|---|
| 信号 | [`execution_settled`](#member-gfactionexecutionowner-signals-execution_settled) | `signal execution_settled(execution: GFActionExecution)` |
| 方法 | [`adopt`](#member-gfactionexecutionowner-methods-adopt) | `func adopt(execution: GFActionExecution) -> bool:` |
| 方法 | [`close`](#member-gfactionexecutionowner-methods-close) | `func close(reason: StringName = &"owner_closed") -> void:` |
| 方法 | [`get_pending_count`](#member-gfactionexecutionowner-methods-get_pending_count) | `func get_pending_count() -> int:` |

## 信号

<a id="member-gfactionexecutionowner-signals-execution_settled"></a>

### `execution_settled`

- API：`public`
- 首次版本：`unreleased`

```gdscript
signal execution_settled(execution: GFActionExecution)
```

所持有的异步执行已结算。项目可读取成功、失败或取消原因。

参数：

| 名称 | 说明 |
|---|---|
| `execution` | 已从所有者的待处理集合移出的本次执行。 |

## 方法

<a id="member-gfactionexecutionowner-methods-adopt"></a>

### `adopt`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func adopt(execution: GFActionExecution) -> bool:
```

接管一个可查询的执行，结算后自动释放。

参数：

| 名称 | 说明 |
|---|---|
| `execution` | 需要接管的本次执行。 |

返回：所有者已接管或执行已经结束时返回 true。

<a id="member-gfactionexecutionowner-methods-close"></a>

### `close`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func close(reason: StringName = &"owner_closed") -> void:
```

请求停止所有由本作用域持有的执行，并关闭作用域。

参数：

| 名称 | 说明 |
|---|---|
| `reason` | 发送给每个执行的取消原因。 |

<a id="member-gfactionexecutionowner-methods-get_pending_count"></a>

### `get_pending_count`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func get_pending_count() -> int:
```

查询仍由本作用域持有的执行数量。

返回：尚未结算的执行数。
