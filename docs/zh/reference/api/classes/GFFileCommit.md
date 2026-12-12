# GFFileCommit

[API Reference](../index.md) / [Kernel](../kernel.md) / [类索引](index.md)

- 路径：`addons/gf/kernel/core/gf_file_commit.gd`
- 模块：`Kernel`
- 继承：`RefCounted`
- API：`public`
- 类别：运行时服务 (`runtime_service`)
- 首次版本：`unreleased`

为独占的本地文件写入完整字节并核实替换结果。 只适用于调用方已授权的可信目录，所有写入者须遵守同一路径的独占约定。 不提供跨进程条件写入、仅创建、崩溃恢复或掉电持久性保证。

## 成员概览

| 类型 | 名称 | 签名 |
|---|---|---|
| 方法 | [`replace`](#member-gffilecommit-methods-replace) | `static func replace( path: String, bytes: PackedByteArray, previous_sha256: String = "" ) -> Dictionary:` |

## 方法

<a id="member-gffilecommit-methods-replace"></a>

### `replace`

- API：`public`
- 首次版本：`unreleased`

```gdscript
static func replace( path: String, bytes: PackedByteArray, previous_sha256: String = "" ) -> Dictionary:
```

在已存在的父目录中暂存、回读并替换文件。可从工作线程同步调用。

参数：

| 名称 | 说明 |
|---|---|
| `path` | user:// 或已授权的本地绝对路径。目标不存在时允许写入。 |
| `bytes` | 最多 256 MiB，调用期间不要修改。 |
| `previous_sha256` | 非空时要求原件与小写摘要一致。检查不构成原子比较交换。 |

返回：state 为 committed 时内容已经核实。unknown 必须人工核对。recovery_dir 非空时保留现场。

结构：

- `return`: Dictionary，含 state: StringName、error: Error、recovery_dir: String。工作目录中 next 为新文件，previous 为原件副本。
