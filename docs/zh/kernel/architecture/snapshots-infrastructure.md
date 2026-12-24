# Kernel 全局快照与内核基础设施

这一页说明 `GFArchitecture` 的全局快照能力，以及 Kernel 中可复用的脚本类型检查、对象属性访问和时间提供者协议。

## `GFArchitecture` 全局状态快照

`GFArchitecture` 提供了全局状态快照入口，用于收集所有已注册 `GFModel` 的持久化字段，并在存在实现命令历史序列化方法的 Utility 时附带命令历史。捕获入口返回显式 Result；只有 `ok == true` 时才存在可持久化的 `snapshot`：

```gdscript
# 只有成功 Result 携带可持久化 snapshot；失败不能当成合法空存档。
var capture_result: Dictionary = Gf.architecture.get_global_snapshot()
if not capture_result["ok"]:
	push_error(capture_result["error"])
	return

var global_snapshot: Dictionary = capture_result["snapshot"]
var restore_result: Dictionary = Gf.architecture.restore_global_snapshot(global_snapshot, func(data):
	# 将命令历史中的字典恢复为项目自己的 Command 实例。
	pass
)
if not restore_result["ok"]:
	push_error(
		"快照恢复在 %s 阶段失败（rolled_back=%s）：%s"
		% [
			restore_result["phase"],
			restore_result["rolled_back"],
			restore_result["error"],
		]
	)
```

局内自动存档先让所有 Model 提供[有界视图](#model-frame-budget)，再把成功的快照交给 Storage 的异步写入线程。

```gdscript
# 分帧物化仍属于同一次快照事务；此处成功不代表后续存储写入已经完成。
var capture_result := await Gf.architecture.get_global_snapshot_async({
	"max_models_per_frame": 8,
})
if capture_result["ok"]:
	storage.save_data_async("profile.json", capture_result["snapshot"])
```

快照只负责框架层状态聚合。架构通过内部 `GFArchitectureSnapshotCoordinator` 从 Model 的只读视图或显式阻塞的 `to_dict()` 收集数据，通过 `from_dict()` 恢复。捕获失败与“合法的空 Model 集合”不再共享 `{}`：`get_all_models_state()` / `get_global_snapshot()` 及其 async 版本都返回 `{ ok, snapshot?, error }`，失败结果不包含 `snapshot`。

恢复采用 `validate → apply → commit` 事务。输入格式、稳定 Model key、命令历史能力或 `command_builder` 不合法时在 `validate` 阶段失败且不写状态；`restore_all_models_state*()` 与全局 restore 都要求快照 Model key 集合和当前可序列化 Model 精确一致，缺项、未知项或非 `String` key 均拒绝，不提供 partial restore。任一 Model 的 `from_dict()` 结果与目标不一致时，已经应用的 Model 会按相反顺序恢复到捕获的基线；命令历史提交失败时会同时回滚历史和所有 Model。每个业务回调之后以及全部 Model/历史回调完成后，事务都会重新核对 registry identity、save key 和整组最终状态，后序 Model 或历史回调不能回写已验证的前序 Model 后仍让 restore 成功。

全局恢复要求历史与目标精确一致。同步和异步入口在首次 Model 写入前核对服务的可见方法签名，包括字典声明、构建器和空预算参数。历史服务按自己的编码核验实际构建器入参。标准历史服务只接受包含 `undo` 和 `redo` 两个字段的完整载荷，并检查已知的绑定对象类型、容器声明及两个栈的容量，任一栈超过 `max_history_size` 时预检失败，不构建命令，也不发布临时历史。自定义存储的 `validate_full_history(data, command_builder)` 也应拒绝需要裁剪的目标。只有[独立载入历史](../messaging/command-history/persistence.md)允许按容量裁剪。若构建器只能在实际调用时发现不兼容，提交失败会启动回滚，返回的错误包含历史条目位置。

四个 capture 与四个 restore 入口共享同一个 single-flight snapshot transaction gate：同步、异步、Model-only 与全局操作不能交错，`Model.to_dict()`、`Model.from_dict()` 或命令历史 callback 中重入任意 capture/restore 入口也会在继续读写前失败。restore 的 busy Result 保持 `{ ok = false, phase = &"busy", rolled_back = false, error }`；capture 的 busy Result 保持原有 `{ ok = false, error }` 契约并附加稳定的 `phase = &"busy"`，且绝不包含 `snapshot`。持有 gate 的全局操作只调用内部无锁 helper，不会把自己的 Model/历史步骤误判为新事务。事务完成后 generation owner 会统一释放，后续 capture 或 restore 可再次进入。

同步捕获和显式允许阻塞的 Model 捕获使用两次观察。架构先按注册顺序冻结 Model，再冻结可选的命令历史。复核时按相反顺序重新读取历史和所有 Model，要求投影值和单个 Model 或历史条目内的容器共享关系稳定，同时在每个 callback 前后复核 registry identity 与稳定 key。这样，后序 `Model.to_dict()` 改写已经捕获的前序 Model，或 History serializer 改写任何 Model 时，捕获都会显式失败且不返回 `snapshot`。复核 callback 仍处于同一 snapshot gate 内，重入 capture/restore 只会得到 `busy` Result。

自定义历史服务的 `serialize_full_history(budget)` 必须返回含布尔 `ok` 的字典，成功时 `data` 为完整历史字典。恢复凭证的 `apply(data, builder, budget)` 也必须显式返回 `{"ok": true}` 或失败结果。架构事务在这两个调用中都显式传入 `null` 允许同步阻塞。同步与异步捕获、稳定性复核和回滚基线只接受成功载荷。提交先检查恢复结果，再比较读回值。即使目标恰好等于旧值，恢复失败也不会被当作成功。全局快照中 `command_history` 只保存载荷。

### 每个 Model 的容量 {#model-limits}

`GFArchitecture.configure_model_snapshot_limits(limits)` 为每个 Model 单独设置 JSON 预算。默认深度为 48，节点和集合项上限各为 131,072，输出上限为 4,194,304 字节。字段名、重置方式、配置时机与下表相同。历史的配置与 Model 相互独立。

同步与异步保存、恢复目标、当前现场、提交读回及回滚复核都按投影后的数据计量。例如 `{"value": items}` 中有 4,096 个 `Vector3` 时，外层字典和数组占两个节点，每个向量占一个容器和三个分量，共 16,386 个节点。超限时捕获失败，结果中不会出现截断标记充当的存档。恢复前必须让预算同时容纳当前现场和目标。框架为回滚保留原始 Variant 类型。单个 Model 或单条内置命令中的共享 Packed 数组与普通数组、字典采用相同的身份规则。原始载荷复制及回滚保留 Packed 类型。全局保存仍把 Packed 数组投影成 JSON 兼容的数组，在进程内复用对应的投影副本。值相等的独立数组仍保持独立。JSON 文件或不同 Model 之间的关联需要显式 ID。

### 全局历史容量 {#history-capacity}

`GFArchitecture.configure_global_history_limits(limits)` 设置当前架构中整份 `command_history` 的 JSON 预算。捕获、恢复、稳定性复核、回滚基线和提交读回使用同一份配置。每次配置都从下列默认值开始，传入 `{}` 可全部重置。事务进行中、字段未知、值不是正整数或深度大于 48 时返回 `false` 并保留原配置。深度上限为引擎比较嵌套容器保留余量。

| 字段 | 默认值 | 计量范围 |
| --- | ---: | --- |
| `max_depth` | 32 | 历史根字典为 0，子值逐层加一 |
| `max_nodes` | 131,072 | 包括双栈外壳、每个容器和叶子值 |
| `max_collection_items` | 131,072 | 所有数组项与字典键值对的总数 |
| `max_bytes` | 4,194,304 | 紧凑 JSON 的 UTF-8 字节预算，含键与结构符号 |

```gdscript
var configured := Gf.architecture.configure_global_history_limits({
	"max_nodes": 250_000,
	"max_collection_items": 250_000,
	"max_bytes": 8 * 1024 * 1024,
})
if not configured:
	return
```

这份预算独立于每个 Model、命令快照、历史单条传输及普通 JSON 转换的上限。共享子树在持久化时按出现次数计量。超限、循环、运行时对象或无法写成 JSON 的字典键会阻止保存或使恢复在 `validate` 阶段结束。提交前保留独立的目标投影，项目构建器仍收到原始载荷的字段类型。

### 没有命令历史的读档 {#model-only-timeline}

`restore_all_models_state()` 和缺少 `command_history` 的 `restore_global_snapshot()` 只恢复本架构参与持久化的 Model。异步入口遵循相同规则。只要目标投影发生变化且本级历史的任一栈非空，默认就在首次 `from_dict()` 前返回 `phase = &"validate"`。相同的持久化状态可保留历史。仅从父级继承的服务仍按原协议独占，但它的旧条目不阻止本级读档，也不会被清空。独立架构的历史不参与。

需要开始新时间线时，由调用方传入布尔选项。存档内容不能授权清栈。

```gdscript
var options := { "start_new_timeline": true }
var result := architecture.restore_global_snapshot(snapshot, Callable(), options)
# 只恢复 Model 时可以改用以下分帧入口
var framed := await architecture.restore_all_models_state_async(models, {
    "start_new_timeline": true,
    "max_models_per_frame": 1,
})
```

显式切换时，即使目标值相同，参与恢复的本级 Model 也会与空双栈一起提交。先核验全部 Model 和私有候选，再提交、释放写入权并发送历史通知。旧检查点随切换失效。失败时丢弃候选，回滚 Model 并核对原命令、双栈和已借出的值树根字典。分帧入口把可让帧工作放在准备阶段。最后一次推进同步应用、复核并发布整组数据。请按整组提交成本安排帧预算。

本级注册的历史自动关联本级状态。其他会写同一份 Model 的历史须在首次记录前调用 `history.bind_state_owner(architecture)`。服务卸载不会把有旧条目的历史变成独立历史。当前恢复协议只能提交一个历史存储，若同域的另一存储仍有旧条目或正在执行，事务在写入前拒绝。使用独立架构的历史可继续运行。一个命令实际写入期间读档返回 `busy`，读档期间也不接纳同域命令。直接发送使用发送架构，序列使用注入的架构。

`from_dict()` 只负责应用数据。使用 `notify_after_restore(changed.emit)` 发布项目的变更回调，平时立即执行，读档期间延迟至整个事务成功，失败丢弃。框架会暂时屏蔽 Model 直接发射的信号，并在成功后对每个 Model 发出 `snapshot_restored`。自定义参数可用 `bind` 固定。项目自行直接调用外部函数不经过该队列。存档带有 `command_history` 时始终校验并恢复其历史，选项不能绕过构建器。

### 自定义服务迁移 {#history-service-migration}

四个恢复入口都在读取首个 Model 前独占命令历史，包括独立的 `restore_all_models_state()`、异步版和没有 `command_history` 的全局恢复。恢复期间固定当前架构到首个历史提供者的注册位，空位也不能插入服务。其他服务仍可变更。未注册历史服务时可直接恢复 Model。

携带历史的恢复会在预检、暂存前和最终写入前，沿当前父链和严格查找配置独立复核实际可见的历史服务。路径可变，服务身份须与独占凭证一致。如果提交前已切到另一服务或查找不到原服务，框架拒绝提交、回滚模型并丢弃候选。父级与查找配置由调用方管理，发生变动使原历史不再可见时，不能据此声称现场已完整回滚。

已注册的服务须提供下文的只读状态和 `begin_global_history_restore() -> Dictionary`。服务空闲时原子取得写入权，持续报告 `busy=true`，拒绝来自其他调用者的执行、记录、撤销、重做、清空、容量变更、导入和旧检查点回写。返回的字典须包含 `commit() -> bool` 和 `release(phase: StringName) -> bool`。缺少提交回调时，四个入口都会在写入 Model 前拒绝。恢复存档历史或切换到新时间线时才会调用 `commit()`。架构在校验失败、提交或回滚完成后调用一次 `release(phase)`，传入恢复结果的阶段。释放一律丢弃尚未提交的候选。阶段名可能相同，不能用它决定是否发布。释放成功应返回 `true`。仅恢复 Model 也须取得并释放凭证。既有操作或通知未结束时返回 `busy`，缺少协议时在 `validate` 阶段拒绝，均不写入 Model。

没有历史字段时，本级服务的独占凭证需提供 `has_entries() -> bool`，覆盖撤销和重做。若要切换非空历史，还需下文的 `checkpoint()` 和 `stage_empty() -> bool`。后者只暂存空双栈，原双栈在提交前保持原样。框架会再次调用 `has_entries()` 读取候选并确认两栈均为空。缺少所需能力时预检失败。此路径无需序列化原命令。

含历史的全局恢复另需以下能力。签名错误、预检失败或检查点不合规时返回 `phase = &"validate"`、`rolled_back = false`。独立导出及全局保存均无需写入凭证。

1. `validate_full_history(data: Dictionary, command_builder: Callable) -> Dictionary` 只预检，不调用构建器。结果中 `ok` 必须是布尔值，可用 `error_kind`、`stack` 和 `index` 标明失败位置。原单参数签名必须迁移。内置服务检查双栈及条目，核对构建器能否接收每个字典。按 ID 索引的服务应先解析记录，再核验解码后的字典类型。内核不把 ID 当作构建器参数。
2. 凭证中的 `apply(data, builder, budget)` 仅暂存候选，外部查询、按钮状态与独立导出继续基于已提交历史。`readback()` 在暂存前返回基线，暂存后返回候选，格式与 `serialize_full_history(null)` 相同。所有回调只对本次凭证有效，匿名函数的参数个数须和协议一致。
3. Model、候选读回和服务身份全部核验通过后，架构调用一次 `commit()`。服务原子交换已验证的双栈后返回 `true`。无法提交时返回 `false` 并保留原栈，架构随即回滚。提交过程不得调用项目代码或再次修改 Model。
4. 凭证中的 `checkpoint() -> Dictionary` 为本次事务固定原历史，返回以下两个无参 Callable。两者都要返回布尔值。

- `matches` 无副作用地核对当前服务的原命令、顺序和数据版本，包括共享与独立引用关系。只比较序列化值无法完成核验。
- `restore` 丢弃候选并核验原历史。仅在确认已恢复时返回 `true`。若自定义命令允许原地修改业务字段，服务需冻结这部分数据或核验版本。

恢复期间，界面可读取历史服务的 `is_processing_operation` 或 `get_history_state()`，内置的 `bind_history_buttons()` 会自动禁用撤销和重做。恢复存档历史或切换非空历史时只在提交或回滚完成后发一次 `history_changed`，预检失败不发。信号提供最终计数与可用性，恢复是否成功以返回结果的 `ok` 为准。只监听历史信号的面板应同时观察操作状态。独立导入仍发送忙碌和最终状态。

默认图模式下，进程内的捕获、恢复和回滚保留单个 Model 或内置历史条目内部的共享数组与字典。内容相等的独立容器也须保持独立。读回时同时检查值与共享关系。自定义编码可由凭证的 `entries_match(actual, expected) -> bool` 按自身的条目边界核对。此保证不跨 Model 或条目，也不跨 JSON 文本。将返回的 `snapshot` 直接传给恢复入口。需要取出子字典时可用 `var models: Dictionary = snapshot["models"]`。`duplicate(true)` 和默认深复制的 `get_option_dictionary()` 会在交给框架前展开共享容器。

默认保存和稳定性复核只跟踪源容器的共享关系。向量、颜色等值生成的分量字典各自独立，即使与项目提供的字典形状相同也不会合并。共享父容器依旧共享。首次检出后先运行 `godot --headless --import`，成功退出后再运行 `godot --headless --script res://tools/benchmarks/snapshot_history.gd` 复测相同和不同向量的默认异步全局保存。大量内容相同、身份独立的真实容器仍可能在同一哈希桶内逐一比较。 Windows PowerShell 上请在每条 Godot 命令末尾追加 `| Out-Host`，并在下一条命令前执行 `if ($LASTEXITCODE -ne 0) { throw "Godot failed" }`，确保进程成功退出。

同步和异步恢复共用上述协议。内置服务保留双栈的浅副本、原命令、快照版本和撤销就绪状态。构建器若使原命令失去就绪资格，即便快照值没有改变，也不能报告完整回滚。即使原命令已失效，失败的候选也不能进入可执行栈。回滚时不会再次调用构建器。Model 回滚完成后再次检查两端的值和历史凭证。服务被替换、原快照已被改写、回滚回调失败或最终核验不通过时，结果为 `rolled_back=false`。进程内凭证不写入存档，成功加载 JSON 后如何重建共享引用仍由项目的存档格式决定。

所有快照读取回调须对快照域无副作用。依赖计时、随机值、写缓存或跨对象写入的序列化器无法保证一致性。同步捕获按正序冻结、反序复核。异步捕获默认要求下面的读取协议。

### 单个 Model 的帧预算 {#model-frame-budget}

内置的 `GFInventoryModel`、`GFLevelProgressModel` 和 `GFSlotInventoryModel` 可以单独或混合注册，直接使用默认异步保存。前两者借出已有字段，用单调修订号覆盖数量、进度和嵌套结果的写入。槽位库存把序列化的槽位行留到下一次更新，普通操作与跨库存转移都在通知前只替换变化的行。这样会多保留一份槽位数据，换来取得视图时无需遍历槽位。视图及其子容器供框架只读借用，业务要取得可修改副本时使用 `to_dict()` 或各 Model 的普通查询方法。

局内调用 `get_global_snapshot_async()` 或 `get_all_models_state_async()` 时，每个具体 Model 脚本都须亲自声明 `get_snapshot_source()`，在可控的固定时间内交出与 `to_dict()` 字段一致的视图。框架在同一帧取得全部视图，之后逐个投影。只实现 `to_dict()` 的 Model 会收到 `phase = &"model_source_required"`，其同步序列化器不会被调用。加载界面等可阻塞的场景可用同步入口，或显式传入 `{"allow_blocking_model_capture": true}`，先同步隔离和复核普通 Model。该选项不能与三个 Model 工作预算同时指定。

继承父类的实现不会自动取得分帧资格。仅改变行为的子类可以显式复用父类定义。若重写了持久化字段或其辅助方法，须让同步副本与只读视图使用同一份字段定义，且版本号覆盖新增状态的每一次写入。

```gdscript
extends GFInventoryModel

func get_snapshot_source() -> Dictionary:
	return super.get_snapshot_source()
```

- 已经持有不可变版本的 Model 可返回 `{"immutable": true, "view": pinned}`。在捕获完成之前，视图及其全部后代都须保持不变。仅将外层字典设为只读不足以保证嵌套数据稳定。
- 借出活跃数据时返回视图与单调版本。每次写入，包括嵌套数组、字典及 Packed 数组的原地修改，都要推进版本。改回原值也不得复用旧版本。版本和视图必须一起发布，禁止在半笔业务操作中让帧。框架在恢复遍历前和交付时复核版本，任何变化使本轮失败。

```gdscript
extends GFModel

var _revision: int = 0
var _accounts: Dictionary = { "left": [100], "right": [0] }

func get_snapshot_source() -> Dictionary:
	return { "revision": _revision, "view": _accounts }

func to_dict() -> Dictionary:
	return _accounts

func from_dict(data: Dictionary) -> void:
	_accounts = data
	_revision += 1

func transfer_all() -> void:
	_accounts["right"][0] += _accounts["left"][0]
	_accounts["left"][0] = 0
	_revision += 1
```

模型默认保留进程内、单模型内的容器共享。若项目只关心值，可覆盖 `uses_snapshot_value_tree() -> bool` 返回 `true`。同步捕获、分帧捕获、恢复目标和恢复校验都按值处理。共享字段会展开成独立副本，传给恢复入口的原始类型和容器类型约束会保留，深度和总量限制不变。项目要在一次事务中保持策略不变。

恢复前会两次读取值树 Model 的现场，识别同一位置借出的容器。两次均返回同一根字典时，回滚须把修复后的原根交回 Model，原持有者仍可读取它。`from_dict()` 须允许输入和当前根为同一对象。框架沿日志复核原值和已识别的借用位置，不承诺任意深层容器的身份。日志保留原有可写性。若切换时冻结了旧子容器，框架会把同类型、可写的副本接回原根。原本只读的容器保持只读。项目需先隔离不可逆的根修改，不能对仍由调用者持有的根直接调用 `make_read_only()`。如果回滚后根身份、原值或可写性无法恢复，结果为 `rolled_back=false`，错误中列出未恢复的 Model。恢复期间的 `to_dict()` 必须只读。日志和目标都按展开后的节点数占用空间，不查图身份桶。完成首次导入后，用 `godot --headless --script res://tools/benchmarks/model_projection.gd -- restore` 运行同内容独立容器的恢复基准。单 Model 恢复仍可能占用完整一帧。

| 选项 | 默认值 | 含义 |
| --- | ---: | --- |
| `model_steps_per_frame` | 32,768 | 一步为访问一个投影节点或比较一次同桶身份。耗尽后下一帧续跑 |
| `model_frame_usec` | 4,000 | 协作式时间目标。节点之间及同桶内每批至多 256 次比较后检查 |
| `max_model_work` | 33,554,432 | 所有 Model 及重试共用的总步数。超过返回 `work_limit_exceeded`，没有存档载荷 |
| `include_model_metrics` | false | 在结果的 `model_metrics` 中返回累计 `steps` 和 `identity_comparisons`。后者只计同桶身份比较 |

默认图快照把内容指纹相同的容器分组，在组内按引用身份查找。小组直接保存引用和结果，只有不同身份足够多时才转成分块查找。重复引用不会触发扩容。一次最多比较 256 个候选，命中时只扣到实际命中的位置。许多内容相同、引用独立的容器仍可能耗尽 `max_model_work`。只有在共享字段可以展开成独立副本时，才选择值树模式。

可运行 `godot --headless --script res://tools/benchmarks/model_projection.gd -- pairs` 对照大量小组中的共享引用和等值独立容器。捕获基准的 `last_frame_us` 包含协程返回后的同帧清理，`cleanup_us` 单列这段耗时。静态内存增量取各帧和返回时的采样最大值，无法代表进程峰值。

恢复准备分别为当前数据和目标数据建立投影，同时按已识别的共享关系复制原始类型。项目回调后重新读取和核对，失败后按原有顺序回滚。`max_models_per_frame` 控制模型之间的等待，无法把一个模型的写入和最终核验拆到多帧。可运行 `godot --headless --script res://tools/benchmarks/model_projection.gd -- graph_restore` 对照正常恢复和应用失败后回滚的耗时及内存采样。

前三项必须是正整数。`max_models_per_frame` 控制 Model 之间的让帧，传 0 仅关闭这一层。检查键、读取视图与版本、单个标量转换和项目回调不能在中间暂停。所有视图的取得和最后一轮版本检查按 Model 数量计时。实际帧耗时可能超过时间目标。请用 `godot --headless --script res://tools/benchmarks/model_projection.gd` 比较等值独立容器、值树和真实共享容器。共享路径最坏仍需平方级身份比较。调用方应只在 `result.ok` 时更新存档。

### 历史忙碌时保存 {#saving-while-busy}

同步、默认异步和显式分帧保存都要求历史操作已经结束。命令可能先改 Model，等完成信号到达后才移动栈顶。即使连续读取两次都相同，这段时间也不能保存。框架在读取 Model 前和交付快照前检查历史服务身份、忙碌状态和版本。服务必须始终是同一个实例，两次均空闲且版本相同。失败结果不含 `snapshot`。没有安装历史服务时仍可只保存 Model。

自定义历史服务需实现只读的 `get_global_history_state() -> Dictionary`。返回值例如 `{"busy": false, "revision": 42}`。`busy` 必须是布尔值，从操作开始直到执行、撤销、重做、恢复及其变更通知全部完成以前都要报告忙碌。`revision` 是非负整数，需单调递增，覆盖操作开始与结束、栈变更及服务重置。即使内容变回原值也不能复用旧版本。缺少方法或返回值不合规时，全局保存返回 `validate`。独立导出仍可读取已提交的历史栈。

默认异步保存交付冻结时的数据。冻结完成后仅更新某条命令的快照或按钮就绪状态，不改变历史事务版本。无论该命令在栈顶、栈底或重做栈，都会返回冻结值。实际历史操作、重置或切换服务仍会使本次交付失效。显式分帧模式还核对逐条命令版本。

同步保存和两种异步保存遇到历史忙碌均默认返回 `busy`。自动保存可在任一异步模式显式选择有限等待。

```gdscript
var result: Dictionary = await architecture.get_global_snapshot_async({
    "history_wait": {
        "max_frames": 60,
        "cancel_token": cancellation_source.get_token(),
    },
})
```

`max_frames` 为必填正整数，只累计等待历史空闲的让帧次数。可选的 `cancel_token` 接受 `GFCancellationView`，在尝试捕获前检查。等待期间释放快照锁，下一帧重新检查，超时返回 `timeout`，取消返回 `cancelled`。服务被移除或替换时返回 `source_changed`。等待不会排队争用其他快照事务，也不会自动重试已开始捕获后的版本变化。

### 显式分帧保存全局状态 {#stepped-global-save}

运行时自动保存可传入正整数 `history_steps_per_frame`，允许架构跨帧观察并在结束时复核来源。项目需要当前调用时点的状态时，省略这个选项和 `capture_retries`。

```gdscript
var result := await Gf.architecture.get_global_snapshot_async({
	"max_models_per_frame": 2,
	"history_steps_per_frame": 1024,
	"capture_retries": 1,
})
if not result.ok:
	return
var snapshot: Dictionary = result.snapshot
```

分帧模式先记录历史版本，取得所有 Model 的视图，再逐帧投影和复制历史。历史复制按操作步数计费，历史投影按输入节点和身份比较计费。自定义命令的单次序列化仍同步执行。未设置 `history_steps_per_frame` 时，命令历史在开始阶段同步冻结并复核。

结束时重新核对 Model 身份、保存键和版本，以及服务、双栈和命令快照版本。来源变化会丢弃整次结果。`capture_retries` 指定额外尝试次数，默认零，必须为非负整数。重试从下一帧重新取样，耗尽时返回 `ok=false` 和 `phase=&"source_changed"`，不含 `snapshot`。项目序列化器应当只读，持续写入时应在状态稳定后再保存。与[独立分步保存](../messaging/command-history/persistence.md)相同，自定义 `serialize(context)` 依赖的项目字段和返回图须在操作期间保持稳定。直接通过其他引用写项目字段不会更新框架快照版本。

自定义服务选择支持分帧保存时提供 `begin_global_history_capture()`，返回包含 `step` 和 `matches` 的字典。`step(steps)` 每次接收正整数，未完成时返回 `{"ok": false, "error_kind": "pending"}`，成功时交出独占、可跨帧读取的 `data` 字典。服务检测到来源变化时返回 `error_kind="source_changed"`。只读的 `matches()` 返回布尔值，覆盖所有会改变序列化结果的状态。缺少协议时该模式直接失败。

全局快照载荷固定包含精确整数 `format_version: 1` 与 `models: Dictionary`，可选包含 `command_history: Dictionary`。restore 会拒绝缺少版本、bool/float/字符串形式的版本 `1`、旧式命令历史 Array、非字符串 Model key 或其他畸形载荷；本次变更不提供旧格式兼容层。迁移时应重新捕获存档，或由项目层先把旧数据转换成版本 `1` 且 Model key 集合完整的载荷，再调用 GF restore。

需要保留整数类型的本地存档可以用 `FileAccess.store_var()` 和 `get_var()` 往返。使用 JSON 文本时，Godot 解析数字会得到浮点数。项目解码器须先验证并还原整数类型的 `format_version`。

快照内容会先转换为 JSON 兼容数据，避免 `NaN`、对象引用、资源或不可表示类型在后续 `JSON.stringify()` 时才暴露问题。GF 只保证成功 Result 中的 `snapshot` 适合交给项目存储层继续处理；压缩、加密、签名和后续格式迁移仍属于项目策略。

Model 快照键优先使用 `GFModel.get_save_key()`，其次使用脚本声明的全局 `class_name`。GF 不再把脚本资源路径当作长期存档键；没有 `class_name` 的可序列化 Model 应重写 `get_save_key()`，并保证同一架构内唯一。

## 内核基础设施

### `GFScriptTypeInspector`

GDScript 脚本类型关系辅助，用于判断一个脚本是否等于或继承另一个脚本，并可读取从自身到根脚本的继承链。它适合编辑器索引、类型注册、能力查询和项目自己的轻量反射工具复用；它只处理 GDScript `Script` 继承关系，不替代 Godot 的节点类 `is_class()` 判断。

```gdscript
if GFScriptTypeInspector.script_extends_or_equals(player_script, GFController):
	print("This script is a GF controller.")

var chain := GFScriptTypeInspector.get_inheritance_chain(player_script)
```

### `GFObjectPropertyTools`

Godot `Object` 属性访问辅助，用于集中查询 `get_property_list()` 元信息、读取/写入 `NodePath` 属性路径、判断只读属性，并在写入前做基础 `Variant.Type` 校验和少量安全转换。它适合框架级编辑器工具、调试工具和通用序列化器复用同一套属性边界判断。

```gdscript
if GFObjectPropertyTools.can_write_property(node, ^"position:x"):
	var result := GFObjectPropertyTools.write_property(node, ^"position:x", 120.0)
	if not result["ok"]:
		push_warning(result["error"])
```

需要把一组声明属性作为工具状态、编辑器草稿或轻量配置暂存时，可以用字典快照入口。默认只导出 `PROPERTY_USAGE_STORAGE` 属性，并复制集合值；写回时会逐项返回报告，未知字段或只读字段不会静默吞掉：

```gdscript
var snapshot := GFObjectPropertyTools.object_to_dictionary(node, {
	"include_properties": ["name", "position", "visible"],
})

var report := GFObjectPropertyTools.apply_dictionary(node, snapshot, {
	"ignore_unknown_properties": true,
})
if not report["ok"]:
	push_warning(str(report["issues"]))
```

`GFObjectPropertyTools` 只处理 Godot 属性机制本身，不做属性绑定、自动派发、表达式执行、转换管线或业务字段解释。需要长期监听属性变化、把属性映射到玩法数据，或定义复杂编辑器表单时，应在项目自己的模块或更高层工具中组合它，而不是把这些语义写入内核。

路径写入与直接属性写入是两个不同协议。`write_property()` 接受 `NodePath`，支持 Object、Dictionary 和 Godot 内置数学类型的公开子属性，并在调用引擎 setter 后读取实际值确认写入成功；无法解析的路径会在写入前失败。`write_direct_property()` 接受精确 `StringName`，不会把属性名里的 `/` 或 `:` 当成路径分隔符。`object_to_dictionary()` / `apply_dictionary()` 使用后者完成对称 round-trip，并过滤 property list 中的 group、subgroup 和 category 描述符。

### `GFTimeProvider`

`GFTimeProvider` 是 `GFArchitecture.tick()` / `physics_tick()` 识别的时间控制协议。标准库的 `GFTimeUtility` 继承该协议来提供全局暂停、时间缩放和物理子步；项目也可以实现自己的时间提供者，只要继承 `GFTimeProvider` 并注册为 Utility。

局部 `GFArchitecture` 未注册自己的 `GFTimeProvider` 时，会在非严格依赖查询模式下动态回退到父级架构的时间提供者。父级后续注册、替换或注销时间提供者时，子架构下一帧会按当前父级状态重新解析，不需要重新初始化局部上下文。
