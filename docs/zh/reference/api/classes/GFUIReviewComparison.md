# GFUIReviewComparison

[API Reference](../index.md) / [Tools](../tools.md) / [类索引](index.md)

- 路径：`addons/gf/tools/ui_review/editor/gf_ui_review_comparison.gd`
- 模块：`Tools`
- 继承：`RefCounted`
- API：`public`
- 类别：工具 API (`tool_api`)
- 首次版本：`unreleased`

比较同尺寸未压缩图像的 RGBA8 通道，原图保持不变。

## 成员概览

| 类型 | 名称 | 签名 |
|---|---|---|
| 方法 | [`compare_images`](#member-gfuireviewcomparison-methods-compare_images) | `static func compare_images(actual: Image, baseline: Dictionary) -> Dictionary:` |

## 方法

<a id="member-gfuireviewcomparison-methods-compare_images"></a>

### `compare_images`

- API：`public`
- 首次版本：`unreleased`

```gdscript
static func compare_images(actual: Image, baseline: Dictionary) -> Dictionary:
```

统计任一通道超过阈值的像素，每个像素只计一次。

参数：

| 名称 | 说明 |
|---|---|
| `actual` | 当前截图，最多 8388608 像素。 |
| `baseline` | 基线图与容差。 |

返回：变化像素数未超出限额时 ok 为 true。

结构：

- `baseline`: Dictionary，image 为 Image，tolerance 为 0 至 255 的整数，allowed_pixels 为非负整数，默认均为零。
- `return`: Dictionary，含 ok、status，比较完成时还含 changed、total、peak。
