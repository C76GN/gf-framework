# GFUIReviewReplay

[API Reference](../index.md) / [Tools](../tools.md) / [类索引](index.md)

- 路径：`addons/gf/tools/ui_review/editor/gf_ui_review_replay.gd`
- 模块：`Tools`
- 继承：`RefCounted`
- API：`public`
- 类别：工具 API (`tool_api`)
- 首次版本：`unreleased`

在指定样例所属视口回放操作并核对状态图。

## 成员概览

| 类型 | 名称 | 签名 |
|---|---|---|
| 方法 | [`run`](#member-gfuireviewreplay-methods-run) | `static func run(fixture: Node, plan: Dictionary) -> Dictionary:` |

## 方法

<a id="member-gfuireviewreplay-methods-run"></a>

### `run`

- API：`public`
- 首次版本：`unreleased`

```gdscript
static func run(fixture: Node, plan: Dictionary) -> Dictionary:
```

逐步等待目标状态及焦点。可直接从项目 GUT 调用，使用 await 等待结果。

参数：

| 名称 | 说明 |
|---|---|
| `fixture` | 已入树且实现 get_ui_review_state 的样例根节点。 |
| `plan` | 状态边与执行顺序。 |

返回：所有操作成功且每条声明的边均已访问时通过。

结构：

- `plan`: Dictionary，edges 最多 256 项，每项含 from、to、target，可选 action、focus 和 1 至 120 的 wait_frames。route 最多 512 步。
- `return`: Dictionary，含 ok、status、visited、missing、trace 和可选 step。
