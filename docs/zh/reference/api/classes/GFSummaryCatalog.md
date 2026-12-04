# GFSummaryCatalog

[API Reference](../index.md) / [Standard](../standard.md) / [类索引](index.md)

- 路径：`addons/gf/standard/utilities/storage/gf_summary_catalog.gd`
- 模块：`Standard`
- 继承：`RefCounted`
- API：`public`
- 类别：运行时服务 (`runtime_service`)
- 首次版本：`unreleased`

在独立命名的记录上枚举、投影和缓存有界摘要。 每个实例绑定一组来源和投影回调，所有目录调用在同一拥有线程上执行。回调可以挂起。 新刷新使旧刷新失效，已经发出的来源操作可以结束，只有最新的完整结果会替换已发布快照。

## 成员概览

| 类型 | 名称 | 签名 |
|---|---|---|
| 方法 | [`create`](#member-gfsummarycatalog-methods-create) | `static func create( enumerate_keys: Callable, read_summary: Callable, max_rows: int = 256, max_summary_bytes: int = 1048576 ) -> GFSummaryCatalog:` |
| 方法 | [`refresh`](#member-gfsummarycatalog-methods-refresh) | `func refresh() -> Dictionary:` |
| 方法 | [`cancel_refresh`](#member-gfsummarycatalog-methods-cancel_refresh) | `func cancel_refresh() -> bool:` |
| 方法 | [`get_snapshot`](#member-gfsummarycatalog-methods-get_snapshot) | `func get_snapshot() -> Dictionary:` |

## 方法

<a id="member-gfsummarycatalog-methods-create"></a>

### `create`

- API：`public`
- 首次版本：`unreleased`

```gdscript
static func create( enumerate_keys: Callable, read_summary: Callable, max_rows: int = 256, max_summary_bytes: int = 1048576 ) -> GFSummaryCatalog:
```

为固定来源和投影创建目录。项目可以使用存储查询、普通文件或内存记录。

参数：

| 名称 | 说明 |
|---|---|
| `enumerate_keys` | 接受 GFSummaryCatalogListing 并返回 Error 的回调。成功空集合返回 OK。 |
| `read_summary` | 接受 key: String、remaining_bytes: int，返回成功摘要、非 OK 的 Error 或 null 表示预算不足。可在同一拥有线程恢复异步读取。 |
| `max_rows` | 每次刷新最多保留的记录数，必须为正整数。 |
| `max_summary_bytes` | 每次刷新最多保留的摘要载荷总字节数，必须为正整数。 |

返回：配置有效时返回新目录，否则返回 null。

结构：

- `read_summary`: 成功返回含 summary: PackedByteArray 与可选 revision: String 的 Dictionary。revision 应来自实际读到的内容。编码和内容校验由项目决定。

<a id="member-gfsummarycatalog-methods-refresh"></a>

### `refresh`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func refresh() -> Dictionary:
```

刷新摘要，按照枚举顺序串行读取。相同的非空已核验版本复用缓存。 即使来源为空或不完整，也区分枚举成功、失败和被更新的刷新替代。打开条目时项目仍应重读正文。

返回：当前调用的独立结果，来源可能挂起时调用方应 await。

结构：

- `return`: Dictionary，含 status: String、error: int、summary_bytes: int、rows: Array[Dictionary]。status 为 complete、incomplete、failed、cancelled。行含 key: String、status: String (checked/cached/unreadable)、summary: PackedByteArray、revision: String、error: int。只有 complete 发布。failed 和 cancelled 的行为空。

<a id="member-gfsummarycatalog-methods-cancel_refresh"></a>

### `cancel_refresh`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func cancel_refresh() -> bool:
```

使活动刷新失效并释放暂存行。已经开始的来源读取在完成时收到 cancelled 结果。

返回：有刷新被取消时返回 true。

<a id="member-gfsummarycatalog-methods-get_snapshot"></a>

### `get_snapshot`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func get_snapshot() -> Dictionary:
```

取得最近完整刷新发布的独立快照。

返回：首次发布前为 unavailable，成功发布空集合也会返回 complete。

结构：

- `return`: Dictionary，含 status: String、error: int、summary_bytes: int 与 rows: Array[Dictionary]。行结构与 refresh 相同。
