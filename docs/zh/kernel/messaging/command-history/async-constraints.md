# 异步撤销与重做

如果 `GFUndoableCommand.execute()` 或 `undo()` 会返回 `Signal`，例如等待动画、网络确认或异步资源流程，请使用异步版本的历史操作。

```gdscript
var history := Gf.get_utility(GFCommandHistoryUtility) as GFCommandHistoryUtility

# 顺序等待真实终态；等待期间历史工具持有处理锁，不接纳并发历史写操作。
await history.undo_last_async()
await history.redo_async()
```

同步版本 `undo_last()` / `redo()` 会保持原有立即返回的行为，适合纯数据命令。

## 结果钩子与迁移 {#result-hooks}

GF 13 的结果钩子均接收两个参数。`should_record(result, context)` 的上下文来自首次执行的终态捕获。`is_undo_successful(result, context)` 和 `is_redo_successful(result, context)` 分别与本次 `undo(context)` 和重做的 `execute(context)` 共用原条目上下文。

第一个参数 `result` 描述实际执行结果。同步命令直接返回结果。异步执行和撤销每次各建一个 `GFUndoableCommand.Completion`，保留到完成，返回它的 `completed` 信号。任务回调在执行线程调用该次凭证的 `finish(result)`。框架先固定结果和撤销依据，然后才通知 `completed` 监听器。监听器连接顺序不影响本次提交。快照仍按原有规则隔离，结果中的共享对象仍由业务管理。

```gdscript
extends GFUndoableCommand

var pending: Completion

func execute(_context: HistoryContext = null) -> Variant:
	pending = Completion.new()
	_apply.call_deferred(pending)
	return pending.completed

func _apply(current: Completion) -> void:
	var saved := try_set_snapshot_blocking(10)
	current.finish(saved.ok)
```

**GF 13 迁移**　历史和序列不能在任意业务信号的第一个监听器之前取得结果。可撤销命令应把原来直接发出信号的调用改为 `finish()`，原信号的监听器改接 `completed(result)`。不传结果时收到 `null`，多个值按顺序打包成一个 `Array`，例如 `finish([true, "done"])`。不要自行发射 `completed`。仍然返回普通信号或复用已提交的凭证时，历史拒绝提交，序列按失败处理。普通序列步骤仍可返回自己的信号。

异步回调必须持有本次凭证。`finish()` 在返回信号后调用一次，重复调用或框架结束等待后迟到的完成返回 `false`，不重复通知。同步完成直接返回结果。等待超时、请求取消或历史工具释放，都不能证明业务已停止写入。此时同一个实例继续拒绝发送、记录、导入和执行。生产者在最后一次写入后仍须调用原凭证的 `finish()`。迟到的调用会释放该次执行占用，不会修改原报告。重复调用旧凭证不会释放下一次执行。

覆写钩子时须声明 `context: GFUndoableCommand.HistoryContext`，即使没有读取它。原先在 `should_record` 中检查原始 `Signal` 的命令，应改为检查实际结果，例如 `return result is bool and result`。对外的 `await history.execute_command(command)` 仍返回 `execute()` 原本返回的值，异步时为原始 `Signal`。

例如，重做读入快照 `10`，执行时捕获 `42` 并在完成信号返回后另行捕获 `999`。结果钩子仍读到 `10`。成功后撤销使用 `42`，拒绝时重做栈保留 `10`。`999` 只影响命令当前的 `get_snapshot()`。

`is_undo_successful(result, context)` 或 `is_redo_successful(result, context)` 返回 `true` 后，历史工具才会移动命令并执行容量裁剪；返回 `false` 时，命令回到来源栈原位置，另一侧栈完全不变。默认 hook 返回 `true`，所以未声明失败语义的命令保持默认成功。

## 等待与并发限制 {#concurrency}

`GFCommandHistoryUtility.async_stall_warning_seconds` 是停滞告警阈值，不是 timeout 或 cancellation。超过阈值后历史工具只发出一次 warning，并继续持有处理锁，直到命令 Signal 进入真实终态；因此迟到完成不会让 world state 与撤销/重做栈分叉。设为 `0` 可关闭告警，但不会关闭等待。

处理锁会一直覆盖 Signal 等待、结果 hook 和最终栈提交，不会在 hook 前提前释放。期间历史工具会拒绝新的执行、记录、撤销、重做、清空、容量修改或恢复请求；结果 hook 不应重入历史写操作。来源命令在成功提交前仍保留在原栈，因此只读历史查询和序列化始终观察最近一次完整提交。相同非重入规则也适用于同步命令的 `execute()` / `undo()`、`should_record()` 和结果 hook。`init()` / `dispose()` 会使旧操作的 lifecycle generation 失效，旧异步 continuation 返回后不会把命令恢复或提交到新一代历史栈。

若项目必须在截止时间取消副作用，应让命令自身使用 `GFCancellationToken` 或显式 terminal operation，并在命令完成后再让历史栈推进；历史层不会伪装成底层取消器。

需要排队的高频操作应放入项目层队列或 `GFCommandSequence`。
