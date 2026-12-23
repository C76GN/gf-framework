# GF Starter 与模块工具验收

维护者在 GF 仓库中用 `python -B tools/build_gf_starter.py` 构建独立模板，默认输出到 `build/gf-starter-<version>.zip`。发行工作流使用同一打包函数，清单的 `starter` 制品与检出版本逐项比对。开发者下载 ZIP 后即可在 Godot 中导入，不需要 Python、已安装的 GF 或可提供内核的宿主工程。

`starters/gf/` 是发行输入，不能单独代替打包后的工程。打包时将只读接入示例 `empty.gd.txt` 原样放到根目录 `main.gd`，并附上内核、插件和模块工具。工具内五份脚本模板使用 LF 归一化后的 SHA-256。调整脚本模板时同步核对 `gf_project_bootstrap_templates.gd` 中对应条目。模板专用首次导入插件存放在 `starters/gf/addons/gf_starter/`，不能加入面向已有工程的插件包。

## 本地复跑

在 Windows 或 Linux 完成仓库的 Godot 首次导入后运行以下命令。

```powershell
python -B tests/gf_core/tools/test_build_gf_release_artifacts.py
godot --headless -s tests/gf_core/support/gf_gut_cli.gd "-gtest=res://tests/gf_core/maintenance/test_gdscript_layout_validation.gd,res://tests/gf_core/maintenance/test_api_surface_contract_validation.gd,res://tests/gf_core/kernel/editor/test_gf_workspace_tasks.gd,res://tests/gf_core/tools/ai_developer/test_gf_ai_developer_tool_package.gd,res://tests/gf_core/tools/project_bootstrap/test_gf_project_bootstrap.gd" -gexit
python -B tests/gf_core/tools/project_bootstrap/run_editor_smoke.py --keep-logs
```

## 回归范围

1. 用临时宿主明确选择已有目录，验证仅添加入口和按需添加三类角色，核对结果栏的完整路径、切换后的空选项及角色间已选目录的保留。只读接入示例、已卸载的页面、已退役的整工程入口不能提交创建任务。重新打开页面可接收在途模块任务的结果。宿主保留自己的插件包装、平台覆盖、入口和已有文件。
2. GUT 验证路径与名称预检、现有模块被移走或同名替换、目录被占用，以及暂存或发布文件被改写、移走、删除和同内容替换。验证每次只添加一个脚本。模块目录被同名替换时，不向替换目录补建角色目录或写入脚本。对其他写入者修改的文件，报告并保留。
3. 从发行源码构建 ZIP，核对归档路径和内容。单元测试还要求同输入重复构建得到相同摘要，并验证缺失插件和内核改写会被发现。
4. 将同一个 ZIP 解压到三个目录，使用相同的用户数据根。第三份工程在首次导入前指定 `UserChoice`，导入后标识必须保持不变。独立导入完成后再装入测试观察脚本，前两份工程必须默认启动无子节点的 Main 并完成 GF 初始化。首份写入的存档标记对第二份不可见。仅修改首份的显示名，重新导入并重启后应读回原标记。
5. 在测试副本加载由实际工具创建的角色脚本，单独运行可选的计数器场景并验证按钮从 0 变为 1。缺失标记、引擎警告、脚本错误、源文件变化或进程异常都会使冒烟测试失败。
