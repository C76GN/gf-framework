# GFUndoSnapshotOperation

[API Reference](../index.md) / [Standard](../standard.md) / [类索引](index.md)

- 路径：`addons/gf/standard/command/gf_undo_snapshot_operation.gd`
- 模块：`Standard`
- 继承：`RefCounted`
- API：`public`
- 类别：运行时句柄 (`runtime_handle`)
- 首次版本：`13.0.0`

调用方驱动的撤销快照捕获或命令历史传输。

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

本次推进固定入口剩余步数和原始期限。可收紧额度，放宽或重置不能延长本次推进。只有帧额度耗尽时才保留游标，下一次应传入新预算。 预算检查后轮询两种视图，再与 GF 令牌、后台任务的取消登记同步裁决。 取消先于换绑或提交时仍会终止捕获。先解绑的旧来源不再生效。先取得提交资格则之后的取消不回滚。自定义纯轮询视图只保证检查点语义。 命令、操作和预算由同一线程串行使用。跨线程取消请通过后台任务的取消入口。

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

在操作所属线程取消尚未取得提交资格的捕获，并丢弃未提交结果。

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

返回：preflight、index、copy 或 commit。历史操作还包括 entry 和 build。

<a id="member-gfundosnapshotoperation-methods-get_result"></a>

### `get_result`

- API：`public`
- 首次版本：`13.0.0`

```gdscript
func get_result() -> Dictionary:
```

获取结果外壳的浅副本。只有成功的历史保存提供 data，其所有权交给调用方。

返回：成功或首次失败的报告，等待推进时 error_kind 为 pending。

结构：

- `return`: Dictionary with ok, error_kind and error_path. Snapshots add limit_kind, limit, observed, counts_complete, items, packed_items, estimated_bytes and maximum_depth. History adds stack, index and data only on successful serialization.
