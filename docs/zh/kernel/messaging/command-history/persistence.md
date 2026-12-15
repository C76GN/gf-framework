# 序列化与恢复

自 `1.1.0` 起，`GFCommandHistoryUtility` 支持将整个撤销/重做栈序列化为纯数据，以便存入玩家存档文件。

```gdscript
var history := Gf.get_utility(GFCommandHistoryUtility) as GFCommandHistoryUtility
var saved_data_array: Array = history.serialize_history()
# 将 saved_data_array 使用 GFStorageUtility 等方式写入你的存档文件
```

若要定制序列化结构，`GFUndoableCommand` 子类应覆盖 `serialize() -> Dictionary`。如果未提供，框架默认只提取其 `get_snapshot()` 作为数据。调用 `mark_custom_undo_ready()` 会清除已存快照。若需持久化这类命令，请在 `serialize()` 中保存自有撤销数据，并在构建器中校验和还原它们。

离线恢复示例显式使用 `try_set_snapshot_blocking()` 隔离无环纯数据并保留共享容器，拒绝运行时引用及循环。项目若把历史导出为 JSON 等值树格式，需要自行编码和重建共享关系。构建器要检查结果中的 `ok`，失败时返回 `null`，避免把缺失快照的命令加入历史。

反序列化历史记录时，框架层不感知具体 Command 类型，需要外部传入构建器实现控制反转。

```gdscript
var history := Gf.get_utility(GFCommandHistoryUtility) as GFCommandHistoryUtility

# 仅重建项目认可的命令类型及其快照，不在恢复构建器中再次执行业务操作。
var command_builder = func(data: Dictionary) -> GFUndoableCommand:
	var cmd_type = data.get("type", "")
	if cmd_type == "TakeDamage":
		var c = TakeDamageCommand.new()
		var saved := c.try_set_snapshot_blocking(data.get("snapshot", null))
		return c if saved.ok else null
	return null

history.deserialize_history(saved_data_array, command_builder)
```

`GFCommandHistoryUtility.max_history_size` 默认为 `1024`。当历史数量超过限制时，最早的操作会被移除以释放内存。
