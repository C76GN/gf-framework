# Data Batch 类型化数值批次

Data Batch 用固定布局的数值列在生产者与消费者之间发布一批数据。它适合已经按列组织数据、需要集中验证与稳定读取边界的场景，例如把模拟结果交给绘制或分析代码。每列使用 `PackedInt32Array` 或 `PackedInt64Array`，逐行读取使用预先绑定的列索引。

完整 GF Framework 已包含 `gf.data_batch`，扩展默认关闭。使用前在 `GF Workspace` 的 `GF Extensions` 页面本地启用。项目自行持有这些 `RefCounted` 对象，没有 Installer 或自动注册的服务；它不依赖其他扩展，也不创建 ECS 或全局 World。

## 布局、发布者和快照

| 对象 | 负责的契约 |
| --- | --- |
| `GFDataBatchSchema` | 固定 Schema 标识、版本、列名、列类型和稳定索引。 |
| `GFDataBatchPublication` | 验证候选批次、执行预算检查、一次性替换当前快照并递增发布序号。 |
| `GFDataBatchSnapshot` | 保存本次发布的元数据和列，供消费者复制或按只读约定借用。 |

Schema 通过 `create()` 校验并复制输入定义，创建失败返回 `null`。布局版本必须为正数，列名非空且不重复，列数介于 1 和 `MAX_COLUMNS`（256）之间。`NumericType.INT32` 与 `INT64` 分别要求对应的 Packed 数组；边界不隐式转换数值。字段含义、单位、实体身份和版本迁移由项目定义。

消费者初始化时调用 `find_column()` 并检查 `get_column_type()`，随后保留索引。索引只对该 Schema 有效；布局变化时创建新 Schema，并重新绑定消费者。

## 从复制发布开始

以下例子用两列表示项目自己的编号与偏移量。每行载荷为 12 字节，发布者最多接受 8 行，192 字节的载荷预算可同时容纳两份容量为 8 的批次。

```gdscript
func make_publication() -> GFDataBatchPublication:
	var names: Array[StringName] = [&"item_id", &"offset"]
	var types := PackedInt32Array([
		GFDataBatchSchema.NumericType.INT64,
		GFDataBatchSchema.NumericType.INT32,
	])
	var schema := GFDataBatchSchema.create(&"item_offsets", 1, names, types)
	if schema == null:
		return null
	var publication := GFDataBatchPublication.create(schema, &"preview", 1, 8, 192)
	if publication == null:
		return null
	var columns: Dictionary = {
		&"item_id": PackedInt64Array([101, 102, 0]),
		&"offset": PackedInt32Array([4, 9, 0]),
	}
	var result: Error = publication.publish_copy(columns, 2, 3, 1, 1)
	if result != OK:
		publication.close()
		return null
	return publication
```

`count` 是有效前缀长度，`capacity` 是每列数组的完整长度。例子只有前两行有效，第三个元素只是容量尾部，不能当作业务数据。发布边界要求列字典恰好包含 Schema 声明的列名，键可为 `StringName` 或等值 `String`；所有列类型匹配、长度一致，且满足 `0 <= count <= capacity`。`count` 与 `capacity` 都为零时可发布空批次，但仍须提供全部声明的空列。

```gdscript
func sum_offsets(publication: GFDataBatchPublication) -> int:
	var snapshot: GFDataBatchSnapshot = publication.get_current()
	if snapshot == null:
		return 0
	var schema: GFDataBatchSchema = snapshot.get_schema()
	var offset_index: int = schema.find_column(&"offset")
	if schema.get_column_type(offset_index) != GFDataBatchSchema.NumericType.INT32:
		return 0
	var offsets: PackedInt32Array = snapshot.borrow_int32_column(offset_index)
	var total: int = 0
	for row: int in range(snapshot.get_count()):
		total += offsets[row]
	return total
```

此处为展示完整检查而在读取函数中绑定索引；持续运行的消费者应在绑定 Schema 时完成一次查找。需要修改列时，改用 `copy_int32_column()` 或 `copy_int64_column()`；它们复制完整容量，修改副本不会改变快照。索引或类型不匹配返回空数组，因此先验证绑定，不能用空数组判断批次是否有效。

## 三种发布路径

| 入口 | 输入与成功后的所有权 |
| --- | --- |
| `publish_copy()` | 复制各列的完整容量。生产者可以继续修改原输入。 |
| `publish_transfer()` | 接收列的合作所有权，并清空传入的可写字典。调用者必须停止使用全部 Packed 数组别名。 |
| `publish_gather_copy()` | 按行索引采集并复制选中的行，保留索引顺序；只为选中行分配输出列。 |

复制和转交都先验证整批形状、类型、版本与预算。拒绝不会消费转交输入，不会替换已有当前快照，也不会推进成功发布序号。转交不能接收只读字典。发布返回 `Error`；失败时用 `get_last_failure()` 读取结构化原因，例如列不匹配、版本无效或预算不足。预算通过后仍可能发生数组分配失败；框架检测到这类失败时返回 `ERR_OUT_OF_MEMORY`，结构化原因为 `ALLOCATION_FAILED`，保留原发布，不提交部分列。

`publish_transfer()` 是调用双方的所有权约定，Godot 不提供这里所需的原生 move 保证。清空字典不会让其他变量保存的 Packed 数组别名自动失效。只有能够保证所有别名退休时才能转交；做不到时使用复制发布。

`borrow_*_column()` 同样是合作只读入口。返回的 Packed 数组没有强制只读保护，修改它会破坏快照与其他消费者的约定。不要把借用结果交给可能写入的 API；无法控制消费者时给它独立副本。

采集发布的源列仍须完整匹配 Schema 与声明的源容量，`PackedInt32Array` 中的每个行索引必须落在源 `count` 的有效范围内。输出保留索引顺序及重复项，输出 `count` 和 `capacity` 都等于索引数量。行索引只在本次同步调用内解释，不能作为跨批次身份；选择哪些行、如何排序以及如何更新业务身份由项目负责。

## 身份、版本和保留历史

创建发布者时明确提供 `producer_id` 与正数 `generation`。项目重建同一生产者时应使用新代次。每次成功发布获得新的 `publication_sequence`；同一帧内多次发布也各有独立序号，发布身份不依赖帧号或 tick。

`structural_revision` 表示项目声明的行身份、顺序或布局变化，`value_revision` 表示数值变化。两者必须非负，后续发布都不能倒退，且每次至少推进其中一个；`count` 或 `capacity` 改变时必须推进结构版本。即使形状不变，行身份或顺序改变时项目也必须主动推进结构版本，GF 不扫描内容来推断这类业务变化。

消费者可用版本信息维护自己的缓存，并在接收延后完成的工作时用原发布者的 `is_current(snapshot)` 检查该快照是否仍是当前结果。此检查比较精确快照对象身份；两个独立发布者即使使用相同的标识、代次与序号，也不会被当作同一当前发布。

下一次发布不会修改上一份快照。消费者可以跨帧保留旧快照；调用 `close()` 后发布者不再接受新批次并释放当前引用，但外部持有的快照仍可读取。历史长度、淘汰时机和消费者的副本由项目控制。该接口不含自动历史、池或 Lease，也不提供线程同步；调用方应串行访问发布者，并自行安排跨线程交接。

## 按稳定 ID 对齐两份批次 {#stable-id-row-matching}

行号随增删和重排而变化。用 `GFDataBatchRowMatch.match_ids()` 按当前顺序查回同一实体的旧行号，供插值或修订比较使用。两列须采用同一身份空间，各自有效范围内的 ID 唯一。整个有符号 64 位 ID 范围均可使用，包括负数。

```gdscript
# 两个索引已分别绑定到对应快照的 INT64 身份列。
var matched := GFDataBatchRowMatch.match_ids(
	previous.borrow_int64_column(previous_id_column), previous.get_count(),
	current.borrow_int64_column(current_id_column), current.get_count()
)
if matched.error != OK:
	return
for current_row: int in range(current.get_count()):
	var previous_row: int = matched.previous_rows[current_row]
	if previous_row == -1:
		show_new_entity(current_row)
	else:
		interpolate_entity(previous_row, current_row)
```

例如旧 ID 为 `[10, 20, 55, 56]`、当前 ID 为 `[20, 31, 56, 60]` 时，结果为 `[1, -1, 3, -1]`。若要继续调用 `publish_gather_copy()`，先取出非负旧行号，并保留与之配对的当前行号。

两个有效行数都必须显式传入。紧凑的独立数组可以传 `size()`，借用快照列时传各自的 `get_count()`，预留容量中的值不会参与匹配。当前有效行数为零时成功返回空数组，旧有效行数为零时每个当前行都得到 `-1`。即使另一列为空，也会检查有效 ID 是否重复。重复返回 `ERR_INVALID_DATA`，行数越界返回 `ERR_INVALID_PARAMETER`。调用方先检查 `error`，失败时结果数组为空。

匹配只在调用期间读取输入，结果数组由调用方独立持有。两列严格递增时顺序扫描，其他行序使用临时哈希表。两侧都至多一行时，脚本直接完成匹配。其余批次在主线程上可自动使用已安装的 GF Native 能力，通用包和工作线程使用同一契约的 GDScript 实现。该操作独立于快照发布，结果和临时索引的内存由匹配调用承担。

## 按成员资格、关系或配额选行 {#numeric-row-selection}

每个生产者创建一个 `GFDataBatchRowQuery`。项目先确定调用方可见的行、阶段和业务排序，再传入数值列。三个查询同步返回 `GFDataBatchRowSelection`。先检查 `error == OK`，成功时空行集也是有效结果。输入只在调用期间读取。

| 方法 | 输入与结果 |
| --- | --- |
| `select_members(candidates, flags, required, excluded)` | 在互异的候选物理行中保留具备所有必备位、未命中任何排除位的行。全部 64 位均可使用，结果沿用候选顺序。 |
| `group_first(candidates, key_columns, key_ranks, group_count, guards, excluded_values)` | 每个关系键映射到一个组。每行分给它命中的最小组号，同组沿用候选顺序。第 `g` 组包含 `rows[i]` 中满足 `offsets[g] <= i < offsets[g + 1]` 的行，空组两端相等。 |
| `select_ranked(groups, budgets, priorities, tie_ids)` | 输入为已经授权且紧凑的有效行，每组按优先级、完整有符号 64 位身份、紧凑行下标升序取前 K 个。输出恢复输入顺序，零配额组不输出。 |

成员与关系查询返回候选物理行，可用于采集对应来源。配额查询返回它收到的紧凑列下标。若从原批次选出物理行 `[9, 4]` 准备排名，结果 `[1]` 对应原批次物理行 `4`。采集同序紧凑列可直接用 `1`，采集原批次则先查回 `4`。

输出数组可写。多个消费者共享一个结果时，应将 `rows` 和 `offsets` 作为只读列使用；需要编辑时先对相应数组调用 `duplicate()`。修订检查验证结果的来源和时点，列内容的完整性取决于持有者遵守这个约定。

例如，两个读取者可以共用同一份阶段成员选择。生产者在授予或撤销资格、移动物理行、改动输入值或换源时调用 `invalidate()`。消费者要把行号用于当前列时，先向原执行器检查 `is_current(selection)`。需要区分失败原因时用 `validate_current(selection)`，其他来源或过期结果返回 `ERR_DOES_NOT_EXIST`。即使两个执行器使用相同的输入，也各有独立的修订。已冻结的阶段可以继续读取它自己保留的结果和对应列。调用时序、事件顺序、稳定身份、快照留存以及跨线程交接由项目管理。单个执行器应串行使用。

**何时复用一份选择。** 两个系统在同一阶段按同一资格读同一批列时，由一个生产者派生一次有序候选并调用 `select_members()`。如果一个系统读取阶段开始时冻结的位置，另一个需要移动后的实时位置，分别保留对应修订的列和选择。存活复查、空间范围和稳定排序仍由项目决定。已有单一领域索引能回答查询时，可直接共享该索引，无须再维护一份成员位列或引入实体世界。

```gdscript
var query := GFDataBatchRowQuery.create()
var chosen := query.select_ranked(
	PackedInt32Array([0, 0, 1]), PackedInt32Array([1, 1]),
	PackedInt64Array([5, 5, 7]), PackedInt64Array([30, 10, 20])
)
if chosen.error == OK and query.is_current(chosen):
	# 第一组中身份 10 优先，第二组有一个候选。输出为 [1, 2]。
	consume_rows(chosen.rows)
```

关系查询接受 1 至 8 个等长键列。键为 `-1` 表示无关系，`key_ranks` 中的 `group_count` 表示未命中。省略守卫即可检查所有关系。传入守卫时，每个关系有一个守卫列和一个排除值，空守卫列始终启用该关系，其余守卫在行值等于排除值时跳过该键。组号从零开始。成员及关系候选的行号越界或重复、启用的键无效、负配额会返回 `ERR_INVALID_DATA`。形状和规模错误返回 `ERR_INVALID_PARAMETER`，预算或分配不足返回 `ERR_OUT_OF_MEMORY`。失败结果的行和偏移为空。

每列或候选目录上限为 1,048,576 行，最多 65,536 组。默认每次查询有 32 MiB 数值载荷预算，可用 `create(true, max_work_bytes)` 指定。设物理容量为 S、候选或紧凑输入行数为 N、组数为 G，成员、关系与配额查询分别在分配前预留 `S + 8*N`、`S + 12*N + 16*(G+1)` 和 `16*N + 16*(G+1)` 字节的上界。输入、外部保留的结果、容器头及分配器开销由其所有者计量。主线程创建的实例可使用已加载且协议匹配的 GF Native。通用包、工作线程及 `create(false)` 使用脚本实现。

## 预算的覆盖范围

`max_rows` 是 1 至 2147483647 的有限上限，约束源容量及采集输出行数；只选择少数行也不能绕过源容量上限。`max_owned_bytes` 是正数，限制当前批次与待发布候选同时存活时的 Packed 数组载荷。单批载荷为 `capacity * schema.get_bytes_per_row()`；发布新批次前必须为旧当前批次和新候选留出空间。复制路径不会先进行大数组复制再发现预算不足。

此预算不代表进程总内存限制。它不包含对象与容器头、调用者保留的源数组、已经退出当前位置的历史快照，以及消费者创建的副本。项目仍须限制这些外部引用的数量。采集复制按选中行数计算候选载荷，源数据由调用方持有。

`get_debug_snapshot()` 返回独立的小型诊断字典，包含当前载荷，以及最近成功发布的峰值、复制和转交字节。`last_required_payload_bytes` 记录最近进入字节预算检查的尝试所需载荷；形状、索引或版本等更早阶段的拒绝会保留前值，不能将它与本次拒绝原因直接配对。诊断不追踪外部历史引用，不能用这些数值替代进程内存测量。

<a name="可选原生-gather"></a>

## 可选原生 gather

安装适合目标平台的 GF Native 后，在主线程按常规方式创建发布者即可。框架会让可用的原生库执行整型行筛选；使用通用包时，同一行 GDScript 会选择脚本实现。安装包选择见[安装与 AutoLoad](../../overview/quickstart/install-autoload.md)。

```gdscript
var publication: GFDataBatchPublication = GFDataBatchPublication.create(
	schema, &"simulation", 1, 100000, 8 * 1024 * 1024
)
if publication == null:
	return
```

需要固定实现时，第六个参数接受自定义 `GFDataBatchBackend`，显式传 `null` 则固定使用脚本。若原生能力是硬要求，传入 `GFDataBatchNativeBackend.create(), true`；服务缺失或协议不匹配时构造返回 `null`。工作线程创建发布者时也会跳过后端连接，严格模式返回 `null`；普通模式使用脚本。每个发布者在创建时连接一次，`get_debug_snapshot().backend_selected` 为 `true` 表示已选到后端。普通发布者在工作线程上直接用脚本筛选，仍需由调用方保证串行访问。要求后端的发布者在工作线程返回 `WRONG_THREAD`。已开始的后端调用一旦失败，错误会直接返回给调用者。

后端协议版本 1 只执行同步的 Int32 / Int64 批量 gather。GF 仍验证 schema、完整列形状、有效前缀选择、版本、生产者身份和预算，检查返回列的数量、类型及长度后一次性发布。整数极值、选择顺序和重复项必须精确保持。返回输出独立于输入，后端不得保留可写输出别名或修改输入。普通 copy 已调用引擎复制，不会因为安装后端就自动改走另一条路径。

`GFDataBatchBackend` 允许项目实现同一可信协议；`get_scratch_bytes(output_bytes)` 声明额外临时载荷上界，GF 在调用前将其加入当前加候选峰值。即使临时载荷超预算，`last_required_payload_bytes` 也包含该声明；总量溢出 int64 时饱和到其最大值并拒绝执行。该预算仍不代表进程总内存。GF 不会为验证结果值再完整复制或逐元素比较一次；实现方必须通过差分测试证明值与错误语义。原生代码与项目适配器都是同进程可信代码，形状校验不是原生内存安全沙箱。

首版后端在主线程串行调用，不启动工作线程。嵌套发布返回 `BUSY`；后端执行期间关闭发布者会撤销外层提交资格。错误结果返回 `BACKEND_FAILED` 并保留原发布。后端计算能力不改变现有 `borrow_*` 的合作只读约定，借用列也不能直接当作强不可变版本的凭证。

同一进程的多个发布者共享无状态原生服务，各自保有独立的版本和预算。少量行的调用开销可能超过节省的计算时间，性能敏感的项目可以用相同输入和显式脚本路径比较。

## 项目自定义列计算

源列 `x=[10,20,30]`、`dx=[1,2,3]`，项目选择行 `[2,0,2]`。从已有 x 列 gather 得到 `[30,10,30]`。项目计算下一位置则对同一行序逐项取 `x[row]+dx[row]`，得到 Int64 列 `[33,11,33]`，再通过 `publish_copy()` 发布。重复行应产生两个独立的输出位置。

在框架仓库根目录运行可执行示例：

```sh
godot --headless --path . --script tests/gf_core/extensions/data_batch/fixtures/derived_column_example.gd
```

脚本检查全部输出和重复行，注入计算失败的适配器以验证脚本回退，并验证无效输入保留上一次成功发布。如项目插件已注册引擎单例 `MyColumns`，在命令末尾加 `-- MyColumns` 即可调用其 `derive_next_x(x, dx, rows)`，逐项比较输出并打印从选行到读取快照的耗时。该计时路径要求后端实际成功，避免把回退耗时记为原生成绩。函数接收只读的 x、dx 和选行数组，返回独立的紧凑 Int64 列或 null。项目需用相同输入逐项对照参考实现。这里只在项目计算阶段回退；GF gather 后端已经开始执行后返回的错误按其发布协议处理。

性能判断使用真实工作负载，从准备选行和参数开始，到消费者读取快照结束，计入封送、分配、发布和缓存失效。示例打印微秒耗时用于定位边界。两个下游项目的报告说明了比较基线的重要性：

| 项目操作 | 对照结果 | 项目选择 |
| --- | --- | --- |
| 游戏坐标推导与交付，180 tick | 脚本 1520 ms，项目原生路径 1066 ms | 保留原生推导与脚本参考 |
| 画板连续切图，72 次 | 旧排序 76.18 ms，原生排序 15.68 ms，脚本缓存 3.43 ms | 复用缓存 |

这些数值来自具体项目。记录批次大小、目标平台、输出一致性和整段操作耗时，再决定自己的计算路径。[项目测量记录](https://github.com/C76GN/gf-framework/issues/329)

## API Reference

完整方法、拒绝条件与返回值见 [Data Batch API Reference](../../reference/api/extensions-data-batch.md)。
