# GFImageHeader

[API Reference](../index.md) / [Standard](../standard.md) / [类索引](index.md)

- 路径：`addons/gf/standard/utilities/assets/gf_image_header.gd`
- 模块：`Standard`
- 继承：`RefCounted`
- API：`public`
- 类别：运行时服务 (`runtime_service`)
- 首次版本：`unreleased`

限量探测 PNG、JPEG 的编码尺寸，不分配像素，不证明完整可解码。

## 成员概览

| 类型 | 名称 | 签名 |
|---|---|---|
| 方法 | [`read_file`](#member-gfimageheader-methods-read_file) | `static func read_file(path: String, options: Dictionary = {}) -> Dictionary:` |
| 方法 | [`probe`](#member-gfimageheader-methods-probe) | `static func probe( bytes: PackedByteArray, offset: int = 0, length: int = -1, options: Dictionary = {} ) -> Dictionary:` |

## 方法

<a id="member-gfimageheader-methods-read_file"></a>

### `read_file`

- API：`public`
- 首次版本：`unreleased`

```gdscript
static func read_file(path: String, options: Dictionary = {}) -> Dictionary:
```

读取至多指定前缀，不遍历图像数据。

参数：

| 名称 | 说明 |
|---|---|
| `path` | FileAccess 可读取的图片路径。 |
| `options` | 文件、扫描和解码前尺寸预算。 |

返回：只报告编码像素，不应用方向元数据。

结构：

- `options`: Dictionary，正整数 max_file_bytes、max_scan_bytes、max_source_pixels 和 max_dimension，默认分别为 64 MiB、1 MiB、67108864 和 65536。
- `return`: Dictionary，status 为 ok、io、truncated、invalid、unsupported 或 budget。成功含 format 与 size。

<a id="member-gfimageheader-methods-probe"></a>

### `probe`

- API：`public`
- 首次版本：`unreleased`

```gdscript
static func probe( bytes: PackedByteArray, offset: int = 0, length: int = -1, options: Dictionary = {} ) -> Dictionary:
```

在容器内只读指定范围，不复制整个区间。JPEG 最多扫描 4 MiB。

参数：

| 名称 | 说明 |
|---|---|
| `bytes` | 原始字节或容器。 |
| `offset` | 图像起点。 |
| `length` | 区间长度，-1 表示至末尾。 |
| `options` | 与 read_file 相同，文件长度预算应用于区间。 |

返回：成功含格式与编码尺寸。遇到扫描上限与实际截断时分别报告。

结构：

- `options`: Dictionary，支持 max_file_bytes、max_scan_bytes、max_dimension、max_source_pixels。
- `return`: Dictionary，status 为 StringName，成功时 format 为 png 或 jpeg，size 为 Vector2i。
