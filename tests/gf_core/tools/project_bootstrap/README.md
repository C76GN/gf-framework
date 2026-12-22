# 项目创建验收

聚焦 GUT 覆盖模块与角色目录、名称、非法路径、文件冲突及外部改写保护。回滚测试将新建目录替换为普通文件、空目录和非空目录，要求保留并报告每个被替换的位置。测试文件为 `res://tests/gf_core/tools/project_bootstrap/test_gf_project_bootstrap.gd`。

改动模板或随附文档时，同时运行脚本布局、API 注释契约和 Kit 分发测试。项目创建用例只验证实际写入和运行结果，无法证明发布的模板及文档符合仓库契约。

在 Windows 或 Linux 编辑器宿主执行以下命令。

```powershell
godot --headless -s tests/gf_core/support/gf_gut_cli.gd -gtest=res://tests/gf_core/maintenance/test_gdscript_layout_validation.gd,res://tests/gf_core/maintenance/test_api_surface_contract_validation.gd,res://tests/gf_core/tools/ai_developer/test_gf_ai_developer_tool_package.gd,res://tests/gf_core/tools/project_bootstrap/test_gf_project_bootstrap.gd -gexit
python -B tests/gf_core/tools/project_bootstrap/run_editor_smoke.py --keep-logs
```

1. 导入隔离的宿主工程和插件。
2. 在真实编辑器操作创建按钮，先暂时移走隔离副本的 AutoLoad 输入，验证目标目录仍为空，再恢复源文件。检查独立空目录、已有工程、嵌套工程、重复运行、失效页面、同名竞争与失败回滚。保留宿主配置、平台覆盖与手写文件。
3. 检查生成脚本的可读性，在新进程中导入只有内核、创建器和示例的独立工程。向运行副本加入在宿主生成的角色脚本，验证独立工程可以加载这些基类。
4. 用测试专属 AutoLoad 观察工程自行加载的主场景。确认按钮已就绪，发送按下和释放事件，观察 0 变成 1。任何预期信号缺失、脚本错误、编辑器警告或进程失败都使验收失败。
