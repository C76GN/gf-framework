# GFUndoSnapshotOperation

[API Reference](../index.md) / [Standard](../standard.md) / [类索引](index.md)

- 路径：`addons/gf/standard/command/gf_undo_snapshot_operation.gd`
- 模块：`Standard`
- 继承：`RefCounted`
- API：`public`
- 类别：运行时句柄 (`runtime_handle`)
- 首次版本：`13.0.0`

由调用方调度的单次撤销快照捕获。使用 GFUndoableCommand.begin_set_snapshot() 获取。

## 成员概览

| 类型 | 名称 | 签名 |
|---|---|---|
| 方法 | [`step`](#member-gfundosnapshotoperation-methods-step) | `func step(budget: GFExecutionBudget) -> StringName:` |
| 方法 | [`cancel`](#member-gfundosnapshotoperation-methods-cancel) | `func cancel() -> bool:` |
| 方法 | [`get_status`](#member-gfundosnapshotoperation-methods-get_status) | `func get_status() -> StringName:` |
| 方法 | [`get_stage`](#member-gfundosnapshotoperation-methods-get_stage) | `func get_stage() -> StringName:` |
| 方法 | [`get_result`](#member-gfundosnapshotoperation-methods-get_result) | `func get_result() -> Dictionary:` |

## 方法

<a id="member-gfundosnapshotoperation-methods-step"></a>

### `step`

- API：`public`
- 首次版本：`13.0.0`

```gdscript
func step(budget: GFExecutionBudget) -> StringName:
```

用本次独立的时间或步数额度推进，额度耗尽时保留游标。下一次应传入新预算。 发布前复核整次与单次取消令牌，复核通过后进入提交。此后不保证跨线程抢占。

参数：

| 名称 | 说明 |
|---|---|
| `budget` | 至少设置一个正数的 max_steps 或 max_elapsed_msec，取消令牌触发时终止整个操作。 |

返回：pending、succeeded、failed 或 cancelled。

<a id="member-gfundosnapshotoperation-methods-cancel"></a>

### `cancel`

- API：`public`
- 首次版本：`13.0.0`

```gdscript
func cancel() -> bool:
```

取消未结束的捕获并丢弃未提交结果。

返回：本次取消生效时为 true。

<a id="member-gfundosnapshotoperation-methods-get_status"></a>

### `get_status`

- API：`public`
- 首次版本：`13.0.0`

```gdscript
func get_status() -> StringName:
```

获取当前状态，终态的重复推进不会再次提交。

返回：pending、succeeded、failed 或 cancelled。

<a id="member-gfundosnapshotoperation-methods-get_stage"></a>

### `get_stage`

- API：`public`
- 首次版本：`13.0.0`

```gdscript
func get_stage() -> StringName:
```

获取下一步或结束时所在阶段。

返回：preflight、index、copy 或 commit。

<a id="member-gfundosnapshotoperation-methods-get_result"></a>

### `get_result`

- API：`public`
- 首次版本：`13.0.0`

```gdscript
func get_result() -> Dictionary:
```

获取独立的计量报告。未提交时 ok 始终为 false。

返回：成功或首次失败的报告，等待推进时 error_kind 为 pending。

结构：

- `return`: Dictionary with ok, error_kind, error_path, limit_kind, limit, observed, counts_complete, items, packed_items, estimated_bytes and maximum_depth.
