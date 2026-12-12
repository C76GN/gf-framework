# GF Testing

独立的 Godot 测试工具。首个验证组合为 Python 3.15 与 Godot 4.7.2 的 Windows 编辑器构建。运行器需要调试构建的孤儿节点与诊断能力。其他主机需要先跑故障工程。

## 快速试用

将本包解压到游戏工程以外的目录，在该目录运行以下命令。将 godot 替换为本机引擎路径，或设置 GF_GODOT_EXECUTABLE。

```sh
python -c "import shutil; shutil.copytree('addons', 'example/addons')"
python -m gf_testing run --project example --godot godot
```

接入自己的项目时，只复制 addons/gf_testing 到测试工程，并把解压目录加入 PYTHONPATH。编辑器插件可选，启用后使用工具菜单 Run GF Testing。GF_TESTING_PYTHON 可指向 Python 可执行文件。编辑器、终端和 CI 共用命令。游戏导出排除测试目录与测试插件。升级时同步替换监督端与插件。移除测试工具不会影响 GF Runtime。

## 范围和策略

- 在 tests 下递归查找 test_*.gd。每个脚本直接继承 `"res://addons/gf_testing/case.gd"`，每个顶层无参实例方法 test_* 是一条用例。暂不支持内嵌套件、间接继承和参数化。不要用跨行字符串伪造方法声明。宿主建立全量静态清单，每个工作进程只加载本批选中的套件，并核对这些脚本中的全部方法声明。筛选不会跳过工程导入、自动加载项或项目自身显式加载的依赖。
- before_each、测试和 after_each 支持 await。每例新建 Node，清理回调逆序运行。用 track 注册节点，用 expect_released 核实主动释放。watch 支持 0 到 3 个参数，记录每次发射的实参数组。expect_warning 与 expect_error 各消费一条完全匹配的 push_warning 或 push_error。skip 记录原因，调用者随后 return。
- 可选的 gf-testing.json 使用 allow_skip、allow_zero 两个用例身份数组，以及 isolated、display 两个套件相对路径数组。例 `{"isolated":["tests/test_example.gd"],"allow_zero":["tests/test_example.gd::test_collection"]}`。默认禁止跳过和零断言。重复键、同一列表中的重复身份、未知字段和非标准数值会在启动引擎前被拒绝。图形用例需要 --display，另进程执行有全局副作用的套件时使用 isolated。
- --filter 按完整身份做子串筛选。--timeout 为每个进程的总秒数，含停止和回收预留。默认 120 秒。每次运行在 .godot/gf-testing 下生成独立目录。--output 可指定外部父目录。重跑会留下新的记录。plan.json、事件流、原始输出、report.json 与 junit.xml 分别用于复核、定位和展示。只接受本次命令退出成功和匹配本轮计划的报告。筛选通过只证明筛选范围。
- 每次运行都会为导入和各执行批次分配独立的临时用户目录。工作进程在加载套件前检查引擎使用的 user://，宿主核对上报路径。正常结束后回收临时目录。共享批次内的用例仍共享这个目录，写入文件后请主动清理。需要初始存档时由夹具复制测试数据。
- 用例清理后仍挂在场景树中的新节点会被归到创建它的用例，包括挂到 Autoload 下的节点。发现污染后停止复用该进程，后续未执行用例会在报告中标为缺失。
- 监督器验证已知源码、场景和配置的摘要及事件归属。只运行可信项目。工程导入可执行工具脚本，绝对路径、外部服务和平台状态仍需夹具隔离。并行 CI 请为每个命令使用独立的工程副本，避免共享导入缓存。若输出不完整、工作进程卡死或清理证据不足，整轮失败。

## 可选 GF 扩展

单独安装 gf-testing-framework 包，目标组合为 GF 13 开发线和 GF Testing 0.1.0。显式 preload `res://addons/gf_testing_framework/lifecycle.gd`，将 self 以及被测对象传入 expect_disposed、expect_cancelled 或 expect_system_released。expect_task_finished 接收终态查询和兜底取消回调。兜底清理之前先断言被测代码已经主动完成释放。
