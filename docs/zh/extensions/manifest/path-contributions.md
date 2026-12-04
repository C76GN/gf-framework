# 路径贡献

## 运行时 Manifest

`gf_extension.json` 中与启用和路径装配相关的字段可省略：

- `enabled_by_default`
- `installer_paths`
- `editor_dock_order`
- `editor_dock_short_label`

`enabled_by_default` 省略时，可选扩展默认不进入 GF 的默认扩展选择。GF 内置可选扩展应显式写为 `false`，由项目按需启用。

没有运行时安装器的扩展可以省略 `installer_paths` 或把它留空。

manifest 声明的 Installer 脚本路径必须位于扩展根目录内，避免扩展通过 manifest 越界绑定其他扩展或项目脚本。

校验时会先规范化路径，所以包含 `..` 后实际逃出根目录的路径也会被拒绝。

`editor_dock_order` 只影响 tool contribution 中工作区页面的排序，数值越小越靠前。

`editor_dock_short_label` 只影响顶部页面入口短标签，不改变页面脚本路径或运行时行为。

## 编辑器 Tool Contribution

扩展在 `editor/gf_tool_contribution.json` 声明编辑器入口。清单版本为 v5，可以按需声明以下脚本路径。

- `editor_action_paths`
- `editor_dock_paths`
- v5 可用 `editor_window_paths` 登记按需打开的工具窗口、`editor_receiver_paths` 登记接收原生动作的隐藏控件。动作通过 `placements` 指定入口。[工具地图](../../editor/tool-map.md#为项目工具指定入口)
- `editor_inspector_paths`
- `import_plugin_paths`
- `export_plugin_paths`
- `gltf_document_extension_paths`
- `access_generator_extension_paths`
- `debugger_plugin_paths`

清单支持 `task_records` 与 `resource_action_records`，目标页面须由同一扩展贡献。也可通过 `editor_text_catalog_paths` 声明本扩展目录内的 JSON 词表。[Workspace 贡献规范](../../editor/workspace.md#贡献任务与资源动作) · [随包编辑器词表](../../editor/editor-localization.md#开发工具或扩展)

工具贡献路径必须位于所属扩展根目录内，并随完整 GF 插件一起分发。扩展启用后，有效路径才会进入根编辑器插件生命周期；禁用扩展时，对应编辑器贡献不会装载，导出过滤也可以排除其目录。`editor_dock_paths` 指向的页面继续使用运行时 manifest 中的 `editor_dock_order` 和 `editor_dock_short_label` 作为展示元数据。

省略 `editor/gf_tool_contribution.json` 表示扩展没有工具贡献。文件存在但 schema、扩展 ID、路径边界或资源类型无效时，选择报告进入 `partial` 并隔离无效路径。运行时 manifest 图及其有效 `installer_paths` 仍可使用。工具路径统一写入编辑器贡献清单。

## 升级到 v5

把各扩展 `editor/gf_tool_contribution.json` 中的 `schema_version` 从 2、3 或 4 改为 5，保留 `extension_id`、脚本路径、词表路径和任务记录。其余可选字段可以省略，读取后各贡献字段都有对应数组。重新应用已启用扩展后，可在工具地图中核对原有入口。

其他版本会产生清单版本错误。启用这类扩展时，编辑器将应用结果标记为 `partial`，运行时安装器和其他扩展的有效贡献仍可使用。
