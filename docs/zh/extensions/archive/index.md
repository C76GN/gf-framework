# 有界 ZIP 会话

在扩展管理器中启用 GF Archive 后，导出的游戏可枚举和读取本地 ZIP 快照。打开时可固定文件字节数及 SHA-256。中央目录预检和条目读取使用同一个私有快照，原文件随后替换也不影响该会话。

```gdscript
var result := GFZipSession.open(path, {"max_entry_count": 4, "max_total_uncompressed_bytes": 65536})
if not result.ok:
	return
var session: GFZipSession = result.session
for entry: Dictionary in session.get_inspection().entries:
	if entry.is_directory:
		continue
	var read := session.read_entry(entry.path, 16384)
	if not read.ok:
		break
	consume_bytes(entry.path, read.bytes)
var close_error := session.close()
```

`get_files()` 和 `get_inspection().entries` 都包含显式目录条目。目录没有可读取的文件内容。示例根据 `is_directory` 跳过目录，文件读取失败时仍结束循环并关闭会话。

在创建线程读取和关闭。每个条目最多消费一次，单项及累计额度同时生效。项目负责解释内容、决定是否导入及何时发布。XLSX 制作工具按需装载同一读取器；可独立部署 CSV 和 JSON 工具。


`GFZipSession` 持有快照的读取资格。关闭后重新读取会返回失败报告。


`read_entry(path, max_bytes)` 的单次额度和会话剩余额度同时生效。`-1` 使用会话限额，`0` 禁止启动读取，即使是空条目也会返回 `ERR_OUT_OF_MEMORY`。小于 `-1` 返回 `ERR_INVALID_PARAMETER`。额度不足会保留条目，调整额度后可重试。读取空的 DEFLATE 条目时，也会核实压缩流已完整结束。合法空文件返回成功和空字节，压缩流损坏返回 `ERR_FILE_CORRUPT`。
