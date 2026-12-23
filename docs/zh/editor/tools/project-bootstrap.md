# GF Starter 与模块创建器

## 从空白工程开始

1. 在 [GitHub Releases](https://github.com/C76GN/gf-framework/releases) 选择带有 `gf-starter-<version>.zip` 的版本。下载这个 ZIP，无需先建立宿主工程。
2. 在 [Godot 项目管理器](https://docs.godotengine.org/en/stable/tutorials/editor/project_manager.html)中选择**导入**，选中 ZIP 并解压到一个新目录。也可以自己解压，再导入根目录的 `project.godot`。等待首次编辑器导入完成。
3. 按 F5 启动。默认首屏是一个空的 `Main` 节点，`main.gd` 在这里等待 `Gf.init()` 完成。要验证点击交互，打开 `examples/counter.tscn` 按 F6，点击按钮，数字从 0 变为 1。删除示例目录不影响主场景。

```text
project.godot
main.tscn
main.gd
addons/gf/
addons/gf_starter/
modules/
shared/
examples/counter.tscn
examples/counter.gd
README.md
```

模板自带 GF 内核、编辑器插件、模块与脚本工具和许可证。它已经配置 Gf AutoLoad 和主场景。需要其他包时，按[安装说明](../../overview/quickstart/install-autoload.md)选择同版本插件。已有工程直接安装 GF 插件，不要把项目模板解压到已有工程中。

### 存档与副本

仅模板带有的 `addons/gf_starter` 编辑器插件在首次导入时，为没有指定标识的副本写入一个随机的 `application/config/custom_user_dir_name`，并清除一次性初始化标记。保留并提交初始化后的 `project.godot`。每次从原始 ZIP 起步的同名工程各用自己的 [`user://`](https://docs.godotengine.org/en/stable/tutorials/io/data_paths.html)，重开工程或修改显示名都能读回原存档。

复制已初始化的工程会一起复制存档标识。同一产品的团队成员可以保留它。新产品请从原始 ZIP 起步，或在运行副本前自行更改用户目录名称。改变目录名不会自动迁移已有存档。首次导入时需要能写入 `project.godot`，若保存失败，请恢复写入权限并重新打开编辑器。

## 在已有工程里接入

在已启用 GF 的编辑器打开 **项目 → 工具 → GF → 项目工具 → GF 模块与脚本创建器**，或搜索“创建模块或脚本”。

选择 **已有项目 · 接入示例**。页面显示空启动模板的脚本，可选取和复制。工具不会创建文件、替换场景、写入 ProjectSettings 或注册模块。请先按[最小启动与 Installer](../../overview/quickstart/minimal-installer.md)确认 Gf 自动加载，再在项目的启动入口等待一次 `Gf.init()`。已有初始化逻辑时不要重复调用。跨模块装配及加载顺序由项目决定。

## 从一个按钮扩展到业务

先在主场景里完成一次交互。只改分数显示或按钮颜色时，直接由项目修改现有脚本或场景。出现独立加载、复用、释放或测试需求时，再建立边界。

例如玩家得分需要跨场景保留时，在新工程中选择 **新建模块**，父目录填 `res://modules`，名称填 `game`。工具创建 `game/entry.gd` 和三个角色目录。用角色模式选择已有的 `res://modules/game`，每次只创建一个需要的脚本。旧工程可以直接选自己的模块，不需要重排目录。

| 选择 | 输入 | 新增脚本 | 由项目实现的职责 |
| --- | --- | --- | --- |
| Model | `score` | `models/score_model.gd` | 保存分数和不变量 |
| Command | `add_score` | `commands/add_score_command.gd` | 处理一次加分请求 |
| System | `round` | `systems/round_system.gd` | 管理跨回合的行为 |

让应用入口决定何时创建、注册和释放对象，见[最小启动与 Installer](../../overview/quickstart/minimal-installer.md)。在模块的 `entry.gd` 提供项目需要的操作，例如加分和读取当前分数。UI 通过这个入口发起请求，避免直接持有计分模块的内部状态。公共资源放进 `shared/`，尽量保持其与具体玩法无关。

角色脚本按路径使用，默认没有全局 `class_name`。需要公开类型时由项目声明。依赖方向通过代码结构、接口和评审约定表达，GDScript 没有因此获得编译期模块隔离。创建器不写项目契约，不扫描业务源码，不替项目注册模块或补接场景。

## 创建边界与故障恢复

- 新名称使用以小写字母开头的小写字母、数字和下划线。模块必须是新目录。添加脚本时只允许补建选定模块内的角色目录。模块本身必须存在，不要求固定的入口文件。暂存后若发现模块已移走或换成同名目录，创建器返回 `module_required`。已有目标、链接、被普通文件占用的父目录、忽略目录、嵌套的其他 Godot 工程和设备保留名都会阻止创建。
- 模块和角色工具只读取所选脚本模板并核对内容。它不能创建独立工程，也不会从宿主复制内核到其他目录。模板 ZIP 在版本发布时构建。已有工程的设置、入口和注册顺序由项目维护。
- 一次操作只发布一个模块的入口与三个空目录占位文件，或单个角色脚本。页面关闭后编辑器可继续完成任务，重新打开页面能接收进行中的结果。退出编辑器会等待当前文件操作结束。
- 写入前先检查整批目标并暂存文件。Windows 编辑器使用系统 `fsutil file createnew` 预留、`fsutil file queryfileid` 核对文件标识和 `fsutil hardlink create` 排他发布。Linux 编辑器分别使用 `/usr/bin/mktemp`、`/usr/bin/stat` 和 `/usr/bin/link`，并在清理结束前持有打开的文件以避免 inode 被复用。缺少命令或文件系统不支持硬链接时停止。重复运行不会覆盖已有文件。
- 发布所有链接并清理暂存后，工具按原文件标识和内容复核整批目标，再返回 `created`。已发布目标被移走、替换或修改会返回 `delivery_changed` 并指出路径。复核失败、发布冲突或写入失败时，工具只撤回仍能确认由本次创建且内容未变的链接。目录名无法证明目录仍归本次创建，工具保留新建的目标目录路径并逐项列出，供项目核对。暂存名和最终文件名使用同一份原始文件标识和内容校验。即使内容相同，身份变化或无法确认的文件也会保留并报告。出现手动复核清单时，请检查所列位置后再试。逐个复核无法锁住整个目录，其他进程在某个文件复核后仍可修改它。进程崩溃、断电或并发修改目录树时不保证整批原子性。
- 旧版在当前工程初始化、切换主场景、写回 Installer 和自动接线的入口均已移除。已有工程的 `project.godot`、平台覆盖、启动代码和场景保持原样。工具只报告文件创建结果，项目后续自行运行导入、编译与业务测试。
