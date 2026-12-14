# GFSpatialCanvasRectCursor

[API Reference](../index.md) / [Standard](../standard.md) / [类索引](index.md)

- 路径：`addons/gf/standard/utilities/spatial_canvas/gf_spatial_canvas_rect_cursor.gd`
- 模块：`Standard`
- 继承：`RefCounted`
- API：`public`
- 类别：运行时句柄 (`runtime_handle`)
- 首次版本：`unreleased`

在固定画布索引修订上分步枚举可见条目。每个游标独立消费，未完成的空页仍可继续。

## 成员概览

| 类型 | 名称 | 签名 |
|---|---|---|
| 方法 | [`read_page`](#member-gfspatialcanvasrectcursor-methods-read_page) | `func read_page(max_work: int = 256, max_results: int = 128) -> Dictionary:` |

## 方法

<a id="member-gfspatialcanvasrectcursor-methods-read_page"></a>

### `read_page`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func read_page(max_work: int = 256, max_results: int = 128) -> Dictionary:
```

推进一次无序枚举。条目变更或画布被释放后，未完成的游标返回 stale，应丢弃已有结果。 more 页允许为空。非法预算不改变进度。完成后再次读取返回空的 done 页。

参数：

| 名称 | 说明 |
|---|---|
| `max_work` | 本页最多访问的节点与条目总数，1 至 65536。 |
| `max_results` | 本页最多返回的 ID 数，1 至 16384。 |

返回：本次独立的枚举页。

结构：

- `return`: Dictionary，status 为 more、done、stale 或 invalid_budget，nodes_visited 与 items_examined 分别为本页访问的节点和条目数，两者之和不超过 max_work，ids 为 PackedStringArray。
