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

在已启用 GF 的编辑器打开 **项目 → 工具 → GF → 项目工具 → GF 模块与脚本创建器**，或搜索“创建模块入口或脚本”。

选择 **已有项目 · 接入示例**。页面显示空启动模板的脚本，可选取和复制。工具不会创建文件、替换场景、写入 ProjectSettings 或注册模块。请先按[最小启动与 Installer](../../overview/quickstart/minimal-installer.md)确认 Gf 自动加载，再在项目的启动入口等待一次 `Gf.init()`。已有初始化逻辑时不要重复调用。跨模块装配及加载顺序由项目决定。

## 从一个按钮扩展到业务

先在主场景里完成一次交互。只改分数显示或按钮颜色时，直接由项目修改现有脚本或场景。出现独立加载、复用、释放或测试需求时，再建立边界。

例如玩家得分需要跨场景保留时，可以让项目中的 `game` 模块负责计分。

1. 选择 **创建模块入口**，点击 **选择目录**。在 Godot 目录选择器的 `res://modules` 下新建 `game` 文件夹并选中它，也可以直接选一个已有的模块目录。确认路径是 `res://modules/game`，点击 **创建文件**。这一步只新增 `entry.gd`，无需填写名称。
2. 切换到 **Model**，重新选择 `res://modules/game`，输入 `score`。创建器在需要时补建 `models/`，写入 `models/score_model.gd`。结果栏显示实际脚本路径。
3. 继续选择 **Command** 或 **System** 时可以沿用刚才选定的模块。创建入口、添加角色和查看接入示例之间切换会清空目录。旧项目可以直接选择自己的模块添加角色，无需先创建 `entry.gd` 或调整目录。

| 选择 | 输入 | 新增脚本 | 由项目实现的职责 |
| --- | --- | --- | --- |
| Model | `score` | `models/score_model.gd` | 保存分数和不变量 |
| Command | `add_score` | `commands/add_score_command.gd` | 处理一次加分请求 |
| System | `round` | `systems/round_system.gd` | 管理跨回合的行为 |

让应用入口决定何时创建、注册和释放对象，见[最小启动与 Installer](../../overview/quickstart/minimal-installer.md)。在模块的 `entry.gd` 提供项目需要的操作，例如加分和读取当前分数。UI 通过这个入口发起请求，避免直接持有计分模块的内部状态。公共资源放进 `shared/`，尽量保持其与具体玩法无关。

角色脚本按路径使用，默认没有全局 `class_name`。需要公开类型时由项目声明。依赖方向通过代码结构、接口和评审约定表达，GDScript 没有因此获得编译期模块隔离。创建器不写项目契约，不扫描业务源码，不替项目注册模块或补接场景。

## 创建边界与故障恢复

- 入口文件名固定为 `entry.gd`。角色名使用以小写字母开头的小写字母、数字和下划线。创建器只检查所选模板和本次路径，拒绝已有目标、链接、被文件占用的父目录、设备保留名、忽略目录及嵌套工程。
- 模块目录由项目准备。创建器不创建或重建它，也不接收旧的“父目录加模块名”请求。一次操作只生成一个脚本，不预建其他角色目录或写占位文件。已有工程的设置、启动代码和场景保持原样。
- 创建器在工程根目录暂存脚本，核对模块目录标识，再通过硬链接排他创建最终文件。Windows 使用系统 `fsutil`，Linux 使用 `/usr/bin/mktemp`、`/usr/bin/stat` 和 `/usr/bin/link`。缺少命令、跨卷或文件系统不支持硬链接时停止。不会回退到覆盖写入。
- 发现所选模块在发布前被移走或替换，返回 `module_required`。链接后，创建器复核文件身份、内容与模块目录标识。发现交付变化会返回 `delivery_changed`，提示核对相应路径。工具只清理能确认的暂存文件。若补建角色目录后写入失败，目录会保留并列出。
- 排他创建只保护最终文件名，无法锁定整个目录树。创建期间请避免并发移动模块。文件系统操作之间发生的变化可能需要手动处理，工具不承诺崩溃恢复或跨进程事务。
- 关闭页面后任务由编辑器持有，重开页面能接收进行中的结果。退出编辑器会等待本次操作结束。项目随后自行导入、编译和验证业务交互。
