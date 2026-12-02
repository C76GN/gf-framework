# GFBatchedLogSink

[API Reference](../index.md) / [Standard](../standard.md) / [类索引](index.md)

- 路径：`addons/gf/standard/utilities/logging/gf_batched_log_sink.gd`
- 模块：`Standard`
- 继承：`GFLogSink`
- API：`public`
- 类别：运行时服务 (`runtime_service`)
- 首次版本：`3.17.0`

结构化日志批量转发 sink。 该 sink 只负责清洗、缓冲和分批，把获准发送的批次交给项目指定的接收方。 它不绑定任何远端服务、HTTP 协议或业务字段。

## 成员概览

| 类型 | 名称 | 签名 |
|---|---|---|
| 属性 | [`batch_size`](#member-gfbatchedlogsink-properties-batch_size) | `var batch_size: int = 20:` |
| 属性 | [`max_queue_size`](#member-gfbatchedlogsink-properties-max_queue_size) | `var max_queue_size: int = 500:` |
| 属性 | [`flush_interval_msec`](#member-gfbatchedlogsink-properties-flush_interval_msec) | `var flush_interval_msec: int = 1000:` |
| 属性 | [`omit_formatted_text`](#member-gfbatchedlogsink-properties-omit_formatted_text) | `var omit_formatted_text: bool = false` |
| 属性 | [`metadata`](#member-gfbatchedlogsink-properties-metadata) | `var metadata: Dictionary = {}` |
| 方法 | [`set_sender`](#member-gfbatchedlogsink-methods-set_sender) | `func set_sender(receiver: Callable, grant: GFReportDeliveryGrant) -> void:` |
| 方法 | [`get_report_redaction_profile`](#member-gfbatchedlogsink-methods-get_report_redaction_profile) | `func get_report_redaction_profile() -> String:` |
| 方法 | [`init`](#member-gfbatchedlogsink-methods-init) | `func init(_owner: Object) -> void:` |
| 方法 | [`write`](#member-gfbatchedlogsink-methods-write) | `func write(entry: Dictionary, source_grant: GFReportDeliveryGrant = null) -> void:` |
| 方法 | [`tick`](#member-gfbatchedlogsink-methods-tick) | `func tick(delta: float) -> void:` |
| 方法 | [`flush`](#member-gfbatchedlogsink-methods-flush) | `func flush() -> void:` |
| 方法 | [`flush_pending`](#member-gfbatchedlogsink-methods-flush_pending) | `func flush_pending(can_deliver: Callable = Callable()) -> void:` |
| 方法 | [`shutdown`](#member-gfbatchedlogsink-methods-shutdown) | `func shutdown() -> void:` |
| 方法 | [`release_resources`](#member-gfbatchedlogsink-methods-release_resources) | `func release_resources() -> void:` |
| 方法 | [`discard_pending`](#member-gfbatchedlogsink-methods-discard_pending) | `func discard_pending(source_grant: GFReportDeliveryGrant = null) -> void:` |
| 方法 | [`get_pending_count`](#member-gfbatchedlogsink-methods-get_pending_count) | `func get_pending_count() -> int:` |
| 方法 | [`get_dropped_count`](#member-gfbatchedlogsink-methods-get_dropped_count) | `func get_dropped_count() -> int:` |
| 方法 | [`get_debug_snapshot`](#member-gfbatchedlogsink-methods-get_debug_snapshot) | `func get_debug_snapshot() -> Dictionary:` |

## 属性

<a id="member-gfbatchedlogsink-properties-batch_size"></a>

### `batch_size`

- API：`public`

```gdscript
@export
var batch_size: int = 20:
```

每批最多包含的日志条数。

<a id="member-gfbatchedlogsink-properties-max_queue_size"></a>

### `max_queue_size`

- API：`public`

```gdscript
@export
var max_queue_size: int = 500:
```

队列最多保留的日志条数，超出时丢弃最旧条目。

<a id="member-gfbatchedlogsink-properties-flush_interval_msec"></a>

### `flush_interval_msec`

- API：`public`

```gdscript
@export
var flush_interval_msec: int = 1000:
```

自动 flush 间隔。设为 0 时只按 batch_size 或显式 flush。

<a id="member-gfbatchedlogsink-properties-omit_formatted_text"></a>

### `omit_formatted_text`

- API：`public`

```gdscript
@export
var omit_formatted_text: bool = false
```

是否在转发前移除 text 字段，减少重复载荷。

<a id="member-gfbatchedlogsink-properties-metadata"></a>

### `metadata`

- API：`public`

```gdscript
@export
var metadata: Dictionary = {}
```

发送时附加到批次外层的元数据。

结构：

- `metadata`: Dictionary[String, Variant] copied into each outgoing payload.

## 方法

<a id="member-gfbatchedlogsink-methods-set_sender"></a>

### `set_sender`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func set_sender(receiver: Callable, grant: GFReportDeliveryGrant) -> void:
```

将批次交给获准的接收方。更换接收方或授权时丢弃旧批次。

参数：

| 名称 | 说明 |
|---|---|
| `receiver` | 接收脱敏日志批次的项目回调。 |
| `grant` | 项目为接收方和 log_batch 用途签发的授权，null 关闭交付。 |

结构：

- `receiver`: Callable(payload: Dictionary) 返回含 ok: bool 和可选 accepted: int 的字典。

<a id="member-gfbatchedlogsink-methods-get_report_redaction_profile"></a>

### `get_report_redaction_profile`

- API：`public`
- 首次版本：`8.0.0`

```gdscript
func get_report_redaction_profile() -> String:
```

使用外发批量日志所需的 privacy 脱敏 profile。

返回：privacy profile 名称。

结构：

- `return`: String naming GFReportValueCodec.REDACTION_PROFILE_PRIVACY.

<a id="member-gfbatchedlogsink-methods-init"></a>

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

<a id="member-gfbatchedlogsink-methods-write"></a>

### `write`

- API：`public`
- 首次版本：`3.17.0`

```gdscript
func write(entry: Dictionary, source_grant: GFReportDeliveryGrant = null) -> void:
```

写入一条结构化日志。

参数：

| 名称 | 说明 |
|---|---|
| `entry` | 日志条目字典。 |
| `source_grant` | 来源按用途核准的授权。缓冲、重试期间保留原授权，实际交付前复核。null 表示来源未附加授权条件。 |

结构：

- `entry`: Dictionary log entry produced by GFLogUtility.

<a id="member-gfbatchedlogsink-methods-tick"></a>

### `tick`

- API：`public`
- 首次版本：`11.0.0`

```gdscript
func tick(delta: float) -> void:
```

推进间隔计时和发送回调留下的刷新请求。

参数：

| 名称 | 说明 |
|---|---|
| `delta` | 本帧时间增量（秒）；非有限或非正数不会推进状态。 |

<a id="member-gfbatchedlogsink-methods-flush"></a>

### `flush`

- API：`public`

```gdscript
func flush() -> void:
```

发送一批日志。回调中请求的后续刷新按有限批次处理，每批重新检查授权。

<a id="member-gfbatchedlogsink-methods-flush_pending"></a>

### `flush_pending`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func flush_pending(can_deliver: Callable = Callable()) -> void:
```

在授权有效且同步发送持续取得进展时排空批次。

参数：

| 名称 | 说明 |
|---|---|
| `can_deliver` | 每个批次调用接收方前重新检查的授权。 |

<a id="member-gfbatchedlogsink-methods-shutdown"></a>

### `shutdown`

- API：`public`
- 首次版本：`11.0.0`

```gdscript
func shutdown() -> void:
```

关闭当前发送绑定。持续有进展的批次跨帧排空后释放资源；失败或零确认会停止并保留待处理数量。

<a id="member-gfbatchedlogsink-methods-release_resources"></a>

### `release_resources`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func release_resources() -> void:
```

释放发送回调和授权，保留已授权排空失败后的待处理数量。

<a id="member-gfbatchedlogsink-methods-discard_pending"></a>

### `discard_pending`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func discard_pending(source_grant: GFReportDeliveryGrant = null) -> void:
```

撤权后丢弃尚未发送的批次。

参数：

| 名称 | 说明 |
|---|---|
| `source_grant` | 只清除此授权下的待发记录。null 清空整个接收器。 |

<a id="member-gfbatchedlogsink-methods-get_pending_count"></a>

### `get_pending_count`

- API：`public`

```gdscript
func get_pending_count() -> int:
```

获取队列中的日志数量。

返回：待发送日志数量。

<a id="member-gfbatchedlogsink-methods-get_dropped_count"></a>

### `get_dropped_count`

- API：`public`
- 首次版本：`3.17.0`

```gdscript
func get_dropped_count() -> int:
```

获取因队列容量、授权撤销或显式清理而丢弃的待发日志累计数。

返回：丢弃数量。

<a id="member-gfbatchedlogsink-methods-get_debug_snapshot"></a>

### `get_debug_snapshot`

- API：`public`
- 首次版本：`3.17.0`

```gdscript
func get_debug_snapshot() -> Dictionary:
```

获取调试快照。

返回：sink 状态字典。

结构：

- `return`: Dictionary with pending_count, dropped_count, failed_send_count, last_error, batch_size, max_queue_size, flush_interval_msec, and has_sender_callback.
