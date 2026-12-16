# 序列化与恢复

## 保存命令数据

自 `1.1.0` 起，`GFCommandHistoryUtility` 支持将整个撤销/重做栈序列化为纯数据，以便存入玩家存档文件。

```gdscript
var history := Gf.get_utility(GFCommandHistoryUtility) as GFCommandHistoryUtility
var saved_data_array: Array = history.serialize_history()
# 将 saved_data_array 使用 GFStorageUtility 等方式写入你的存档文件
```

若要定制序列化结构，`GFUndoableCommand` 子类应覆盖 `serialize() -> Dictionary`。如果未提供，框架默认只提取其 `get_snapshot()` 作为数据。调用 `mark_custom_undo_ready()` 会清除已存快照。若需持久化这类命令，请在 `serialize()` 中保存自有撤销数据，并在构建器中校验和还原它们。

## 校验存档并恢复历史

离线恢复示例显式使用 `try_set_snapshot_blocking()` 隔离无环纯数据并保留共享容器，拒绝运行时引用及循环。项目若把历史导出为 JSON 等值树格式，需要自行编码和重建共享关系。框架允许保存 `null`，因此捕获成功无法证明存档字段存在。下面的项目约定 `TakeDamageCommand.serialize()` 保存类型和受伤前的非负整数生命值，例如 `{"type": "TakeDamage", "snapshot": {"hp": 25}}`。构建器先检查字段存在性和业务形态，再执行捕获。

使用 `deserialize_history()` 或 `deserialize_full_history()` 时，项目提供构建器还原具体命令。历史工具在注入依赖后检查每条命令，并在替换历史前复查全部候选。任一条目的快照仍在捕获、已取消或失败时，整次恢复被拒绝，原撤销栈和重做栈保持不变。若命令已用独立的差量或逆操作替代失败的快照，须先调用 `mark_custom_undo_ready()`。从未请求快照的命令仍由构建器保证可撤销。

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

history.deserialize_history(saved_data_array, command_builder)
```

`GFCommandHistoryUtility.max_history_size` 默认为 `1024`。当历史数量超过限制时，最早的操作会被移除以释放内存。
