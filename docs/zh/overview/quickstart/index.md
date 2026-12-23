# 快速开始总览

快速开始涵盖插件安装、Gf AutoLoad、空白项目模板和项目自主装配。可从示例起步，也可以沿用已有的启动代码。

## 阅读入口

- [安装与 AutoLoad](install-autoload.md)：复制 `addons/gf`、启用插件和确认 `Gf` 全局入口。
- [GF Starter 与模块创建器](../../editor/tools/project-bootstrap.md)介绍如何导入可独立运行的空白工程，以及在已有模块添加脚本。
- [计数、保存、读回与退出](counter-save-exit.md)：用原生控件完成局部状态、Storage 存取与受控退出。
- [最小启动与 Installer](minimal-installer.md)：按需添加 Model、System，集中装配并区分应用与局部 Context 的生命周期。
- [资源与上下文 API 迁移](runtime-lifecycle-migration.md)：迁移独立资源请求、作用域关闭、局部 UI 与 Save 元数据快照。
- [从 GF 10 模块化安装迁移](package-manager-migration.md)：先用原 GF 10 工具收敛旧事务，再整体替换为 GF 11 完整插件。
- [卸载、清理与恢复](uninstall.md)：先撤销项目引用和插件注册，再移除完整插件与确认无用的遗留状态。

## 入口与按需使用的模块

- `Gf`：全局 AutoLoad 入口。
- `GFInstaller` 适用于集中注册业务对象，是否启用由项目决定。
- `GFModel`：需要独立状态模块时使用。
- `GFSystem`：需要集中处理规则、事件、命令或逐帧逻辑时使用。
- `GFUtility`：需要可复用的运行时服务时使用。
