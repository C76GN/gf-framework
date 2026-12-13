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

## 在工作线程写入一个文件

`GFFileCommit.replace(path, bytes, previous_sha256)` 首版仅在 Windows 的本地盘符与 `user://` 路径启用。其他系统返回 `ERR_UNAVAILABLE`。项目负责授权、确认覆盖、确保目录可信并统一路径拼写。父目录必须存在。新内容最多 256 MiB，预留新内容、原件副本和目录项所需空间。允许中文文件名。工具写入 `res://` 或一次提交多个文件时使用 `GFArtifactWriteTransaction`。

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

压测使用 16 MiB 字节上限和 1048576 个节点上限，并开启重复键检查。在 Windows x86-64、Godot 4.7.2 headless、同期执行框架验证的环境下，读取 GF 的 API 索引（4,206,434 字节），三次独立进程的工作线程耗时中位数为 5.02 秒，进程工作集峰值最大约 143 MiB。将同一索引中的类记录重复组成顶层数组（16,776,966 字节）时，分别为 22.24 秒和 365 MiB。文件形状、引擎构建和设备都会影响结果。可用 `godot --headless --path . --script res://tools/benchmarks/json_document_import.gd -- <文件绝对路径>` 测量自己的文件。脚本输出线程耗时与 Godot 分配器计数，工作集取自系统进程计数器。

报告包含 `ok`、`data`、`source_path`、`size_bytes`、`error_kind`、`error` 和四项实际预算。成功的 `data` 为项目允许的容器，失败为 `null`。无效策略返回 `invalid_options`，根不符返回 `invalid_root_type`，四种超限依次为 `payload_too_large`、`nesting_too_deep`、`too_many_nodes` 和 `string_too_long`。打开失败、读取或 UTF-8 失败、JSON 解析失败分别由 `open_failed`、`read_failed`、`parse_failed` 标识。

默认采用同名成员最后一个值。设置 `reject_duplicate_members` 后，同一对象中的重复解码名会返回 `duplicate_member` 和第二处的字符偏移，包括由不同转义写成的相同键。设置 `include_content_sha256` 可取得本次完整原文的摘要，原文未读全时摘要为空。原始 NUL、解码成 U+0000 的字符串和非有限数值均被拒绝。GF Variant 标记的还原与后续遍历预算由上层 codec 负责。

`GFDependencyGraphTools` 提供字符串 ID 依赖图的依赖优先排序、缺失依赖记录和循环路径诊断。依赖 ID 输入会过滤空值、裁剪空白并去重。扩展 manifest、内容包和项目工具可以复用同一套轻量机制，但具体节点类型、启用策略和版本约束仍留在调用方。

`GFProjectSettingsTools` 提供 ProjectSettings 默认值、缺失键初始值和 Inspector 属性信息注册辅助。它只负责稳定声明设置键，不读取业务含义，也不自动保存 `project.godot`；插件、扩展或项目工具仍应自行决定何时保存设置。

## API Reference

完整类、方法和信号列表见 [Kernel API Reference](../reference/api/kernel.md)。
