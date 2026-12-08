# GFTextPlaceholders

[API Reference](../index.md) / [Standard](../standard.md) / [类索引](index.md)

- 路径：`addons/gf/standard/foundation/text/gf_text_placeholders.gd`
- 模块：`Standard`
- 继承：`RefCounted`
- API：`public`
- 类别：运行时服务 (`runtime_service`)
- 首次版本：`unreleased`

按显示端使用的分隔符扫描占位符。奇数个紧邻的反斜杠转义一次。

## 成员概览

| 类型 | 名称 | 签名 |
|---|---|---|
| 方法 | [`next_segment`](#member-gftextplaceholders-methods-next_segment) | `static func next_segment( text: String, prefix: String, suffix: String, offset: int ) -> Vector3i:` |

## 方法

<a id="member-gftextplaceholders-methods-next_segment"></a>

### `next_segment`

- API：`public`
- 首次版本：`unreleased`

```gdscript
static func next_segment( text: String, prefix: String, suffix: String, offset: int ) -> Vector3i:
```

从指定字符偏移查找一个完整片段。

参数：

| 名称 | 说明 |
|---|---|
| `text` | 原始文本。 |
| `prefix` | 起始分隔符。 |
| `suffix` | 结束分隔符。 |
| `offset` | 开始搜索的字符偏移。 |

返回：x 为起点、y 为结束后位置、z 为转义标记。找不到时 x 为 -1。
