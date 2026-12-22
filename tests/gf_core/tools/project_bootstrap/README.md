# 项目创建验收

聚焦 GUT 覆盖模块与角色目录、名称、非法路径、文件冲突及外部改写保护。测试文件为 `res://tests/gf_core/tools/project_bootstrap/test_gf_project_bootstrap.gd`。

在 Windows 或 Linux 编辑器宿主执行以下命令。

```powershell
python -B tests/gf_core/tools/project_bootstrap/run_editor_smoke.py --keep-logs
```

1. 导入隔离的宿主工程和插件。
2. 在真实编辑器操作创建按钮，检查独立空目录、已有工程、重复运行、失效页面、同名竞争与失败回滚。保留宿主配置、平台覆盖与手写文件。
3. 检查生成脚本的可读性，在新进程中导入只有内核、创建器和示例的独立工程。向运行副本加入在宿主生成的角色脚本，验证独立工程可以加载这些基类。
4. 用测试专属 AutoLoad 观察工程自行加载的主场景。确认按钮已就绪，发送按下和释放事件，观察 0 变成 1。任何预期信号缺失、脚本错误、编辑器警告或进程失败都使验收失败。
