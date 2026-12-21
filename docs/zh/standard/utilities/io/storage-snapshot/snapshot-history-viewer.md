# 快照历史与查看器

需要做“状态快照级别”的撤回、回滚或编辑器预览恢复时，可以注册 `GFSnapshotHistoryUtility`。

它默认使用所属 `GFArchitecture.get_global_snapshot()` / `restore_global_snapshot()` 捕获和恢复已注册 Model 及可选命令历史，也可以通过回调接入任意项目自定义状态。默认路径会解包 Architecture 的显式 Result：捕获失败时不新增历史记录，恢复事务失败时不移动当前索引。

```gdscript
var snapshots := Gf.get_utility(GFSnapshotHistoryUtility) as GFSnapshotHistoryUtility
snapshots.max_history_size = 32
snapshots.capture({ "reason": "before_preview" })

# 修改项目状态后恢复上一份快照
snapshots.step_back()
```

默认捕获、读取历史和回退时，框架保留单个 Model 或单条命令内的共享容器。读取返回独立副本，修改副本不会改动历史。手动传给 `push_snapshot()` 的值、自定义捕获回调的返回值和元数据仍按值树复制，共享容器会展开。所有入口沿用 `GFVariantData.copy_value()` 的默认准入预算。每份记录保留写入时的复制方式。手动快照、回调快照和元数据读取只复制值树，根节点是数组或字典时都无需查找共享引用。

首次检出后先运行 `godot --headless --import`，成功退出后再运行 `godot --headless --script res://tools/benchmarks/snapshot_history.gd`，对照字典和数组两种根节点下同值独立记录的读取耗时。基准只计时 `get_current_snapshot()`，分别报告三次读数及中位数。 Windows PowerShell 上请在每条 Godot 命令末尾追加 `| Out-Host`，并在下一条命令前执行 `if ($LASTEXITCODE -ne 0) { throw "Godot failed" }`，确保进程成功退出。

早期记录不含 `command_history` 且本级已有撤销或重做条目时，默认拒绝载入会改变 Model 的记录。要随 Model 一起原子切换到空历史，可用 `configure(Callable(), Callable(), { "start_new_timeline": true })`。仅框架默认恢复路径读取此选项。已含历史的记录仍须提供 `restore_command_builder`。

如果状态不在 `GFArchitecture` 里，使用 `configure(capture_callback, restore_callback, options)` 明确传入捕获和恢复逻辑。

`push_snapshot(data, metadata)` 可把外部已经生成的状态压入历史；`restore_index()` / `restore_snapshot_id()` 可按位置或稳定 ID 恢复；`get_debug_snapshot()` 会报告当前索引、可前进/后退状态和保留的 ID 列表。

缩小容量淘汰当前快照时，会尝试恢复剩余的当前位置。恢复回调如果清空或替换历史，旧裁剪过程不再发布已失效记录的恢复通知，也不会把新记录的游标重置为失败位置。

该工具只管理快照栈和深拷贝，不替代 `GFCommandHistoryUtility` 的逐命令 undo/redo，也不替代 `GFStorageUtility` 的持久化写盘。恢复快照涉及业务对象重建、命令反序列化或远端同步时，仍应由项目层提供对应 builder 或回调。

## Storage Viewer

启用插件后，可从 **项目 → 工具 → GF → 诊断工具** 打开存档查看器。它由标准库中的 `GFStorageViewerDock` 承载，用于按 codec 选项查看本地存档内容、校验状态并复制 JSON，方便调试而不绑定任何项目业务结构。

状态采集器、对象重建和场景节点协议由项目层或独立扩展提供；标准快照历史只接收已经形成的 Variant 数据和恢复回调。
