# 安装与 AutoLoad

GF 13 要求 Godot 4.8 或更新版本。编辑器与导出模板必须使用相同的引擎版本。

从 [GitHub Releases](https://github.com/C76GN/gf-framework/releases) 选择所需版本。新工程可直接在 Godot 项目管理器导入 [GF Starter](../../editor/tools/project-bootstrap.md) 的 `gf-starter-<version>.zip`。

## 从 Godot 4.7 迁移

在工程副本里安装相同版本的编辑器和导出模板，重新导入资源。检查[全屏快捷键和窗口偏好](../../standard/utilities/runtime/settings-ui-scene/settings-display/display-application.md)、[触摸长按](../../standard/input-flow/input-assist/input-buffer-pointer-drag/pointer-activity.md)及编辑器停靠面板。自定义主屏工具按 Godot 4.8 的 EditorDock 迁移。以脚本类名调用 `ClassDB.can_instantiate()` 的项目请改用全局脚本类索引。

新建的 Forward+ 项目默认启用多次反弹环境遮蔽，使用 SSAO 或 AO 贴图时请与旧工程对照暗部显示。需要自定义 Android 构建时，在副本中重新生成 Gradle 模板，把应用类和资源迁入 `android/build/dataLib/src/main`。更多差异见 [Godot 4.8 迁移指南](https://docs.godotengine.org/en/4.8/tutorials/migrating/upgrading_to_godot_4.8.html)。

## 在已有工程中安装插件

已有工程使用下表的插件安装包，解压到项目根目录，与 `project.godot` 同一级。

| 你的项目 | 下载 | 解压后 |
| --- | --- | --- |
| 新建 Windows x64 项目，希望直接用原生加速 | `gf-framework-windows-x86_64-<version>.zip` | 同时得到 `addons/gf` 和 `addons/gf_native` |
| Linux x86_64（glibc 2.34+）、Android arm64-v8a/x86_64（API 24+）、iOS arm64（15+）项目使用原生加速 | `gf-framework-<version>.zip` 加同版本 `gf-native-multiplatform-<version>.zip` | 得到 GF 和对应平台的预编译库，含 Apple Silicon 编辑器和 iOS 模拟器 |
| 只用 GDScript | `gf-framework-<version>.zip`，也可从 Godot Asset Store / Asset Library 安装 | 得到完整的 `addons/gf` |
| 已装同版本 GF，希望加入 Windows x64 原生能力 | `gf-native-windows-x86_64-<version>.zip` | 只增加 `addons/gf_native` |
| 界面需要网格翻片或信号失真 | 加装 `gf-ui-motion-assets-<version>.zip`，也可从压缩包中选取单个效果目录和许可证 | 在 `addons/gf_ui_motion_assets` 中取得可直接拖入 Inspector 的 [Godot 材质](../../extensions/action-queue/ui-motion.md#ui-motion-assets) |

打开 Godot，在 `Project > Project Settings > Plugins` 启用 `GF Framework`。Godot 在导入时加载原生库。项目开发者和玩家都无需安装 Rust。请在项目中仅保留一份原生库；如需移动，可以整体移动 `gf_native` 目录。

iOS 设备版可以直接使用 Godot 的官方导出模板。Godot 4.8 在 Apple Silicon 模拟器上还需要带 arm64 引擎的模板。在本仓库原生 CI 的成功运行中下载 `godot-ios-simulator-template`，解压出 `ios.zip`，将 iOS 导出预设的 **Custom Template → Debug / Release** 都设为此文件，并为移动端选择 **Compatibility** 渲染器。下载过期后，可在 Apple Silicon Mac 上按同版本 GF 源码中 `native/gf_native/README.md` 的步骤重建模板。[Godot 4.8 模板重建步骤](https://github.com/C76GN/gf-framework/blob/develop/native/gf_native/README.md#rebuild-the-godot-48-simulator-template) · [Godot 上游问题](https://github.com/godotengine/godot/issues/122379)

## 确认 Gf AutoLoad

插件启用后会自动注册以下入口。

```text
Gf -> res://addons/gf/kernel/core/gf.gd
```

这个登记保存在项目设置中。关闭编辑器后，直接运行项目或导出的游戏都能使用 `Gf`。在插件面板明确禁用 GF 时，插件只移除自己创建且仍指向 GF 核心脚本的登记。项目原有的同名登记由项目管理。

插件也会默认打开独立的 `GF Workspace`，其中 `GF Extensions` 页面用于查看扩展信息、按需启用默认关闭的可选扩展、控制扩展 Installer 是否自动装配，以及控制导出时是否排除禁用扩展。扩展机制的完整说明见 [GF 内置扩展总览与扩展规范](../../extensions/index.md)。

使用 [Data Batch 的整型行筛选](../../extensions/data-batch/index.md#可选原生-gather)时，在 `GF Extensions` 中启用 Data Batch。相同的业务脚本可以在两种安装包中运行。

## 升级与卸载

升级时先关闭 Godot，提交或备份项目，再用新版本的完整目录替换 `addons/gf`。若安装了原生库，同时替换它所在的目录，使两者版本一致。曾使用 GF 10 模块化安装器的项目，应先按[从 GF 10 模块化安装迁移](package-manager-migration.md)完成迁移和备份。

如果只想先了解完整文档地图、源码分层和所有页面职责，回到 [首页](../../index.md)。

需要移除框架时，不要直接删除 `addons/gf`。按[卸载、清理与恢复](uninstall.md)先禁用插件并核实 AutoLoad 所有权，再处理文件和遗留状态。
