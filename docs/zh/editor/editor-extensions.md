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

GF 也会为 `String` 类型且带有可识别 `@export_file()` 资源 hint 的字段提供 ResourcePicker。例如 `@export_file("*.tscn") var scene_path: String` 会显示场景资源选择器，保存时仅在 UID 反查到所选文件时写入 `uid://`。资源没有 UID 时保留 `res://`，UID 未登记或指向其他文件时也保留已核验的路径并显示警告。请重新扫描并确认文件身份，路径在此期间无法自动跟随重命名。单项和数组控件通过 `setup` 显式开启 `require_uid` 时，无法确认 UID 的非空提交会被拒绝。当字段当前值是 `uid://` 时，Inspector 会显示解析后的 `res://` 路径；路径缺失、UID 无效或类型不匹配时会在字段下方显示状态提示。普通文本文件路径、未识别扩展名和非 String 字段不会被接管。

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

按 Enter 提交脚本时只检查脚本自身的原生类型和地址。提交 `.tscn`、`.scn`、`.tres` 或 `.res` 时，Inspector 复用只读资源查询，检查文件结构和根类型。场景的目标类型是 `PackedScene`。即使场景节点或子资源带有内嵌的 `@tool` 脚本，重复确认路径和 UID 也不会重新构造这些对象或触发脚本初始化。其他格式由相应加载器检查，绕开目标资源缓存。

确认文本场景时，Inspector 按加载顺序检查外部依赖、子资源和节点正文。只有节点正文能声明连接和可编辑实例。连接需要 `signal`、`from`、`to` 和 `method`，可编辑实例需要 `path`。段落顺序错误或缺少必填字段时，即使文件头仍能识别为 `PackedScene`，单项和数组也会显示待核实。

文本资源和场景中的属性赋值必须有完整的值。构造器名 `Vector2` 还需要括号中的参数，`Array[String]` 还需要数组正文。文件截在这些位置时，路径和 UID 提交都显示待核实，要求 UID 的字段会拒绝提交。只读检查确认字面量与复合值的边界，构造器参数、业务属性和依赖仍由加载器在实际加载时验证。

数组与字典可以换行、加注释、互相嵌套。Inspector 逐层检查数组元素、字典键值和分隔符。例如 `{"bonus":[1, , 2]}` 仍会显示待核实。属性等号后直接出现的 `[node ...]` 等段标签无法充当数组。颜色可使用 `Color(1, 0, 0, 1)` 或以换行等分隔符结束的 `#ff0000`。项目引用扫描独立读取段落边界，结合引擎依赖记录追踪外部资源。扫描到纹理引用仅说明依赖可识别，场景正文仍需单独核验。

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
