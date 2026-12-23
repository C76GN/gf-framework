# 项目创建验收

聚焦 GUT 覆盖模块与角色目录、名称、非法路径、文件冲突及外部改写保护。回滚测试将新建目录替换为普通文件、空目录和非空目录，要求保留并报告每个被替换的位置。对文件还覆盖相同字节替换暂存文件与最终文件、不同字节替换暂存文件、发布前接管及第二个目标的真实冲突。另在最后一个链接发布前删除、移动、原地改写或用相同内容替换前一个目标，要求整批交付不能报成功，且不能删除其他写入者的数据。测试文件为 `res://tests/gf_core/tools/project_bootstrap/test_gf_project_bootstrap.gd`。

内核和创建器的发行路径调整时，同步维护 `gf_project_bootstrap_templates.gd` 中的 `_RELEASE`。列出脚本即可，工具自动读取同名 UID。固定模板改动需要复核其启动输入，用 LF 换行的 UTF-8 原文更新 `_TEMPLATE_DIGESTS`。改动模板或随附文档时，同时运行脚本布局、API 注释契约和 Kit 分发测试。项目创建用例只验证实际写入和运行结果，无法证明发布的模板及文档符合仓库契约。

在 Windows 或 Linux 编辑器宿主执行以下命令。

```powershell
godot --headless -s tests/gf_core/support/gf_gut_cli.gd -gtest=res://tests/gf_core/maintenance/test_gdscript_layout_validation.gd,res://tests/gf_core/maintenance/test_api_surface_contract_validation.gd,res://tests/gf_core/tools/ai_developer/test_gf_ai_developer_tool_package.gd,res://tests/gf_core/tools/project_bootstrap/test_gf_project_bootstrap.gd -gexit
python -B tests/gf_core/tools/project_bootstrap/run_editor_smoke.py --keep-logs
```

1. 将含第二个 `GFModel` 的忽略备份和未发行的本地 JSON 放入隔离副本，并让宿主插件通过本地 `host_entry.gd` 继承发行入口。实际导入宿主后，要求创建器对未发行的插件入口返回 `missing_source`，目标仍为空。
2. 恢复发行入口。在真实编辑器操作创建按钮，分别暂时移走隔离副本的 AutoLoad 输入、加入不同平台或自定义标签的主场景覆盖，验证目标目录仍为空，再恢复源文件。正常创建时卸载页面，下一帧重新打开，检查它能接收进行中的任务结果。检查独立空目录、已有工程、嵌套工程、重复运行、失效页面、同名竞争与失败回滚。确认只读接入模式无写入操作，模块和三个角色的按钮都提交异步任务。保留宿主配置、平台覆盖与手写文件。
3. 按原始输入快照比对实际发行路径和内容，确认没有复制备份和本地文件。检查生成脚本的可读性，在新进程中导入只有内核、创建器和示例的独立工程。向运行副本加入在宿主生成的角色脚本，验证独立工程可以加载这些基类。
4. 分别在独立编辑器创建计数器和空启动两种工程，逐个导入和重启。用测试专属 AutoLoad 观察工程自行加载的主场景。计数器按钮就绪后发送按下和释放事件，观察 0 变成 1。空启动要求根节点为无子节点的 Node，且 GF 架构已完成初始化。任何预期信号缺失、脚本错误、编辑器警告或进程失败都使验收失败。
