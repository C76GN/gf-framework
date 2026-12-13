# GF Testing

独立的 Godot 测试工具。首个验证组合为 Python 3.15 与 Godot 4.7.2 的 Windows 编辑器构建。运行器需要调试构建的孤儿节点与诊断能力。其他主机需要先跑故障工程。

## 快速试用

将本包解压到游戏工程以外的独立空目录。其他 Python 模块或包可能遮蔽宿主或标准库，请将辅助脚本放在此目录之外。进入解包目录后运行以下命令。将 godot 替换为本机引擎路径，或设置 GF_GODOT_EXECUTABLE。

```sh
python -c "import shutil; shutil.copytree('addons', 'example/addons')"
python -m gf_testing run --project example --godot godot
```

接入自己的项目时，只复制 addons/gf_testing 到测试工程，并把解压目录加入 PYTHONPATH。编辑器插件可选，启用后使用工具菜单 Run GF Testing。GF_TESTING_PYTHON 可指向 Python 可执行文件。编辑器、终端和 CI 共用命令。游戏导出排除测试目录与测试插件。升级时同步替换监督端与插件。移除测试工具不会影响 GF Runtime。

## 范围和策略

- 在 tests 下递归查找 test_*.gd。每个脚本直接继承 `"res://addons/gf_testing/case.gd"`，每个顶层无参实例方法 test_* 是一条用例。暂不支持内嵌套件、间接继承和参数化。不要用跨行字符串伪造方法声明。宿主建立全量静态清单，每个工作进程只加载本批选中的套件，并核对这些脚本中的全部方法声明。筛选不会跳过工程导入、自动加载项或项目自身显式加载的依赖。
- before_each、测试和 after_each 支持 await。每例新建 Node，清理回调逆序运行。watch 支持 0 到 3 个参数，记录每次发射的实参数组。skip 记录原因，调用者随后 return。
- 可选的 gf-testing.json 使用 `allow_skip`、`allow_zero` 两个用例身份数组，以及 `isolated`、`display`、`preserve_scene_structure` 三个套件相对路径数组。例 `{"isolated":["tests/test_example.gd"],"allow_zero":["tests/test_example.gd::test_collection"]}`。默认禁止跳过和零断言。重复键、同一列表中的重复身份、未知字段和非标准数值会在启动引擎前被拒绝。图形用例需要 --display，另进程执行有全局副作用的套件时使用 isolated。
- --filter 按完整身份做子串筛选。--timeout 为每个进程的总秒数，含停止和回收预留。默认 120 秒。每次运行在 .godot/gf-testing 下生成独立目录。--output 可指定外部父目录。重跑会留下新的记录。plan.json、事件流、原始输出、report.json 与 junit.xml 分别用于复核、定位和展示。只接受本次命令退出成功和匹配本轮计划的报告。筛选通过只证明筛选范围。
- 每次运行都会为导入和各执行批次分配独立的临时用户目录。工作进程在加载套件前检查引擎使用的 user://，宿主核对上报路径。正常结束后回收临时目录。共享批次内的用例仍共享这个目录，写入文件后请主动清理。需要初始存档时由夹具复制测试数据。
- 运行器按实例 ID 比较用例开始前与清理后的场景树。原节点临时换父节点再复位可以通过。同一路径下换成新对象，或在 Autoload 下遗留新节点，都会被报告。发现污染后停止复用该进程，后续未执行用例会在报告中标为缺失。
- 监督器验证已知源码、场景和配置的摘要及事件归属。只运行可信项目。工程导入可执行工具脚本，绝对路径、外部服务和平台状态仍需夹具隔离。并行 CI 请为每个命令使用独立的工程副本，避免共享导入缓存。若输出不完整、工作进程卡死或清理证据不足，整轮失败。

## 保护共享夹具

`isolated` 为整个套件分配独立进程。同一套件中的各条用例仍会共享 Autoload。默认检查会发现遗留的新节点、同路径替换和根节点直接子项的变化。若还需要保护原有后代，在项目根目录的 `gf-testing.json` 中列出相应套件。

```json
{
  "preserve_scene_structure": ["tests/test_inventory.gd"]
}
```

每条用例开始前记录场景树中各节点的实例 ID 和父节点 ID。清理完成时，原节点消失会记录在 `missing_nodes`，换父节点后未复位会记录在 `reparented_nodes`。两者都会使该用例失败并停止复用当前进程。临时移动后在 `after_each()` 或清理回调中恢复原对象及父子关系可以通过。重建同名节点无法恢复原有身份。

此选项默认关闭，按套件独立生效。它不检查节点属性、名称或后代的同级顺序，也不恢复静态变量、文件或外部系统状态。

## 释放断言与错误诊断

每次成功登记 `expect_released(target, label)` 计一次断言，清理结算时检查对象是否已释放。无效目标登记失败，未释放对象会使测试失败，即使配置了 `allow_zero`。清理器会在核验前释放已执行的回调和返回值，因此清理回调可以临时持有待检查对象。仅调用 `track(node)` 会安排兜底清理，断言数仍为零。下面的用例无需加入零断言白名单。

```gdscript
func test_release() -> void:
    var node := Node.new()
    expect_released(node, "temporary node")
    node.free()
```

`expect_warning` 与 `expect_error` 各消费一条完整匹配的诊断，支持多行消息。消息重复出现时需要逐条声明。工作进程按完整文本匹配，宿主再核对控制台中的对应输出。运行器等 Autoload 的 `_exit_tree()` 执行完毕，在 `_finalize()` 中检查诊断并写入 `end` 事件。即使用例全部通过，缺少结束事件、关闭错误输出或引擎启动和退出期间出现额外诊断都会使整轮失败。

运行期间请保持 `Engine.print_error_messages` 开启。关闭它可能同时抑制 Logger 与控制台错误。运行器在加载套件、执行钩子、测试方法、逐个清理回调和处理帧时检查开关。一旦发现关闭，就恢复诊断以便收尾，记录错误并停止复用该进程。检查点之间同步关闭又恢复的操作可能无法观测，测试代码及其依赖不得临时静音。

## 可选 GF 扩展

单独安装 gf-testing-framework 包，目标组合为 GF 13 开发线和 GF Testing 0.1.0。显式 preload `res://addons/gf_testing_framework/lifecycle.gd`，将 self 以及被测对象传入 expect_disposed、expect_cancelled 或 expect_system_released。expect_task_finished 接收终态查询和兜底取消回调。expect_system_released 与 expect_released 遵循相同计数和释放规则。带兜底操作的适配器在兜底之前检查被测代码的状态。
