# Inspector、工作区页面与导出插件

标准库自带编辑器增强集中声明在 `addons/gf/standard/editor/gf_editor_contributions.json` data-only manifest 中，脚本模板正文放在同目录的 `templates/` 下。根插件 `addons/gf/plugin.gd` 只通过 `GFEditorContributionRegistry` 收集这些记录，再传给 `kernel/editor` 辅助脚本；清单目标脚本缺失时会跳过对应记录，避免标准库部分安装或残留文件拖垮核心插件启动。

## 标准库工具入口

GF 工作区常驻工具地图和扩展管理。下列标准库工具分别打开独立窗口。

| 工具 | 从哪里打开 |
|---|---|
| 状态工具 | 在场景树右键节点，选择 **GF 状态工具**，检查当前场景的节点状态机。 |
| 输入映射 | 在文件系统或 GF 素材浏览器选中 `GFInputContext` 资源，使用 **编辑此输入上下文…**。也可以从 **项目 → 工具 → GF → 资源工具** 打开输入映射窗口。 |
| 存档查看器 | 从 **项目 → 工具 → GF → 诊断工具** 打开，按 `GFStorageCodec` 选项查看本地存档。 |
| 信号诊断 | 在场景树右键节点，选择 **GF 信号诊断**，或从 **诊断工具** 打开，查看连接及发射记录。 |
| 诊断快照 | 从 **诊断工具** 打开，采集性能、架构、工具监控及可选的场景树快照。 |

其他工具的位置和所需选区见 [GF 工具地图](tool-map.md)。

Input Mapping 拒绝超预算资源后只显示概览和错误，不继续展开映射及绑定明细。加载失败会保留到下一次显式加载或刷新；先前排队的自动刷新和资源变更通知不会覆盖这次失败信息。

Inspector、Debugger 与导出插件仍按对应类型装载，例如 Node State Machine Inspector、Pattern2D Inspector、AudioBank Inspector、Runtime Debugger 和 BuildInfo 导出插件。

## 资源预览与路径字段

GF 会注册一个通用 Resource 预览生成器。底层预览来源由 `GFResourcePreviewSourceRegistry` 管理，默认 provider 会先尝试 `get_gf_preview_texture()` / `get_gf_icon_texture()`，再尝试 `preview_texture` / `icon` 字段。项目或扩展后续需要接入自定义素材预览时，应提供只负责“从 Resource 解析源 Texture2D”的 provider，再交给统一预算管线生成编辑器缩略图。

预览生成器只把已有纹理等比适配到编辑器请求尺寸，不解释资源业务含义，也不要求项目资源继承某个 GF 基类。未知资源没有可用 provider 时会被视为正常的 `no_source`，不会报错；源纹理或目标预览尺寸超过预算时会 fail-closed，不继续解码或缩放超大图片。`Translation` 与 `OptimizedTranslation` 会被该通用生成器显式跳过：CSV 翻译源属于多输出导入，不应作为单个 `Translation` 资源加载；其生成的 locale 翻译资源与项目本地化流程不受影响。

普通文件字段由 Godot 原生 Inspector 编辑。例如，`@export_file("*.tscn") var scene_path: String` 只需使用引擎的文件筛选和地址存储规则。原先依赖 GF 资源选择器的字段，请显式使用下面的 GF 提示。直接持有资源的字段可以声明为 `@export var scene: PackedScene`。

需要用资源类型而不是扩展名声明单个路径时，可以使用 `GFResourcePathHint.RESOURCE_PATH`：

```gdscript
@export_custom(GFResourcePathHint.RESOURCE_PATH, "Texture2D")
var icon_path: String = ""
```

资源路径列表可以显式使用 `GFResourcePathHint.RESOURCE_PATH_ARRAY`。编辑器会为 `Array[String]` 和 `PackedStringArray` 提供按行选择、排序、移除和状态提示，并沿用单值路径字段的 `uid://` 写入策略：

```gdscript
@export_custom(GFResourcePathHint.RESOURCE_PATH_ARRAY, "PackedScene")
var preload_scene_paths: PackedStringArray = []
```

Inspector 按当前磁盘文件检查路径和 UID。初次刷新根据文件头和路径判断原生类型，具体脚本类型无法确认时显示待核实，即使其他对象仍持有同一路径下的旧资源。

GF 专用控件仅在 UID 能反查到所选文件时才转换为 `uid://`。无 UID 时保留路径，UID 未登记或指向其他文件时保留已核验的路径并提示冲突。通过 `setup` 开启 `require_uid` 后，无法确认 UID 或资源类型的非空提交会保留旧值。

按 Enter 提交时，控件核对地址、UID 和目标资源类型。脚本与 Godot 原生资源容器使用只读类型信息，场景以引擎识别的 `PackedScene` 为准。节点、子资源中的工具脚本不会因确认路径而初始化。其他格式沿用相应加载器进行类型核验。

类型匹配不保证资源能加载。即使启用了 `require_uid`，根类型正确、正文损坏的资源也可能被选中。需要交付保证的项目应在测试或导出验收中使用 Godot 实际加载资源。项目引用扫描独立读取段落边界与引擎依赖记录，输入映射工具仍按根脚本识别资产。

超出只读查询预算或专用加载器返回失败时，结果同样为待核实。只要核验依据没有变化，后续刷新会保留这一提示。修复文件后可以按 Enter 重新核验。

单项和数组字段都会保留已核验的结果，编辑或移动其他行不会清除它。核验通过时，结果绑定到选定文件的规范路径，输入中的 `./` 或 `../` 不会让结果在下一帧失效。结果只在当前编辑器中有效，不保留资源引用。只有静态刷新无法重现核验结论时，刷新才会核对主资源的 SHA-256 摘要。对脚本类还会核对挂载脚本及其父脚本的源码摘要和已登记的 UID 绑定，包括没有声明 `class_name` 的中间脚本。提交时只检查主资源的直接引用和这条继承链，刷新时通过编辑器的 UID 索引核对脚本路径。

地址、目标类型、主资源内容或继承链源码变化后，原结论失效。即使所有文件内容都没变，只要主资源或脚本的 UID 改指向其他文件，单项和数组也会撤销原有的通过或错误结论。如果已加载脚本与磁盘内容不同，或无法核实源码，提交后也会显示待核实。Inspector 不会强制重载其他对象持有的脚本。

**类型核验决策（#377，②A）**　Inspector 只在证据完整时确认通过或类型错误。显式核验外部 GDScript 时，复用工作区已有的只读脚本查询，逐层确认声明中的直接父脚本、全局类名和原生基类。若已有编译对象，还会比对它的源码和实际继承关系。只同步了源码、尚未重载的脚本若与声明不符，单项与数组都显示待核实。遇到不支持的声明或超过读取预算时也保持待核实。类型检查不额外编译脚本，避免重复执行工具脚本的静态初始化。刷新只复核文件、UID 和仍在缓存中的继承关系。编辑器完成重载后，重新提交即可更新结论。

对于要求脚本类型的字段，Inspector 会在原有预算内读取 `.tres` 或 `.res` 的根脚本声明。如果文件明确没有脚本，或继承链完整但类型与要求不符，刷新后仍会显示类型错误。文件声明了脚本但依赖缺失时，状态保持待核实。这也包括已挂载子脚本但缺少父脚本、无法解析原生基类的情况。普通非 `@tool` 脚本同样按继承链判断。修复依赖并等编辑器完成重载后，在相同地址按 Enter 即可复核。

数组字段必须显式使用 GF hint，避免普通字符串数组被 Inspector 误判为资源路径列表。`hint_string` 可以写 Godot 资源类名，例如 `PackedScene`、`Texture2D`、`AudioStream`，为空时按通用 `Resource` 处理。通用类型和混合扩展名提示允许引擎按文件格式选择加载器，文件筛选和显式提交均支持 GDScript 与 Shader。

## 扩展贡献

GF 内置扩展或外部扩展的编辑器增强由各自的 `editor/gf_tool_contribution.json` 声明。清单版本为 v5，可以按需声明以下脚本路径。

- `editor_action_paths`：GF 菜单动作，也可贡献脚本模板记录。
- `editor_dock_paths`：GF 工作区页面。
- v5 可用 `editor_window_paths` 登记按需打开的工具窗口、`editor_receiver_paths` 登记接收原生动作的隐藏控件。动作通过 `placements` 指定入口。[工具地图](tool-map.md#为项目工具指定入口)
- `editor_inspector_paths`：`EditorInspectorPlugin`。
- `import_plugin_paths`：`EditorImportPlugin`。
- `export_plugin_paths`：扩展自己的导出插件。
- `gltf_document_extension_paths`：`GLTFDocumentExtension` 导入桥接。
- `access_generator_extension_paths`：访问器生成扩展。
- `debugger_plugin_paths`：`EditorDebuggerPlugin`。

可声明 `task_records` 与 `resource_action_records`，用于贡献工作区任务和资源动作。其字段与路由约束见 [Workspace 贡献规范](workspace.md#贡献任务与资源动作)。旧清单按[升级到 v5](../extensions/manifest/path-contributions.md#升级到-v5)迁移。

可通过清单声明 `editor_text_catalog_paths`。数组中的 JSON 文件随所属扩展启用或停用，工具默认译文支持项目逐键覆盖和恢复。见[开发工具或扩展](editor-localization.md#开发工具或扩展)。

以上工具贡献路径统一写入编辑器清单。运行时 `gf_extension.json` 持有 `installer_paths`，也通过 `editor_dock_order` 和 `editor_dock_short_label` 为 `editor_dock_paths` 声明的工作区页面提供展示元数据。

核心插件只按启用状态装载这些入口，不在 `kernel` 中硬编码标准库或可选扩展脚本。Debugger 插件会在标准库记录之后追加、按路径去重，并与根插件生命周期一起注册和移除。这样可选扩展被禁用或删除时，核心和标准库仍应可加载；标准库增强存在与否也不会改变 `kernel` 的源码依赖边界。

不存在 `editor/gf_tool_contribution.json` 表示扩展没有独立工具贡献，不产生错误；文件一旦存在，就必须完整通过读取预算、schema、所属扩展 ID、根目录边界、资源存在性与脚本类型校验。失败贡献不会注册其中任何无效路径，启用选择报告会进入 `partial` 并在 `tool_contribution_errors` 中给出来源与原因，其他已验证扩展可继续工作；运行时 manifest 图及其有效 `installer_paths` 不会因此失效。
