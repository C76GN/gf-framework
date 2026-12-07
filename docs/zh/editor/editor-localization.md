# 编辑器语言与文案覆盖

GF 提供英文和简体中文的编辑器文案。资源表、工作区、项目设置、Inspector 增强和外部工具都可以通过 `GFEditorText.text()` 取词。GF 自带模块的稳定键和译文列在 `res://addons/gf/editor_text_catalogs.json` 引用的词表中。外部工具在各自的扩展目录声明默认词表。项目自定义的译文保存在项目自己的 JSON 中，升级 GF 后也能继续使用。

## 选择个人语言

在 Godot 的 **编辑器 → 编辑器设置** 中搜索 `gf/editor/language`。默认值 `auto` 跟随 Godot 编辑器语言。可以选 `en`、`zh_CN`，也可以输入项目词表提供的语言，例如 `fr_CA`。重新打开编辑器后，已经注册的菜单、打开的 Inspector 和下次打开的窗口会使用同一选择。此偏好由 Godot 保存在个人编辑器设置里，项目成员可以分别选择。

## 为项目覆盖一个词条

在项目自己的目录创建 JSON 文件，例如 `res://editor_translations/gf.json`，在 **项目 → 项目设置** 搜索 `gf/editor/text_catalog`，选择该文件并重新打开编辑器。可以把文件和该设置一起纳入版本管理。

```json
{
  "editor.selection.mixed_values": {
    "zh_CN": "所选资源的值不同",
    "fr": "Valeurs différentes"
  }
}
```

在资源表中选中两条枚举值不同的资源，打开批量编辑字段，即可看到这条文案。多选标志位菜单也使用同一个键。选择具体选项后，资源保存的是原属性值。

每个语言和词条独立覆盖。GF 先查准确语言，再查父语言。中文还可使用内置简体中文，最后回退英文。同一语言下，项目译文优先。已有键只需填写要改的语言。项目新增自己的键时需提供 `en`。包含参数的模板应保留原有 printf 参数类型、顺序及 `%%` 转义。空译文或参数不兼容的译文会回退到可用译文。目录中没有的公开键会原样显示，便于查错。

## 恢复内置文案

在 **项目 → 项目设置** 中找到 `gf/editor/text_catalog`（编辑器文案覆盖文件），点击该行的恢复默认值箭头。路径会清空。重新打开编辑器后，GF 的菜单、页签和 Inspector 会使用各自的默认文案，已启用工具的词条也会恢复到工具作者提供的译文。项目 JSON 会保留，之后可以重新选择同一文件。

如果只想恢复一个词的一种译文，从项目 JSON 删除该键下对应的语言，再重新打开编辑器。例如删除上例的 `zh_CN` 后，中文会恢复为“多个值”，法语仍使用 `Valeurs différentes`。

如果以前直接改过 GF 内置词表，先把要保留的译文移入项目 JSON，再从相同版本的 GF 还原改过的内置词表。此后便可通过项目设置切换。

## 开发工具或扩展

工具作者可以将默认词表与工具一同分发。外部工具按 [GF 扩展安装约定](../extensions/installation.md) 提供 `gf_extension.json`，项目通过 `gf/extensions/external_roots` 指定扩展集合根目录。例如扩展 `studio.star_map` 的 `editor/gf_tool_contribution.json` 可声明一个或多个 JSON 词表。相对路径从扩展根目录解析。

```json
{
  "schema_version": 5,
  "extension_id": "studio.star_map",
  "editor_text_catalog_paths": ["editor/text.json"]
}
```

在该扩展的 `editor/text.json` 中提供带归属的完整键。冒号之前是 `gf_extension.json` 声明的扩展 ID，之后是非空本地键，可以用点分组。每个键提供英文默认值，其他语言按需添加。

```json
{
  "studio.star_map:validate": {
    "en": "Validate star map",
    "zh_CN": "校验星图"
  }
}
```

按钮通过 `GFEditorText.text("studio.star_map:validate")` 读取文案。把已翻译的文字赋给自绘控件时，将其 `auto_translate_mode` 设为 `Node.AUTO_TRANSLATE_MODE_DISABLED`。贡献清单的标题、短标题、说明、分组和关键词可以用 `@gf:studio.star_map:validate` 引用同一个键。普通字符串沿用作者提供的值。对于带参数的模板，取词后再填入数值、路径或名称。

在 GF 扩展管理器中启用扩展并应用，词表会在工具界面构建前加载。项目要调整措辞时，在自己的覆盖文件中填写同一个键，例如 `"studio.star_map:validate": {"zh_CN": "检查地图"}`。恢复项目设置后，中文会回到“校验星图”。停用并应用会撤销该扩展的词条，覆盖文件保留，重新启用后继续生效。仅属于项目的独立词条可沿用 `project.tools.greeting` 这样的点分键。

每份随包词表上限为 1 MiB。较大的工具可以按功能拆分文件，同一键的各语言译文放在同一份文件里。词表读取失败或词条无效时，扩展管理器的应用结果会列出所属扩展 ID 和文件。两个文件重复声明同一键时，会列出两个路径并跳过该键，其他有效词条继续可用。单个文件内的重复 JSON 成员会使该文件无法加载。清单字段和路径校验问题记录在扩展选择报告的 `tool_contribution_errors` 中。

资源属性标识、动作 ID、节点路径、项目自定义枚举、可复制代码以及机器可读报告都有各自的数据契约。工具仅在显示按钮、页签、树格、提示及人读摘要时选择语言。使用同一标签的独立选项通过元数据或索引区分，显示文字由用户自由覆盖。游戏运行语言由游戏自己的本地化设置控制。

例如，项目布局面板中“问题与解释”的页签节点名为 `Findings`，显示标题由 `project_layout.findings_and_explanations` 控制。项目可以覆盖这个标题，代码仍可用 `Findings` 定位同一页。新增固定页签时，用稳定的英文标识设置子节点的 `name`，用 `TabContainer.set_tab_title()` 设置翻译后的标题。工作区通过贡献的 `source_id` 或脚本路径恢复选页。菜单分组、撤销操作和粘贴预览在执行时使用自己的标识或原始数据。

例如，输入映射中的默认“鼠标左键”可以按键覆盖。项目自定义绑定名称和输入文本 provider 的返回值按原文显示。项目布局和扩展验证也保留原始诊断，面板在展示问题时查询对应译文。

GF 自绘的 Inspector 控件遵循同一套词表。Godot 原生 Inspector 按运行时脚本的静态声明绘制导出属性和 `@export_group` 标题，例如战斗目标规则的「空间设置」。这些标题由 Godot 显示脚本中声明的名字。开发新的 GF 自定义 Inspector 时，将自己绘制的分组标题登记到该工具的词表。

## 在报告中保留可翻译的诊断

工具在产生问题时调用 `GFDiagnosticMessage.create()`，同时记录稳定词条键、原始参数和用于日志的原文。用 `set_field()` 写入报告后，`message` 是可直接复制的原文，`message_diagnostic` 保存参数绑定。含多条消息的列表按下标保存绑定，两条相同的原文也能保留各自的参数。

```gdscript
var issue: Dictionary = {}
var diagnostic: Dictionary = GFDiagnosticMessage.create(
	"studio.star_map:missing_catalog",
	"Catalog not found: %s",
	[catalog_path]
)
GFDiagnosticMessage.set_field(issue, "message", diagnostic)
```

工具词表为 `studio.star_map:missing_catalog` 提供各语言模板。编辑器使用 `GFEditorText.present_diagnostic(diagnostic)`，也可以显式传入语言。保留报告后切换语言，仍能用同一组参数重新显示。路径、项目名称和数值在产生问题时直接传入。底层原因本身带诊断记录时，可以把整条记录作为参数传给上层。来自项目规则的自由文字按字符串传入，译文只替换框架提供的模板。

用 `GFDiagnosticMessage.create()` 构造记录时，有符号 64 位整数附带精确的十进制值，有限浮点数附带原始的 64 位表示。普通 JSON 文件与 GF 报告导出都保留这些信息。切换语言时，编辑器用原始数值格式化译文，嵌套诊断也遵循此规则。历史报告缺少精确信息，或副本与参数不符时，有歧义的那条诊断显示其原文。

报告生产者与游戏运行时都可以使用 `GFDiagnosticMessage` 这一纯数据协议。编辑器语言、词表覆盖和模板选择属于 `GFEditorText`。日志和 CLI 读取原文字段，游戏内文本使用项目自己的本地化设置。
