# GFLogSink

[API Reference](../index.md) / [Standard](../standard.md) / [类索引](index.md)

- 路径：`addons/gf/standard/utilities/logging/gf_log_sink.gd`
- 模块：`Standard`
- 继承：`RefCounted`
- API：`public`
- 类别：协议与扩展点 (`protocol`)
- 首次版本：`3.17.0`

日志输出 sink 基类。 项目可以继承该类，把 GFLogUtility 的结构化日志条目写入 JSONL、 远端采集、编辑器面板或其他自定义目标。Sink 不拥有日志工具生命周期， 通过 init、write、flush_pending 和 release_resources 管理接收和关闭。

## 成员概览

| 类型 | 名称 | 签名 |
|---|---|---|
| 方法 | [`get_report_redaction_profile`](#member-gflogsink-methods-get_report_redaction_profile) | `func get_report_redaction_profile() -> String:` |
| 方法 | [`init`](#member-gflogsink-methods-init) | `func init(_owner: Object) -> void:` |
| 方法 | [`write`](#member-gflogsink-methods-write) | `func write(_entry: Dictionary, _source_grant: GFReportDeliveryGrant = null) -> void:` |
| 方法 | [`tick`](#member-gflogsink-methods-tick) | `func tick(_delta: float) -> void:` |
| 方法 | [`flush`](#member-gflogsink-methods-flush) | `func flush() -> void:` |
| 方法 | [`discard_pending`](#member-gflogsink-methods-discard_pending) | `func discard_pending(_source_grant: GFReportDeliveryGrant = null) -> void:` |
| 方法 | [`flush_pending`](#member-gflogsink-methods-flush_pending) | `func flush_pending(can_deliver: Callable = Callable()) -> void:` |
| 方法 | [`release_resources`](#member-gflogsink-methods-release_resources) | `func release_resources() -> void:` |
| 方法 | [`shutdown`](#member-gflogsink-methods-shutdown) | `func shutdown() -> void:` |
| 方法 | [`_can_flush`](#member-gflogsink-methods-_can_flush) | `func _can_flush(can_deliver: Callable) -> bool:` |

## 方法

<a id="member-gflogsink-methods-get_report_redaction_profile"></a>

### `get_report_redaction_profile`

- API：`public`
- 首次版本：`8.0.0`

```gdscript
func get_report_redaction_profile() -> String:
```

获取该输出边界使用的报告脱敏 profile。 默认采用 privacy。本地受控的诊断 sink 可覆盖为 debug。

返回：GFReportValueCodec REDACTION_PROFILE_* 常量之一。

结构：

- `return`: String naming one GFReportValueCodec redaction profile.

<a id="member-gflogsink-methods-init"></a>

### `init`

- API：`public`

```gdscript
func init(_owner: Object) -> void:
```

初始化 sink。

参数：

| 名称 | 说明 |
|---|---|
| `_owner` | 持有该 sink 的日志工具。 |

<a id="member-gflogsink-methods-write"></a>

### `write`

- API：`public`
- 首次版本：`3.17.0`

```gdscript
func write(_entry: Dictionary, _source_grant: GFReportDeliveryGrant = null) -> void:
```

写入一条结构化日志。

参数：

| 名称 | 说明 |
|---|---|
| `_entry` | 日志条目字典。 |
| `_source_grant` | 来源按用途核准的授权。缓冲、重试期间保留原授权，实际交付前复核。null 表示来源未附加授权条件。 |

结构：

- `_entry`: Dictionary log entry produced by GFLogUtility.

<a id="member-gflogsink-methods-tick"></a>

### `tick`

- API：`public`
- 首次版本：`11.0.0`

```gdscript
func tick(_delta: float) -> void:
```

推进依赖时间的 sink 行为。

参数：

| 名称 | 说明 |
|---|---|
| `_delta` | 本帧时间增量（秒）。 |

<a id="member-gflogsink-methods-flush"></a>

### `flush`

- API：`public`

```gdscript
func flush() -> void:
```

刷新尚未写出的缓冲。

<a id="member-gflogsink-methods-discard_pending"></a>

### `discard_pending`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func discard_pending(_source_grant: GFReportDeliveryGrant = null) -> void:
```

撤权时释放尚未交付的记录，不调用发送方。有缓冲的接收器应实现此操作。

参数：

| 名称 | 说明 |
|---|---|
| `_source_grant` | 只清除此授权下的待发记录。null 清空整个接收器。 |

<a id="member-gflogsink-methods-flush_pending"></a>

### `flush_pending`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func flush_pending(can_deliver: Callable = Callable()) -> void:
```

排空可交付的数据。分批输出的实现必须在每次调用接收方前重新检查授权。

参数：

| 名称 | 说明 |
|---|---|
| `can_deliver` | 可选的无参数授权检查，返回 bool。空 Callable 使用接收器自身的授权。 |

<a id="member-gflogsink-methods-release_resources"></a>

### `release_resources`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func release_resources() -> void:
```

释放由所有者托管的文件和回调。实现此钩子时不得向接收方投递数据。

<a id="member-gflogsink-methods-shutdown"></a>

### `shutdown`

- API：`public`

```gdscript
func shutdown() -> void:
```

排空待交付数据后释放内部资源。

<a id="member-gflogsink-methods-_can_flush"></a>

### `_can_flush`

- API：`protected`
- 首次版本：`unreleased`

```gdscript
func _can_flush(can_deliver: Callable) -> bool:
```

接收器排空前验证调用方提供的授权，只接受布尔真值。

参数：

| 名称 | 说明 |
|---|---|
| `can_deliver` | 返回 bool 的无参数授权回调。空 Callable 使用接收器自身授权。 |

返回：当前是否允许继续投递。
