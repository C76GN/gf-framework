# GFJsonDocumentReader

[API Reference](../index.md) / [Kernel](../kernel.md) / [类索引](index.md)

- 路径：`addons/gf/kernel/core/gf_json_document_reader.gd`
- 模块：`Kernel`
- 继承：`RefCounted`
- API：`public`
- 类别：运行时服务 (`runtime_service`)
- 首次版本：`unreleased`

按调用方声明的根类型与工作预算读取普通 JSON 文档。 文件在分配读取缓冲前检查字节数。词法扫描在 Godot 创建对象树前限制容器深度、 节点数和单字符串长度。每次调用拥有独立状态，可在后台线程同步使用。

## 成员概览

| 类型 | 名称 | 签名 |
|---|---|---|
| 枚举 | [`Root`](#member-gfjsondocumentreader-enums-root) | `enum Root` |
| 方法 | [`parse_bytes`](#member-gfjsondocumentreader-methods-parse_bytes) | `static func parse_bytes( bytes: PackedByteArray, roots: Root, options: Dictionary = {} ) -> Dictionary:` |
| 方法 | [`parse_text`](#member-gfjsondocumentreader-methods-parse_text) | `static func parse_text( text: String, roots: Root, options: Dictionary = {} ) -> Dictionary:` |
| 方法 | [`read_file`](#member-gfjsondocumentreader-methods-read_file) | `static func read_file( path: String, roots: Root, options: Dictionary = {} ) -> Dictionary:` |

## 枚举

<a id="member-gfjsondocumentreader-enums-root"></a>

### `Root`

- API：`public`
- 首次版本：`unreleased`

```gdscript
enum Root {
	## 只接受对象。
	OBJECT,
	## 只接受数组。
	ARRAY,
	## 接受对象或数组。
	OBJECT_OR_ARRAY,
}
```

项目为该文件类型声明的合法顶层容器。

## 方法

<a id="member-gfjsondocumentreader-methods-parse_bytes"></a>

### `parse_bytes`

- API：`public`
- 首次版本：`unreleased`

```gdscript
static func parse_bytes( bytes: PackedByteArray, roots: Root, options: Dictionary = {} ) -> Dictionary:
```

读取内存中的 UTF-8 JSON，先限制字节数，再验证编码并解析。

参数：

| 名称 | 说明 |
|---|---|
| `bytes` | 已经取得的完整原始字节。 |
| `roots` | 允许的根容器。 |
| `options` | 与 read_file 相同的预算和解析选项。 |

返回：来源路径为空，摘要来自完整、预算内的原始字节。

结构：

- `options`: Dictionary，支持 max_bytes、max_depth、max_nodes、max_string_chars、exact_integers、reject_duplicate_members 和 include_content_sha256。
- `return`: Dictionary，字段和错误分类与 read_file 一致。error_code 为稳定细分码，成功时为空串。

<a id="member-gfjsondocumentreader-methods-parse_text"></a>

### `parse_text`

- API：`public`
- 首次版本：`unreleased`

```gdscript
static func parse_text( text: String, roots: Root, options: Dictionary = {} ) -> Dictionary:
```

解析已经驻留内存的文本。文件输入应使用 read_file 以在分配前限制读取量。

参数：

| 名称 | 说明 |
|---|---|
| `text` | 普通 JSON 文本。 |
| `roots` | 此文档允许的根容器。 |
| `options` | 本次读取的预算与成员名策略。 |

返回：读取结果和实际采用的预算，失败优先检查 error_code，未知码按 error_kind 回退。error 仅供诊断。

结构：

- `options`: Dictionary。四项预算均可单独设为正整数。max_bytes 默认 1048576 个 UTF-8 字节。max_depth 默认 64 层，根容器为第 1 层。max_nodes 默认 131072，每个容器、标量值和对象成员名各计一个节点。max_string_chars 默认 1048576，按每个键或字符串解码后的 Unicode 码点数计量。exact_integers、reject_duplicate_members 与 include_content_sha256 均为可选 bool，默认 false。
- `return`: Dictionary 包含 ok、data、source_path、size_bytes、error_kind、error_code、error 及四项 max_* 预算。data 成功为 Dictionary 或 Array，失败为 null。请求 include_content_sha256 时另含同一份完整原文的 content_sha256。预算无效返回 invalid_options，超过上限分别返回 payload_too_large、nesting_too_deep、too_many_nodes 或 string_too_long。语法或非有限数值为 parse_failed。exact_integers 下超出 int64 的整数为 number_out_of_range。稳定细分码见 read_file。

<a id="member-gfjsondocumentreader-methods-read_file"></a>

### `read_file`

- API：`public`
- 首次版本：`unreleased`

```gdscript
static func read_file( path: String, roots: Root, options: Dictionary = {} ) -> Dictionary:
```

在一次文件打开中取得原文、可选摘要与解析结果。文件长度变化或短读返回 read_failed。 三个入口均先检查选项和输入，再检查词法预算、语法和数值。根类型错误优先于重复成员。 error_code 成功时为空串。选项错误为 invalid_policy、invalid_budget 或 unknown_option。 文件和编码错误为 file_open_failed、file_read_failed、file_changed 或 utf8_invalid。 预算超限为 byte_limit、nesting_depth_limit、node_limit 或 string_length_limit。 格式错误为 raw_nul_byte、escaped_nul_character、invalid_number、number_unrepresentable、 number_not_finite 或 parse_failed。精确整数越界为 integer_out_of_range。 根和重名错误分别为 invalid_root_type 和 duplicate_member。未知细分码按 error_kind 回退。

参数：

| 名称 | 说明 |
|---|---|
| `path` | 普通文件、res:// 或 user:// 路径。 |
| `roots` | 此文件类型允许的根容器。 |
| `options` | 本次读取的预算、重复成员名与原文摘要策略。 |

返回：带规范化来源路径、实际字节数和错误分类的读取结果。

结构：

- `options`: Dictionary，与 parse_text 使用相同的 max_bytes、max_depth、max_nodes、max_string_chars、reject_duplicate_members、exact_integers 和 include_content_sha256，默认预算相同。
- `return`: Dictionary，与 parse_text 相同。未取得完整原文时请求的 content_sha256 为空。打开失败为 open_failed，无效 UTF-8 或短读为 read_failed。语法或非有限数值为 parse_failed，根类型不符为 invalid_root_type，严格模式重复键为 duplicate_member，exact_integers 下超出 int64 的整数为 number_out_of_range。
