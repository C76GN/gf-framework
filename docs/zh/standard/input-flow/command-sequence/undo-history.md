# 可撤销命令历史

`GFUndoableCommand` 在命令基础语义上增加 `check_snapshot()`、`try_set_snapshot()`、`get_snapshot()` 和 `undo()`，适合编辑器操作、运行时流程回放、预览工具和其他需要按步骤撤销的流程。`GFCommandHistoryUtility` 负责执行命令、自动压栈、撤销和重做。

## 快照语义

准备昂贵预览前，可以把**实际要保存的修改前状态**交给 `GFUndoableCommand.check_snapshot(before)`。预检不需要命令实例，不生成快照副本，也不改变历史或输出日志。预检通过后数据仍可变化。提交时先核对文档修订，再调用 `command.try_set_snapshot(before)`。它重新检查输入，只有完整复制成功才替换旧快照。无需预览时可直接写入。

两次调用都返回字典。检查 `result.ok`，不要对整个字典作布尔判断。成功报告的 `counts_complete` 为真。失败时 `error_kind` 给出首次拒绝原因，`error_path` 用数组下标或字典条目的序号与 `.key`、`.value` 定位。预算超限时另有 `limit_kind`、`limit` 和触发拒绝的下界 `observed`。此时 `items`、`packed_items`、`estimated_bytes` 和 `maximum_depth` 只描述已处理部分。检查容器长度就能拒绝过大的输入，无需遍历所有元素。

| 限制 | 计算方式 |
| --- | --- |
| `max_depth` | 根深度为 0，最大 128 |
| `max_items` | 最多 100,000 项，根、字典键和值分别计数。普通数组可含 99,999 个整数 |
| `max_estimated_bytes` | 单个快照 16 MiB，每个访问项估算 64 字节，文本另计每字符 4 字节。Packed 数组按一项和连续载荷计费，Packed 字符串还逐串计入开销 |

数据在单次调用期间须保持稳定。共享容器每次出现都检查所在路径的深度，重复计算访问项和估算字节。写入未被中断时，同一输入的预检与写入给出相同的数据计量。只有写入成功后，命令才会保存独立副本和共享关系。

`get_snapshot()` 每次读回都与命令内部、原输入和上次读回隔离。一次读回中的数组、字典和 Packed 数组保留共享关系。例如，若 `selection` 和 `all_cells[0]` 原本指向同一字典，修改读回结果的 `selection.hp` 也会改变该结果中的 `all_cells[0].hp`。内容相同的两个独立字典仍相互独立。

预检只检查上面的三项预算、类型和循环，不做共享引用查找。写入才建立引用表。大量同值但独立的容器会使候选比较次数呈平方增长。默认写入不额外限制比较次数。时间敏感的调用可传入独立的 `GFExecutionBudget`，例如 `command.try_set_snapshot(before, GFExecutionBudget.new({ "max_elapsed_msec": 100 }))`。也可配置 `max_steps` 或绑定取消令牌。

需要完整计量时单独调用 `check_snapshot()`。传入执行预算的 `try_set_snapshot()` 从预检前开始检查取消和耗时。每次预检访问、每个 Packed 字符串、索引阶段的容器访问和候选比较都消耗步数。复制前后也会检查取消和耗时。检查是协作式的，无法抢占单次原生操作。

先遇到的数据错误或执行中断决定本次报告。中断时 `error_kind` 为 `execution_interrupted`，可从预算的 `get_violation_reason()` 查询原因。调用前已取消时访问项数为 0。预检被中断时 `counts_complete` 为假，计数只反映已扫描部分。预检完成后才中断则为真。所有失败都保留原快照及其共享关系，可用新的执行预算重试。

循环、运行时对象、对象类型容器、Callable、Signal 和 RID 均拒绝。项目另存的重做数据、预览、历史总量及文档提交由项目管理。

```gdscript
## 用位置值快照支持撤销；执行环境须已注册项目的 GridModel。
class_name MoveTileUndoableCommand extends GFUndoableCommand

## 本条命令的目标位置；撤销依据独立保存的执行前快照。
var new_pos: Vector2

## 固定本次移动目标，供首次执行与重做使用。
func _init(n_pos):
	new_pos = n_pos

## 先保存当前位置再移动；缺少模型时不产生移动副作用。
func execute() -> Variant:
	var grid_model := get_model(GridModel) as GridModel
	if grid_model == null:
		return false
	var saved := try_set_snapshot(grid_model.current_pos)
	if not saved.ok:
		return false
	grid_model.current_pos = new_pos
	return true

func should_record(result: Variant) -> bool:
	return result == true

func is_redo_successful(result: Variant) -> bool:
	return result == true

## 将模型恢复到该命令执行前的位置；缺少模型时保持原状。
func undo() -> Variant:
	var grid_model := get_model(GridModel) as GridModel
	if grid_model == null:
		return false
	grid_model.current_pos = get_snapshot()
	return true

func is_undo_successful(result: Variant) -> bool:
	return result == true
```

## 历史栈

```gdscript
var stack := Gf.get_utility(GFCommandHistoryUtility) as GFCommandHistoryUtility
stack.execute_command(MoveTileUndoableCommand.new(Vector2(5, 6)))

stack.undo_last()
```

`GFUndoableCommand.action_name` 是可选标签，默认保持为空。需要在历史面板、日志或调试工具里显示命令名称时，项目命令应显式设置自己的本地化文案或稳定 ID。

## 观察历史状态

历史面板可以监听 `history_changed(snapshot)`，并在连接时用 `get_history_state()` 获取初始状态。快照固定包含 `revision`、`undo_count`、`redo_count`、`max_history_size`、`can_undo`、`can_redo`、`is_processing_operation` 和 `is_processing_async`，仅有整数和布尔值，不复制历史栈或暴露命令引用。

```gdscript
stack.history_changed.connect(func(state: Dictionary) -> void:
	undo_button.disabled = not state["can_undo"]
	redo_button.disabled = not state["can_redo"]
)
var initial_state := stack.get_history_state()
undo_button.disabled = not initial_state["can_undo"]
redo_button.disabled = not initial_state["can_redo"]
```

命令调用前会发布真实操作锁的 busy 状态；返回 `Signal` 时进一步发布异步等待状态。成功、失败、跳过记录和恢复失败都会在终态判断完成、操作锁释放后发布当前计数与可用状态，因此失败命令也不会让按钮一直禁用。直接记录、清空非空历史、容量变化及实际生命周期重置同样通知；空 `clear()` 和同值容量赋值不通知。`revision` 按状态变化递增，裁剪后计数相同或恢复成相同深度的不同命令也能观察到更新。

信号同步发射，载荷是只读快照；`get_history_state()` 返回独立的可写字典。通知回调是观察点：`record`、执行、撤销、重做、清空、恢复和容量修改请求都会被拒绝，后续操作应在回调返回后提交。`init()` / `dispose()` 仍可立即取消当前生命周期，重置状态会在当前发射结束后发布，旧代操作不会继续执行命令、等待或提交历史。通知描述历史状态，不是业务成功事件；命令结果仍由执行入口和项目命令的结果 hook 判断。

## 使用边界

异步可撤销命令应使用历史工具的异步入口。同步 `undo_last()` / `redo()` 只有调用命令后才能看到返回值是否为 `Signal`；此时返回 `false` 只表示历史栈没有提交移动，不表示命令在返回 `Signal` 前启动的同步或 deferred 副作用已撤销。不能在执行前确定模式的调用方应统一使用异步入口；如果命令需要取消，应在项目命令里显式实现可取消逻辑。超时只告警并继续持有历史锁，不能取消已经开始的命令副作用。

`deserialize_history()` 和 `deserialize_full_history()` 会先在独立候选栈中验证全部条目、调用 builder 并注入依赖，全部成功后才原子替换当前 undo/redo 栈。无效 builder、非 Dictionary 条目或任一 builder 返回非 `GFUndoableCommand` 时都会报告错误，并完整保留调用前的两个历史栈。builder 自身产生的外部副作用仍属于项目代码责任，框架只保证历史栈提交的原子性。
