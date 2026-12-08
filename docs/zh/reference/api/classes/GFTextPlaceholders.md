# GFTextPlaceholders

[API Reference](../index.md) / [Standard](../standard.md) / [类索引](index.md)

- 路径：`addons/gf/standard/foundation/text/gf_text_placeholders.gd`
- 模块：`Standard`
- 继承：`RefCounted`
- API：`public`
- 类别：运行时服务 (`runtime_service`)
- 首次版本：`unreleased`

以项目选择的语法扫描原始模板，偏移和区间均以 Unicode 字符计数。

## 成员概览

| 类型 | 名称 | 签名 |
|---|---|---|
| 枚举 | [`EscapePolicy`](#member-gftextplaceholders-enums-escapepolicy) | `enum EscapePolicy` |
| 方法 | [`next_segment`](#member-gftextplaceholders-methods-next_segment) | `static func next_segment( text: String, prefix: String, suffix: String, offset: int, escape_policy: EscapePolicy = EscapePolicy.NONE ) -> Vector3i:` |

## 枚举

<a id="member-gftextplaceholders-enums-escapepolicy"></a>

### `EscapePolicy`

- API：`public`
- 首次版本：`unreleased`

```gdscript
enum EscapePolicy {
	## 保留原文中的反斜杠。
	NONE,
	## 允许转义完整占位符与反斜杠。
	BACKSLASH,
}
```

默认将反斜杠作为普通字符。BACKSLASH 允许转义完整占位符和反斜杠本身。

## 方法

<a id="member-gftextplaceholders-methods-next_segment"></a>

### `next_segment`

- API：`public`
- 首次版本：`unreleased`

```gdscript
static func next_segment( text: String, prefix: String, suffix: String, offset: int, escape_policy: EscapePolicy = EscapePolicy.NONE ) -> Vector3i:
```

返回原文中下一个需要处理的半开区间。未匹配的分隔符和普通反斜杠保留原文。

参数：

| 名称 | 说明 |
|---|---|
| `text` | 原始文本。 |
| `prefix` | 起始分隔符。 |
| `suffix` | 结束分隔符。 |
| `offset` | 开始扫描的字符偏移。 |
| `escape_policy` | 解析模板时使用的转义策略。 |

返回：x、y 为原文起点和结束后位置。z 为 0 时解析占位符，1 时去掉区间开头一个反斜杠并保留其余字面文本。结束时 x 为 -1。
