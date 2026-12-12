# GFPngPreview

[API Reference](../index.md) / [Standard](../standard.md) / [类索引](index.md)

- 路径：`addons/gf/standard/utilities/assets/gf_png_preview.gd`
- 模块：`Standard`
- 继承：`RefCounted`
- API：`public`
- 类别：运行时服务 (`runtime_service`)
- 首次版本：`unreleased`

从本地 PNG 生成持有独立 RGBA8 字节的预览，可由项目 worker 调用。

## 成员概览

| 类型 | 名称 | 签名 |
|---|---|---|
| 方法 | [`load_preview`](#member-gfpngpreview-methods-load_preview) | `static func load_preview( path: String, max_edge: int, options: Dictionary = {} ) -> Dictionary:` |
| 方法 | [`load_preview_bytes`](#member-gfpngpreview-methods-load_preview_bytes) | `static func load_preview_bytes( bytes: PackedByteArray, max_edge: int, options: Dictionary = {} ) -> Dictionary:` |

## 方法

<a id="member-gfpngpreview-methods-load_preview"></a>

### `load_preview`

- API：`public`
- 首次版本：`unreleased`

```gdscript
static func load_preview( path: String, max_edge: int, options: Dictionary = {} ) -> Dictionary:
```

按最长边缩小，保持比例并限制解码内存。

参数：

| 名称 | 说明 |
|---|---|
| `path` | 本地 PNG 文件或可从 FileAccess 读取的项目资源。 |
| `max_edge` | 目标最长边，1 到 4096。 |
| `options` | 本次输入、解码和慢路径预算。 |

返回：预览或失败状态。

结构：

- `options`: max_file_bytes、max_source_pixels、max_full_decode_bytes、allow_full_decode 和可选 cancellation_token: GFCancellationToken。
- `return`: status 为 ok、io、invalid、unsupported、budget 或 cancelled。成功含 source_size、size、rgba8、backend。

<a id="member-gfpngpreview-methods-load_preview_bytes"></a>

### `load_preview_bytes`

- API：`public`
- 首次版本：`unreleased`

```gdscript
static func load_preview_bytes( bytes: PackedByteArray, max_edge: int, options: Dictionary = {} ) -> Dictionary:
```

缩小内存中的 PNG，不写临时文件。当前使用有预算的完整解码，禁用后返回 unsupported。

参数：

| 名称 | 说明 |
|---|---|
| `bytes` | 完整的 PNG 原始数据。 |
| `max_edge` | 最长边，1 到 4096。 |
| `options` | 文件大小预算应用于输入数组。 |

返回：与 load_preview 相同的报告。

结构：

- `options`: Dictionary，max_file_bytes、max_source_pixels、max_full_decode_bytes、allow_full_decode 和可选 cancellation_token。
- `return`: Dictionary，含 status，成功时另含 source_size、size、rgba8、backend。
