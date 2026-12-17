# Config Pipeline 结构化表格布局

对具有嵌套结构或多行集合的 CSV / XLSX，显式设置 `parse_options.layout`。布局阶段只还原 Dictionary / Array；标量转换、默认值、枚举和多态判别仍由[结构化类型定义](../../standard/utilities/io/config-remote-outbox/config-provider/provider-schema/schema-declaration.md)负责。复杂表应提供显式 `source.schema`。

任务创建、保存与执行入口见 [Config Pipeline 导表工具包](config-pipeline.md)。

## 多行集合示例

```gdscript
source.parse_options = {
	"layout": {
		"header_rows": [1],
		"record_key_column": 1,
		"columns": [
			{ "column": 1, "path": ["id"] },
			{ "column": 2, "path": ["name"] },
		],
		"collections": [
			{
				"kind": "array",
				"path": ["effects"],
				"columns": [
					{ "column": 3, "path": ["kind"] },
					{ "column": 4, "path": ["amount"] },
				],
			},
		],
	},
}
```

对应表格：

| id | name | kind | amount |
| --- | --- | --- | --- |
| 1 | Pulse | Damage | 12 |
| | | Damage | 8 |
| 2 | Burst | Damage | 30 |

第一条记录产生两个 `effects` 元素。集合里的 `kind` 是普通字段，由多态类型定义选择具体结构。空单元格表示缺失，不自动创建额外 `null` 字段；需要显式空字符串时可设置非空的 `layout.empty_string_token`。

## 布局规则

- `orientation` 为 `rows`（默认）或 `columns`；后者按列组织记录，诊断仍保留转置前的真实单元格。
- `header_rows` 指定一个或多个逻辑表头行。多层表头可以组成字段路径；显式 `columns` 绑定优先。字段名中的点号不会被偷偷解释成路径分隔符。
- `path` 使用字符串键和整数下标组成的段数组。标量集合元素使用空路径 `[]`；禁止重复绑定、数组空洞和标量/容器冲突。
- `record_key_column` 启用连续记录分组；同键或空键延续当前记录，首行空键和非连续重现的记录键失败。续行重复标量必须一致，防止后写覆盖。
- `collections` 支持 `array` 和 `map`。映射额外设置 `key_column`，重复键失败；没有元素内容的行不追加空对象。
- 未绑定且非空的列失败；明确不参与数据的列放入 `ignored_columns`。全空数据行默认拒绝，可显式设置 `blank_rows: "skip"`。
- XLSX 省略行号时，从上一行的逻辑行号加一。首行缺省为 1，空行照常占位。例如第 7 行之后省略行号的单元格应写作 A8、B8 等。严格校验仍拒绝重复、越界和坐标冲突。
- XLSX 合并单元格仅在表头区展开。数据区合并不猜测填充值；公式仍使用文件中已保存的缓存值。
- `parse_options.sheet_names` 按明确顺序合并多个工作表；每张表独立分组，不跨 sheet 延续记录。任一 sheet 失败则整表失败，唯一性和跨表引用仍由后续校验处理。

物理来源和逻辑路径一起进入校验报告。结构化布局与普通布局共享输入、节点、深度和工作量预算；工作台的预览限制继续适用。

## XLSX 工作表身份与关系

GF 当前的严格 XLSX 导入仅支持 UTF-8。[OPC 允许 UTF-8 与 UTF-16](https://learn.microsoft.com/en-us/previous-versions/windows/desktop/opc/packaging-errors)，[XML 规范要求编码声明与实际编码一致](https://www.w3.org/TR/xml/#charencoding)。合法的 UTF-16 部件也会收到 GF 暂不支持该编码的提示。请将部件的原始字节和声明一起转换为 UTF-8。

内容类型、根关系、工作簿、工作簿关系、共享字符串及所选工作表共用一个 XML 读取入口。严格模式在解码前验证原始字节，允许 UTF-8 BOM 和合法编码的 U+FFFD。XML 声明可省略编码，声明时只能写 `UTF-8`，不区分大小写。即使文件的字节能按 UTF-8 读取，声明其他编码也会被拒绝。预检和正式导出都会在 `report.issues` 中列出归档内的部件路径，保留原有产物。宽松模式沿用原有读取行为。

严格导入在读取单元格起始标签时核对[原生类型](https://learn.microsoft.com/en-us/dotnet/api/documentformat.openxml.spreadsheet.cellvalues?view=openxml-3.0.1)。缺省、数字、日期、布尔值、共享字符串、普通字符串和内联字符串可读。错误格 `t="e"` 以及未知或显式为空的类型即使没有缓存值也会报出工作表和格子，预检及导出均失败。作为文本填写的 `#DIV/0!` 仍是正常字符串。

XLSX 按命名空间 URI 识别工作簿、关系、共享字符串和工作表。前缀可更换或在局部重新声明。已使用的元素和工作表关系属性必须绑定到正确的 URI。同一元素中的属性按命名空间 URI 和本地名判重，值相同也不能重复。每张表须有唯一的 `sheetId`（0 到 4,294,967,295，去掉两端 XML 空白并按数值判重，`0`、`+0` 和 `-00` 视为同一编号）和独立的关系 ID，导入器在选表前检查所有工作表的关系元数据。

读取 XML 属性时，字面 Tab、LF 和 CR 各变为一个空格，CRLF 整体变为一个空格。随后才解码字符引用。按名称、名称列表、索引或默认规则选表时，选中名称都必须唯一。例如，`Game Data` 和使用字面 Tab 分隔的同名页会导致导入失败，而 `Game&#9;Data` 仍包含制表符，是另一个名称。预检和正式导出遵循相同规则。

导入器从包关系 `_rels/.rels` 中的唯一内部 `officeDocument` 找到工作簿，再按其实际目录和文件名打开关系文件。例如，`current/book.xml` 对应 `current/_rels/book.xml.rels`。相对目标从工作簿所在目录解析，以 `/` 开头的目标从包根解析。页签和共享字符串都按关系读取。旧文件即使仍在默认位置也不会被采用。没有 `sharedStrings` 关系的工作簿可以使用内联文字，但不能通过编号访问字符串。

工作簿可同时包含数据表（`worksheet`）、图表页（`chartsheet`）和对话框页（`dialogsheet`）。未指定名称和索引时读取首张数据表。显式 `sheet_index` 从 0 开始，包含全部原始页签。若第一页是图表或对话框、第二页是数据表，索引 1 仍指向第二页。按名称、索引或名称列表选中非数据页时返回 `non_data_sheet`，拒绝整次导入。内嵌图表不占独立页签。

反查访问器时，`GFConfigAccessGenerator.trace_source_line()` 仅返回来源配置中的选择器。按名或默认选表时，`sheet_index` 为 `null`，重新读取时应省略该键。需要实际工作表位置时，使用 `GFConfigPipeline.trace_access_line()`。它从本次构建记录中取得页签和列位置。

工作簿、共享字符串和所有页签的内部关系都必须指向归档中存在的 XML 部件，即使没有页签引用该关系。关系类型按完整 URI 匹配，关系 ID 须为合法 XML NCName，并在同一关系文件内唯一。选表前核对工作簿关系、包级 `_rels/.rels` 和 `[Content_Types].xml` 中的声明。规范化后的路径不能重复，也不能兼作工作簿、文档属性、样式、共享字符串或其他已声明用途的部件。只解析选中数据表的正文，不检查未选中页签的内容。

有无 XML 声明均检查注释、CDATA 和处理指令边界。标记不能截断字符引用或插入属性值。根元素内外使用同一条注释规则。正文包含连续两个连字符或以连字符结尾时，预检和导出都会拒绝该部件。

内联字符串与共享字符串都按顺序拼接正文和富文本片段，跳过 `rPh` 注音子树。例如带有注音 `トウキョウ` 的 `東京` 仍导入为 `東京`。注音不改变共享字符串的索引，仍受 XML 结构和工作预算检查。正文中的独立空白片段按原长度保留，包括仅含一两个空格的 `<t xml:space="preserve">`。公式的缓存字符串也保留被注释或 CDATA 分隔的短空白。片段之间的 XML 排版空白不计入正文。

解析关系目标时，单个前导 `/` 表示包根，路径中间可用 `.` 或 `..`。空路径段、网络路径、反斜杠、目录结尾及越过包根的路径都会被拒绝。部件类型先查该路径的 `Override`，再按实际扩展名查 `Default`。例如 `sheet1.data` 使用 `data` 的默认声明，其他扩展名的声明不会影响它。

按名称、序号或名称列表选择时，所选表的名称必须唯一。未选中的同名表不影响其他唯一命名的表。导入器使用通用 OOXML 编号范围。面向 Office 输出时，项目还需检查 1 到 65,534 的编号限制。缺少包级工作簿关系、声明的目标缺失、缺少主命名空间或把关系属性写成裸 `id` 的文件会被拒绝。请由导表工具输出完整工作簿。`extLst` 中的扩展节点不参与核心数据提取。XML 处理指令以 `?>` 结束，根前、根后以及单元格内的指令均不参与取值。注释和 CDATA 内的同形文字保留各自语义。处理指令不能插入标签名、属性值或字符引用，导入器会在移除指令前检查边界。读取前的结构、资源预算和深度检查继续生效。
