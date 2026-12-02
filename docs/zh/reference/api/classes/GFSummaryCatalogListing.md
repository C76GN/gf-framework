# GFSummaryCatalogListing

[API Reference](../index.md) / [Standard](../standard.md) / [类索引](index.md)

- 路径：`addons/gf/standard/utilities/storage/gf_summary_catalog_listing.gd`
- 模块：`Standard`
- 继承：`RefCounted`
- API：`public`
- 类别：运行时句柄 (`runtime_handle`)
- 首次版本：`unreleased`

单次摘要目录枚举的有界收集器。 枚举回调按展示顺序写入项目拥有的稳定字符串键。可选 revision 是该键当前内容的版本凭据。 枚举结束或刷新被替代后，收集器停止接收条目。

## 成员概览

| 类型 | 名称 | 签名 |
|---|---|---|
| 方法 | [`get_limit`](#member-gfsummarycataloglisting-methods-get_limit) | `func get_limit() -> int:` |
| 方法 | [`add`](#member-gfsummarycataloglisting-methods-add) | `func add(key: String, revision: String = "") -> bool:` |
| 方法 | [`mark_incomplete`](#member-gfsummarycataloglisting-methods-mark_incomplete) | `func mark_incomplete() -> void:` |

## 方法

<a id="member-gfsummarycataloglisting-methods-get_limit"></a>

### `get_limit`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func get_limit() -> int:
```

取得来源查询可用的行数上限。

返回：最大行数，可用于有界来源的分页或查询参数。

<a id="member-gfsummarycataloglisting-methods-add"></a>

### `add`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func add(key: String, revision: String = "") -> bool:
```

添加一个稳定逻辑键，保留来源顺序。键的内容不作为文件路径解释。

参数：

| 名称 | 说明 |
|---|---|
| `key` | 非空且在本次枚举内唯一的字符串。 |
| `revision` | 可选的内容版本。空值表示本行应重新读取。 |

返回：已接收返回 true。超限会标记不完整，空键或重复键会使整次枚举失败。

<a id="member-gfsummarycataloglisting-methods-mark_incomplete"></a>

### `mark_incomplete`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func mark_incomplete() -> void:
```

来源省略了查询范围内的记录时显式声明截断，可用于分页或存储查询返回的完整性标志。
