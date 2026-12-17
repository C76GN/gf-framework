# 序列化与恢复

## 保存命令数据

保存和恢复统一返回字典 Result。保存成功才有 `data`，单栈是数组，双栈是包含 `undo` 和 `redo` 的字典。空历史也会成功。失败时检查 `error_kind`、`stack`、从零开始的 `index` 和条目内的 `error_path`。迁移旧代码时只持久化成功结果的 `data`，不要用空栈作为失败默认值。已存的有效载荷结构不变。

```gdscript
var history := Gf.get_utility(GFCommandHistoryUtility) as GFCommandHistoryUtility
var saved := history.serialize_history(GFExecutionBudget.new({"max_steps": 50000}))
if not saved.ok:
	push_error(str(saved))
	return
var saved_data_array: Array = saved.data
# 到这里才可以替换存档。
```

若要定制序列化结构，`GFUndoableCommand` 子类应覆盖 `serialize() -> Dictionary`。如果未提供，框架默认将已提交快照的隔离副本写入 `snapshot` 字段。每条历史都持有入栈时的版本。复用同一个构建器返回的命令实例时，每次返回前都要用快照接口成功提交该行的新载荷。只要旧栈或同批暂存的任一相关条目没有独立载荷，整批导入就会以 `instance_in_history` 失败，旧栈保持不变。自定义 `serialize()` 应从 `get_snapshot()` 取出本条记录的数据。导出过程中命令发生变更时仍拒绝这一轮结果。调用 `mark_custom_undo_ready()` 会清除命令当前的快照，已经独立保存的旧条目仍可撤销和导出。若需持久化这类命令，请在 `serialize()` 中保存自有撤销数据，并在构建器中校验和还原它们。

## 校验存档并恢复历史

离线恢复示例显式使用 `try_set_snapshot_blocking()` 隔离无环纯数据并保留共享容器，拒绝运行时引用及循环。项目若把历史导出为 JSON 等值树格式，需要自行编码和重建共享关系。框架允许保存 `null`，因此捕获成功无法证明存档字段存在。下面的项目约定 `TakeDamageCommand.serialize()` 保存类型和受伤前的非负整数生命值，例如 `{"type": "TakeDamage", "snapshot": {"hp": 25}}`。构建器先检查字段存在性和业务形态，再执行捕获。

使用 `deserialize_history(data, builder, budget)` 或 `deserialize_full_history(data, builder, budget)` 时，项目提供构建器还原具体命令。历史工具在注入依赖后检查每条命令，并在替换历史前复查全部候选。任一条目的快照仍在捕获、已取消或失败时，整次恢复被拒绝，原撤销栈和重做栈保持不变。若命令已用独立的差量或逆操作替代失败的快照，须先调用 `mark_custom_undo_ready()`。从未请求快照的命令仍由构建器保证可撤销。

```gdscript
var history := Gf.get_utility(GFCommandHistoryUtility) as GFCommandHistoryUtility

# 仅重建项目认可的命令类型及其快照，不在恢复构建器中再次执行业务操作。
var command_builder = func(data: Dictionary) -> GFUndoableCommand:
	if data.get("type") != "TakeDamage" or not data.has("snapshot"):
		return null
	if not data["snapshot"] is Dictionary:
		return null
	var snapshot: Dictionary = data["snapshot"]
	if not snapshot.get("hp") is int or snapshot["hp"] < 0:
		return null
	var command := TakeDamageCommand.new()
	var saved := command.try_set_snapshot_blocking(snapshot)
	return command if saved.ok else null

var restored := history.deserialize_history(saved_data_array, command_builder, null)
if not restored.ok:
	push_error(str(restored))
	return
```

`GFCommandHistoryUtility.max_history_size` 默认为 `1024`，零表示不限制。独立恢复按栈分别保留最新记录。成功结果的 `trimmed_undo`、`trimmed_redo` 和 `trimmed_count` 分别给出两个栈及合计裁剪数，未裁剪时为零。若不允许丢弃条目，先调用 `validate_full_history(data, command_builder)`。任一栈超过容量时，精确预检返回 `history_capacity_exceeded` 并指出第一个超限位置。

构建器接收一个字典，`serialize()` 无需调用方提供参数。可以使用默认参数或已绑定的上下文。能从方法签名确认不兼容时，操作以 `builder_invalid` 或 `serializer_invalid` 失败。引擎未公开完整签名时，例如某些匿名函数，调用仍可能触发一次引擎诊断。调用中断导致条目没有进展时，操作返回 `callback_failed` 并解锁，旧栈保持不变。

## 按帧保存和恢复

同步入口的最后一个参数接受整次执行预算。预算参数不能省略，明确传入 `null` 表示允许同步阻塞至结束。大量同值的独立容器可能产生平方级比较，交互场景可用下面的分步入口。示例的 3 毫秒由项目选择。独立的整次预算可通过 `total_budget` 提供。

```gdscript
func drive(op: GFUndoSnapshotOperation) -> Dictionary:
	while op.get_status() == &"pending":
		var frame := GFExecutionBudget.new({"max_elapsed_msec": 3})
		if op.step(frame) == &"pending":
			await get_tree().process_frame
	return op.get_result()

func round_trip(history: GFCommandHistoryUtility, builder: Callable) -> Dictionary:
	var saved: Dictionary = await drive(history.begin_serialize_history(true))
	if not saved.ok:
		return saved
	var source := GFUndoSnapshotSource.take_exclusive(saved.data)
	var op := history.begin_deserialize_history(source, builder, true)
	return await drive(op)
```

每次推进从原条目和图游标继续。取消调用 `op.cancel()`。恢复期间历史写入被锁定，调用方独占交出的所有嵌套数据，提交前收回来源会终止操作。恢复完成、失败、取消或释放最后一个句柄时会释放锁。保存允许读取已提交的栈，历史版本、生命周期或已读取命令的快照版本变化时放弃结果。项目在保存期间必须保持命令和序列化器返回的整张图稳定。框架无法观察从其他别名直接修改项目字段的行为。

历史替换完成后，操作先确定结果、释放锁并发送最终状态，再释放旧命令。旧命令的析构回调即使收回来源，也无法撤销已完成的提交。回调触发 `init()` 或 `dispose()` 会单独发布重置状态。含历史的全局恢复只在提交或回滚完成后同步最终历史，预检失败不通知。忙碌时请读取 `is_processing_operation`，操作结果以 `ok` 和 `rolled_back` 为准。架构恢复时，历史服务将候选保存在私有凭证中。只有整体核验通过才调用 `commit()` 发布。重置历史会清理旧命令的就绪订阅，恢复操作结束后同步实际栈。全局恢复另外使用[进程内回滚凭证](../../architecture/snapshots-infrastructure.md)保留原命令和快照共享关系。

整次预算从启动时生效，覆盖首次忙碌通知。监听器重置预算或解绑已取消的令牌都不能恢复本次操作的额度或提交资格。条目在最后复核时失效，结果仍指向该条目所在的栈和下标。

每次 `step(frame)` 都固定入口处的剩余步数和截止时间。发布前会按当前上限复核本次已计费的步数。回调收紧上限后，超过整次上限会失败，仅超过帧上限会暂停。调用 `reset()`、调高或清除上限都不能增加本次额度。只有帧预算耗尽时才返回 `pending`。若检查时整次期限也已过，操作当场失败并释放锁。下一次推进可分配新额度。

预算在协作检查点生效。提交前使用每个时钟最后一次读到的时间，同时核验整次与本帧期限。最后一次回调启用新期限或切换时钟时，缺少同源读数的期限也不允许本次提交。只超过本帧期限或无法核实本帧期限时保留旧状态，下一帧可继续。整次超时则终止操作。序列化器、构建器和依赖注入都是同步回调，项目需要控制单次开销。最终复核与双栈替换在同一次推进完成。独立保存可直接驱动历史操作。架构级异步快照默认同步冻结历史，也可[显式分帧保存全局状态](../../architecture/snapshots-infrastructure.md#显式分帧保存全局状态)。

独立保存读取已提交的栈，命令还在等待完成信号时也可用于检查历史。需要同时持久化 Model 时，调用[全局快照接口](../../architecture/snapshots-infrastructure.md#历史忙碌时保存)。三个全局入口都检查同一历史服务是否空闲且版本稳定。自定义服务必须提供只读的 `get_global_history_state()`。异步保存可以显式传入 `history_wait`，默认遇忙立即返回。
