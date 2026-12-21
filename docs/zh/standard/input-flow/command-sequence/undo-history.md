# 可撤销命令历史

`GFUndoableCommand` 保存编辑前的状态，在 `undo(context)` 中用 `context.get_snapshot()` 取回。`GFCommandHistoryUtility` 负责执行命令、自动压栈、撤销和重做。

## 快照语义

准备昂贵预览前，可以把**实际要保存的修改前状态**交给 `GFUndoableCommand.check_snapshot(before)`。预检不需要命令实例，不生成快照副本，也不改变历史或输出日志。预检通过后数据仍可变化。提交时先核对文档修订，再显式选择下方的一种写入方式。每次写入自行预检，只有完整复制成功才替换旧快照。无需预览时可以直接发起写入。

预检和同步写入直接返回报告字典，分步操作通过 `get_result()` 返回报告。检查 `result.ok`，不要对整个字典作布尔判断。成功报告的 `counts_complete` 为真。失败时 `error_kind` 给出首次拒绝原因，`error_path` 用数组下标或字典条目的序号与 `.key`、`.value` 定位。预算超限时另有 `limit_kind`、`limit` 和触发拒绝的下界 `observed`。此时 `items`、`packed_items`、`estimated_bytes` 和 `maximum_depth` 只描述已处理部分。检查容器长度就能拒绝过大的输入，无需遍历所有元素。

| 限制 | 计算方式 |
| --- | --- |
| `max_depth` | 根深度为 0，最大 128 |
| `max_key_depth` | 每个字典键从自身开始，任一分支最多嵌套 50 层 Array 或 Dictionary。键内字典的键和值都计入。普通值仍按整体深度计量 |
| `max_items` | 最多 100,000 项，根、字典键和值分别计数。普通数组可含 99,999 个整数 |
| `max_estimated_bytes` | 单个快照 16 MiB，每个访问项估算 64 字节，文本另计每字符 4 字节。Packed 数组按一项和连续载荷计费，Packed 字符串还逐串计入开销 |

容器键插入字典后应保持内容稳定。预检在查表前检查键的深度和环，避免触发引擎的递归散列或相等比较上限。失效键无法查回时报告 `source_changed`，两个枚举项落到同一键时报告 `duplicate_key`。任一失败都保留原快照。

数据在单次调用期间须保持稳定。共享容器每次出现都检查所在路径的深度，重复计算访问项和估算字节。写入未被中断时，同一输入的预检与写入给出相同的数据计量。只有写入成功后，命令才会保存独立副本和共享关系。

`get_snapshot()` 每次读回都与命令内部、原输入和上次读回隔离。一次读回中的数组、字典和 Packed 数组保留共享关系。例如，若 `selection` 和 `all_cells[0]` 原本指向同一字典，修改读回结果的 `selection.hp` 也会改变该结果中的 `all_cells[0].hp`。内容相同的两个独立字典仍相互独立。

## 选择写入方式 {#capture-options}

| 场景 | 调用 | 预算耗尽时 |
| --- | --- | --- |
| 本次必须在有限工作量内返回 | `command.try_set_snapshot(before, budget)` | 写入失败，旧快照不变 |
| 允许调用线程持续阻塞 | `command.try_set_snapshot_blocking(before)` | 没有执行上限，仍执行数据准入 |
| 需要跨帧完成 | `command.begin_set_snapshot(source, total_budget)` | 单次额度用完暂停，整次额度用完失败 |

同步有界写入和每次 `step()` 的 `GFExecutionBudget` 至少设置一项正数的 `max_steps` 或 `max_elapsed_msec`。传入空预算会得到 `invalid_policy`。可以附加取消令牌。整次预算包含预检、身份索引、复制和提交前检查。每次访问、容器收尾、Packed 字符串计量、桶内候选比较和提交检查都会消耗步数。步数衡量执行工作，和数据准入中的访问项数分开计算。

`step(frame)` 以调用开始时剩余的步数和原始截止时间为上限。发布前按当前步数上限复核已计费的工作。若回调将上限从 4 收紧到 3，已完成 4 步的操作会保留旧值。整次超限返回 `failed`，仅帧超限返回 `pending`，恰好达到上限可发布。最后一次读钟回调收紧的时限立即生效。若时钟已更换或缺少新时限的读数，本帧不能发布。重置或扩充帧预算只对后续调用生效。暂停前也会复核整次期限。帧和整次期限同时耗尽时，本次就返回 `failed`，旧快照仍可用。

从旧版迁移时，把 `set_snapshot(data)` 换成上表中符合业务时限的入口。同步调用要读取返回字典的 `ok` 字段，分步调用须等到 `succeeded`。13.0 不提供旧入口的转发方法。

三种入口共用捕获流程。仅写入时保留遍历位置并建立共享引用索引。索引会分块读取内容。普通字符串和 `PackedStringArray` 中的文本每块最多 1,024 个字符，定宽 Packed 数组每块最多 1,024 个元素。长数组的每个块都参与指纹计算，推进预算耗尽后可以从下一块继续。指纹只用于筛选候选，最终通过 `is_same` 判断共享关系。指纹碰撞或大量同值但独立的容器仍可能使总比较次数随容器数量平方增长。同一指纹首次出现时只记录位置，重复时才分配分块候选桶。长桶分块查找，复制逐项完成。复制期间每步最多回收一个候选块，正常提交前索引已排空。取消或失败时仍会释放剩余临时数据，旧快照及独占来源的最后一个引用也可能在一次调用中释放。

预算采用协作式检查，无法抢占单个原生操作或保证硬实时。

## 分步捕获 {#step-capture}

`GFUndoSnapshotSource.take_exclusive()` 要求项目交出整张图的独占写权限，包括所有嵌套数组、字典、键和值以及 Packed 数组。调用方必须先关闭所有其他写入口，或交出本来就独占的数据。GF 不在启动时复制整张图，也无法拦截外部通过残留别名直接写入。若项目仍有未受控的别名，先取得稳定版本再移交。仅维护根对象的版本号无法保护嵌套写入。

以下示例在同一线程逐帧推进。每帧创建新预算，整次可选的 `total_budget` 独立累计，耗时包含帧间等待。提前恢复编辑时先调用 `source.reclaim()`，首次调用取得原图并使进行中的操作以 `source_changed` 结束。终态通知内重入或之后再次收回都只能得到 `null`。来源只能认领一次。

```gdscript
func capture_before_edit(
	command: GFUndoableCommand,
	source: GFUndoSnapshotSource,
	total_budget: GFExecutionBudget,
	frame_steps: int
) -> bool:
	var operation: GFUndoSnapshotOperation = command.begin_set_snapshot(source, total_budget)
	while operation.get_status() == &"pending":
		var frame := GFExecutionBudget.new({ "max_steps": frame_steps })
		if operation.step(frame) == &"pending":
			await get_tree().process_frame
	return operation.get_status() == &"succeeded"
```

在操作所属线程，可于取得提交资格前调用 `GFUndoSnapshotOperation.cancel()`，用 `get_stage()` 区分 `preflight`、`index`、`copy` 和 `commit`。用 `get_result()` 查看报告。取消、校验失败及执行超限都保留旧快照。新请求会取代仍在进行的旧请求，旧请求返回 `superseded`。终态为 `succeeded`、`failed` 或 `cancelled`，再次推进只返回该终态。

创建操作时固定总预算的剩余步数、原时钟、计时起点与时限。操作自己累计消耗，同时继续遵守当前预算。调用 `configure()`、`reset()`、换钟或提高上限不会为已开始的操作补充额度。预算对象的 `get_steps()` 仍显示该对象最近一次重置后的计数。只需更换取消令牌时可用 `bind_cancel_token()`。

提交前轮询两个取消视图，随后复核本次推进和整次操作的期限。最后一次轮询若耗尽本帧时间，操作停在 `commit`，保留旧快照或原历史。传入新的帧预算可继续提交。整次超时则终止操作。最后一次项目回调结束后，框架检查两个预算的违规记录，同步检查两个来源的取消登记并一次性决定提交资格。裁决不回调项目代码，不读时钟，也不消耗额外步数。

- `GFCancellationSource` 的令牌与后台任务的 `context.get_cancel_token()` 会主动登记取消。登记先于裁决时保留旧快照，状态为 `cancelled`，相关预算记为已取消。即使本帧令牌的查询触发了整次令牌的取消，规则也相同。先取得提交资格时，后续取消不会撤回已经获准的发布。
- 允许通过 `bind_cancel_token()`、属性赋值或 `configure()` 更换来源。先解绑、后取消旧来源时，旧来源不再影响捕获。先登记取消、后解绑时，取消对当前捕获仍生效，包括在取消回调中换绑或调用 `reset()`。整次预算从操作启动起追踪，单次预算只覆盖对应的 `step()`。暂停前也会同步检查登记，最后一次读钟期间的取消仍使操作终止。暂停裁决之后才取消上一帧的来源，不影响使用新来源的下一帧。复用预算开始新请求前应重置违规状态并换掉已取消的来源。
- 自定义 `GFCancellationView` 如果只实现轮询，只能保证各自检查点看到的状态。需要在同线程回调中直接阻止发布时，可在取得提交资格前调用操作的 `cancel()`。
- 命令、捕获操作、来源和预算仍须由同一线程串行使用。普通取消源在主线程修改。跨线程取消后台工作时，通过任务所属的工具请求取消，由后台上下文登记，不能从另一线程直接操作捕获对象。

先遇到的数据错误或执行中断决定本次报告。中断时 `error_kind` 为 `execution_interrupted`，可从预算的 `get_violation_reason()` 查询原因。调用前已取消时访问项数为 0。预检被中断时 `counts_complete` 为假，预检完成后才中断则为真。需要独立计量时使用 `check_snapshot()`。

## 改用命令自己的撤销数据 {#custom-undo}

每次编辑创建新的命令实例。类、配置、工厂和业务逻辑可以复用。一个实例从提交预留到离开任一服务的撤销和重做栈期间只属于这一条历史。即使准备好新快照，`execute_command()` 也会在写入前拒绝重复提交并报告 `undoable_command.instance_in_history`。手动 `record()` 拒绝时保留双栈，调用前的业务写入由项目负责。导入构建器须为每行返回不同的新实例。正常撤销和重做继续使用原命令。

裁剪、清栈或丢弃重做分支会释放对应实例。旧检查点不会延长占用，实例被重新提交后也不能通过旧检查点夺回。`GFArchitecture.send_command()` 仍遵守单次发送约定。直接调用业务方法会绕过历史准入。

先准备好本次撤销所需的数据，再核对文档版本并应用编辑。捕获仍在进行、失败或取消时，历史工具默认拒绝 `record()`、自动记录和重做提交。此时即使结果钩子返回 `true`，也不能用旧快照为新编辑提供撤销保证。

同步和异步撤销、重做都会在调用业务方法前检查栈顶资格，忙碌通知和依赖注入后再次确认。没有可用方案时返回 `false`，不调用 `undo()` 或 `execute()`，也不移动历史。按钮和 `can_undo()`、`can_redo()` 反映相同的资格。

迁移命令时，请同步更新下列回调。上下文类型为 `GFUndoableCommand.HistoryContext`，每次 `context.get_snapshot()` 都返回独立副本。例如条目提交了 10，命令后来捕获了 20。异步回调让帧前后和导出都读到 10，命令无参 `get_snapshot()` 一直读到 20。

| 回调 | 读取依据 |
| --- | --- |
| `execute(context = null)` | 首次执行传空，重做使用重做栈顶的条目 |
| `should_record(result, context)` | 首次执行结束时的捕获 |
| `undo(context)`、`is_undo_successful(result, context)` | 同一次撤销共用条目上下文 |
| `is_redo_successful(result, context)` | 与重做执行共用提交前的上下文 |
| `serialize(context)` | 当前导出条目，旧的无参序列化器需要迁移 |

重做成功后，期间发布的新快照替换旧载荷，`mark_custom_undo_ready()` 切换到自定义依据并清除旧载荷。没有发布新依据就沿用原条目。重做失败不替换条目。捕获未就绪时请先完成捕获或确认自有撤销数据。

首次执行时，命令仍可在写入前保存旧值，并在结果钩子里确认使用差量。以下示例要求同步返回或异步发出一个布尔值。首次执行和重做共用同一判断。

```gdscript
func should_record(result: Variant, _context: GFUndoableCommand.HistoryContext) -> bool:
	if not result is bool or not result:
		return false
	if _delta_ready:
		mark_custom_undo_ready()
	return true


func is_redo_successful(result: Variant, _context: GFUndoableCommand.HistoryContext) -> bool:
	return should_record(result, _context)
```

接管会使未完成的操作以 `superseded` 结束，清除已存快照，并让 `get_snapshot()` 返回 `null`。`undo()` 此后要读取命令自己的数据。声明本身不会入栈，也不会改变历史栈的位置。直接记录仍由项目调用 `record()`。自动记录和重做仍分别受上述两个结果钩子约束。每次开始新的捕获都要重新等待成功或确认新的替代数据，重做前应重置项目的 `_delta_ready` 标志。

循环、运行时对象、对象类型容器、Callable、Signal 和 RID 均拒绝。项目另存的重做数据、预览、历史总量及文档提交由项目管理。

## 同步写入示例 {#blocking-capture}

```gdscript
## 用位置值快照支持撤销；执行环境须已注册项目的 GridModel。
class_name MoveTileUndoableCommand extends GFUndoableCommand

## 本条命令的目标位置；撤销依据独立保存的执行前快照。
var new_pos: Vector2

## 固定本次移动目标，供首次执行与重做使用。
func _init(n_pos):
	new_pos = n_pos

## 先保存当前位置再移动；缺少模型时不产生移动副作用。
func execute(_context: GFUndoableCommand.HistoryContext = null) -> Variant:
	var grid_model := get_model(GridModel) as GridModel
	if grid_model == null:
		return false
	var saved := try_set_snapshot(grid_model.current_pos, GFExecutionBudget.new({ "max_steps": 16 }))
	if not saved.ok:
		return false
	grid_model.current_pos = new_pos
	return true

func should_record(result: Variant, _context: GFUndoableCommand.HistoryContext) -> bool:
	return result == true

func is_redo_successful(result: Variant, _context: GFUndoableCommand.HistoryContext) -> bool:
	return result == true

## 将模型恢复到该命令执行前的位置；缺少模型时保持原状。
func undo(context: GFUndoableCommand.HistoryContext) -> Variant:
	var grid_model := get_model(GridModel) as GridModel
	if grid_model == null:
		return false
	grid_model.current_pos = context.get_snapshot()
	return true

func is_undo_successful(result: Variant, _context: GFUndoableCommand.HistoryContext) -> bool:
	return result == true
```

## 历史栈

```gdscript
var stack := Gf.get_utility(GFCommandHistoryUtility) as GFCommandHistoryUtility
stack.execute_command(MoveTileUndoableCommand.new(Vector2(5, 6)))

stack.undo_last()
```

`GFUndoableCommand.action_name` 是可选标签，默认保持为空。需要在历史面板、日志或调试工具里显示命令名称时，项目命令应显式设置自己的本地化文案或稳定 ID。

## 内存中的历史往返 {#in-memory-history}

默认条目与自定义条目共用按预算推进的图复制，默认输入是该条目已提交的快照。自定义 `serialize(context)` 须返回纯数据字典。单栈和双栈恢复都会按命令复制条目，再把独立副本交给构建器。一个条目内的字典、数组和 Packed 数组保留共享关系。跨命令和跨外部编码格式的引用关系不在保证范围内。

每个历史条目连同外层字段最多 256 层、1,000,000 次访问、64 MiB 估算字节，容器键规则与快照相同。保存和恢复检查 Result 的 `ok`。只有保存成功时才有 `data`。分步操作通过 `begin_serialize_history()` 和 `begin_deserialize_history()` 启动，详见[序列化与恢复](../../../kernel/messaging/command-history/persistence.md)。完整恢复要求 `undo` 和 `redo` 均为数组。条目复制、构建或就绪检查失败时保留原双栈。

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

使用架构读档时，改用 `stack.bind_history_buttons(undo_button, redo_button)` 可以自动跟随忙碌状态。自定义面板可在恢复期间逐帧读取 `stack.is_processing_operation` 或 `stack.get_history_state()["is_processing_operation"]`，显示“正在恢复，暂不能撤销”。框架同时拒绝历史写入。若原来有 3 条记录，目标为 5 条，跨帧期间仍显示 3 条。成功后一次同步 5 条，完整回滚后一次同步 3 条。预检失败没有历史通知。请检查恢复结果的 `ok` 和 `rolled_back`，不要用通知推断成败。

普通命令和独立历史导入开始时仍发布 busy 状态；返回 `Signal` 时进一步发布异步等待状态。成功、失败、跳过记录和恢复失败都会在终态判断完成、操作锁释放后发布当前计数与可用状态，因此失败命令也不会让按钮一直禁用。直接记录、清空非空历史、容量变化及实际生命周期重置同样通知；空 `clear()` 和同值容量赋值不通知。`revision` 按状态变化递增，裁剪后计数相同或恢复成相同深度的不同命令也能观察到更新。

信号同步发射，载荷是只读快照；`get_history_state()` 返回独立的可写字典。通知回调是观察点：`record`、执行、撤销、重做、清空、恢复和容量修改请求都会被拒绝，后续操作应在回调返回后提交。`init()` / `dispose()` 仍可立即取消当前生命周期，重置状态会在当前发射结束后发布，旧代操作不会继续执行命令、等待或提交历史。通知描述历史状态，不是业务成功事件；命令结果仍由执行入口和项目命令的结果 hook 判断。

## 使用边界

异步可撤销命令应使用历史工具的异步入口。同步 `undo_last()` / `redo()` 只有调用命令后才能看到返回值是否为 `Signal`；此时返回 `false` 只表示历史栈没有提交移动，不表示命令在返回 `Signal` 前启动的同步或 deferred 副作用已撤销。不能在执行前确定模式的调用方应统一使用异步入口；如果命令需要取消，应在项目命令里显式实现可取消逻辑。超时只告警并继续持有历史锁，不能取消已经开始的命令副作用。

`deserialize_history(data, builder, budget)` 和 `deserialize_full_history(data, builder, budget)` 会先在独立候选栈中验证全部条目、调用 builder 并注入依赖，全部成功后才原子替换当前 undo/redo 栈。无效 builder、非 Dictionary 条目或任一 builder 返回非 `GFUndoableCommand` 时都会报告错误，并完整保留调用前的两个历史栈。旧命令在提交终态通知完成后释放。此时收回输入不会改变恢复结果，生命周期重置会产生新的状态通知。全局恢复失败时框架用原命令核验回滚，构建器对项目数据造成的外部副作用仍由项目负责。
