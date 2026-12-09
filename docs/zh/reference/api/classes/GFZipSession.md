# GFZipSession

[API Reference](../index.md) / [Extensions / Archive](../extensions-archive.md) / [类索引](index.md)

- 路径：`addons/gf/extensions/archive/runtime/gf_zip_session.gd`
- 模块：`Extensions / Archive`
- 继承：`RefCounted`
- API：`public`
- 类别：运行时句柄 (`runtime_handle`)
- 首次版本：`unreleased`

绑定到创建线程的有界只读 ZIP 快照。读取结束后在同一线程显式关闭。

## 成员概览

| 类型 | 名称 | 签名 |
|---|---|---|
| 方法 | [`open`](#member-gfzipsession-methods-open) | `static func open( path: String, limits: Dictionary = {}, expected_identity: Dictionary = {} ) -> Dictionary:` |
| 方法 | [`get_files`](#member-gfzipsession-methods-get_files) | `func get_files() -> PackedStringArray:` |
| 方法 | [`read_entry`](#member-gfzipsession-methods-read_entry) | `func read_entry(path: String, max_bytes: int = -1) -> Dictionary:` |
| 方法 | [`get_inspection`](#member-gfzipsession-methods-get_inspection) | `func get_inspection() -> Dictionary:` |
| 方法 | [`close`](#member-gfzipsession-methods-close) | `func close() -> Error:` |

## 方法

<a id="member-gfzipsession-methods-open"></a>

### `open`

- API：`public`
- 首次版本：`unreleased`

```gdscript
static func open( path: String, limits: Dictionary = {}, expected_identity: Dictionary = {} ) -> Dictionary:
```

校验归档和预算后打开私有快照。

参数：

| 名称 | 说明 |
|---|---|
| `path` | 本地归档路径。 |
| `limits` | 归档大小、条目数、解压量与路径预算。 |
| `expected_identity` | 可选输入身份。 |

返回：打开结果。

结构：

- `limits`: max_archive_bytes、max_entry_count、max_entry_compressed_bytes、max_entry_uncompressed_bytes、max_total_uncompressed_bytes、max_path_length、max_path_depth。
- `expected_identity`: size_bytes 和 sha256。
- `return`: 成功返回 ok、session。失败返回 issue_code、error 和 inspection。

<a id="member-gfzipsession-methods-get_files"></a>

### `get_files`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func get_files() -> PackedStringArray:
```

列出快照中的条目名。

返回：独立的名称数组。

<a id="member-gfzipsession-methods-read_entry"></a>

### `read_entry`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func read_entry(path: String, max_bytes: int = -1) -> Dictionary:
```

在创建线程消费一个条目。

参数：

| 名称 | 说明 |
|---|---|
| `path` | 预检通过的归档内路径。 |
| `max_bytes` | 本次最大实际字节数。-1 使用会话限额，0 不启动读取，更小的负数无效。预算拒绝后可重试。 |

返回：读取结果。

结构：

- `return`: ok、bytes、declared_size_bytes、actual_size_bytes、error 和 error_code。

<a id="member-gfzipsession-methods-get_inspection"></a>

### `get_inspection`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func get_inspection() -> Dictionary:
```

返回中央目录预检结果。

返回：独立的诊断报告。

结构：

- `return`: ok、entries、issue_codes 和预算统计。

<a id="member-gfzipsession-methods-close"></a>

### `close`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func close() -> Error:
```

在打开会话的线程关闭快照并归还容量。

返回：清理结果。
