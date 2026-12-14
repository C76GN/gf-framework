# GFFileVersion

[API Reference](../index.md) / [Kernel](../kernel.md) / [类索引](index.md)

- 路径：`addons/gf/kernel/core/gf_file_version.gd`
- 模块：`Kernel`
- 继承：`RefCounted`
- API：`public`
- 类别：值对象 (`value_object`)
- 首次版本：`unreleased`

限量读取可信本地文件，使用同一文件句柄计算原始字节摘要并保留指定前缀。 不提供跨进程锁或原子快照保证。调用方负责授权与后续版本复核。

## 成员概览

| 类型 | 名称 | 签名 |
|---|---|---|
| 方法 | [`capture`](#member-gffileversion-methods-capture) | `static func capture( path: String, max_bytes: int, prefix_bytes: int = 0 ) -> Dictionary:` |

## 方法

<a id="member-gffileversion-methods-capture"></a>

### `capture`

- API：`public`
- 首次版本：`unreleased`

```gdscript
static func capture( path: String, max_bytes: int, prefix_bytes: int = 0 ) -> Dictionary:
```

同步读取并计算 SHA-256。只需要摘要时不保存正文，读取过程中发现长度变化则拒绝。

参数：

| 名称 | 说明 |
|---|---|
| `path` | 调用方授权的 FileAccess 路径。 |
| `max_bytes` | 总字节预算，1 字节至 256 MiB。 |
| `prefix_bytes` | 需要保留的开头字节数，非负且不超过 256 MiB。 |

返回：读取成功时返回独立的前缀、文件长度和原始字节摘要。

结构：

- `return`: Dictionary，含 ok 和 status。成功另含 size_bytes、sha256、prefix。失败状态为 budget、io、changed 或 hash_error。
