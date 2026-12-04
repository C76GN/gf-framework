# GFExtensionToolContribution

[API Reference](../index.md) / [Kernel](../kernel.md) / [类索引](index.md)

- 路径：`addons/gf/kernel/extension/gf_extension_tool_contribution.gd`
- 模块：`Kernel`
- 继承：`RefCounted`
- API：`public`
- 类别：协议与扩展点 (`protocol`)
- 首次版本：`8.0.0`

扩展编辑器工具贡献文件的稳定 schema 解析器。 该类型只定义贡献文件协议，不负责加载脚本、验证资源存在性或管理编辑器生命周期。

## 成员概览

| 类型 | 名称 | 签名 |
|---|---|---|
| 常量 | [`SCHEMA_VERSION`](#member-gfextensiontoolcontribution-constants-schema_version) | `const SCHEMA_VERSION: int = 5` |
| 常量 | [`PATH_FIELDS`](#member-gfextensiontoolcontribution-constants-path_fields) | `const PATH_FIELDS: Array[String] = [ 	"access_generator_extension_paths", 	"debugger_plugin_paths", 	"editor_action_paths", 	"editor_dock_paths", 	"editor_window_paths", 	"editor_receiver_paths", 	"editor_inspector_paths", 	"editor_text_catalog_paths", 	"export_plugin_paths", 	"gltf_document_extension_paths", 	"import_plugin_paths", ]` |
| 常量 | [`ALLOWED_FIELDS`](#member-gfextensiontoolcontribution-constants-allowed_fields) | `const ALLOWED_FIELDS: Array[String] = [ 	"task_records", 	"resource_action_records", 	"schema_version", 	"extension_id", 	"access_generator_extension_paths", 	"debugger_plugin_paths", 	"editor_action_paths", 	"editor_dock_paths", 	"editor_window_paths", 	"editor_receiver_paths", 	"editor_inspector_paths", 	"editor_text_catalog_paths", 	"export_plugin_paths", 	"gltf_document_extension_paths", 	"import_plugin_paths", ]` |
| 方法 | [`parse_dictionary`](#member-gfextensiontoolcontribution-methods-parse_dictionary) | `static func parse_dictionary( data: Dictionary, expected_extension_id: String = "", extension_root: String = "" ) -> Dictionary:` |

## 常量

<a id="member-gfextensiontoolcontribution-constants-schema_version"></a>

### `SCHEMA_VERSION`

- API：`public`
- 首次版本：`8.0.0`

```gdscript
const SCHEMA_VERSION: int = 5
```

当前支持的贡献文件 schema 版本。

<a id="member-gfextensiontoolcontribution-constants-path_fields"></a>

### `PATH_FIELDS`

- API：`public`
- 首次版本：`8.0.0`

```gdscript
const PATH_FIELDS: Array[String] = [
	"access_generator_extension_paths",
	"debugger_plugin_paths",
	"editor_action_paths",
	"editor_dock_paths",
	"editor_window_paths",
	"editor_receiver_paths",
	"editor_inspector_paths",
	"editor_text_catalog_paths",
	"export_plugin_paths",
	"gltf_document_extension_paths",
	"import_plugin_paths",
]
```

所有可声明的工具贡献路径字段。

<a id="member-gfextensiontoolcontribution-constants-allowed_fields"></a>

### `ALLOWED_FIELDS`

- API：`public`
- 首次版本：`8.0.0`

```gdscript
const ALLOWED_FIELDS: Array[String] = [
	"task_records",
	"resource_action_records",
	"schema_version",
	"extension_id",
	"access_generator_extension_paths",
	"debugger_plugin_paths",
	"editor_action_paths",
	"editor_dock_paths",
	"editor_window_paths",
	"editor_receiver_paths",
	"editor_inspector_paths",
	"editor_text_catalog_paths",
	"export_plugin_paths",
	"gltf_document_extension_paths",
	"import_plugin_paths",
]
```

工具贡献文件允许的全部顶层字段。

## 方法

<a id="member-gfextensiontoolcontribution-methods-parse_dictionary"></a>

### `parse_dictionary`

- API：`public`
- 首次版本：`8.0.0`

```gdscript
static func parse_dictionary( data: Dictionary, expected_extension_id: String = "", extension_root: String = "" ) -> Dictionary:
```

校验并规范化一个工具贡献字典。 v3 起支持任务和资源动作，v4 增加随包词表，v5 增加独立工具窗口、动作入口和资源脚本类筛选。未知字段、其他 schema、错误扩展 ID、非数组路径字段、 非字符串或空路径都会使报告失败。

参数：

| 名称 | 说明 |
|---|---|
| `data` | 待校验的 JSON object 数据。 |
| `expected_extension_id` | 非空时要求 contribution 的 extension_id 与其一致。 |
| `extension_root` | 扩展所在的 res:// 目录。如提供，视图用途按解析后的完整路径判重。 |

返回：schema 校验报告。

结构：

- `data`: Dictionary，字段必须属于 ALLOWED_FIELDS。
- `return`: Dictionary，含 ok: bool、data: Dictionary、errors: Array[String]。成功时 data 含 schema_version: int、extension_id: String 和该版本支持的路径字段（去空白、去重的字符串数组，省略时为空）。v4 新增 editor_text_catalog_paths，v2/v3 拒绝并省略该字段。v5 新增 editor_window_paths 和 editor_receiver_paths，旧版拒绝并省略。v3 起含 task_records、resource_action_records: Array[Dictionary]（省略时为空），v2 拒绝并省略这些字段。每项均含 owner_package_id: String（默认 extension_id）、source_id: String（owner_package_id:本地来源 ID）、title: String（去首尾空白）、description: String（默认空）、keywords: 字符串数组（默认空）、group: String（默认“常用”）、page_path: String（保留声明路径，须匹配同一 owner 的 editor_dock_paths、editor_window_paths 或 editor_receiver_paths）、action_id: String（任务默认空）。资源动作另要求 action_id 非空，并含 resource_types: 非空字符串数组（仅 Resource、PackedScene、Texture2D、AudioStream、Font、Material、Mesh、Script）、max_selection: int（1 到 100，默认 1）。v5 记录可含 placements: Array[String]；资源动作可按 resource_classes: Array[String] 匹配脚本类。失败时 errors 非空，data 可能只含部分结果。
