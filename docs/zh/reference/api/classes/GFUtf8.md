# GFUtf8

[API Reference](../index.md) / [Kernel](../kernel.md) / [类索引](index.md)

- 路径：`addons/gf/kernel/core/gf_utf8.gd`
- 模块：`Kernel`
- 继承：`RefCounted`
- API：`public`
- 类别：运行时服务 (`runtime_service`)
- 首次版本：`unreleased`

只验证 Unicode 标量的 UTF-8 编码。原始零字节由具体格式处理。

## 成员概览

| 类型 | 名称 | 签名 |
|---|---|---|
| 方法 | [`is_decodable_text`](#member-gfutf8-methods-is_decodable_text) | `static func is_decodable_text(bytes: PackedByteArray) -> bool:` |
| 方法 | [`is_valid`](#member-gfutf8-methods-is_valid) | `static func is_valid(bytes: PackedByteArray) -> bool:` |

## 方法

<a id="member-gfutf8-methods-is_decodable_text"></a>

### `is_decodable_text`

- API：`public`
- 首次版本：`unreleased`

```gdscript
static func is_decodable_text(bytes: PackedByteArray) -> bool:
```

检查 UTF-8 编码及 Godot 字符串无法保留的原始零字节。允许编码签名，是否保留由文本协议决定。

参数：

| 名称 | 说明 |
|---|---|
| `bytes` | 要转换为文本的完整字节。 |

返回：编码合法且不含零字节时返回 true，空输入合法。

<a id="member-gfutf8-methods-is_valid"></a>

### `is_valid`

- API：`public`
- 首次版本：`unreleased`

```gdscript
static func is_valid(bytes: PackedByteArray) -> bool:
```

验证整个字节序列，不创建解码字符串。空输入合法。

参数：

| 名称 | 说明 |
|---|---|
| `bytes` | 原始输入。 |

返回：截断、过长编码、代理区或超出 Unicode 上限时为 false。
