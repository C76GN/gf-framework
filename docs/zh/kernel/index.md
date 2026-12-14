# Kernel 总览

## 在初始化之前读取数据

在网络接收或归档解包之后直接用 `GFJsonDocumentReader.parse_bytes()`。字节入口和 `read_file()` 共享根类型、重复成员、精确整数、最大深度和节点预算。摘要覆盖原始字节，内存入口的 `source_path` 为空。`max_bytes` 限制转换之前的字节数，单个字符串的长度按解码后的 Unicode 码点计。`GFUtf8.is_valid(bytes)` 可用于非 JSON 数据，它接受合法的零字节。文本解码前可用 `GFUtf8.is_decodable_text(bytes)` 检查编码和嵌入的零字节。GFByteCursor 读取 UTF-8 失败时保留原位置。GFSourceTextLoader 的文件和自定义字节入口会拒绝包含零字节的文本，避免截断后继续计算摘要。JSON 文档入口还会拒绝表示 U+0000 的转义。

```gdscript
var result := GFJsonDocumentReader.parse_bytes(
	packet,
	GFJsonDocumentReader.Root.OBJECT,
	{
		"max_bytes": 65536,
		"reject_duplicate_members": true,
		"exact_integers": true,
		"include_content_sha256": true,
	}
)
if result.ok:
	consume_document(result.data)
else:
	show_error(result.error_kind)
```

## 校验文件版本

对已授权的路径调用 `GFFileVersion.capture(path, max_bytes, prefix_bytes)`。`max_bytes` 可设为 1 字节至 256 MiB。默认只计算 SHA-256，可指定保留最多 256 MiB 的文件头。成功后读取 `size_bytes`、`sha256` 和 `prefix`。摘要覆盖全部原始字节。读取失败、超出预算或检测到长度变化时检查 `status`。该同步操作不会锁定文件，无法排除并发的等长覆盖。执行写操作前仍需重新核对版本。

## 在工作线程写入一个文件

`GFFileCommit.replace(path, bytes, previous_sha256)` 支持 Windows 本地盘符和桌面平台的 `user://` 路径，Linux 与 macOS 的单斜线绝对路径为实验支持，仍需在目标文件系统上验证。其他系统返回 `ERR_UNAVAILABLE`。项目负责授权、确认覆盖、确保目录可信并统一路径拼写。父目录必须存在。新内容最多 256 MiB，预留新内容、原件副本和目录项所需空间。允许中文文件名。工具写入 `res://` 或一次提交多个文件时使用 `GFArtifactWriteTransaction`。

```gdscript
var result := GFFileCommit.replace("user://layout.json", encoded, last_digest)
if result.state == &"committed":
	mark_saved()
elif result.state == &"unknown":
	request_reconciliation()
else:
	show_write_failure(result.error)
if not result.recovery_dir.is_empty():
	record_recovery_path(result.recovery_dir)
```

传空摘要表示允许直接替换，也能在目标缺失时写入。非空摘要可发现读后变化，无法消除最后一次检查与提交之间的竞态。调用方须独占目标及其父目录变更权。临时目录与目标同盘，重复取得同一个暂存目录会失败。写入后回读摘要、复制并核对已有原件、提交后核对目标。看到 `unknown`、调用方超时或残留目录时，先检查目标、`previous` 和 `next`。禁止盲目重试或递归删除。这里没有仅创建、并发条件替换、进程崩溃或掉电持久性承诺。


Kernel 是 GF 的运行内核，负责全局入口、架构容器、生命周期、事件、命令、查询、场景桥接、依赖解析和编辑器基础设施。它只放框架启动与运行所必需的契约和机制，不依赖标准库或可选扩展的具体实现。

## 阅读入口

- [架构容器](architecture/index.md)：`Gf`、`GFArchitecture`、层级边界、装配诊断、五层分工、编辑器访问器和内核基础设施。
- [生命周期、装配与依赖](lifecycle/index.md)：Installer、依赖 DAG、四阶段激活、异步关闭、热模块事务、局部上下文和 Controller 初始化。
- [消息、事件、命令与查询](messaging/index.md)：事件系统、命令、查询、规则和命令历史。
- [场景桥接、Controller 与数据绑定](scene-controller/index.md)：`GFController`、System 更新、绑定属性和局部响应式组合。

## 使用边界

需要被 Kernel 直接识别的能力应收敛为内核契约。纯算法和数据结构放入 Foundation；默认稳定服务放入 Standard Utilities；可选原子能力放入 Extensions；项目玩法、SDK 适配和跨扩展组合留给项目代码或独立插件。

## 通用内核工具

`GFPathTools` 提供纯字符串层面的路径规范化、根目录裁剪、路径集合去重、相对路径和排除路径匹配，不访问文件系统，也不解释资源业务语义。它用于让扩展发现、内容包、资源注册表、音频扫描和目录监听共享一致的路径边界判断。

`GFJsonDocumentReader` 读取普通 JSON。项目为每种文件明确声明允许的根类型。`Root.OBJECT` 适合清单，`Root.ARRAY` 适合记录表，需要接受两种格式时使用 `Root.OBJECT_OR_ARRAY`。文件使用 `read_file()`，驻留文本使用 `parse_text()`。

```gdscript
var report: Dictionary = GFJsonDocumentReader.read_file(
	"res://data/levels.json",
	GFJsonDocumentReader.Root.ARRAY,
	{ "max_bytes": 16 * 1024 * 1024 }
)
if report.ok:
	var levels: Array = report.data
```

| 预算 | 默认上限 | 计量单位 |
| --- | ---: | --- |
| `max_bytes` | 1 MiB | 实际输入的 UTF-8 字节数 |
| `max_depth` | 64 | 对象和数组的嵌套层数，根容器为 1 |
| `max_nodes` | 131072 | 每个容器、标量值和对象成员名各计一个 |
| `max_string_chars` | 1048576 | 每个键或字符串解码后的 Unicode 码点数，转义的代理对计一个 |

每项预算可单独指定正整数。上例将这个文件的字节上限提高到 16 MiB，节点上限仍为 131072。文件先检查长度，词法扫描在 Godot 构造对象树之前核对深度、节点数与字符串长度。读取和解析是同步操作，可放在项目的后台线程。进程峰值内存还包括解码文本和对象树的开销。内容字段、依赖关系与业务身份由导入器校验。

以下是引入分块校验前的历史测量。压测使用 16 MiB 字节上限和 1048576 个节点上限，并开启重复键检查。在 Windows x86-64、Godot 4.7.2 headless、同期执行框架验证的环境下，读取 GF 的 API 索引（4,206,434 字节），三次独立进程的工作线程耗时中位数为 5.02 秒，进程工作集峰值最大约 143 MiB。将同一索引中的类记录重复组成顶层数组（16,776,966 字节）时，分别为 22.24 秒和 365 MiB。文件形状、引擎构建和设备都会影响结果。可用 `godot --headless --path . --script res://tools/benchmarks/json_document_import.gd -- <文件绝对路径>` 测量自己的文件。脚本输出线程耗时与 Godot 分配器计数，工作集取自系统进程计数器。

**JSON 读取结果与错误码**

文件、原始字节和驻留文本的报告都包含 `ok`、`data`、`source_path`、`size_bytes`、`error_kind`、`error_code`、`error` 和四项实际预算。成功时三个错误字段均为空串。失败时 `data` 为 `null`。优先用 `error_code` 选择具体处理方式，遇到未知码按 `error_kind` 回退。`error` 供人阅读，内容可能随诊断改进而变化。

| error_kind | error_code | 如何处理 |
| --- | --- | --- |
| `invalid_options` | `unknown_option`、`invalid_policy`、`invalid_budget` | 检查选项名称、根或开关类型、正整数预算 |
| `open_failed` | `file_open_failed` | 检查路径和读取权限 |
| `read_failed` | `file_read_failed`、`file_changed` | 发生读取错误，或前后长度、实读字节数不符。文件稳定后可重新读取 |
| `read_failed` | `utf8_invalid` | 检查文件或字节的 UTF-8 编码 |
| `payload_too_large` | `byte_limit` | 检查 UTF-8 字节预算 |
| `nesting_too_deep` | `nesting_depth_limit` | 检查嵌套层数 |
| `too_many_nodes` | `node_limit` | 检查节点总数，成员名也要计数 |
| `string_too_long` | `string_length_limit` | 检查解码后的单个键或字符串 |
| `parse_failed` | `raw_nul_byte`、`escaped_nul_character` | 去掉原始零字节或解码为 U+0000 的转义 |
| `parse_failed` | `invalid_number`、`number_unrepresentable`、`number_not_finite` | 分别检查数字语法、归一化后的指数范围、浮点有限性 |
| `parse_failed` | `parse_failed` | 检查其他 JSON 语法错误 |
| `number_out_of_range` | `integer_out_of_range` | 精确整数模式下整数超出 int64 范围，检查 `pointer` 和 `span` |
| `invalid_root_type` | `invalid_root_type` | 检查文档根与调用方声明是否一致 |
| `duplicate_member` | `duplicate_member` | 检查同一对象内解码后相同的键，包括不同的转义写法 |

默认使用同名成员的最后一个值。开启 `reject_duplicate_members` 时，先验证输入、预算、语法和数值，再检查根类型，最后报告第一个重名位置。普通模式在诊断中提供第二处键的字符偏移，精确整数模式提供 JSON Pointer 和源码范围。例如要求对象根时，`[{"x":1,"x":2}]` 返回 `invalid_root_type`，`{"x":1,"x":}` 返回 `parse_failed`。

`include_content_sha256` 请求完整、预算内原文的 SHA-256。内容无效也可有摘要。零字节输入返回空内容的摘要和 `parse_failed`。未读全或超预算时摘要为空串。文件入口只核对长度和实读数量，无法判断同长度的并发替换。GF Variant 标记的还原与后续遍历预算由上层 codec 负责。

`GFDependencyGraphTools` 提供字符串 ID 依赖图的依赖优先排序、缺失依赖记录和循环路径诊断。依赖 ID 输入会过滤空值、裁剪空白并去重。扩展 manifest、内容包和项目工具可以复用同一套轻量机制，但具体节点类型、启用策略和版本约束仍留在调用方。

`GFProjectSettingsTools` 提供 ProjectSettings 默认值、缺失键初始值和 Inspector 属性信息注册辅助。它只负责稳定声明设置键，不读取业务含义，也不自动保存 `project.godot`；插件、扩展或项目工具仍应自行决定何时保存设置。

## API Reference

完整类、方法和信号列表见 [Kernel API Reference](../reference/api/kernel.md)。
