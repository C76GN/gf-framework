# GF 工具地图

在 Godot 打开 **项目 → 工具 → GF → GF 工具地图**。搜索工具名、用途或入口，例如“场景标签”“输入”或“诊断”。可直接启动的工具提供打开按钮；需要具体选择的操作列出使用位置。收藏和最近使用按项目保存在个人编辑器偏好中。GF 自带的工作区常驻 **工具地图** 和 **扩展** 两页。

## 从手头的对象开始

| 正在做什么 | 从哪里打开 | 可以做什么 |
|---|---|---|
| 对照一个已保存的场景 | 文件系统右键场景、右键场景标签，或在 GF 素材浏览器选中场景后点击“发送到工具” | **对照此场景…** 带入被点击的场景，再选择窗口、语言、UI 缩放和采样时刻。结果可以滚动、看原图和打开目录。[场景对照](tools/ui-review.md) |
| 在 3D 场景布置物件 | **3D 视口工具栏 → GF 场景摆放**；也可在文件系统或素材浏览器对源场景使用“发送到 3D 摆放” | 在原生侧栏选择源场景和目标父节点，在视口预览和确认。[3D 场景摆放](tools/scene-placement.md) |
| 检查正在编辑的场景 | 在场景树右键节点 | **GF 状态工具**查看这个场景的状态机；**GF 信号诊断**查看连接；启用 Save 后，**检查场景存档结构**查看场景内的存档作用域。 |
| 编辑项目输入或流程图 | 在文件系统或素材浏览器选中对应的资源 | 对 `GFInputContext`（`.tres` 或 `.res`）使用**编辑此输入上下文…**；启用 Flow 后对 `GFFlowGraph` 使用**编辑流程图**。也可从 **项目 → 工具 → GF → 资源工具** 打开窗口。 |
| 浏览项目素材、制作 Tween 或界面动效 | **项目 → 工具 → GF → 资源工具** | 浏览素材、开启资源表格；启用 Action Queue 后可创建 Tween 和打开界面动效工作台。选中已有 Tween，在原生 Inspector 编辑步骤。[素材浏览器](tools/asset-browser.md) · [界面动效](../extensions/action-queue/ui-motion.md) |
| 创建模块入口、导出配置、检查工程 | **项目 → 工具 → GF → 项目工具** | [创建模块入口或脚本](tools/project-bootstrap.md)、[导出配置表](tools/config-pipeline.md)、[检查项目结构](tools/project-layout.md)、[检查脚本](tools/code-quality.md)和[跨场景查询组](tools/scene-groups.md)。打开工具后由作者选择扫描、创建或写入。 |
| 排查存储、信号或项目状态 | **项目 → 工具 → GF → 诊断工具** | 打开存档查看器、信号诊断或诊断快照。查看运行中游戏的数据时，打开 Godot **调试器 → GF 运行时**。 |
| 修改单个属性或资源 | 选中对应节点或资源，使用 **Inspector** | 节点状态机、二维图案、音频库、资源路径、Tween、Flow、能力与存档属性使用各自的 Inspector，扩展贡献随启用状态生效。[Inspector 扩展](editor-extensions.md) |
| 生成模板、访问器或网络契约 | **项目 → 工具 → GF** 对应的生成命令 | 内核脚本模板、状态机模板、访问器、项目常量及已启用的能力、网络和存档扩展命令按项目选择提供。[菜单与模板](menus-templates.md) |
| 配置 GF、导入资源、导出游戏 | **项目设置**、**导入**与**导出** | 编辑 GF 设置，使用已安装的导入器或 glTF 元数据桥接；导出预设触发相应导出检查。[项目设置](project-settings.md) · [扩展安装](../extensions/installation.md) |
| 在制作流水线或外部工具中调用 GF | 各工具的制作期 API 或 CLI | [对话文本编译](tools/dialogue-text.md)、[LSP WorkspaceEdit](tools/lsp-workspace-edit.md)、[AI Developer Kit](tools/ai-developer.md) 和[配置构建](tools/config-pipeline.md)提供各自的调用入口。 |

## 为项目工具指定入口

在扩展的 `editor/gf_tool_contribution.json` 中声明自己的视图和动作。下面的工具有一个独立窗口。用户右键场景时，GF 将当时选中的项目路径送给它，即使当前正在编辑另一个场景。

```json
{
  "schema_version": 5,
  "extension_id": "studio.star_map",
  "editor_text_catalog_paths": ["editor/text.json"],
  "editor_window_paths": ["editor/star_map.gd"],
  "resource_action_records": [{
    "source_id": "inspect_scene",
    "title": "@gf:studio.star_map:inspect_scene",
    "page_path": "editor/star_map.gd",
    "action_id": "inspect",
    "resource_types": ["PackedScene"],
    "max_selection": 1,
    "placements": ["filesystem", "scene_tabs", "asset_browser"]
  }]
}
```

窗口脚本继承 `Control`，实现 `receive_workspace_resources(action_id: String, paths: PackedStringArray) -> Dictionary`，返回 `ok` 和可读的 `message`。每个动作只实现一次。只负责调起已有原生界面的接收脚本可登记在 `editor_receiver_paths`；GF 创建接收器时保持隐藏。工具需常驻工作区时可使用 `editor_dock_paths`。视图和动作属于同一扩展，同一路径只登记一种用途。

| 记录 | 可选的 `placements` | 输入 |
|---|---|---|
| `task_records` | `project_menu`、`resources_menu`、`debug_menu`、`scene_tree`、`spatial_toolbar` | 无资源参数。`scene_tree` 针对当次编辑场景。窗口可实现 `set_editor_scene_source(root: Node)`，每次调用都会收到当时的场景根；`spatial_toolbar` 出现在 3D 编辑器。省略时可从地图打开。 |
| `resource_action_records` | `filesystem`、`scene_tabs`、`asset_browser` | 传入触发入口时的资源路径。省略时沿用 GF 素材浏览器；场景标签限 `PackedScene`。可选的 `resource_classes` 按脚本类或其子类筛选。 |

GF 在打开菜单时检查资源类型和数量，点击时再验证。对于 `.tres` 和 `.res`，GF 检查根资源实际绑定的脚本，并沿声明的继承链识别匿名子类。根对象多次设置 `script` 时，两种格式都以最后一次赋值为准。脚本可以继承同一文件当前或外层作用域中的具名内部类，也可以通过脚本路径指定内部类。`extends` 和 `const Base = preload(...)` 中的字面路径都支持普通字符串的 Unicode 转义和保留反斜杠的 raw 字符串。文件系统和素材浏览器按每次选择读取声明，打开输入面板时才加载选中的上下文。

菜单同步检查的文本资源最大为 2 MiB，每个脚本最多读取开头的 1 MiB，一次查询最多解析 64 个基类声明。若在这些范围内无法确认根脚本的类型，或只有其他属性引用了目标脚本，文件系统右键菜单会隐藏相应动作，素材浏览器会将其禁用。工具启停或刷新时，两个入口会同步更新。菜单标题可用随包词表翻译。[编辑器文案](editor-localization.md#开发工具或扩展) · [任务与资源动作](workspace.md#贡献任务与资源动作)

若继承关系无法静态确认，例如基类脚本由 `preload(SCRIPT_PATH)` 引入，可从 **项目 → 工具 → GF → 资源工具** 打开输入映射窗口，手动选择 `.tres` 或 `.res`。此时 Godot 会加载资源及其脚本，可能执行项目脚本的静态初始化。只有根对象是 `GFInputContext` 时，面板才会切换到新上下文。
