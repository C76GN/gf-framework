# GFFrameIntervalSeries

[API Reference](../index.md) / [Standard](../standard.md) / [类索引](index.md)

- 路径：`addons/gf/standard/utilities/debug/gf_frame_interval_series.gd`
- 模块：`Standard`
- 继承：`RefCounted`
- API：`public`
- 类别：值对象 (`value_object`)
- 首次版本：`unreleased`

按采样顺序保存定长的正整数微秒帧间隔，按需统计分位数和连续慢帧窗口。 调用方选定时钟、采样边界和预算，并在同一线程串行记录与读取。

## 成员概览

| 类型 | 名称 | 签名 |
|---|---|---|
| 枚举 | [`Boundary`](#member-gfframeintervalseries-enums-boundary) | `enum Boundary` |
| 常量 | [`MAX_CAPACITY`](#member-gfframeintervalseries-constants-max_capacity) | `const MAX_CAPACITY: int = 65536` |
| 方法 | [`create`](#member-gfframeintervalseries-methods-create) | `static func create(capacity: int) -> GFFrameIntervalSeries:` |
| 方法 | [`summarize_archived`](#member-gfframeintervalseries-methods-summarize_archived) | `static func summarize_archived( intervals_us: PackedInt64Array, boundaries: PackedByteArray, window_frames: int, budget_us: int, known_missing: int = 0 ) -> Dictionary:` |
| 方法 | [`record_interval_us`](#member-gfframeintervalseries-methods-record_interval_us) | `func record_interval_us(interval_us: int) -> bool:` |
| 方法 | [`break_continuity`](#member-gfframeintervalseries-methods-break_continuity) | `func break_continuity(known_missing: int = 0) -> bool:` |
| 方法 | [`summarize`](#member-gfframeintervalseries-methods-summarize) | `func summarize(window_frames: int, budget_us: int) -> Dictionary:` |
| 方法 | [`record_operation`](#member-gfframeintervalseries-methods-record_operation) | `func record_operation( interval_us: int, budget_us: int, operation: String, scene: String = "" ) -> bool:` |
| 方法 | [`get_timeline`](#member-gfframeintervalseries-methods-get_timeline) | `func get_timeline(limit: int = 120) -> Array[Dictionary]:` |
| 方法 | [`compare_with`](#member-gfframeintervalseries-methods-compare_with) | `func compare_with( baseline: GFFrameIntervalSeries, window_frames: int, budget_us: int ) -> Dictionary:` |
| 方法 | [`get_peak_timeline`](#member-gfframeintervalseries-methods-get_peak_timeline) | `func get_peak_timeline(columns: int) -> Array[Dictionary]:` |

## 枚举

<a id="member-gfframeintervalseries-enums-boundary"></a>

### `Boundary`

- API：`public`
- 首次版本：`unreleased`

```gdscript
enum Boundary {
	## 本行接续上一有效间隔所在的连续段。
	CONTINUE,
	## 在本行之前切断连续性；有效间隔从本行开始一个新段。
	START,
	## 跳过本行并切断连续性，下一有效行开始新段。跳过的行不计为非法间隔。
	SKIP,
}
```

归档行的连续性标志，由采样时钟的所有者生成。跳过的行也会切断窗口。

## 常量

<a id="member-gfframeintervalseries-constants-max_capacity"></a>

### `MAX_CAPACITY`

- API：`public`
- 首次版本：`unreleased`

```gdscript
const MAX_CAPACITY: int = 65536
```

可配置的最大保留间隔数，限制环形缓冲和摘要临时数组的大小。

## 方法

<a id="member-gfframeintervalseries-methods-create"></a>

### `create`

- API：`public`
- 首次版本：`unreleased`

```gdscript
static func create(capacity: int) -> GFFrameIntervalSeries:
```

创建固定容量序列并一次分配记录空间。

参数：

| 名称 | 说明 |
|---|---|
| `capacity` | 保留的间隔数，取值 1 至 MAX_CAPACITY。 |

返回：可记录的空序列。容量无效或分配失败时返回 null。

<a id="member-gfframeintervalseries-methods-summarize_archived"></a>

### `summarize_archived`

- API：`public`
- 首次版本：`unreleased`

```gdscript
static func summarize_archived( intervals_us: PackedInt64Array, boundaries: PackedByteArray, window_frames: int, budget_us: int, known_missing: int = 0 ) -> Dictionary:
```

同步汇总已采集的整数间隔。排序使用独立工作列，输入始终归调用方所有。

参数：

| 名称 | 说明 |
|---|---|
| `intervals_us` | 按采样顺序排列的微秒间隔，最多 MAX_CAPACITY 行。非正数计为拒绝并切断窗口。 |
| `boundaries` | 每行一个 Boundary。START 在本行前切段。SKIP 跳过本行并切段，跳过行不计为拒绝。 |
| `window_frames` | 最慢连续窗口的正整数帧数。 |
| `budget_us` | 非负微秒预算。 |
| `known_missing` | 调用方根据时钟和帧编号确定的漏采总数，须非负。暂停和跳过本身不推算漏采数。 |

返回：与 summarize 相同的摘要。capacity 为原始行数与 1 的较大者，evicted_count 为零。

结构：

- `return`: Dictionary。成功字段见 summarize。另含输入列从零起、两端包含的最慢窗口行号（并列取最早） max_window_start_row、max_window_end_row，均为 int，无完整窗口时均为 null。失败含 ok=false 和 error。长度、标记或漏采总数无效为 invalid_archive，查询无效为 invalid_query，工作列分配失败为 allocation_failed，总微秒溢出为 duration_overflow。

<a id="member-gfframeintervalseries-methods-record_interval_us"></a>

### `record_interval_us`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func record_interval_us(interval_us: int) -> bool:
```

记录一段相邻采样边界之间的耗时。写满后覆盖最旧项。非正间隔会计入拒绝数并切断连续性。

参数：

| 名称 | 说明 |
|---|---|
| `interval_us` | 同一单调时钟测得的正整数微秒差值。 |

返回：记录成功返回 true。未创建缓冲或间隔无效返回 false。

<a id="member-gfframeintervalseries-methods-break_continuity"></a>

### `break_continuity`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func break_continuity(known_missing: int = 0) -> bool:
```

在暂停、采样源切换或漏采时开始新的连续段。旧样本继续参与分位数统计。

参数：

| 名称 | 说明 |
|---|---|
| `known_missing` | 已知漏采的间隔数。未知数量或主动暂停传 0，负数无效。 |

返回：接受断点返回 true。未创建缓冲或参数无效返回 false 并保留原状态。

<a id="member-gfframeintervalseries-methods-summarize"></a>

### `summarize`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func summarize(window_frames: int, budget_us: int) -> Dictionary:
```

按最近秩统计保留样本的 P95 与 P99，并扫描各连续段中耗时最大的完整窗口。

参数：

| 名称 | 说明 |
|---|---|
| `window_frames` | 一个完整窗口所需的相邻间隔数，必须为正数。 |
| `budget_us` | 非负微秒预算，仅严格超过预算的间隔计入 over_budget_count。 |

返回：以微秒为单位的独立摘要。空序列的分位数和均值、没有完整窗口时的窗口耗时均为 null。

结构：

- `return`: Dictionary。成功含 ok=true、capacity、sample_count、total_us、mean_us、p95_us、p99_us、over_budget_count、max_window_us，以及饱和于 int64 最大值的累计 evicted_count、missing_count、rejected_count。失败仅含 ok=false 和 error，值为 unprepared、invalid_query、allocation_failed 或 duration_overflow。

<a id="member-gfframeintervalseries-methods-record_operation"></a>

### `record_operation`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func record_operation( interval_us: int, budget_us: int, operation: String, scene: String = "" ) -> bool:
```

记录耗时。超过预算时保留调用方提供的操作与场景标签，各截取前 96 个字符，不采集输入内容。

参数：

| 名称 | 说明 |
|---|---|
| `interval_us` | 微秒间隔。 |
| `budget_us` | 非负微秒预算。 |
| `operation` | 项目操作标记。 |
| `scene` | 可选场景标记。 |

返回：是否成功记录间隔。

<a id="member-gfframeintervalseries-methods-get_timeline"></a>

### `get_timeline`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func get_timeline(limit: int = 120) -> Array[Dictionary]:
```

导出最近若干帧，可与故障日志一起留存。序号从 0 开始，断点不拼接。

参数：

| 名称 | 说明 |
|---|---|
| `limit` | 最多输出的样本数，非正值返回空数组。 |

返回：按采样顺序独立复制的帧记录。

结构：

- `return`: Array[Dictionary]，每行含 index、interval_us、segment_start 和可选的 operation、scene、budget_us。

<a id="member-gfframeintervalseries-methods-compare_with"></a>

### `compare_with`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func compare_with( baseline: GFFrameIntervalSeries, window_frames: int, budget_us: int ) -> Dictionary:
```

用相同窗口和预算比较两个保留区。分位数始终由全部保留样本计算。

参数：

| 名称 | 说明 |
|---|---|
| `baseline` | 对照序列。 |
| `window_frames` | 连续帧数。 |
| `budget_us` | 每帧预算。 |

返回：差值为当前减对照。缺少样本或连续窗口时不提供比较结论。

结构：

- `return`: Dictionary，ok 为 bool，成功含 current、baseline、delta 和 over_budget_rate_delta。

<a id="member-gfframeintervalseries-methods-get_peak_timeline"></a>

### `get_peak_timeline`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func get_peak_timeline(columns: int) -> Array[Dictionary]:
```

将整个保留区等分为指定数量的时间轴列，每列选耗时最大的第一帧。保留列内断点标记。

参数：

| 名称 | 说明 |
|---|---|
| `columns` | 最大列数。非正值不生成预览。 |

返回：按时间顺序排列的峰值，供绘图使用。

结构：

- `return`: Array[Dictionary]，除 get_timeline 字段外含 first_index、last_index 和 contains_break。
