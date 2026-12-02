# 节点序列化器与槽位

SaveGraph 的默认节点序列化器按节点类型拆分，覆盖常见场景状态片段。复杂迁移、旧字段别名、业务范围钳制、内嵌资源快照和节点引用恢复应放在项目自己的 Serializer 或 Pipeline Step 中处理。

## 默认节点序列化器

- `GFNodeTransform2DSerializer` / `GFNodeTransform3DSerializer`：保存空间变换。
- `GFNodeCanvasItemSerializer`：保存可见性与调制等 2D 表现状态。
- `GFNodeControlSerializer`：保存常见 UI Control 状态。
- `GFNodeRangeSerializer`：保存 Slider/ProgressBar 等 Range 值。
- `GFNodeTimerSerializer`：保存 Timer 运行状态。
- `GFNodeAnimationPlayerSerializer`：保存动画播放器状态。
- `GFNodeAudioStreamPlayerSerializer`：保存音频播放器状态。
- `GFNodePropertySerializer`：保存项目显式声明的属性列表。

属性序列化器采集时会把常见 Godot 值类型转成可 JSON 落盘的类型化值，并用 `GFVariantReferenceCodec` 保存显式引用。Resource 引用会记录路径、可用时的 `ResourceUID` 和类型提示；同一 SaveGraph Scope 内的 Node 引用会记录相对 Scope 的 `NodePath`。没有路径的内嵌资源、Scope 外节点引用或其他裸 `Object` 会被跳过并输出 warning。应用数据时会先恢复类型化值或引用，再检查属性存在、可写性和基础 Variant 类型兼容性。Resource 引用恢复默认拒绝加载；项目需要在调用 context 中传入 `allowed_resource_roots` / `allowed_resource_patterns`，或在 `GFNodePropertySerializer`、`GFPersistPropertiesSource` 上配置同名 allowlist。

通过 `GFSaveGraphUtility.save_scope()` / `load_scope()`，或 `GFSaveSlotStorageAdapter.save_slot()` / `load_slot()` 后把 Document/Section 交给 Graph 应用时，默认 JSON 属性片段仍只解释一次类型与引用编码；嵌套 Godot 值、类型化字典键，以及形似 `__gf_variant__` / `__gf_reference__` 的字面 Dictionary 都保留原义。Binary 与直接应用编码片段使用相同的属性白名单和引用恢复策略，不会因为兼容已解码值而接受任意原生对象。

槽位读取保留的原始输入来源只随 Document/Section 对象副本共享，不进入 `to_dict()` / `from_dict()` 或异步 worker 协议。文档迁移只调整 Dictionary 键的插入顺序时，旧 JSON 槽位仍可用原始编码恢复节点属性。即使这个 Dictionary 自身是另一个映射的键，键和对应值也能配对。若迁移调整了 Array 的元素次序、修改了值，或改变了键、值及容器的类型声明，则需为该分区的属性重新构建完整编码。[采集、应用与存储闭环](runtime-flow.md)

从文件槽位读取的文档可以在 JSON、BINARY 和内存槽位之间转存。例如，先用 JSON 适配器的 `load_slot()` 取得文档，再将 `get_document()` 交给 BINARY 适配器的 `save_slot()`。重新打开二进制槽位后即可应用场景，也可以再次写回 JSON。普通业务分区、自定义 Source 和元数据继续得到原生 Variant。属性中的类型化字典键、字面标记与真实引用分别按采集时的含义恢复，Resource 仍须通过白名单。

`GFSaveSection.configure()` 接受原生 Variant。例如，把包含整数键、向量键和字面 `__gf_variant__` 字典的业务分区直接写入 JSON，或经内存、BINARY 中转，得到的键和字面字典含义一致。如果业务代码已经手工编码某个值，希望读回 `Vector2` 等原生类型，可以先调用 `GFVariantJsonCodec.json_compatible_to_variant_result()`，确认 `ok` 后将 `value` 传给分区。Graph 属性片段由对应的节点序列化器解释。已有 JSON 槽位沿用文件记录的编码方式。

JSON 文件用 `_gf_slot_native_sections_v1` 记录原生分区。文本键可直接阅读，非字符串键使用类型化条目。完整的字面 Variant 标记只在已有的类型名上增加一层转义，包含大量字典与向量的属性可在原 JSON 遍历预算内保存和恢复。普通业务值沿用目标 Storage 的 JSON 数字读取策略。应用属性时使用原始编码，因此同一字典可以同时保留整数键和与它十分接近的浮点键。二进制文件在原生值和原始 JSON 表示有差异的分区上用 `_gf_slot_json_sections_v1` 保存原编码。两个物理字段都随正文和摘要一起提交，受校验和及字节上限约束。读取新编码需要更新文件适配器和 Variant JSON codec。

来源失效或整组编码超出 JSON 遍历预算时，`save_slot()` 返回 `ERR_INVALID_DATA` 并保留目标槽位。编码与原生分区不符时，普通读取和显式恢复均返回 `ERR_FILE_CORRUPT`。应用前的 Pipeline Step 可以改写个别属性，同一序列化器中的其他属性仍按各自的原始编码恢复。

业务版本升级可使用 `GFSaveMigrationRegistry` 在逻辑文档上迁移分区。直接提升底层 `GFStorageUtility.save_version` 时，JSON 槽位按分区对照迁移前后实际交付的值，二进制槽位核对分区摘要。仅补入默认字段时，两种格式都能继续使用已有编码。底层迁移改写了带编码的二进制分区时，应为受影响的属性重新生成完整编码，并移除该分区的物理编码记录。保留过时记录会使读取返回 `ERR_INVALID_DATA`。

如果只需要在场景树里声明属性白名单，可以直接使用 `GFPersistPropertiesSource`。它是 `GFSaveSource` 的薄封装，内部仍使用 `GFNodePropertySerializer`，默认目标是父节点，也可以通过继承的 `target_node_path` 指向其他节点。

恢复白名单与采集白名单相同：载荷包含未声明属性时会在写入前失败。属性采集要求完整编码；循环、可执行值、非有限数或遍历预算超限会写入流程错误并使整次保存失败，保留现有存档，不会将诊断替代值写入文件。JSON codec 的遍历失败标记也不能作为普通属性值恢复；调用方应检查应用结果。事务回滚会使用每个 Source 采集旧状态时的引用根，因此嵌套 Scope 内的 Node 引用仍按原 Scope 解析。

```gdscript
var source := GFPersistPropertiesSource.new()
source.source_key = &"player_view"
source.properties = PackedStringArray(["position", "rotation"])
%Player.add_child(source)
```

这个 Source 不引入独立存储格式；它生成的载荷仍然是 SaveGraph 的 `serializers` 片段，因此可以继续和注册表默认序列化器、自定义 Serializer、Pipeline Step 组合。同一次 Source 计划中的 property、local 与 registry Serializer ID 必须全局唯一；冲突会在采集或应用前失败关闭，框架不会按集合顺序选择 codec。

启用 Save 扩展后，Inspector 会在 `GFPersistPropertiesSource.properties` 上显示目标节点属性选择器。选择器只辅助填写白名单，不改变运行时保存协议；需要保存计算属性、跨节点聚合状态或业务校验时，仍应编写自定义 Serializer、`GFSaveDataSource` 或 `GFSaveSource`。

需要给动态实体稳定身份时，可在节点上挂 `GFSaveIdentity`。它只描述 `persistent_id`、`type_key` 和扩展描述，不负责实例化。

## 版本化存档文档

项目级存档统一使用 `GFSaveDocument`，由稳定 `schema_id`、文档版本、多个独立版本化 `GFSaveSection` 和可选元数据组成。每个模块只拥有自己的 section；物理编码、checksum 和多文件事务继续由 `GFStorageUtility` 负责。

```gdscript
var document := GFSaveDocument.new().configure(
	&"game.save",
	3,
	[
		GFSaveSection.new().configure(&"profile", 2, profile.to_dict()),
		GFSaveSection.new().configure(&"world", 5, world_state),
	],
	{"build_id": current_build_id}
)

var schema := GFSaveDocumentSchema.new().configure(
	&"game.save",
	3,
	{&"profile": 2, &"world": 5},
	{
		"required_sections": PackedStringArray(["profile", "world"]),
		"preserved_sections": PackedStringArray(),
	}
)
var validation := schema.validate_document(document, true)
```

文档和 section 会先对调用方原值执行有界持久化验收，再在写入、返回及迁移时复制动态数据，避免循环或超深输入先触发引擎深复制，也避免调用方在校验后修改内部载荷。`GFSaveDocumentSchema` 负责当前文档版本、已知 section 版本、必需 section 和未知 section 策略。持久化字典使用精确字段集合；未知容器字段、错误 schema ID、未来版本、缺失必需 section、非规范 section key 或不可持久化值都会 fail closed。

旧版本通过 `GFSaveMigrationRegistry` 迁移。项目为文档或单个 section 实现 `GFSaveMigrationStep`，每一步只能声明相邻的 `N -> N + 1` 边；注册表先冻结本次 step 快照并构建无副作用计划，再在隔离副本上执行完整链和最终 schema 校验。迁移 hook 对 live registry 的重入修改只影响后续操作，不会改变已验收计划。`GFSaveMigrationResult` 只在整条链成功后暴露目标文档，并保留步骤 trace 或失败边；缺边、重复边、步骤失败或最终校验失败都不会暴露半迁移文档。

## 槽位工作流

项目可使用 `GFSaveSlotWorkflow` 构建通用槽位元数据和槽位摘要 DTO；它只处理槽位索引、逻辑标识、可选显示名、标签和自定义字典，不规定 UI 布局、默认文案或存档内容。

SaveGraph 负责场景树范围内的 Source、Serializer、Pipeline Step 和实体身份恢复，不是项目全局存档模块注册表。项目需要把背包、任务、关卡、设置、统计或远端资料与场景快照合并时，应让各模块生成独立 section，在项目保存系统中组合成一个 `GFSaveDocument`，再交给 `GFSaveSlotStorageAdapter` 落盘。

```gdscript
var storage := Gf.get_utility(GFStorageUtility) as GFStorageUtility
var slot_store := GFSaveSlotStorageAdapter.new().setup(storage)
var workflow := GFSaveSlotWorkflow.new()
workflow.active_slot_index = 1
slot_store.data_file_template = "slots/{index}/data.json"
slot_store.metadata_file_template = "slots/{index}/meta.json"

var metadata := workflow.build_active_metadata("手动槽位 1", {
	"chapter": 3,
})
var document := build_project_save_document()
slot_store.save_slot(workflow.active_slot_index, document, metadata.to_dict())

var cards := workflow.build_cards_from_slot_store(slot_store, [1, 2, 3])
```

槽位用例依赖 `GFSaveSlotStore`。它统一校验 `GFSaveDocument` 与摘要的 schema，生成更新时间，并在读取时按目标 schema 迁移。文件存储使用 `GFSaveSlotStorageAdapter.new().setup(storage)`，临时会话可使用 `GFMemorySaveSlotStore.new()`。两个实现均支持保存、读取、枚举和删除，可直接交给 `GFSaveSlotWorkflow` 构建卡片。

文件实现用 `GFStorageUtility.save_data_group()` 一次提交正文和摘要，沿用现有的文件名模板与存档编码。只有一侧存在时，列表跳过该槽位。若剩余文件可正常读取，读档返回损坏。若文件来自未来版本、迁移失败或自身损坏，读档保留该文件的错误原因。两侧均缺失时返回缺档。`build_slot_file_plan()` 可以在配置 Storage 前预检模板。`load_slot()` 返回 `GFSaveDocumentReadResult`。调用 `get_storage_result()` 可以查看后端的读取状态，调用 `get_migration_result()` 和 `get_validation_report()` 可以定位文档迁移或校验失败的原因。

```gdscript
var loaded: GFSaveDocumentReadResult = slot_store.load_slot(active_slot, schema, migration_registry)
if not loaded.is_successful():
	push_error(loaded.get_error())
	return
var restored_document := loaded.get_document()
```

摘要缺失或内容损坏、玩家需要抢救正文时，调用文件适配器的 `recover_slot_document(active_slot, schema, migration_registry)`。它按当前 Storage 的完整性设置接受正文，再检查文档结构和目标版本。迁移结果只返回到内存，导出时可用 `save_slot()` 将文档另存到其他槽位。Storage 仍会先完成或回滚未决事务。文件归属校验失败、摘要来自未来版本、超过读取预算或发生 I/O 错误时，恢复入口返回原错误。

Adapter 不定义业务字段、模块注册表、迁移内容或 UI 文案。裸 Dictionary 载荷不再被槽位入口接受；项目应先把旧聚合字典拆成稳定 section，再显式确定文档和 section 初始版本。

云端 Profile 同步使用 [GFSaveSyncUtility](cloud-sync.md)，将一个完整文档作为远端记录，并通过 Profile 事务接收下载候选与 checkpoint。槽位卡片、元数据文件和本地文件模板仍由 Slot Workflow/Storage Adapter 管理；界面摘要不能替代整份文档的远端条件提交。

只需在普通 Backend 之间搬运槽位文件时，显式组合文件计划与 `GFStorageTransfer`：

```gdscript
var plan: Dictionary = slot_store.build_slot_file_plan(active_slot)
if not GFVariantData.get_option_bool(plan, "ok"):
	return
var files: PackedStringArray = PackedStringArray([
	GFVariantData.get_option_string(plan, "data_file_name"),
	GFVariantData.get_option_string(plan, "metadata_file_name"),
])
var transfer: GFStorageTransfer = GFStorageTransfer.new()
var result: Dictionary = transfer.transfer_many(
	files,
	local_backend,
	remote_backend,
	{"strategy": GFStorageTransfer.ConflictStrategy.USE_LOCAL}
)
```

只传输数据或元数据时，文件列表只保留对应文件即可。文件计划预检模板、逻辑身份和目标冲突；必须先检查 ok 再访问后端。普通传输不承诺两个文件的跨后端原子提交，不提供账号隔离、远端 CAS 或未知结果查证。旧 GFSaveSlotSyncBridge 已移除，这段组合保留了它原有的文件选择能力。

槽位工作流内部使用 `GFSaveSlotMetadata` 描述槽位 ID、展示名、schema、版本、标签、耗时和自定义元数据；`validate_metadata()` 返回标准校验报告字典，用 `kind`、统计、摘要和下一步建议描述元数据结构问题。空槽不会默认生成 `Slot N` 这类展示名；如果项目需要统一占位名，可以显式设置 `empty_display_name_template`，或在 UI 渲染层自行映射。

`build_card_for_index()` 的 `active_index` 参数对空槽和已有存档槽均生效；未指定时使用工作流当前选中的槽位。

`GFSaveSlotCard` 是给项目读档 UI 消费的轻量 DTO，包含空槽、当前选中、兼容性、非本地化 `status_id`、修改时间和原始 metadata 副本。`GFSaveSlotStorageAdapter.list_slots()` 的 `modified_time` 来自 metadata 的 `updated_at_unix`，表示领域层最后更新时间，不是 Storage family payload 的文件系统 mtime；缺失时为 `0`。卡片会从整数 `slot_index`、整数/字符串 `slot_id`、metadata 里的 `slot_id` 或兜底逻辑 ID 中反推整数索引，兼容默认 `slot_3` 这类逻辑标识。它们都不绑定具体 UI 卡片布局，也不定义项目的存档字段、状态文案或按钮行为。
