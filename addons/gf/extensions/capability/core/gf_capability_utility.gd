## GFCapabilityUtility: 对象能力组件管理器。
##
## 提供面向任意 Object / Node 的能力挂载、查询、移除、启停、索引查询与依赖补齐能力。
## 能力组合是可选扩展，不改变核心分层容器。
## Utility 不接管 receiver 生命周期，也不会在项目直接释放 receiver 或借用能力实例时伪造 removed hook；
## 需要成对生命周期通知的调用方必须在外部释放前显式 remove_capability() 或 unregister_capability()。
## [br]
## @api public
## [br]
## @category runtime_service
## [br]
## @since 3.17.0
class_name GFCapabilityUtility
extends GFCapabilityRegistry


# --- 信号 ---

## 当能力成功挂载到对象后发出。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @param receiver: 能力接收对象。
## [br]
## @param capability_type: 实际注册的能力脚本类型。
## [br]
## @param capability: 已挂载的能力实例。
signal capability_added(
	receiver: Object,
	capability_type: Script,
	capability: Object
)

## 当能力记录已从对象摘除、但 owned 实例尚未释放时发出。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @param receiver: 能力接收对象。
## [br]
## @param capability_type: 实际注册的能力脚本类型。
## [br]
## @param capability: 将被移除的能力实例。
signal capability_removed(
	receiver: Object,
	capability_type: Script,
	capability: Object
)

## 当能力启停状态变化后发出。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @param receiver: 能力接收对象。
## [br]
## @param capability_type: 实际注册的能力脚本类型。
## [br]
## @param capability: 状态变化的能力实例。
## [br]
## @param active: 新的启用状态。
signal capability_active_changed(
	receiver: Object,
	capability_type: Script,
	capability: Object,
	active: bool
)


# --- 枚举 ---

## 移除能力时自动补齐依赖的清理策略。
## [br]
## @api public
enum DependencyRemovalPolicy {
	## 保留依赖能力，适合依赖能力需要在主能力移除后继续存在的场景。
	KEEP_DEPENDENCIES,
	## 移除仅由当前能力自动补齐且未被显式添加的依赖能力。
	REMOVE_AUTO_DEPENDENCIES,
}


## 归还场景凭证只结束本次登记。显式移除或注销还会屏蔽仍在容器里的能力类型。
## [br]
## @api private
enum _RemovalMode {
	FREE_OWNED,
	UNREGISTER,
	RETURN_SCENE_TICKET,
}


# --- 常量 ---

## receiver 上已注册能力类型列表的元数据键。
## [br]
## @api private
const _META_CAPABILITY_TYPES: StringName = &"_gf_capability_types"

## 能力实例启用状态的元数据键。
## [br]
## @api private
const _META_CAPABILITY_ACTIVE: StringName = &"_gf_capability_active"

## receiver 上能力实例元数据键的前缀。
## [br]
## @api private
const _META_CAPABILITY_INSTANCE_PREFIX: String = "_gf_capability_"

## 识别旧场景或编辑器工具创建的能力容器节点的元数据键。
## [br]
## @api framework_internal
const META_CAPABILITY_CONTAINER: StringName = &"_gf_capability_container"

## 按所属能力记录依赖类型的元数据键。
## [br]
## @api private
const _META_CAPABILITY_DEPENDENCIES: StringName = &"_gf_capability_dependencies"

## 按依赖类型记录其所属能力的反向元数据键。
## [br]
## @api private
const _META_CAPABILITY_DEPENDENCY_OF: StringName = &"_gf_capability_dependency_of"

## 标记顶层显式注册能力类型的元数据键。
## [br]
## @api private
const _META_CAPABILITY_TOP_LEVEL_TYPES: StringName = &"_gf_capability_top_level_types"

## 记录 Utility 是否拥有能力实例的元数据键。
## [br]
## @api private
const _META_CAPABILITY_OWNED_TYPES: StringName = &"_gf_capability_owned_types"

## receiver 上各类型的登记凭证，凭证弱引用能力实例。
## [br]
## @api private
const _META_CAPABILITY_REGISTRATION_TOKENS: StringName = &"_gf_capability_registration_tokens"

## 尚有依赖者的场景登记，按实际类型保留负责最终注销的服务。
## [br]
## @api private
const _META_PENDING_SCENE_RETURNS: StringName = &"_gf_capability_pending_scene_returns"

## 在移除钩子和信号执行期间标记实例清理权，实例再次登记时撤销。
## [br]
## @api private
const _META_PENDING_INSTANCE_CLEANUP: StringName = &"_gf_capability_pending_instance_cleanup"

## 记录已忽略场景能力类型的元数据键。
## [br]
## @api private
const _META_CAPABILITY_IGNORED_SCENE_TYPES: StringName = &"_gf_capability_ignored_scene_types"

## 暂存节点停用前 process_mode 的元数据键。
## [br]
## @api private
const _META_ORIGINAL_PROCESS_MODE: StringName = &"_gf_capability_original_process_mode"

## 能力注册过程的状态值。
## [br]
## @api private
const _REGISTRATION_STATE_ADDING: int = 1

## 能力移除过程的状态值。
## [br]
## @api private
const _REGISTRATION_STATE_REMOVING: int = 2

## 能力对象可选实现：返回运行时依赖的能力类型列表。
## [br]
## @api public
const HOOK_GET_REQUIRED_CAPABILITIES: StringName = &"get_required_capabilities"

## 能力对象可选实现：返回自动依赖能力的移除策略。
## [br]
## @api public
const HOOK_GET_DEPENDENCY_REMOVAL_POLICY: StringName = &"get_dependency_removal_policy"

## 能力对象可选实现：挂载到 receiver 后调用。
## [br]
## @api public
const HOOK_ON_ADDED: StringName = &"on_gf_capability_added"

## 能力对象可选实现：能力记录摘除后、owned 实例释放前调用。
## 项目直接释放 receiver 或借用实例不会触发该 hook。
## [br]
## @api public
## [br]
## @since 3.17.0
const HOOK_ON_REMOVED: StringName = &"on_gf_capability_removed"

## 能力对象可选实现：启停状态变化后调用。
## [br]
## @api public
const HOOK_ON_ACTIVE_CHANGED: StringName = &"on_gf_capability_active_changed"

## 能力容器节点脚本资源。
## [br]
## @api private
const _GF_CAPABILITY_CONTAINER_SCRIPT = preload("res://addons/gf/extensions/capability/nodes/gf_capability_container.gd")

## 提供有效实例与节点解析的 Guard 脚本。
## [br]
## @api private
const _INSTANCE_GUARD: Script = preload("res://addons/gf/kernel/core/gf_instance_guard.gd")

## 提供脚本继承关系查询的 Inspector 脚本。
## [br]
## @api private
const _SCRIPT_TYPE_INSPECTOR: Script = preload("res://addons/gf/kernel/core/gf_script_type_inspector.gd")


# --- 公共变量 ---

## tick() 自动清理失效 receiver 时每次最多检查的数量，避免大型索引在单帧产生尖峰。
## 主动调用 prune_invalid_receivers() 仍会执行全量清理。
## [br]
## @api public
var prune_invalid_receivers_per_tick: int = 128:
	set(value):
		prune_invalid_receivers_per_tick = maxi(value, 1)

## 单次能力节点树操作允许访问的最大节点数。
## 超出预算时整次树操作会被拒绝，避免部分应用状态。
## [br]
## @api public
## [br]
## @since 8.0.0
var max_capability_tree_nodes: int = 65536:
	set(value):
		max_capability_tree_nodes = maxi(value, 1)


# --- 私有变量 ---

## 嵌套能力创建期间的 receiver 与类型键栈。
## [br]
## @api private
var _creation_stack: Array[String] = []

## 以 receiver 实例 ID 为键保存的弱引用。
## [br]
## @api private
var _receiver_refs: Dictionary = {}

## 仅记录本 Utility 实际登记的弱引用令牌；查询共享元数据不取得注销权。
## [br]
## @api private
var _registered_capability_instances: Dictionary = {}

## 按能力脚本类型索引 receiver 实例 ID。
## [br]
## @api private
var _capability_receivers: Dictionary = {}

## 按分组名称索引 receiver 实例 ID。
## [br]
## @api private
var _receiver_groups: Dictionary = {}

## 按 receiver 实例 ID 索引其分组名称。
## [br]
## @api private
var _receiver_group_names: Dictionary = {}

## 各 receiver 正在发现的脚本类型，null 表示完整扫描。
## [br]
## @api private
var _scene_container_sync_receivers: Dictionary = {}

## 正在为场景子节点发放凭证，挂树触发的同步扫描应让原调用取得凭证。
## [br]
## @api private
var _pending_scene_children: Dictionary[int, bool] = {}

## 按 receiver 和能力类型键记录中的注册状态。
## [br]
## @api private
var _registration_states: Dictionary = {}

## 自上次周期清理后经过的秒数。
## [br]
## @api private
var _elapsed_since_prune: float = 0.0

## 分批清理 receiver 索引时的当前位置。
## [br]
## @api private
var _prune_receiver_cursor: int = 0


# --- GF 生命周期方法 ---

## 初始化能力管理器的运行时游标。
## [br]
## @api public
func init() -> void:
	_elapsed_since_prune = 0.0
	_prune_receiver_cursor = 0


## 注销本 Utility 登记且身份仍匹配的能力，并清理分组状态。
##
## 由本 Utility 创建或 PackedScene 实例化的能力会随架构销毁释放；外部传入或场景中已有的能力只注销，不抢占其节点所有权。
## 其他 Utility 的依赖仍会阻止注销；保留尚未移除的登记，可在依赖者移除后再次调用。
## [br]
## @api public
## [br]
## @since 1.10.0
func dispose() -> void:
	_dispose_registered_capabilities()
	_creation_stack.clear()
	_capability_receivers.clear()
	_receiver_groups.clear()
	_receiver_group_names.clear()
	_scene_container_sync_receivers.clear()
	_registration_states.clear()
	_elapsed_since_prune = 0.0
	_prune_receiver_cursor = 0
	for receiver_id: int in _receiver_refs.keys():
		if not _registered_capability_instances.has(receiver_id):
			var _receiver_erased: bool = _receiver_refs.erase(receiver_id)
			continue
		var receiver: Object = _get_receiver_from_id(receiver_id)
		if receiver == null:
			continue
		for capability_type: Script in _registered_capability_instances[receiver_id]:
			_track_capability_index(receiver, capability_type)


## 推进运行时逻辑。
## [br]
## @api public
## [br]
## @param delta: 本帧时间增量（秒）。
func tick(delta: float) -> void:
	if delta < 0.0:
		return

	_elapsed_since_prune += delta
	if _elapsed_since_prune < 1.0:
		return

	_elapsed_since_prune = 0.0
	_prune_invalid_receivers_step(prune_invalid_receivers_per_tick)


# --- 公共方法 ---

## 检查对象是否拥有指定能力。
## [br]
## @api public
## [br]
## @param receiver: 能力接收对象。
## [br]
## @param capability_type: 要查询、添加或移除的能力脚本类型。
## [br]
## @return: 拥有该能力或其唯一子类能力时返回 true。
func has_capability(receiver: Object, capability_type: Script) -> bool:
	return get_capability(receiver, capability_type) != null


## 获取对象上的指定能力。
## 未命中精确类型时，会尝试寻找唯一的子类能力。
## [br]
## @api public
## [br]
## @param receiver: 能力接收对象。
## [br]
## @param capability_type: 要查询、添加或移除的能力脚本类型。
## [br]
## @return: 匹配的能力实例；未命中或匹配不唯一时返回 null。
func get_capability(receiver: Object, capability_type: Script) -> Object:
	var record: Dictionary = _find_capability_record(receiver, capability_type)
	if record.is_empty():
		return null
	return _get_object_value(GFVariantData.get_option_value(record, "instance"))


## 获取对象当前拥有的所有能力类型。
## 该查询不会为了表示空结果而向未注册 receiver 写入能力元数据。
## [br]
## @api public
## [br]
## @since 1.10.0
## [br]
## @param receiver: 能力接收对象。
## [br]
## @return: 当前注册的能力脚本类型列表。
## [br]
## @schema return: Array[Script]，元素为 receiver 上当前注册的能力脚本类型。
func get_capability_types(receiver: Object) -> Array[Script]:
	if not _prepare_capability_query(receiver):
		return _empty_script_array()

	return _read_capability_type_list(receiver).duplicate()


## 获取所有拥有指定能力的 receiver。
## [br]
## @api public
## [br]
## @param capability_type: 要查询的能力脚本类型。
## [br]
## @param include_subclasses: 为 true 时同时匹配指定能力的子类能力。
## [br]
## @return: 当前拥有该能力的 receiver 列表。
## [br]
## @schema return: Array[Object]，元素为当前仍有效的能力接收对象。
func get_receivers_with(capability_type: Script, include_subclasses: bool = true) -> Array[Object]:
	if capability_type == null:
		return _empty_object_array()

	_prune_invalid_receivers()
	var result: Array[Object] = []
	var seen_ids: Dictionary = {}
	for registered_type: Script in _get_indexed_capability_types(capability_type, include_subclasses):
		var receiver_ids: Dictionary = _get_dictionary_ref(_capability_receivers, registered_type)
		for receiver_id: int in receiver_ids:
			if seen_ids.has(receiver_id):
				continue
			var receiver: Object = _get_receiver_from_id(receiver_id)
			if receiver != null and _get_capability_instance(receiver, registered_type) != null:
				seen_ids[receiver_id] = true
				result.append(receiver)
	return result


## 获取同时满足多个能力条件的 receiver。
## [br]
## receiver 必须拥有 required_capability_types 中的所有能力，
## 且不能拥有 rejected_capability_types 中的任意能力。
## required_capability_types 为空时，会从当前已索引 receiver 或指定分组中筛选。
## 任一条件列表包含 null 时视为非法查询，整次失败关闭为空结果。
## [br]
## @api public
## [br]
## @since 6.0.0
## [br]
## @param required_capability_types: 必须拥有的能力脚本类型列表。
## [br]
## @param rejected_capability_types: 必须排除的能力脚本类型列表。
## [br]
## @param include_subclasses: 为 true 时 required/rejected 都同时匹配指定类型的子类。
## [br]
## @param group_name: 可选能力组名称；非空时只在该分组内筛选。
## [br]
## @return: 当前仍有效且满足条件的 receiver 列表。
## [br]
## @schema required_capability_types: Array[Script]，元素为必须拥有的能力脚本类型。
## [br]
## @schema rejected_capability_types: Array[Script]，元素为必须排除的能力脚本类型。
## [br]
## @schema return: Array[Object]，元素为当前仍有效的能力接收对象。
func get_receivers_matching_capabilities(
	required_capability_types: Array[Script] = [],
	rejected_capability_types: Array[Script] = [],
	include_subclasses: bool = true,
	group_name: StringName = &""
) -> Array[Object]:
	if not _validate_query_script_lists(
		required_capability_types,
		rejected_capability_types,
		"get_receivers_matching_capabilities"
	):
		return _empty_object_array()
	_prune_invalid_receivers()

	var required_types: Array[Script] = _deduplicate_script_list(required_capability_types)
	var rejected_types: Array[Script] = _deduplicate_script_list(rejected_capability_types)
	var candidate_ids: Array = _get_capability_query_candidate_ids(
		required_types,
		include_subclasses,
		group_name
	)
	var result: Array[Object] = []
	var seen_ids: Dictionary = {}
	for receiver_id_variant: Variant in candidate_ids:
		var receiver_id: int = GFVariantData.to_int(receiver_id_variant)
		if seen_ids.has(receiver_id):
			continue
		var receiver: Object = _get_receiver_from_id(receiver_id)
		if receiver == null:
			continue
		if not _receiver_has_all_capability_types(
			receiver,
			required_types,
			include_subclasses
		):
			continue
		if _receiver_has_any_capability_type(
			receiver,
			rejected_types,
			include_subclasses
		):
			continue
		seen_ids[receiver_id] = true
		result.append(receiver)
	return result


## 使用资源化查询条件获取 receiver。
## [br]
## @api public
## [br]
## @since 6.0.0
## [br]
## @param query: 能力查询资源。
## [br]
## @schema query: GFCapabilityQuery resource，包含 required_capability_types、rejected_capability_types、include_subclasses 和 group_name。
## [br]
## @return: 当前仍有效且满足条件的 receiver 列表。
## [br]
## @schema return: Array[Object]，元素为当前仍有效的能力接收对象。
func get_receivers_matching_query(query: GFCapabilityQuery) -> Array[Object]:
	if query == null:
		var empty_result: Array[Object] = []
		return empty_result
	return get_receivers_matching_capabilities(
		query.required_capability_types,
		query.rejected_capability_types,
		query.include_subclasses,
		query.group_name
	)


## 判断指定 receiver 是否满足资源化查询条件。
## query 的 required/rejected 列表包含 null 时失败关闭为 false。
## [br]
## @api public
## [br]
## @since 6.0.0
## [br]
## @param receiver: 要检查的能力接收对象。
## [br]
## @param query: 能力查询资源。
## [br]
## @schema query: GFCapabilityQuery resource，包含 required_capability_types、rejected_capability_types、include_subclasses 和 group_name。
## [br]
## @return: receiver 当前有效且满足查询时返回 true。
func receiver_matches_query(receiver: Object, query: GFCapabilityQuery) -> bool:
	if not is_instance_valid(receiver) or query == null:
		return false
	if not _validate_query_script_lists(
		query.required_capability_types,
		query.rejected_capability_types,
		"receiver_matches_query"
	):
		return false

	_prune_invalid_receivers()
	if not is_instance_valid(receiver) or not _prepare_capability_query(receiver):
		return false
	if query.group_name != &"" and not get_receiver_groups(receiver).has(query.group_name):
		return false

	var required_types: Array[Script] = _deduplicate_script_list(query.required_capability_types)
	var rejected_types: Array[Script] = _deduplicate_script_list(query.rejected_capability_types)
	if not _receiver_has_all_capability_types(
		receiver,
		required_types,
		query.include_subclasses
	):
		return false
	var rejected: bool = _receiver_has_any_capability_type(
		receiver,
		rejected_types,
		query.include_subclasses
	)
	return is_instance_valid(receiver) and not rejected


## 主动清理已经失效的 receiver 弱引用与反向索引。
## [br]
## @api public
func prune_invalid_receivers() -> void:
	_prune_invalid_receivers()


## 获取当前已挂载的指定能力实例列表。
## [br]
## @api public
## [br]
## @param capability_type: 要查询的能力脚本类型。
## [br]
## @param include_subclasses: 为 true 时同时返回指定能力的子类能力实例。
## [br]
## @return: 匹配的能力实例列表。
## [br]
## @schema return: Array[Object]，元素为当前仍有效的能力实例。
func get_capabilities(capability_type: Script, include_subclasses: bool = true) -> Array[Object]:
	if capability_type == null:
		return _empty_object_array()

	_prune_invalid_receivers()
	var result: Array[Object] = []
	var seen_ids: Dictionary = {}
	for registered_type: Script in _get_indexed_capability_types(capability_type, include_subclasses):
		var receiver_ids: Dictionary = _get_dictionary_ref(_capability_receivers, registered_type)
		for receiver_id: int in receiver_ids:
			var receiver: Object = _get_receiver_from_id(receiver_id)
			if receiver == null:
				continue
			var capability: Object = _get_capability_instance(receiver, registered_type)
			if capability != null and not seen_ids.has(capability.get_instance_id()):
				seen_ids[capability.get_instance_id()] = true
				result.append(capability)
	return result


## 把 receiver 加入一个能力查询分组。
## [br]
## @api public
## [br]
## @param receiver: 能力接收对象。
## [br]
## @param group_name: 能力组或状态组名称。
func add_receiver_to_group(receiver: Object, group_name: StringName) -> void:
	if not is_instance_valid(receiver) or group_name == &"":
		return

	var receiver_id: int = _track_receiver(receiver)
	var group_receivers: Dictionary = _get_group_receiver_ids(group_name)
	group_receivers[receiver_id] = true

	if not _receiver_group_names.has(receiver_id):
		_receiver_group_names[receiver_id] = {}
	var group_names: Dictionary = GFVariantData.as_dictionary(_receiver_group_names[receiver_id])
	group_names[group_name] = true


## 从一个能力查询分组移除 receiver。
## [br]
## @api public
## [br]
## @param receiver: 能力接收对象。
## [br]
## @param group_name: 能力组或状态组名称。
func remove_receiver_from_group(receiver: Object, group_name: StringName) -> void:
	if not is_instance_valid(receiver) or group_name == &"":
		return

	var receiver_id: int = receiver.get_instance_id()
	if _receiver_groups.has(group_name):
		var group_receivers: Dictionary = GFVariantData.as_dictionary(_receiver_groups[group_name])
		_erase_dictionary_key(group_receivers, receiver_id)
		if group_receivers.is_empty():
			_erase_dictionary_key(_receiver_groups, group_name)

	if _receiver_group_names.has(receiver_id):
		var group_names: Dictionary = GFVariantData.as_dictionary(_receiver_group_names[receiver_id])
		_erase_dictionary_key(group_names, group_name)
		if group_names.is_empty():
			_erase_dictionary_key(_receiver_group_names, receiver_id)


## 获取 receiver 当前所属的能力查询分组。
## [br]
## @api public
## [br]
## @param receiver: 能力接收对象。
## [br]
## @return: receiver 当前所属的分组名称。
## [br]
## @schema return: Array[StringName]，元素为能力查询分组名称。
func get_receiver_groups(receiver: Object) -> Array[StringName]:
	if not is_instance_valid(receiver):
		return _empty_string_name_array()

	var receiver_id: int = receiver.get_instance_id()
	if not _receiver_group_names.has(receiver_id):
		return _empty_string_name_array()

	var result: Array[StringName] = []
	for group_name: StringName in GFVariantData.as_dictionary(_receiver_group_names[receiver_id]):
		_append_string_name_item(result, group_name)
	return result


## 获取指定分组内的 receiver。
## [br]
## @api public
## [br]
## @param group_name: 能力组或状态组名称。
## [br]
## @return: 分组内仍有效的 receiver 列表。
## [br]
## @schema return: Array[Object]，元素为当前仍有效的能力接收对象。
func get_receivers_in_group(group_name: StringName) -> Array[Object]:
	if group_name == &"":
		return _empty_object_array()

	_prune_invalid_receivers()
	var result: Array[Object] = []
	var group_receivers: Dictionary = _get_dictionary_ref(_receiver_groups, group_name)
	for receiver_id: int in group_receivers:
		var receiver: Object = _get_receiver_from_id(receiver_id)
		if receiver != null:
			result.append(receiver)
	return result


## 获取指定分组内拥有某个能力的 receiver。
## [br]
## @api public
## [br]
## @param group_name: 能力组或状态组名称。
## [br]
## @param capability_type: 要查询、添加或移除的能力脚本类型。
## [br]
## @param include_subclasses: 为 true 时同时匹配指定类型的子类。
## [br]
## @return: 分组内拥有该能力的 receiver 列表。
## [br]
## @schema return: Array[Object]，元素为当前仍有效的能力接收对象。
func get_receivers_in_group_with(
	group_name: StringName,
	capability_type: Script,
	include_subclasses: bool = true
) -> Array[Object]:
	if group_name == &"" or capability_type == null:
		return _empty_object_array()

	var result: Array[Object] = []
	var group_receivers: Dictionary = _get_dictionary_ref(_receiver_groups, group_name)
	for receiver: Object in get_receivers_with(capability_type, include_subclasses):
		if group_receivers.has(receiver.get_instance_id()):
			result.append(receiver)
	return result


## 创建并给对象挂载指定能力类型。
## Utility 对成功注册的实例拥有独占生命周期所有权。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @param receiver: 能力接收对象。
## [br]
## @param capability_type: 要查询、添加或移除的能力脚本类型。
## [br]
## [br]
## @return: 已挂载或复用的能力实例；失败时返回 null。
func add_capability(receiver: Object, capability_type: Script) -> Object:
	return _add_capability(
		receiver,
		capability_type,
		true
	)


## 给对象挂载指定能力类型，并标记为自动依赖能力。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @param receiver: 能力接收对象。
## [br]
## @param capability_type: 要查询、添加或移除的能力脚本类型。
## [br]
## [br]
## @return: 已挂载或复用的能力实例；失败时返回 null。
func add_required_capability(receiver: Object, capability_type: Script) -> Object:
	return _add_capability(
		receiver,
		capability_type,
		false
	)


## 为场景容器登记子节点并取得注销凭证。同一实例再次显式登记时以新凭证为准。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param receiver: 子能力所属的节点。
## [br]
## @param child: 要登记的场景子节点。
## [br]
## @param capability_type: 子节点的能力键。
## [br]
## @param renew_existing: 默认为 true，再次登记时换发凭证。容器扫描传 false，仅认领空闲的子节点。
## [br]
## @return: 与本次登记关联的凭证，登记失败或已有其他持票人且未请求换发时返回 null。
func register_scene_child(
	receiver: Node,
	child: Node,
	capability_type: Script,
	renew_existing: bool = true
) -> RefCounted:
	if not is_instance_valid(receiver) or not is_instance_valid(child):
		return null
	var child_id: int = child.get_instance_id()
	var previous: _Registration = _find_scene_child_registration(receiver, child)
	if previous != null and previous != _get_owned_registration_token(receiver, previous._type):
		return null
	if not renew_existing:
		if not _script_extends_or_equals(
			_get_script_value(child.get_script()),
			capability_type
		):
			return null
		if _pending_scene_children.has(child_id):
			return null
		if previous != null:
			if previous._scene_key != null:
				var pending: Dictionary = GFVariantData.as_dictionary(receiver.get_meta(_META_PENDING_SCENE_RETURNS, {}))
				if pending.get(previous._type) != self:
					return null
				var attachment: RefCounted = _get_scene_attachment(receiver, child)
				if attachment == null or attachment == previous._returned_attachment:
					return null
			if previous._scene_key != null or previous._type != capability_type:
				return _issue_registration(
					receiver,
					previous._type,
					child,
					capability_type
				)
	var already_pending: bool = _pending_scene_children.has(child_id)
	_pending_scene_children[child_id] = true
	var registered: Object = add_capability_instance(
		receiver,
		child,
		capability_type
	)
	if not already_pending:
		var _finished: bool = _pending_scene_children.erase(child_id)
	if (
		not is_instance_valid(receiver)
		or not is_instance_valid(child)
		or registered != child
	):
		return null
	var current: _Registration = _find_scene_child_registration(receiver, child)
	if current == null or current != _get_owned_registration_token(receiver, current._type):
		return null
	if (
		current != previous
		and (
			previous != null
			or current._scene_key != null
		)
	):
		# 登记期间的回调已将实例交给了新持票人。
		return null
	if current != previous and current._scene_key == null:
		current._scene_key = capability_type
		return current
	return _issue_registration(
		receiver,
		current._type,
		child,
		capability_type
	)


## 注销本服务发放且仍匹配当前登记的凭证。其他能力仍依赖该实例时，最后一个依赖者退出后完成注销。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param receiver: 子能力所属的节点。
## [br]
## @param capability_type: 已登记的子能力键。
## [br]
## @param registration: 原登记凭证。
func unregister_scene_child(
	receiver: Node,
	capability_type: Script,
	registration: RefCounted
) -> void:
	if not registration is _Registration:
		return
	var ticket: _Registration = registration
	if ticket._scene_key != capability_type or ticket != _get_owned_registration_token(receiver, ticket._type):
		return
	if (_get_registration_state(receiver, ticket._type) != 0 or not _get_dependency_owner_types(receiver, ticket._type).is_empty()):
		var pending: Dictionary = GFVariantData.as_dictionary(receiver.get_meta(_META_PENDING_SCENE_RETURNS, {}))
		if not pending.has(ticket._type):
			var child: Object = ticket._instance.get_ref()
			if child is Node:
				var child_node: Node = child
				ticket._returned_attachment = _get_scene_attachment(receiver, child_node)
		pending[ticket._type] = self
		receiver.set_meta(_META_PENDING_SCENE_RETURNS, pending)
		return
	var _removed: bool = _remove_capability(
		receiver,
		ticket._type,
		_RemovalMode.RETURN_SCENE_TICKET,
		registration
	)


## 给对象挂载一个已经存在的能力实例。
##
## 该入口不会接管传入实例的所有权；架构销毁时只注销能力记录。
## 调用方应在外部释放实例前显式注销；需要转移所有权时请使用 adopt_capability_instance()。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @param receiver: 能力接收对象。
## [br]
## @param capability: 要挂载的能力实例。
## [br]
## @param as_type: 能力实例注册时使用的类型；为 null 时使用实例脚本类型。非空时实例脚本必须继承或等于该类型。
## [br]
## @return: 已挂载或复用的能力实例；失败时返回 null。
func add_capability_instance(
	receiver: Object,
	capability: Object,
	as_type: Script = null
) -> Object:
	return _add_capability_instance(
		receiver,
		capability,
		as_type,
		true,
		false,
		"add_capability_instance"
	)


## 收养一个已经存在的能力实例并挂载到 receiver。
## 仅当返回值就是传入实例时所有权才完成转移；之后移除能力或销毁 Utility 会释放该实例。
## [br]
## @api public
## [br]
## @since 8.0.0
## [br]
## @param receiver: 能力接收对象。
## [br]
## @param capability: 要转移所有权的能力实例。
## [br]
## @param as_type: 注册类型；为空时使用实例脚本类型。
## [br]
## @return: 已挂载或复用的能力实例；失败时返回 null。
func adopt_capability_instance(
	receiver: Object,
	capability: Object,
	as_type: Script = null
) -> Object:
	return _add_capability_instance(
		receiver,
		capability,
		as_type,
		true,
		true,
		"adopt_capability_instance"
	)


## 实例化 PackedScene 并作为能力挂载。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @param receiver: 能力接收对象。
## [br]
## @param scene: 要实例化的能力场景资源。
## [br]
## @param as_type: 能力实例注册时使用的类型；为 null 时使用场景根节点脚本类型。非空时场景根节点脚本必须继承或等于该类型。
## [br]
## @return: 已挂载的能力节点；失败时返回 null。
func add_scene_capability(
	receiver: Node,
	scene: PackedScene,
	as_type: Script = null
) -> Object:
	if not is_instance_valid(receiver):
		push_error("[GFCapabilityUtility][capability_utility.invalid_scene_receiver] add_scene_capability failed: receiver is invalid.")
		return null
	if not is_instance_valid(scene):
		push_error("[GFCapabilityUtility][capability_utility.invalid_scene] add_scene_capability failed: scene is invalid.")
		return null

	var node: Node = _get_node_value(scene.instantiate())
	if node == null:
		push_error("[GFCapabilityUtility][capability_utility.invalid_scene_root] add_scene_capability failed: the scene root must be a Node.")
		return null

	var registered: Object = _add_capability_instance(
		receiver,
		node,
		as_type,
		true,
		true,
		"add_scene_capability"
	)
	if registered != node:
		_free_unregistered_capability(node)
	return registered


## 设置对象上指定能力的启停状态。
## Node 能力树会在写状态前完成有界预检；超出 max_capability_tree_nodes 时保持原状态，
## 不调用 active Hook，也不发出 capability_active_changed。
## [br]
## @api public
## [br]
## @since 1.11.0
## [br]
## @param receiver: 能力接收对象。
## [br]
## @param capability_type: 要查询、添加或移除的能力脚本类型。
## [br]
## @param active: 要设置的激活状态。
func set_capability_active(
	receiver: Object,
	capability_type: Script,
	active: bool
) -> void:
	var record: Dictionary = _find_capability_record(receiver, capability_type)
	if record.is_empty():
		return

	var registered_type: Script = _get_script_value(GFVariantData.get_option_value(record, "type"))
	var capability: Object = _get_object_value(GFVariantData.get_option_value(record, "instance"))
	if capability == null:
		return

	if _read_capability_active(capability) == active:
		return

	if not _apply_capability_active_state(
		receiver,
		capability,
		active,
		true
	):
		return
	if not is_instance_valid(receiver) or not is_instance_valid(capability):
		return
	capability_active_changed.emit(
		receiver,
		registered_type,
		capability,
		active
	)


## 查询对象上指定能力当前是否启用。
## [br]
## @api public
## [br]
## @param receiver: 能力接收对象。
## [br]
## @param capability_type: 要查询、添加或移除的能力脚本类型。
## [br]
## @return: 能力存在且处于启用状态时返回 true。
func is_capability_active(receiver: Object, capability_type: Script) -> bool:
	var record: Dictionary = _find_capability_record(receiver, capability_type)
	if record.is_empty():
		return false

	var capability: Object = _get_object_value(GFVariantData.get_option_value(record, "instance"))
	if capability == null:
		return false
	return _read_capability_active(capability)


## 从对象移除指定能力。
## [br]
## @api public
## [br]
## @param receiver: 能力接收对象。
## [br]
## @param capability_type: 要查询、添加或移除的能力脚本类型。
func remove_capability(receiver: Object, capability_type: Script) -> void:
	var _removed: bool = _remove_capability(
		receiver,
		capability_type,
		_RemovalMode.FREE_OWNED
	)


## 从对象注销指定能力，但不释放能力实例。
## [br]
## @api public
## [br]
## @param receiver: 能力接收对象。
## [br]
## @param capability_type: 要查询、添加或移除的能力脚本类型。
func unregister_capability(receiver: Object, capability_type: Script) -> void:
	var _removed: bool = _remove_capability(
		receiver,
		capability_type,
		_RemovalMode.UNREGISTER
	)


## 清空对象上的所有能力。
## [br]
## @api public
## [br]
## @param receiver: 能力接收对象。
func clear_capabilities(receiver: Object) -> void:
	if not is_instance_valid(receiver):
		return

	var capability_types: Array[Script] = get_capability_types(receiver)
	while not capability_types.is_empty():
		var removed_any: bool = false
		for capability_type: Script in capability_types.duplicate():
			if capability_type == null:
				capability_types.erase(capability_type)
				continue
			if not _get_dependency_owner_types(receiver, capability_type).is_empty():
				continue
			remove_capability(receiver, capability_type)
			capability_types.erase(capability_type)
			removed_any = true
		if removed_any:
			continue
		push_error("[GFCapabilityUtility][capability_utility.dependency_cleanup_incomplete] clear_capabilities failed: the dependency graph contains a cycle or remaining capabilities that cannot be removed.")
		return


## 清空 receiver 所属的所有能力查询分组。
## [br]
## @api public
## [br]
## @param receiver: 能力接收对象。
func clear_receiver_groups(receiver: Object) -> void:
	if not is_instance_valid(receiver):
		return

	var group_names: Array[StringName] = get_receiver_groups(receiver)
	for group_name: StringName in group_names:
		remove_receiver_from_group(receiver, group_name)


## 把能力组合 Recipe 应用到 receiver。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @param receiver: 能力接收对象。
## [br]
## @param recipe: 能力组合资源。
## [br]
## @param options: 可选参数，支持 skip_groups、validate_after_apply 与 transactional。
## [br]
## @return 应用报告。
## [br]
## @schema options: Dictionary，可包含 skip_groups、validate_after_apply、transactional 布尔选项。
## [br]
## @schema return: Dictionary，包含 ok、recipe_id、added、reused、failed、groups、dependency_validation 与 rolled_back。
func apply_recipe(
	receiver: Object,
	recipe: GFCapabilityRecipe,
	options: Dictionary = {}
) -> Dictionary:
	var result: Dictionary = {
		"ok": true,
		"recipe_id": String(recipe.recipe_id) if recipe != null else "",
		"added": [],
		"reused": [],
		"failed": [],
		"groups": [],
		"dependency_validation": {},
		"rolled_back": false,
	}
	if not is_instance_valid(receiver):
		result["ok"] = false
		_append_report_array_item(
			result,
			"failed",
			{ "kind": "invalid_receiver", "message": "Receiver is invalid.", }
		)
		return _encode_report(result)
	if recipe == null:
		result["ok"] = false
		_append_report_array_item(
			result,
			"failed",
			{ "kind": "invalid_recipe", "message": "Recipe is null.", }
		)
		return _encode_report(result)

	var transactional: bool = GFVariantData.get_option_bool(
		options,
		"transactional",
		true
	)
	var added_types: Array[Script] = []
	var newly_added_groups: Array[StringName] = []
	var reused_states: Dictionary = {}
	if not GFVariantData.get_option_bool(
		options,
		"skip_groups",
		false
	):
		for group_name: StringName in recipe.groups:
			if group_name == &"":
				continue
			var had_group: bool = get_receiver_groups(receiver).has(group_name)
			add_receiver_to_group(receiver, group_name)
			if not had_group:
				newly_added_groups.append(group_name)
			_append_report_array_item(
				result,
				"groups",
				String(group_name)
			)

	for index: int in range(recipe.entries.size()):
		var entry: GFCapabilityRecipeEntry = recipe.entries[index]
		_apply_recipe_entry(
			receiver,
			entry,
			index,
			result,
			added_types,
			reused_states
		)
		if transactional and not GFVariantData.get_option_array(result, "failed").is_empty():
			break

	if GFVariantData.get_option_bool(
		options,
		"validate_after_apply",
		true
	):
		var validation: Dictionary = _validate_receiver_dependencies_native(receiver)
		result["dependency_validation"] = validation
		if not GFVariantData.get_option_bool(
			validation,
			"ok",
			false
		):
			result["ok"] = false

	if not GFVariantData.get_option_array(result, "failed").is_empty():
		result["ok"] = false
	if transactional and not GFVariantData.get_option_bool(
		result,
		"ok",
		false
	):
		_rollback_recipe_apply(
			receiver,
			added_types,
			newly_added_groups,
			reused_states
		)
		result["rolled_back"] = true
	return _encode_report(result)


## 移除 Recipe 描述的能力和可选分组。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @param receiver: 能力接收对象。
## [br]
## @param recipe: 能力组合资源。
## [br]
## @param remove_groups: 是否同步移除 Recipe groups。
## [br]
## @return 移除报告。
## [br]
## @schema return: Dictionary，包含 ok、recipe_id、removed、skipped 和 groups_removed。
func remove_recipe(
	receiver: Object,
	recipe: GFCapabilityRecipe,
	remove_groups: bool = true
) -> Dictionary:
	var result: Dictionary = {
		"ok": true,
		"recipe_id": String(recipe.recipe_id) if recipe != null else "",
		"removed": [],
		"skipped": [],
		"groups_removed": [],
	}
	if not is_instance_valid(receiver) or recipe == null:
		result["ok"] = false
		return _encode_report(result)

	for index: int in range(
		recipe.entries.size() - 1,
		-1,
		-1
	):
		var entry: GFCapabilityRecipeEntry = recipe.entries[index]
		var capability_type: Script = _resolve_recipe_entry_type(receiver, entry)
		if capability_type == null:
			_append_report_array_item(
				result,
				"skipped",
				{ "index": index, "kind": "unknown_type", }
			)
			continue
		if not has_capability(receiver, capability_type):
			_append_report_array_item(
				result,
				"skipped",
				{
					"index": index,
					"type": _get_script_key(capability_type),
					"kind": "missing_capability",
				}
			)
			continue

		var removed: bool = _remove_capability(
			receiver,
			capability_type,
			_RemovalMode.FREE_OWNED
		)
		if not removed:
			result["ok"] = false
			_append_report_array_item(
				result,
				"skipped",
				{
					"index": index,
					"type": _get_script_key(capability_type),
					"kind": "remove_failed",
				}
			)
			continue
		_append_report_array_item(
			result,
			"removed",
			{ "index": index, "type": _get_script_key(capability_type), }
		)

	if remove_groups:
		for group_name: StringName in recipe.groups:
			if group_name == &"":
				continue
			remove_receiver_from_group(receiver, group_name)
			_append_report_array_item(
				result,
				"groups_removed",
				String(group_name)
			)
	return _encode_report(result)


## 检查 receiver 上能力依赖是否完整。
## [br]
## @api public
## [br]
## @param receiver: 目标对象。
## [br]
## @return 统一检查结果，包含 ok 与 missing_dependencies。
## [br]
## @schema return: Dictionary，包含 ok 与 missing_dependencies；missing_dependencies 为缺失依赖记录数组。
func validate_receiver_dependencies(receiver: Object) -> Dictionary:
	return _encode_report(_validate_receiver_dependencies_native(receiver))


## 获取 receiver 能力诊断报告。
## [br]
## @api public
## [br]
## @param receiver: 目标对象。
## [br]
## @return 能力、依赖、缺失项和分组信息。
## [br]
## @schema return: Dictionary，包含 ok、error、receiver_id、capability_count、capabilities、missing_dependencies 和 groups。
func inspect_receiver(receiver: Object) -> Dictionary:
	return _encode_report(_inspect_receiver_native(receiver))


# --- 私有/辅助方法 ---

## 从接收者能力检查报告中提取依赖有效状态和缺失项。
## [br]
## @api private
func _validate_receiver_dependencies_native(receiver: Object) -> Dictionary:
	var report: Dictionary = _inspect_receiver_native(receiver)
	return {
		"ok": GFVariantData.get_option_bool(
			report,
			"ok",
			false
		),
		"missing_dependencies": GFVariantData.get_option_array(report, "missing_dependencies"),
	}


## 汇总接收者的能力、依赖、启用状态、顶层状态及分组。
## [br]
## @api private
func _inspect_receiver_native(receiver: Object) -> Dictionary:
	if not _prepare_capability_query(receiver):
		return {
			"ok": false,
			"error": "Receiver is invalid.",
			"receiver_id": -1,
			"capability_count": 0,
			"capabilities": [],
			"missing_dependencies": [],
			"groups": [],
		}

	var capability_reports: Array[Dictionary] = []
	var missing_dependencies: Array[Dictionary] = []
	for capability_type: Script in get_capability_types(receiver):
		var capability: Object = _get_capability_instance(receiver, capability_type)
		if capability == null:
			continue

		var required_types: Array[Script] = _get_required_capabilities(capability)
		var missing_for_capability: Array[Dictionary] = []
		for required_type: Script in required_types:
			if get_capability(receiver, required_type) != null:
				continue
			var missing_entry: Dictionary = { "capability": _get_script_key(capability_type), "required": _get_script_key(required_type), }
			missing_for_capability.append(missing_entry)
			missing_dependencies.append(missing_entry)

		capability_reports.append(
			{
				"type": _get_script_key(capability_type),
				"active": _read_capability_active(capability),
				"top_level": _is_capability_top_level(receiver, capability_type),
				"required": _script_array_to_keys(required_types),
				"registered_dependencies": _script_array_to_keys(_get_dependency_types(receiver, capability_type)),
				"dependency_of": _script_array_to_keys(_get_dependency_owner_types(receiver, capability_type)),
				"missing_dependencies": missing_for_capability,
			}
		)

	return {
		"ok": missing_dependencies.is_empty(),
		"error": "",
		"receiver_id": receiver.get_instance_id(),
		"capability_count": capability_reports.size(),
		"capabilities": capability_reports,
		"missing_dependencies": missing_dependencies,
		"groups": _string_name_array_to_strings(get_receiver_groups(receiver)),
	}


## 从 Variant 数组中筛选 Script 项并返回类型化数组。
## [br]
## @api private
func _get_script_array_value(value: Variant) -> Array[Script]:
	var result: Array[Script] = []
	if value is Array:
		for item: Variant in GFVariantData.as_array(value):
			if item is Script:
				_append_script_item(
					result,
					_get_script_value(item)
				)
	return result


## 创建空的 Script 类型化数组。
## [br]
## @api private
func _empty_script_array() -> Array[Script]:
	var result: Array[Script] = []
	return result


## 创建空的 Object 类型化数组。
## [br]
## @api private
func _empty_object_array() -> Array[Object]:
	var result: Array[Object] = []
	return result


## 创建空的 StringName 类型化数组。
## [br]
## @api private
func _empty_string_name_array() -> Array[StringName]:
	var result: Array[StringName] = []
	return result


## 从字典读取指定键的字典值，无效或缺失时返回空字典。
## [br]
## @api private
func _get_dictionary_ref(source: Dictionary, key: Variant) -> Dictionary:
	return GFVariantData.as_dictionary(
		GFVariantData.get_option_value(
			source,
			key,
			{}
		)
	)


## 将整数映射为有效的节点处理模式，未知值回退为继承模式。
## [br]
## @api private
func _to_process_mode(value: int) -> Node.ProcessMode:
	match value:
		Node.PROCESS_MODE_PAUSABLE:
			return Node.PROCESS_MODE_PAUSABLE
		Node.PROCESS_MODE_WHEN_PAUSED:
			return Node.PROCESS_MODE_WHEN_PAUSED
		Node.PROCESS_MODE_ALWAYS:
			return Node.PROCESS_MODE_ALWAYS
		Node.PROCESS_MODE_DISABLED:
			return Node.PROCESS_MODE_DISABLED
		_:
			return Node.PROCESS_MODE_INHERIT


## 将 Variant 收窄为 Object，其他值返回 null。
## [br]
## @api private
func _get_object_value(value: Variant) -> Object:
	if value is Object:
		return value
	return null


## 将 Variant 收窄为 Node，其他值返回 null。
## [br]
## @api private
func _get_node_value(value: Variant) -> Node:
	if value is Node:
		return value
	return null


## 将 Variant 收窄为 Script，其他值返回 null。
## [br]
## @api private
func _get_script_value(value: Variant) -> Script:
	if value is Script:
		return value
	return null


## 将 Variant 收窄为 WeakRef，其他值返回 null。
## [br]
## @api private
func _get_weak_ref_value(value: Variant) -> WeakRef:
	if value is WeakRef:
		return value
	return null


## 将 Variant 收窄为 Callable，无效时返回空 Callable。
## [br]
## @api private
func _get_callable_value(value: Variant) -> Callable:
	if value is Callable:
		return value
	return Callable()


## 将 Variant 收窄为 PackedScene，其他值返回 null。
## [br]
## @api private
func _get_packed_scene_value(value: Variant) -> PackedScene:
	if value is PackedScene:
		return value
	return null


## 从目标字典中移除指定键。
## [br]
## @api private
func _erase_dictionary_key(target: Dictionary, key: Variant) -> void:
	var removed: bool = target.erase(key)
	if removed:
		return


## 将值追加到报告字典指定键所存的数组。
## [br]
## @api private
func _append_report_array_item(
	report: Dictionary,
	key: String,
	value: Variant
) -> void:
	var items: Array = GFVariantData.as_array(
		GFVariantData.get_option_value(
			report,
			key,
			[]
		)
	)
	items.append(value)
	report[key] = items


## 将 Script 追加到类型化数组。
## [br]
## @api private
func _append_script_item(target: Array[Script], value: Script) -> void:
	target.append(value)


## 将 StringName 追加到类型化数组。
## [br]
## @api private
func _append_string_name_item(target: Array[StringName], value: StringName) -> void:
	target.append(value)


## 将 Object 追加到类型化数组。
## [br]
## @api private
func _append_object_item(target: Array[Object], value: Object) -> void:
	target.append(value)


## 将 Dictionary 追加到类型化数组。
## [br]
## @api private
func _append_dictionary_item(target: Array[Dictionary], value: Dictionary) -> void:
	target.append(value)


## 通过脚本类型检查器判断类型相同或继承关系。
## [br]
## @api private
func _script_extends_or_equals(script: Script, base_script: Script) -> bool:
	return GFVariantData.to_bool(
		_SCRIPT_TYPE_INSPECTOR.call(
			"script_extends_or_equals",
			script,
			base_script
		)
	)


## 通过实例 Guard 解析有效 Object，并收窄返回类型。
## [br]
## @api private
func _get_live_object_value(value: Variant) -> Object:
	return _get_object_value(_INSTANCE_GUARD.call("_get_live_object", value))


## 通过实例 Guard 从弱引用解析有效 Object。
## [br]
## @api private
func _get_live_object_from_ref(receiver_ref: WeakRef) -> Object:
	return _get_object_value(_INSTANCE_GUARD.call("_get_live_object_from_ref", receiver_ref))


## 通过实例 Guard 按实例 ID 解析有效 Node。
## [br]
## @api private
func _get_live_node_from_instance_id(instance_id: int) -> Node:
	return _get_node_value(_INSTANCE_GUARD.call("_get_live_node_from_id", instance_id))


## 遍历已跟踪 receiver 并逐个注销其能力。
## [br]
## @api private
func _dispose_registered_capabilities() -> void:
	var receiver_ids: Array = _registered_capability_instances.keys()
	for receiver_id_variant: Variant in receiver_ids:
		var receiver_id: int = GFVariantData.to_int(receiver_id_variant)
		var receiver: Object = _get_receiver_from_id(receiver_id)
		if receiver == null:
			continue
		_dispose_receiver_capabilities(receiver)


## 检查共享记录的登记令牌和实例均匹配，避免同一实例重新登记后复活旧注销权。
## [br]
## @api private
func _owns_capability_registration(receiver: Object, capability_type: Script) -> bool:
	return _get_owned_registration_token(receiver, capability_type) != null


## 只返回本服务仍持有的那一代登记凭证。
## [br]
## @api private
func _get_owned_registration_token(receiver: Object, capability_type: Script) -> _Registration:
	if not is_instance_valid(receiver):
		return null
	var registrations: Dictionary = _registered_capability_instances.get(
		receiver.get_instance_id(),
		{}
	)
	var current: _Registration = _get_shared_registration_token(receiver, capability_type)
	if current == null or registrations.get(capability_type) != current:
		return null
	var instance: Object = current._instance.get_ref()
	var meta_name: StringName = _get_capability_meta_name(capability_type)
	return current if instance != null and receiver.get_meta(meta_name, null) == instance else null


## 沿子节点脚本的继承链查找其真实登记键，兼容按基类登记的实例。
## [br]
## @api private
func _find_scene_child_registration(receiver: Node, child: Node) -> _Registration:
	if not is_instance_valid(receiver) or not is_instance_valid(child):
		return null
	var registered_type: Script = _get_script_value(child.get_script())
	while registered_type != null:
		var current: _Registration = _get_shared_registration_token(receiver, registered_type)
		if current != null and current._instance.get_ref() == child:
			return current
		registered_type = registered_type.get_base_script()
	return null


## 读取接收者上指定类型的当前登记代次，各登记服务共享该值。
## [br]
## @api private
func _get_shared_registration_token(receiver: Object, capability_type: Script) -> _Registration:
	var tokens: Dictionary = GFVariantData.as_dictionary(receiver.get_meta(_META_CAPABILITY_REGISTRATION_TOKENS, {}))
	var value: Variant = tokens.get(capability_type)
	return value if value is _Registration else null


## 同步更换服务索引和接收者的登记代次，旧凭证随即失效。
## [br]
## @api private
func _issue_registration(
	receiver: Object,
	capability_type: Script,
	capability: Object,
	scene_key: Script = null
) -> _Registration:
	_clear_pending_scene_return(receiver, capability_type)
	var ticket: _Registration = _Registration.new()
	ticket._instance = weakref(capability)
	ticket._type = capability_type
	ticket._scene_key = scene_key
	var receiver_id: int = receiver.get_instance_id()
	if not _registered_capability_instances.has(receiver_id):
		_registered_capability_instances[receiver_id] = {}
	_registered_capability_instances[receiver_id][capability_type] = ticket
	var tokens: Dictionary = GFVariantData.as_dictionary(receiver.get_meta(_META_CAPABILITY_REGISTRATION_TOKENS, {}))
	tokens[capability_type] = ticket
	receiver.set_meta(_META_CAPABILITY_REGISTRATION_TOKENS, tokens)
	return ticket


## 读取节点当前在该接收者场景容器中的挂载标记，脱离时返回 null。
## [br]
## @api private
func _get_scene_attachment(receiver: Node, child: Node) -> RefCounted:
	var parent: Node = child.get_parent()
	if parent is GFCapabilityContainer and parent.get_parent() == receiver:
		var container: GFCapabilityContainer = parent
		return container.get_child_attachment_for_framework(child)
	return null


## 登记换代或移除后，释放旧一代暂存的注销请求及服务引用。
## [br]
## @api private
func _clear_pending_scene_return(receiver: Object, capability_type: Script) -> void:
	if not receiver.has_meta(_META_PENDING_SCENE_RETURNS):
		return
	var pending: Dictionary = GFVariantData.as_dictionary(receiver.get_meta(_META_PENDING_SCENE_RETURNS))
	var _erased: bool = pending.erase(capability_type)
	if pending.is_empty():
		receiver.remove_meta(_META_PENDING_SCENE_RETURNS)


## 依赖者退出或登记回调返回后，由原服务完成已交回凭证的注销。
## [br]
## @api private
func _settle_pending_scene_returns(receiver: Object, capability_types: Array[Script]) -> void:
	if not is_instance_valid(receiver) or not receiver is Node:
		return
	var node: Node = receiver
	for capability_type: Script in capability_types:
		if not is_instance_valid(node) or not node.has_meta(_META_PENDING_SCENE_RETURNS):
			return
		var pending: Dictionary = GFVariantData.as_dictionary(node.get_meta(_META_PENDING_SCENE_RETURNS))
		var issuer: Variant = pending.get(capability_type)
		if issuer is GFCapabilityUtility:
			var service: GFCapabilityUtility = issuer
			var ticket: _Registration = service._get_owned_registration_token(node, capability_type)
			if ticket != null:
				service.unregister_scene_child(
					node,
					ticket._scene_key,
					ticket
				)
			else:
				service._clear_pending_scene_return(node, capability_type)
				var _remaining: Object = service._get_capability_instance(node, capability_type)


## 判断移除回调执行后，本次操作是否仍可清理实例。
## [br]
## @api private
func _owns_pending_instance_cleanup(capability: Object, token: WeakRef) -> bool:
	return (
		is_instance_valid(capability)
		and capability.has_meta(_META_PENDING_INSTANCE_CLEANUP)
		and capability.get_meta(_META_PENDING_INSTANCE_CLEANUP) == token
	)


## 按依赖叶端顺序移除本 Utility 登记的能力并清理空元数据。
## [br]
## @api private
func _dispose_receiver_capabilities(receiver: Object) -> void:
	if not is_instance_valid(receiver):
		return

	var capability_types: Array[Script] = []
	var receiver_id: int = receiver.get_instance_id()
	var registrations: Dictionary = _registered_capability_instances.get(receiver_id, {})
	for registered_type: Script in registrations.keys():
		if _owns_capability_registration(receiver, registered_type):
			capability_types.append(registered_type)
		else:
			var _registration_erased: bool = registrations.erase(registered_type)
	if registrations.is_empty():
		var _registrations_erased: bool = _registered_capability_instances.erase(receiver_id)
	while not capability_types.is_empty():
		var removed_any: bool = false
		for capability_type: Script in capability_types.duplicate():
			var registration: _Registration = _get_owned_registration_token(receiver, capability_type)
			if registration == null:
				capability_types.erase(capability_type)
				removed_any = true
				continue
			if not _get_dependency_owner_types(receiver, capability_type).is_empty():
				continue
			var removed: bool = _remove_capability(
				receiver,
				capability_type,
				_RemovalMode.FREE_OWNED,
				registration
			)
			if not is_instance_valid(receiver):
				_remove_receiver_index(receiver_id)
				return
			if removed or not _owns_capability_registration(receiver, capability_type):
				capability_types.erase(capability_type)
				removed_any = true
		if removed_any:
			continue
		push_error("[GFCapabilityUtility][capability_utility.cyclic_disposal_dependencies] dispose cannot remove registrations still required by a dependency or active transition; retained registrations can be retried.")
		break

	_clear_empty_capability_metadata(receiver)


## 检查依赖与事务状态后摘除能力记录、通知钩子，并按策略清理实例和自动依赖。
## [br]
## @api private
func _remove_capability(
	receiver: Object,
	capability_type: Script,
	mode: _RemovalMode,
	expected_registration: RefCounted = null
) -> bool:
	if _get_registration_state(receiver, capability_type) != 0:
		return false
	var record: Dictionary = _find_capability_record(
		receiver,
		capability_type,
		expected_registration == null
	)
	if record.is_empty():
		return false

	var registered_type: Script = _get_script_value(GFVariantData.get_option_value(record, "type"))
	var capability: Object = _get_object_value(GFVariantData.get_option_value(record, "instance"))
	var registration: _Registration = _get_shared_registration_token(receiver, registered_type)
	if expected_registration != null and expected_registration != registration:
		return false
	var dependency_owners: Array[Script] = _get_dependency_owner_types(receiver, registered_type)
	if not dependency_owners.is_empty():
		push_error("[GFCapabilityUtility][capability_utility.capability_still_required] remove_capability failed: capability %s is still required by another capability." % _get_script_key(registered_type))
		return false
	var transition_key: String = _begin_registration_transition(
		receiver,
		registered_type,
		_REGISTRATION_STATE_REMOVING,
		"remove_capability"
	)
	if transition_key.is_empty():
		return false

	var dependency_types: Array[Script] = _get_dependency_types(receiver, registered_type)
	var owns_instance: bool = _owns_capability_instance(receiver, registered_type)
	var should_ignore_scene_capability: bool = (
		mode != _RemovalMode.RETURN_SCENE_TICKET
		and _should_ignore_removed_scene_capability(
			receiver,
			capability,
			owns_instance
		)
	)
	var dependency_removal_policy: int = _get_dependency_removal_policy(capability)
	if not is_instance_valid(receiver) or not is_instance_valid(capability):
		_end_registration_transition(transition_key)
		push_error("[GFCapabilityUtility][capability_utility.removal_callback_released_instance] remove_capability failed: the dependency removal policy callback freed receiver or capability.")
		return false

	if registration != _get_shared_registration_token(receiver, registered_type):
		_end_registration_transition(transition_key)
		return false
	var cleanup_token: WeakRef = weakref(capability)
	capability.set_meta(_META_PENDING_INSTANCE_CLEANUP, cleanup_token)
	_remove_capability_record(receiver, registered_type)
	if should_ignore_scene_capability:
		_mark_scene_capability_ignored(
			receiver,
			registered_type,
			true
		)
	_remove_dependency_links(receiver, registered_type)
	_call_removed_hook(receiver, capability)
	if _owns_pending_instance_cleanup(capability, cleanup_token):
		_set_capability_receiver(capability, null)
	if is_instance_valid(receiver) and is_instance_valid(capability):
		capability_removed.emit(
			receiver,
			registered_type,
			capability
		)
	if _owns_pending_instance_cleanup(capability, cleanup_token):
		capability.remove_meta(_META_PENDING_INSTANCE_CLEANUP)
		if mode == _RemovalMode.FREE_OWNED and owns_instance:
			_free_registered_capability(capability)
	if is_instance_valid(receiver) and receiver.has_meta(_META_PENDING_SCENE_RETURNS):
		_settle_pending_scene_returns(receiver, dependency_types)
	if (is_instance_valid(receiver) and dependency_removal_policy == DependencyRemovalPolicy.REMOVE_AUTO_DEPENDENCIES):
		_remove_unused_auto_dependencies(receiver, dependency_types)
	_end_registration_transition(transition_key)
	return true


## 应用单个配方条目并把结果加入成功或失败报告。
## [br]
## @api private
func _apply_recipe_entry(
	receiver: Object,
	entry: GFCapabilityRecipeEntry,
	index: int,
	result: Dictionary,
	added_types: Array[Script],
	reused_states: Dictionary
) -> void:
	if entry == null:
		_append_recipe_failure(
			result,
			index,
			"null_entry",
			"Recipe entry is null."
		)
		return
	if not entry.is_valid_entry():
		_append_recipe_failure(
			result,
			index,
			"invalid_entry",
			"Recipe entry requires capability_type or scene."
		)
		return

	var before_types: Array[Script] = _read_capability_type_list(receiver).duplicate()
	var capability_type: Script = entry.capability_type
	var capability: Object = null
	_capture_recipe_reused_state(
		receiver,
		_resolve_recipe_entry_type(receiver, entry),
		reused_states
	)
	if entry.scene != null:
		if not (receiver is Node):
			_append_recipe_failure(
				result,
				index,
				"scene_requires_node",
				"Scene capability requires a Node receiver."
			)
			return
		var receiver_node: Node = receiver
		capability = add_scene_capability(
			receiver_node,
			entry.scene,
			capability_type
		)
	else:
		capability = add_capability(receiver, capability_type)

	if capability == null:
		_append_recipe_failure(
			result,
			index,
			"add_failed",
			"Capability could not be added."
		)
		return

	if capability_type == null:
		capability_type = _get_script_value(capability.get_script())
	var record: Dictionary = _find_capability_record(
		receiver,
		capability_type,
		false
	)
	var registered_type: Script = _get_script_value(
		GFVariantData.get_option_value(
			record,
			"type",
			capability_type
		)
	)
	if registered_type == null:
		registered_type = capability_type
	var had_capability: bool = registered_type != null and before_types.has(registered_type)
	if registered_type != null:
		set_capability_active(
			receiver,
			registered_type,
			entry.active
		)

	var created_types: Array[Script] = _get_created_capability_types(
		before_types,
		_read_capability_type_list(receiver)
	)
	for created_type: Script in created_types:
		if created_type != null and not added_types.has(created_type):
			added_types.append(created_type)
	if (
		registered_type == null
		or not has_capability(receiver, registered_type)
		or is_capability_active(receiver, registered_type) != entry.active
	):
		_append_recipe_failure(
			result,
			index,
			"active_state_failed",
			"Capability active state could not be applied."
		)
		return

	var entry_report: Dictionary = {
		"index": index,
		"type": _get_script_key(registered_type),
		"active": entry.active,
		"metadata": _duplicate_report_dictionary(entry.metadata),
	}
	if had_capability:
		_append_report_array_item(
			result,
			"reused",
			entry_report
		)
	else:
		_append_report_array_item(
			result,
			"added",
			entry_report
		)


## 在复用入口提升所有权前，按实际注册类型保存同一实例的 active 与 top-level 状态。
## 多个条目命中同一能力时只保留第一次快照；不快照或撤销项目 hook 的外部副作用。
## [br]
## @api private
func _capture_recipe_reused_state(
	receiver: Object,
	capability_type: Script,
	reused_states: Dictionary
) -> void:
	if not is_instance_valid(receiver) or capability_type == null:
		return
	var records: Array[Dictionary] = _get_matching_capability_records(receiver, capability_type)
	if records.size() != 1:
		return
	var record: Dictionary = records[0]
	var registered_type: Script = _get_script_value(record.get("type"))
	var capability: Object = _get_live_object_value(record.get("instance"))
	if (
		registered_type == null
		or capability == null
		or reused_states.has(registered_type)
	):
		return
	reused_states[registered_type] = {
		"instance_id": capability.get_instance_id(),
		"active": _read_capability_active(capability),
		"top_level": _is_capability_top_level(receiver, registered_type),
	}


## 移除本轮新增能力，恢复仍为同一实例的复用能力状态及所有权，并撤销新加分组。
## [br]
## @api private
func _rollback_recipe_apply(
	receiver: Object,
	added_types: Array[Script],
	newly_added_groups: Array[StringName],
	reused_states: Dictionary
) -> void:
	for index: int in range(
		added_types.size() - 1,
		-1,
		-1
	):
		var capability_type: Script = added_types[index]
		if capability_type != null and has_capability(receiver, capability_type):
			remove_capability(receiver, capability_type)
	for capability_type_variant: Variant in reused_states.keys():
		var capability_type: Script = _get_script_value(capability_type_variant)
		if not is_instance_valid(receiver) or capability_type == null:
			continue
		var previous_state: Dictionary = GFVariantData.as_dictionary(reused_states[capability_type_variant])
		var capability: Object = _get_capability_instance(receiver, capability_type)
		if (capability == null or capability.get_instance_id() != GFVariantData.get_option_int(previous_state, "instance_id")):
			continue
		var top_level_types: Dictionary = _get_top_level_type_map(receiver)
		top_level_types[capability_type] = GFVariantData.get_option_bool(previous_state, "top_level")
		set_capability_active(
			receiver,
			capability_type,
			GFVariantData.get_option_bool(previous_state, "active")
		)
	for group_name: StringName in newly_added_groups:
		remove_receiver_from_group(receiver, group_name)


## 向配方报告的失败列表追加带索引的失败条目。
## [br]
## @api private
func _append_recipe_failure(
	result: Dictionary,
	index: int,
	kind: String,
	message: String
) -> void:
	_append_report_array_item(
		result,
		"failed",
		{
			"index": index,
			"kind": kind,
			"message": message,
		}
	)


## 深复制报告字典中的 Variant 数据。
## [br]
## @api private
func _duplicate_report_dictionary(data: Dictionary) -> Dictionary:
	return GFVariantData.as_dictionary(
		GFVariantData.duplicate_graph(
			data,
			true,
			false
		)
	)


## 使用公开报告配置将报告编码为可安全输出的字典。
## [br]
## @api private
func _encode_report(report: Dictionary) -> Dictionary:
	return GFReportValueCodec.to_report_dictionary(
		report,
		GFReportValueCodec.make_redaction_options(
			GFReportValueCodec.REDACTION_PROFILE_PRIVACY,
			{ "path_redaction": "none", "include_resource_path": true, }
		)
	)


## 优先取配方显式类型，否则读取场景根节点脚本类型。
## [br]
## @api private
func _resolve_recipe_entry_type(receiver: Object, entry: GFCapabilityRecipeEntry) -> Script:
	if entry == null:
		return null
	if entry.capability_type != null:
		return entry.capability_type
	if not is_instance_valid(receiver):
		return null
	if entry.scene == null:
		return null
	return _get_packed_scene_root_script(entry.scene)


## 从 PackedScene 根节点属性中读取脚本资源。
## [br]
## @api private
func _get_packed_scene_root_script(scene: PackedScene) -> Script:
	if scene == null:
		return null

	var state: SceneState = scene.get_state()
	if state == null:
		return null

	for node_index: int in range(state.get_node_count()):
		if not state.get_node_path(node_index, true).is_empty():
			continue

		for property_index: int in range(state.get_node_property_count(node_index)):
			if state.get_node_property_name(node_index, property_index) == &"script":
				return _get_script_value(state.get_node_property_value(node_index, property_index))
	return null


## 创建、复用并注册指定类型的能力实例。
## [br]
## @api private
func _add_capability(
	receiver: Object,
	capability_type: Script,
	is_top_level: bool
) -> Object:
	if not _validate_receiver_and_type(
		receiver,
		capability_type,
		"add_capability"
	):
		return null

	var existing: Object = get_capability(receiver, capability_type)
	if existing != null:
		if is_top_level:
			var existing_record: Dictionary = _find_capability_record(
				receiver,
				capability_type,
				false
			)
			var registered_existing_type: Script = _get_script_value(
				GFVariantData.get_option_value(
					existing_record,
					"type",
					capability_type
				)
			)
			_mark_capability_top_level(
				receiver,
				registered_existing_type if registered_existing_type != null else capability_type,
				true
			)
		return existing

	var capability: Object = _create_capability(capability_type)
	if capability == null:
		return null
	if not _can_attach_capability_instance(receiver, capability):
		_free_unregistered_capability(capability)
		return null

	var registered: Object = _add_capability_instance(
		receiver,
		capability,
		capability_type,
		is_top_level,
		true,
		"add_capability"
	)
	if registered != capability:
		_free_unregistered_capability(capability)
	return registered


## 校验实例及依赖后注册能力，并执行注入、挂接和生命周期通知。
## [br]
## @api private
func _add_capability_instance(
	receiver: Object,
	capability: Object,
	as_type: Script = null,
	is_top_level: bool = true,
	owns_instance: bool = false,
	context: String = "add_capability_instance"
) -> Object:
	if not is_instance_valid(receiver):
		push_error("[GFCapabilityUtility][capability_utility.invalid_receiver] %s failed: receiver is invalid." % context)
		return null
	if not is_instance_valid(capability):
		push_error("[GFCapabilityUtility][capability_utility.invalid_capability] %s failed: capability is invalid." % context)
		return null

	var capability_type: Script = as_type
	if capability_type == null:
		capability_type = _get_script_value(capability.get_script())
	if capability_type == null:
		push_error("[GFCapabilityUtility][capability_utility.missing_capability_script_type] %s failed: the capability instance has no script type." % context)
		return null
	if not _validate_capability_instance_type(
		capability,
		capability_type,
		context
	):
		return null

	if not _can_attach_capability_instance(receiver, capability):
		return null

	var existing_record: Dictionary = _find_capability_record(
		receiver,
		capability_type,
		false
	)
	if not is_instance_valid(receiver) or not is_instance_valid(capability):
		return null
	var existing: Object = _get_object_value(GFVariantData.get_option_value(existing_record, "instance"))
	if existing != null:
		var registered_existing_type: Script = _get_script_value(
			GFVariantData.get_option_value(
				existing_record,
				"type",
				capability_type
			)
		)
		var existing_type: Script = registered_existing_type if registered_existing_type != null else capability_type
		if existing == capability:
			_mark_capability_top_level(
				receiver,
				existing_type,
				is_top_level
			)
			if owns_instance:
				_mark_capability_owned(
					receiver,
					existing_type,
					true
				)
			return capability
		push_warning("[GFCapabilityUtility][capability_utility.duplicate_capability] %s: the target already has this capability; the new instance was ignored." % context)
		_mark_capability_top_level(
			receiver,
			existing_type,
			is_top_level
		)
		return existing
	for registered_type: Script in _read_capability_type_list(receiver):
		if _get_capability_instance(receiver, registered_type) == capability:
			push_error("[GFCapabilityUtility][capability_utility.instance_already_registered] %s failed: the same instance is already registered under another type." % context)
			return null
		if not is_instance_valid(receiver) or not is_instance_valid(capability):
			return null
	if capability is Node:
		var capability_node: Node = capability
		if (
			_collect_capability_node_tree(
				capability_node,
				true,
				true,
				"register capability"
			).is_empty()
		):
			return null

	var creation_key: String = _get_creation_key(receiver, capability_type)
	if _creation_stack.has(creation_key):
		push_error("[GFCapabilityUtility][capability_utility.cyclic_dependency] Detected a capability dependency cycle: %s." % _describe_creation_stack(creation_key))
		return null
	var transition_key: String = _begin_registration_transition(
		receiver,
		capability_type,
		_REGISTRATION_STATE_ADDING,
		context
	)
	if transition_key.is_empty():
		return null

	_creation_stack.append(creation_key)
	var dependency_result: Dictionary = _ensure_required_capabilities(receiver, capability)
	if not GFVariantData.get_option_bool(
		dependency_result,
		"ok",
		false
	):
		if is_instance_valid(receiver):
			_rollback_created_dependencies(
				receiver,
				GFVariantData.get_option_array(dependency_result, "created_types")
			)
		_creation_stack.pop_back()
		_end_registration_transition(transition_key)
		return null
	if not is_instance_valid(receiver) or not is_instance_valid(capability):
		_creation_stack.pop_back()
		_end_registration_transition(transition_key)
		push_error("[GFCapabilityUtility][capability_utility.dependency_callback_released_instance] %s failed: the dependency resolution callback freed receiver or capability." % context)
		return null

	var dependency_types: Array[Script] = _get_script_array_value(
		GFVariantData.get_option_value(
			dependency_result,
			"types",
			[]
		)
	)
	_commit_capability_registration(
		receiver,
		capability_type,
		capability,
		is_top_level,
		owns_instance,
		dependency_types
	)
	if is_instance_valid(receiver) and is_instance_valid(capability):
		_call_added_hook(receiver, capability)
	if is_instance_valid(receiver) and is_instance_valid(capability):
		capability_added.emit(
			receiver,
			capability_type,
			capability
		)
	else:
		push_error("[GFCapabilityUtility][capability_utility.added_hook_released_instance] %s failed: the added hook freed receiver or capability." % context)
	_creation_stack.pop_back()
	_end_registration_transition(transition_key)
	if is_instance_valid(receiver) and receiver.has_meta(_META_PENDING_SCENE_RETURNS):
		_settle_pending_scene_returns(
			receiver,
			[capability_type]
		)
	if not is_instance_valid(receiver) or not is_instance_valid(capability):
		return null
	return capability


## 检查 receiver 是否有效且能力脚本类型非空。
## [br]
## @api private
func _validate_receiver_and_type(
	receiver: Object,
	capability_type: Script,
	context: String
) -> bool:
	if not is_instance_valid(receiver):
		push_error("[GFCapabilityUtility][capability_utility.invalid_receiver] %s failed: receiver is invalid." % context)
		return false
	if capability_type == null:
		push_error("[GFCapabilityUtility][capability_utility.missing_capability_type] %s failed: capability_type is null." % context)
		return false
	return true


## 实例化可创建的能力脚本类型。
## [br]
## @api private
func _create_capability(capability_type: Script) -> Object:
	if not capability_type.can_instantiate():
		push_error("[GFCapabilityUtility][capability_utility.capability_not_instantiable] Capability type cannot be instantiated: %s." % _get_script_key(capability_type))
		return null

	return _get_object_value(capability_type.call("new"))


## 为能力解析并补齐必需类型，返回已解析及本轮创建的类型列表。
## [br]
## @api private
func _ensure_required_capabilities(receiver: Object, capability: Object) -> Dictionary:
	var required_types: Array[Script] = _get_required_capabilities(capability)
	var resolved_types: Array[Script] = []
	var created_types: Array[Script] = []
	for required_type: Script in required_types:
		if required_type == null:
			continue
		_sync_scene_capability_containers(receiver, required_type)
		var matching_records: Array[Dictionary] = _get_matching_capability_records(receiver, required_type)
		if matching_records.size() == 1:
			var resolved_type: Script = _get_script_value(
				GFVariantData.get_option_value(
					matching_records[0],
					"type"
				)
			)
			if resolved_type != null:
				resolved_types.append(resolved_type)
			continue
		if matching_records.size() > 1:
			push_error("[GFCapabilityUtility][capability_utility.ambiguous_dependency] Multiple implementations match capability dependency %s; use a more specific dependency type." % _get_script_key(required_type))
			return {
				"ok": false,
				"types": resolved_types,
				"created_types": created_types,
			}

		var before_types: Array[Script] = _read_capability_type_list(receiver).duplicate()
		var required_capability: Object = add_required_capability(receiver, required_type)
		if required_capability == null:
			return {
				"ok": false,
				"types": resolved_types,
				"created_types": created_types,
			}
		_append_unique_scripts(
			created_types,
			_get_created_capability_types(
				before_types,
				_read_capability_type_list(receiver)
			)
		)
		var required_record: Dictionary = _find_capability_record(receiver, required_type)
		var registered_required_type: Script = _get_script_value(
			GFVariantData.get_option_value(
				required_record,
				"type",
				required_type
			)
		)
		resolved_types.append(registered_required_type if registered_required_type != null else required_type)
	return {
		"ok": true,
		"types": resolved_types,
		"created_types": created_types,
	}


## 调用可选依赖钩子并收集其返回的 Script 项。
## [br]
## @api private
func _get_required_capabilities(capability: Object) -> Array[Script]:
	if capability == null or not capability.has_method(HOOK_GET_REQUIRED_CAPABILITIES):
		return _empty_script_array()

	var raw_value: Variant = capability.call(HOOK_GET_REQUIRED_CAPABILITIES)
	var result: Array[Script] = []
	if raw_value is Array:
		var required_items: Array = GFVariantData.as_array(raw_value)
		for item: Variant in required_items:
			if item is Script:
				_append_script_item(
					result,
					_get_script_value(item)
				)
			elif item != null:
				push_warning("[GFCapabilityUtility][capability_utility.invalid_required_capability] get_required_capabilities() contains a non-Script entry; the entry was skipped.")
	return result


## 确认能力实例未绑定到其他 receiver。
## [br]
## @api private
func _can_attach_capability_instance(receiver: Object, capability: Object) -> bool:
	if capability == null or not ("receiver" in capability):
		return true

	var existing_receiver: Object = _get_live_object_value(
		GFObjectPropertyTools.read_property(
			capability,
			NodePath("receiver")
		)
	)
	if existing_receiver == null or existing_receiver == receiver:
		return true

	push_error("[GFCapabilityUtility][capability_utility.instance_already_attached] The same capability instance cannot be attached to multiple receivers.")
	return false


## 确认实例脚本存在并继承声明的能力类型。
## [br]
## @api private
func _validate_capability_instance_type(
	capability: Object,
	capability_type: Script,
	context: String
) -> bool:
	var instance_script: Script = _get_script_value(capability.get_script())
	if instance_script == null:
		push_error(
			"[GFCapabilityUtility][capability_utility.missing_registration_script] %s failed: the capability instance has no script and cannot be registered as %s."
			% [context, _get_script_key(capability_type)]
		)
		return false
	if not _script_extends_or_equals(instance_script, capability_type):
		push_error(
			"[GFCapabilityUtility][capability_utility.incompatible_registration_script] %s failed: capability instance script %s does not inherit the declared type %s."
			% [
				context,
				_get_script_key(instance_script),
				_get_script_key(capability_type),
			]
		)
		return false
	return true


## 写入注册元数据和索引，记录依赖并注入、挂接实例。
## [br]
## @api private
func _commit_capability_registration(
	receiver: Object,
	capability_type: Script,
	capability: Object,
	is_top_level: bool,
	owns_instance: bool,
	dependency_types: Array[Script]
) -> void:
	if capability.has_meta(_META_PENDING_INSTANCE_CLEANUP):
		capability.remove_meta(_META_PENDING_INSTANCE_CLEANUP)
	var types: Array[Script] = _get_capability_type_list(receiver)
	types.append(capability_type)
	_mark_capability_top_level(
		receiver,
		capability_type,
		is_top_level
	)
	_mark_capability_owned(
		receiver,
		capability_type,
		owns_instance
	)
	_mark_scene_capability_ignored(
		receiver,
		capability_type,
		false
	)
	_set_capability_instance(
		receiver,
		capability_type,
		capability
	)
	_track_capability_index(receiver, capability_type)
	var _registration: _Registration = _issue_registration(
		receiver,
		capability_type,
		capability
	)
	for dependency_type: Script in dependency_types:
		_record_dependency(
			receiver,
			capability_type,
			dependency_type
		)
	_set_capability_receiver(capability, receiver)
	_inject_if_needed(capability)
	_attach_node_capability(receiver, capability)
	var _active_state_applied: bool = _apply_capability_active_state(
		receiver,
		capability,
		_read_capability_active(capability),
		false
	)


## 读取或创建 receiver 上持久保存的类型化能力列表。
## [br]
## @api private
func _get_capability_type_list(receiver: Object) -> Array[Script]:
	if not receiver.has_meta(_META_CAPABILITY_TYPES):
		receiver.set_meta(
			_META_CAPABILITY_TYPES,
			_empty_script_array()
		)

	var types: Array[Script] = _get_script_array_value(receiver.get_meta(_META_CAPABILITY_TYPES))
	receiver.set_meta(_META_CAPABILITY_TYPES, types)
	return types


## 非写入地读取 receiver 的已注册能力类型列表。
## [br]
## @api private
func _read_capability_type_list(receiver: Object) -> Array[Script]:
	if not is_instance_valid(receiver) or not receiver.has_meta(_META_CAPABILITY_TYPES):
		return _empty_script_array()
	return _get_script_array_value(receiver.get_meta(_META_CAPABILITY_TYPES))


## 从 receiver 的能力类型元数据列表移除指定类型。
## [br]
## @api private
func _remove_capability_type_from_meta(receiver: Object, capability_type: Script) -> void:
	if not receiver.has_meta(_META_CAPABILITY_TYPES):
		return
	var types: Array = GFVariantData.as_array(receiver.get_meta(_META_CAPABILITY_TYPES))
	types.erase(capability_type)


## 记录或移除能力类型的顶层注册标记。
## [br]
## @api private
func _mark_capability_top_level(
	receiver: Object,
	capability_type: Script,
	is_top_level: bool,
	remove_entry: bool = false
) -> void:
	if not is_instance_valid(receiver) or capability_type == null:
		return

	var top_level_types: Dictionary = _get_top_level_type_map(receiver)
	if remove_entry:
		_erase_dictionary_key(top_level_types, capability_type)
		return
	if is_top_level or not top_level_types.has(capability_type):
		top_level_types[capability_type] = is_top_level


## 查询能力类型的顶层注册标记，缺省按顶层处理。
## [br]
## @api private
func _is_capability_top_level(receiver: Object, capability_type: Script) -> bool:
	if not is_instance_valid(receiver) or capability_type == null:
		return false

	var top_level_types: Dictionary = _get_top_level_type_map(receiver)
	return GFVariantData.get_option_bool(
		top_level_types,
		capability_type,
		true
	)


## 读取或创建 receiver 的顶层能力类型映射。
## [br]
## @api private
func _get_top_level_type_map(receiver: Object) -> Dictionary:
	if not receiver.has_meta(_META_CAPABILITY_TOP_LEVEL_TYPES):
		receiver.set_meta(_META_CAPABILITY_TOP_LEVEL_TYPES, {})
	return GFVariantData.as_dictionary(receiver.get_meta(_META_CAPABILITY_TOP_LEVEL_TYPES))


## 记录或移除 Utility 对能力实例的所有权标记。
## [br]
## @api private
func _mark_capability_owned(
	receiver: Object,
	capability_type: Script,
	owns_instance: bool,
	remove_entry: bool = false
) -> void:
	if not is_instance_valid(receiver) or capability_type == null:
		return

	var owned_types: Dictionary = _get_owned_type_map(receiver)
	if remove_entry:
		_erase_dictionary_key(owned_types, capability_type)
		return
	if owns_instance or not owned_types.has(capability_type):
		owned_types[capability_type] = owns_instance


## 查询 Utility 是否拥有指定能力实例。
## [br]
## @api private
func _owns_capability_instance(receiver: Object, capability_type: Script) -> bool:
	if not is_instance_valid(receiver) or capability_type == null:
		return false

	var owned_types: Dictionary = _get_owned_type_map(receiver)
	return GFVariantData.get_option_bool(
		owned_types,
		capability_type,
		false
	)


## 判断移除的非拥有节点是否仍属于 receiver 的现有场景容器。
## [br]
## @api private
func _should_ignore_removed_scene_capability(
	receiver: Object,
	capability: Object,
	owns_instance: bool
) -> bool:
	if owns_instance:
		return false
	if not (receiver is Node) or not (capability is Node):
		return false

	var receiver_node: Node = receiver
	var capability_node: Node = capability
	return _is_existing_receiver_container(
		receiver_node,
		capability_node.get_parent()
	)


## 读取或创建 receiver 的能力实例所有权映射。
## [br]
## @api private
func _get_owned_type_map(receiver: Object) -> Dictionary:
	if not receiver.has_meta(_META_CAPABILITY_OWNED_TYPES):
		receiver.set_meta(_META_CAPABILITY_OWNED_TYPES, {})
	return GFVariantData.as_dictionary(receiver.get_meta(_META_CAPABILITY_OWNED_TYPES))


## 设置或清除被忽略的场景能力类型标记。
## [br]
## @api private
func _mark_scene_capability_ignored(
	receiver: Object,
	capability_type: Script,
	ignored: bool
) -> void:
	if not is_instance_valid(receiver) or capability_type == null:
		return

	var ignored_types: Dictionary = _get_ignored_scene_type_map(receiver)
	if ignored:
		ignored_types[capability_type] = true
	else:
		_erase_dictionary_key(ignored_types, capability_type)


## 查询指定场景能力类型是否被标记为忽略。
## [br]
## @api private
func _is_scene_capability_ignored(receiver: Object, capability_type: Script) -> bool:
	if not is_instance_valid(receiver) or capability_type == null:
		return false
	if not receiver.has_meta(_META_CAPABILITY_IGNORED_SCENE_TYPES):
		return false

	var ignored_types: Dictionary = GFVariantData.as_dictionary(receiver.get_meta(_META_CAPABILITY_IGNORED_SCENE_TYPES))
	return GFVariantData.get_option_bool(
		ignored_types,
		capability_type,
		false
	)


## 读取或创建 receiver 的忽略场景能力类型映射。
## [br]
## @api private
func _get_ignored_scene_type_map(receiver: Object) -> Dictionary:
	if not receiver.has_meta(_META_CAPABILITY_IGNORED_SCENE_TYPES):
		receiver.set_meta(_META_CAPABILITY_IGNORED_SCENE_TYPES, {})
	return GFVariantData.as_dictionary(receiver.get_meta(_META_CAPABILITY_IGNORED_SCENE_TYPES))


## 移除 receiver 上已变为空的能力相关元数据。
## [br]
## @api private
func _clear_empty_capability_metadata(receiver: Object) -> void:
	if not is_instance_valid(receiver):
		return

	if (receiver.has_meta(_META_CAPABILITY_TYPES) and GFVariantData.as_array(receiver.get_meta(_META_CAPABILITY_TYPES)).is_empty()):
		receiver.remove_meta(_META_CAPABILITY_TYPES)
	if (receiver.has_meta(_META_CAPABILITY_TOP_LEVEL_TYPES) and GFVariantData.as_dictionary(receiver.get_meta(_META_CAPABILITY_TOP_LEVEL_TYPES)).is_empty()):
		receiver.remove_meta(_META_CAPABILITY_TOP_LEVEL_TYPES)
	if (receiver.has_meta(_META_CAPABILITY_OWNED_TYPES) and GFVariantData.as_dictionary(receiver.get_meta(_META_CAPABILITY_OWNED_TYPES)).is_empty()):
		receiver.remove_meta(_META_CAPABILITY_OWNED_TYPES)
	if (receiver.has_meta(_META_CAPABILITY_IGNORED_SCENE_TYPES) and GFVariantData.as_dictionary(receiver.get_meta(_META_CAPABILITY_IGNORED_SCENE_TYPES)).is_empty()):
		receiver.remove_meta(_META_CAPABILITY_IGNORED_SCENE_TYPES)
	if (receiver.has_meta(_META_CAPABILITY_DEPENDENCIES) and GFVariantData.as_dictionary(receiver.get_meta(_META_CAPABILITY_DEPENDENCIES)).is_empty()):
		receiver.remove_meta(_META_CAPABILITY_DEPENDENCIES)
	if (receiver.has_meta(_META_CAPABILITY_DEPENDENCY_OF) and GFVariantData.as_dictionary(receiver.get_meta(_META_CAPABILITY_DEPENDENCY_OF)).is_empty()):
		receiver.remove_meta(_META_CAPABILITY_DEPENDENCY_OF)


## 同时更新能力依赖关系和反向所属关系映射。
## [br]
## @api private
func _record_dependency(
	receiver: Object,
	owner_type: Script,
	dependency_type: Script
) -> void:
	if (
		not is_instance_valid(receiver)
		or owner_type == null
		or dependency_type == null
	):
		return
	if owner_type == dependency_type:
		return

	var dependencies: Dictionary = _get_dependency_map(receiver)
	if not dependencies.has(owner_type):
		dependencies[owner_type] = {}
	var owner_dependencies: Dictionary = GFVariantData.as_dictionary(dependencies[owner_type])
	owner_dependencies[dependency_type] = true

	var dependency_of: Dictionary = _get_dependency_of_map(receiver)
	if not dependency_of.has(dependency_type):
		dependency_of[dependency_type] = {}
	var dependency_owners: Dictionary = GFVariantData.as_dictionary(dependency_of[dependency_type])
	dependency_owners[owner_type] = true


## 获取指定所属能力记录的依赖类型列表。
## [br]
## @api private
func _get_dependency_types(receiver: Object, owner_type: Script) -> Array[Script]:
	if not is_instance_valid(receiver) or owner_type == null:
		return _empty_script_array()

	var dependencies: Dictionary = _get_dependency_map(receiver)
	var owner_dependencies: Dictionary = _get_dictionary_ref(dependencies, owner_type)
	var result: Array[Script] = []
	for dependency_type: Script in owner_dependencies:
		result.append(dependency_type)
	return result


## 获取依赖指定类型的所属能力类型列表。
## [br]
## @api private
func _get_dependency_owner_types(receiver: Object, dependency_type: Script) -> Array[Script]:
	if not is_instance_valid(receiver) or dependency_type == null:
		return _empty_script_array()

	var dependency_of: Dictionary = _get_dependency_of_map(receiver)
	var dependency_owners: Dictionary = _get_dictionary_ref(dependency_of, dependency_type)
	var result: Array[Script] = []
	for owner_type: Script in dependency_owners:
		result.append(owner_type)
	return result


## 从双向依赖映射中移除类型作为依赖方和所属方的关联。
## [br]
## @api private
func _remove_dependency_links(receiver: Object, removed_type: Script) -> void:
	if not is_instance_valid(receiver) or removed_type == null:
		return

	var dependencies: Dictionary = _get_dependency_map(receiver)
	var dependency_of: Dictionary = _get_dependency_of_map(receiver)
	var removed_dependencies: Dictionary = _get_dictionary_ref(dependencies, removed_type)
	for dependency_type: Script in removed_dependencies:
		var dependency_owners: Dictionary = _get_dictionary_ref(dependency_of, dependency_type)
		_erase_dictionary_key(dependency_owners, removed_type)
		if dependency_owners.is_empty():
			_erase_dictionary_key(dependency_of, dependency_type)
	_erase_dictionary_key(dependencies, removed_type)

	var owners: Dictionary = _get_dictionary_ref(dependency_of, removed_type)
	for owner_type: Script in owners:
		var owner_dependencies: Dictionary = _get_dictionary_ref(dependencies, owner_type)
		_erase_dictionary_key(owner_dependencies, removed_type)
		if owner_dependencies.is_empty():
			_erase_dictionary_key(dependencies, owner_type)
	_erase_dictionary_key(dependency_of, removed_type)


## 移除仍存在、非顶层且已无其他所属能力的自动依赖。
## [br]
## @api private
func _remove_unused_auto_dependencies(receiver: Object, dependency_types: Array[Script]) -> void:
	if not is_instance_valid(receiver):
		return

	for dependency_type: Script in dependency_types:
		if not _owns_capability_registration(receiver, dependency_type):
			continue
		if not has_capability(receiver, dependency_type):
			continue
		if _is_capability_top_level(receiver, dependency_type):
			continue
		if not _get_dependency_owner_types(receiver, dependency_type).is_empty():
			continue
		remove_capability(receiver, dependency_type)


## 逆序撤销本轮创建且不再被顶层或其他能力引用的依赖。
## [br]
## @api private
func _rollback_created_dependencies(receiver: Object, created_types: Array) -> void:
	if not is_instance_valid(receiver):
		return

	for index: int in range(
		created_types.size() - 1,
		-1,
		-1
	):
		var dependency_type: Script = _get_script_value(created_types[index])
		if dependency_type == null:
			continue
		if not has_capability(receiver, dependency_type):
			continue
		if _is_capability_top_level(receiver, dependency_type):
			continue
		if not _get_dependency_owner_types(receiver, dependency_type).is_empty():
			continue
		remove_capability(receiver, dependency_type)


## 返回添加前后类型列表的新增能力类型。
## [br]
## @api private
func _get_created_capability_types(before_types: Array, after_types: Array[Script]) -> Array[Script]:
	var result: Array[Script] = []
	for capability_type: Script in after_types:
		if not before_types.has(capability_type):
			result.append(capability_type)
	return result


## 将来源中非空且尚未收录的脚本类型追加到目标列表。
## [br]
## @api private
func _append_unique_scripts(target: Array[Script], source: Array[Script]) -> void:
	for script: Script in source:
		if script != null and not target.has(script):
			target.append(script)


## 读取或创建 receiver 的所属能力到依赖映射。
## [br]
## @api private
func _get_dependency_map(receiver: Object) -> Dictionary:
	if not receiver.has_meta(_META_CAPABILITY_DEPENDENCIES):
		receiver.set_meta(_META_CAPABILITY_DEPENDENCIES, {})
	return GFVariantData.as_dictionary(receiver.get_meta(_META_CAPABILITY_DEPENDENCIES))


## 读取或创建 receiver 的依赖类型到所属能力反向映射。
## [br]
## @api private
func _get_dependency_of_map(receiver: Object) -> Dictionary:
	if not receiver.has_meta(_META_CAPABILITY_DEPENDENCY_OF):
		receiver.set_meta(_META_CAPABILITY_DEPENDENCY_OF, {})
	return GFVariantData.as_dictionary(receiver.get_meta(_META_CAPABILITY_DEPENDENCY_OF))


## 查找唯一匹配记录，可先同步场景容器；多重匹配时返回空字典。
## [br]
## @api private
func _find_capability_record(
	receiver: Object,
	capability_type: Script,
	sync_scene_containers: bool = true
) -> Dictionary:
	if not _validate_receiver_and_type(
		receiver,
		capability_type,
		"get_capability"
	):
		return {}

	if sync_scene_containers:
		_sync_scene_capability_containers(receiver)
		if not is_instance_valid(receiver):
			return {}

	var matches: Array[Dictionary] = _get_matching_capability_records(receiver, capability_type)
	if matches.size() == 1:
		return matches[0]
	if matches.size() > 1:
		push_warning("[GFCapabilityUtility][capability_utility.ambiguous_capability] get_capability(%s) matched multiple capabilities; use a more specific type." % _get_script_key(capability_type))

	return {}


## 查询前清理待归还能力中已释放的依赖者，所有清理回调完成后再收集匹配或报告。
## [br]
## @api private
func _prepare_capability_query(receiver: Object) -> bool:
	if not is_instance_valid(receiver):
		return false
	if not receiver.has_meta(_META_PENDING_SCENE_RETURNS):
		return true
	var pending: Dictionary = GFVariantData.as_dictionary(receiver.get_meta(_META_PENDING_SCENE_RETURNS))
	for dependency_type: Script in pending.keys():
		for owner_type: Script in _get_dependency_owner_types(receiver, dependency_type):
			var _owner: Object = _get_capability_instance(receiver, owner_type)
			if not is_instance_valid(receiver):
				return false
	return true


## 收集精确类型或其子类对应的有效能力记录。
## [br]
## @api private
func _get_matching_capability_records(receiver: Object, capability_type: Script) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	if capability_type == null or not _prepare_capability_query(receiver):
		return result

	var exact_instance: Object = _get_capability_instance(receiver, capability_type)
	if exact_instance != null:
		result.append({ "type": capability_type, "instance": exact_instance, })
		return result
	if not is_instance_valid(receiver):
		return result

	for registered_type: Script in _read_capability_type_list(receiver):
		if registered_type == capability_type:
			continue
		if _script_extends_or_equals(registered_type, capability_type):
			var instance: Object = _get_capability_instance(receiver, registered_type)
			if not is_instance_valid(receiver):
				return []
			if instance != null:
				result.append({ "type": registered_type, "instance": instance, })
	return result


## 将能力实例写入 receiver 对应的元数据键。
## [br]
## @api private
func _set_capability_instance(
	receiver: Object,
	capability_type: Script,
	capability: Object
) -> void:
	receiver.set_meta(
		_get_capability_meta_name(capability_type),
		capability
	)


## 从元数据读取有效实例，失效时清除相关注册与依赖记录。
## [br]
## @api private
func _get_capability_instance(receiver: Object, capability_type: Script) -> Object:
	if receiver == null or capability_type == null:
		return null

	var meta_name: StringName = _get_capability_meta_name(capability_type)
	if not receiver.has_meta(meta_name):
		return null

	var capability: Object = _get_live_object_value(receiver.get_meta(meta_name))
	if capability != null:
		return capability

	var dependencies: Array[Script] = _get_dependency_types(receiver, capability_type)
	_remove_capability_record(receiver, capability_type)
	_remove_dependency_links(receiver, capability_type)
	_clear_empty_capability_metadata(receiver)
	if receiver.has_meta(_META_PENDING_SCENE_RETURNS):
		_settle_pending_scene_returns(receiver, dependencies)
	return null


## 清除类型列表、顶层与所有权标记、索引和实例元数据。
## [br]
## @api private
func _remove_capability_record(receiver: Object, capability_type: Script) -> void:
	_clear_pending_scene_return(receiver, capability_type)
	var receiver_id: int = receiver.get_instance_id()
	var tokens: Dictionary = GFVariantData.as_dictionary(receiver.get_meta(_META_CAPABILITY_REGISTRATION_TOKENS, {}))
	var _token_erased: bool = tokens.erase(capability_type)
	if tokens.is_empty() and receiver.has_meta(_META_CAPABILITY_REGISTRATION_TOKENS):
		receiver.remove_meta(_META_CAPABILITY_REGISTRATION_TOKENS)
	var registrations: Dictionary = _registered_capability_instances.get(receiver_id, {})
	var _registration_erased: bool = registrations.erase(capability_type)
	if registrations.is_empty():
		var _registrations_erased: bool = _registered_capability_instances.erase(receiver_id)
	_remove_capability_type_from_meta(receiver, capability_type)
	_mark_capability_top_level(
		receiver,
		capability_type,
		false,
		true
	)
	_mark_capability_owned(
		receiver,
		capability_type,
		false,
		true
	)
	_remove_capability_index(
		receiver.get_instance_id(),
		capability_type
	)
	var meta_name: StringName = _get_capability_meta_name(capability_type)
	if receiver.has_meta(meta_name):
		receiver.remove_meta(meta_name)


## 将节点能力放入匹配容器，必要时重设父节点或添加为子节点。
## [br]
## @api private
func _attach_node_capability(receiver: Object, capability: Object) -> void:
	if not (receiver is Node) or not (capability is Node):
		return

	var receiver_node: Node = receiver
	var capability_node: Node = capability
	var existing_parent: Node = capability_node.get_parent()
	if _is_existing_receiver_container(receiver_node, existing_parent):
		return

	var container: Node = _get_or_create_container(receiver_node, capability_node)
	if capability_node.get_parent() == container:
		return

	if capability_node.get_parent() != null:
		capability_node.reparent(container, false)
	else:
		_add_child_to_container(container, capability_node)


## 扫描 receiver 的能力容器并注册其中尚未同步的子节点能力。
## [br]
## @api private
func _sync_scene_capability_containers(receiver: Object, required_type: Script = null) -> void:
	if not (receiver is Node):
		return

	var receiver_node: Node = receiver
	if not is_instance_valid(receiver_node):
		return

	var receiver_id: int = receiver_node.get_instance_id()
	var scanning: Dictionary = _scene_container_sync_receivers.get(receiver_id, {})
	if scanning.has(required_type):
		return

	scanning[required_type] = true
	_scene_container_sync_receivers[receiver_id] = scanning
	for container: Node in _get_receiver_capability_containers(receiver_node):
		if (
			is_instance_valid(receiver_node)
			and is_instance_valid(container)
			and container.get_parent() == receiver_node
		):
			_register_container_child_capabilities(
				receiver_node,
				container,
				required_type
			)
	_erase_dictionary_key(scanning, required_type)
	if scanning.is_empty():
		_erase_dictionary_key(_scene_container_sync_receivers, receiver_id)


## 收集 receiver 的直接子级能力容器节点。
## [br]
## @api private
func _get_receiver_capability_containers(receiver: Node) -> Array[Node]:
	var result: Array[Node] = []
	for child_variant: Variant in receiver.get_children(true):
		var child: Node = _get_node_value(child_variant)
		if _is_capability_container(child):
			result.append(child)
	return result


## 将容器中未忽略且带脚本的直接子节点注册为能力实例。
## [br]
## @api private
func _register_container_child_capabilities(
	receiver: Node,
	container: Node,
	required_type: Script
) -> void:
	for child_variant: Variant in container.get_children():
		if not is_instance_valid(receiver) or not is_instance_valid(container):
			return
		if not is_instance_valid(child_variant):
			continue
		var child: Node = _get_node_value(child_variant)
		if (
			not is_instance_valid(child)
			or child.get_parent() != container
			or _is_capability_container(child)
		):
			continue

		var child_script: Script = _get_script_value(child.get_script())
		if child_script == null:
			continue
		if required_type != null and not _script_extends_or_equals(child_script, required_type):
			continue
		if _is_scene_capability_ignored(receiver, child_script):
			continue

		if container is GFCapabilityContainer:
			var scene_container: GFCapabilityContainer = container
			scene_container.sync_scene_child_for_framework(child, self)
			continue
		var registered: Object = add_capability_instance(
			receiver,
			child,
			child_script
		)
		if registered == null:
			continue


## 查找适配能力类型的现有容器，否则创建并挂接新容器。
## [br]
## @api private
func _get_or_create_container(receiver: Node, capability: Node) -> Node:
	for child_variant: Variant in receiver.get_children(true):
		var child: Node = _get_node_value(child_variant)
		if _is_capability_container(child) and _container_matches_capability(child, capability):
			return child

	var container: Node = _create_container_node(receiver, capability)
	container.set_meta(META_CAPABILITY_CONTAINER, true)
	_try_attach_capability_container_script(container)
	_add_child_to_receiver(receiver, container)
	return container


## 按 receiver 与能力节点类型创建对应的容器节点。
## [br]
## @api private
func _create_container_node(receiver: Node, capability: Node) -> Node:
	var container: Node
	if receiver is Node3D and capability is Node3D:
		container = Node3D.new()
		container.name = "GFCapabilityContainer3D"
	elif receiver is Node2D and capability is Node2D:
		container = Node2D.new()
		container.name = "GFCapabilityContainer2D"
	elif receiver is Control and capability is Control:
		container = Control.new()
		container.name = "GFCapabilityContainerControl"
		var control_container: Control = container
		_configure_control_container(control_container)
	else:
		container = Node.new()
		container.name = "GFCapabilityContainer"
	return container


## 检查脚本可实例化且基类兼容后附加到容器。
## [br]
## @api private
func _try_attach_capability_container_script(container: Node) -> void:
	var container_script: Script = _GF_CAPABILITY_CONTAINER_SCRIPT
	if container_script == null or not container_script.can_instantiate():
		push_warning("[GFCapabilityUtility][capability_utility.unavailable_container_script] The capability container script is unavailable; metadata was used to mark the container.")
		return

	var base_type: String = String(container_script.get_instance_base_type())
	if not base_type.is_empty() and not container.is_class(base_type):
		push_warning("[GFCapabilityUtility][capability_utility.incompatible_container_script] The capability container node does not match the script base type; metadata was used to mark the container.")
		return

	container.set_script(container_script)


## 将 Control 容器配置为忽略鼠标并铺满锚点区域。
## [br]
## @api private
func _configure_control_container(container: Control) -> void:
	container.mouse_filter = Control.MOUSE_FILTER_IGNORE as Control.MouseFilter
	container.set_anchors_preset(Control.PRESET_FULL_RECT)
	container.offset_left = 0.0
	container.offset_top = 0.0
	container.offset_right = 0.0
	container.offset_bottom = 0.0


## 检查容器节点类型是否与能力节点类型匹配。
## [br]
## @api private
func _container_matches_capability(container: Node, capability: Node) -> bool:
	if capability is Node3D:
		return container is Node3D
	if capability is Node2D:
		return container is Node2D
	if capability is Control:
		return container is Control
	return (
		not (container is Node2D)
		and not (container is Node3D)
		and not (container is Control)
	)


## 检查节点是否为 receiver 的直接能力容器子节点。
## [br]
## @api private
func _is_existing_receiver_container(receiver: Node, container: Node) -> bool:
	return (
		receiver != null
		and container != null
		and container.get_parent() == receiver
		and _is_capability_container(container)
	)


## 通过脚本类型、元数据或名称识别能力容器节点。
## [br]
## @api private
func _is_capability_container(node: Node) -> bool:
	if node == null:
		return false

	return (
		node is GFCapabilityContainer
		or GFVariantData.to_bool(node.get_meta(META_CAPABILITY_CONTAINER, false))
		or _is_capability_container_name(node.name)
	)


## 检查名称是否属于已识别的能力容器名称。
## [br]
## @api private
func _is_capability_container_name(node_name: StringName) -> bool:
	return (
		node_name
		in [
			&"GFCapabilityContainer",
			&"GFCapabilityContainer2D",
			&"GFCapabilityContainer3D",
			&"GFCapabilityContainerControl",
		]
	)


## receiver 尚未就绪时延迟添加子节点，否则立即添加。
## [br]
## @api private
func _add_child_to_receiver(receiver: Node, child: Node) -> void:
	if receiver.is_inside_tree() and not receiver.is_node_ready():
		_add_child_deferred.call_deferred(
			receiver.get_instance_id(),
			child.get_instance_id(),
			Node.INTERNAL_MODE_BACK
		)
	else:
		receiver.add_child(
			child,
			true,
			Node.INTERNAL_MODE_BACK
		)


## 容器尚未就绪时延迟添加子节点，否则立即添加。
## [br]
## @api private
func _add_child_to_container(container: Node, child: Node) -> void:
	if container.is_inside_tree() and not container.is_node_ready():
		_add_child_deferred.call_deferred(
			container.get_instance_id(),
			child.get_instance_id(),
			Node.INTERNAL_MODE_BACK
		)
	else:
		container.add_child(
			child,
			true,
			Node.INTERNAL_MODE_BACK
		)


## 优先读取能力的 active 属性，其次读取元数据，缺省返回 true。
## [br]
## @api private
func _read_capability_active(capability: Object) -> bool:
	if capability == null:
		return false
	if "active" in capability:
		return GFVariantData.to_bool(
			GFObjectPropertyTools.read_property(
				capability,
				NodePath("active")
			)
		)
	if capability.has_meta(_META_CAPABILITY_ACTIVE):
		return GFVariantData.to_bool(capability.get_meta(_META_CAPABILITY_ACTIVE))
	return true


## 更新能力属性、元数据和节点树处理状态，可选发送启停钩子。
## [br]
## @api private
func _apply_capability_active_state(
	receiver: Object,
	capability: Object,
	active: bool,
	notify_hook: bool
) -> bool:
	if not is_instance_valid(receiver) or not is_instance_valid(capability):
		return false

	var capability_nodes: Array[Node] = []
	if capability is Node:
		var capability_node: Node = capability
		capability_nodes = _collect_capability_node_tree(
			capability_node,
			true,
			false,
			"set active state"
		)
		if capability_nodes.is_empty():
			return false

	if "active" in capability:
		capability.set("active", active)
	capability.set_meta(_META_CAPABILITY_ACTIVE, active)
	for tree_node: Node in capability_nodes:
		_set_node_active_state(tree_node, active)
	if notify_hook:
		_call_active_changed_hook(
			receiver,
			capability,
			active
		)
		if not is_instance_valid(receiver) or not is_instance_valid(capability):
			return false
	return true


## 禁用节点时保存原处理模式，启用时恢复并移除暂存元数据。
## [br]
## @api private
func _set_node_active_state(node: Node, active: bool) -> void:
	if active:
		if node.has_meta(_META_ORIGINAL_PROCESS_MODE):
			var original_process_mode: Node.ProcessMode = _to_process_mode(GFVariantData.to_int(node.get_meta(_META_ORIGINAL_PROCESS_MODE)))
			if node.process_mode == Node.PROCESS_MODE_DISABLED:
				node.process_mode = original_process_mode
			node.remove_meta(_META_ORIGINAL_PROCESS_MODE)
		return

	if not node.has_meta(_META_ORIGINAL_PROCESS_MODE):
		node.set_meta(_META_ORIGINAL_PROCESS_MODE, node.process_mode)
	node.process_mode = Node.PROCESS_MODE_DISABLED as Node.ProcessMode


## 将 receiver 实例 ID 写入指定能力类型的索引。
## [br]
## @api private
func _track_capability_index(receiver: Object, capability_type: Script) -> void:
	var receiver_id: int = _track_receiver(receiver)
	var receiver_ids: Dictionary = _get_capability_receiver_ids(capability_type)
	receiver_ids[receiver_id] = true


## 以弱引用登记 receiver 并返回其实例 ID。
## [br]
## @api private
func _track_receiver(receiver: Object) -> int:
	var receiver_id: int = receiver.get_instance_id()
	_receiver_refs[receiver_id] = weakref(receiver)
	return receiver_id


## 从能力类型索引移除 receiver，并删除空索引项。
## [br]
## @api private
func _remove_capability_index(receiver_id: int, capability_type: Script) -> void:
	if not _capability_receivers.has(capability_type):
		return

	var receiver_ids: Dictionary = GFVariantData.as_dictionary(_capability_receivers[capability_type])
	_erase_dictionary_key(receiver_ids, receiver_id)
	if receiver_ids.is_empty():
		_erase_dictionary_key(_capability_receivers, capability_type)


## 获取或创建指定能力类型的 receiver ID 索引。
## [br]
## @api private
func _get_capability_receiver_ids(capability_type: Script) -> Dictionary:
	if not _capability_receivers.has(capability_type):
		_capability_receivers[capability_type] = {}
	return GFVariantData.as_dictionary(_capability_receivers[capability_type])


## 按首次出现顺序移除空值和重复脚本类型。
## [br]
## @api private
func _deduplicate_script_list(source: Array[Script]) -> Array[Script]:
	var result: Array[Script] = []
	var seen: Dictionary = {}
	for script_type: Script in source:
		if script_type == null or seen.has(script_type):
			continue
		seen[script_type] = true
		result.append(script_type)
	return result


## 拒绝 required 或 rejected 列表中的 null 类型并记录错误。
## [br]
## @api private
func _validate_query_script_lists(
	required_types: Array[Script],
	rejected_types: Array[Script],
	context: String
) -> bool:
	if required_types.has(null):
		push_error("[GFCapabilityUtility][capability_utility.null_required_capability_type] %s failed: required_capability_types contains null." % context)
		return false
	if rejected_types.has(null):
		push_error("[GFCapabilityUtility][capability_utility.null_rejected_capability_type] %s failed: rejected_capability_types contains null." % context)
		return false
	return true


## 从全部 receiver、分组和 required 类型索引中筛选候选 ID。
## [br]
## @api private
func _get_capability_query_candidate_ids(
	required_types: Array[Script],
	include_subclasses: bool,
	group_name: StringName
) -> Array:
	var best_ids: Array = []
	var has_best: bool = false
	if group_name != &"":
		best_ids = _get_dictionary_ref(_receiver_groups, group_name).keys()
		has_best = true
		if best_ids.is_empty():
			return best_ids

	if required_types.is_empty() and not has_best:
		return _receiver_refs.keys()

	for required_type: Script in required_types:
		var candidate_ids: Array = _get_capability_receiver_candidate_ids(required_type, include_subclasses)
		if not has_best or candidate_ids.size() < best_ids.size():
			best_ids = candidate_ids
			has_best = true
		if best_ids.is_empty():
			break
	if group_name != &"":
		return _filter_candidate_ids_by_group(best_ids, group_name)
	return best_ids


## 只保留属于指定分组的候选 receiver ID。
## [br]
## @api private
func _filter_candidate_ids_by_group(candidate_ids: Array, group_name: StringName) -> Array:
	if group_name == &"":
		return candidate_ids

	var group_receivers: Dictionary = _get_dictionary_ref(_receiver_groups, group_name)
	if candidate_ids.is_empty() or group_receivers.is_empty():
		return []

	var result: Array = []
	for receiver_id_variant: Variant in candidate_ids:
		var receiver_id: int = GFVariantData.to_int(receiver_id_variant)
		if group_receivers.has(receiver_id):
			result.append(receiver_id)
	return result


## 汇集精确类型或子类索引中的去重 receiver ID。
## [br]
## @api private
func _get_capability_receiver_candidate_ids(capability_type: Script, include_subclasses: bool) -> Array:
	var result: Array = []
	var seen_ids: Dictionary = {}
	for registered_type: Script in _get_indexed_capability_types(capability_type, include_subclasses):
		var receiver_ids: Dictionary = _get_dictionary_ref(_capability_receivers, registered_type)
		for receiver_id: int in receiver_ids:
			if seen_ids.has(receiver_id):
				continue
			seen_ids[receiver_id] = true
			result.append(receiver_id)
	return result


## 判断 receiver 是否拥有列表中的每一种能力类型。
## [br]
## @api private
func _receiver_has_all_capability_types(
	receiver: Object,
	capability_types: Array[Script],
	include_subclasses: bool
) -> bool:
	for capability_type: Script in capability_types:
		if not _receiver_has_capability_type(
			receiver,
			capability_type,
			include_subclasses
		):
			return false
	return true


## 判断 receiver 是否拥有列表中的任一种能力类型。
## [br]
## @api private
func _receiver_has_any_capability_type(
	receiver: Object,
	capability_types: Array[Script],
	include_subclasses: bool
) -> bool:
	for capability_type: Script in capability_types:
		if _receiver_has_capability_type(
			receiver,
			capability_type,
			include_subclasses
		):
			return true
	return false


## 检查精确能力类型，并按选项检查已注册子类类型。
## [br]
## @api private
func _receiver_has_capability_type(
	receiver: Object,
	capability_type: Script,
	include_subclasses: bool
) -> bool:
	if receiver == null or capability_type == null:
		return false

	if _get_capability_instance(receiver, capability_type) != null:
		return true
	if not is_instance_valid(receiver) or not include_subclasses:
		return false

	for registered_type: Script in _read_capability_type_list(receiver):
		if registered_type == capability_type:
			continue
		if _script_extends_or_equals(registered_type, capability_type):
			if _get_capability_instance(receiver, registered_type) != null:
				return true
			if not is_instance_valid(receiver):
				return false
	return false


## 获取或创建指定分组的 receiver ID 集合。
## [br]
## @api private
func _get_group_receiver_ids(group_name: StringName) -> Dictionary:
	if not _receiver_groups.has(group_name):
		_receiver_groups[group_name] = {}
	return GFVariantData.as_dictionary(_receiver_groups[group_name])


## 返回索引中匹配精确类型及可选子类的脚本类型。
## [br]
## @api private
func _get_indexed_capability_types(capability_type: Script, include_subclasses: bool) -> Array[Script]:
	var result: Array[Script] = []
	for registered_type: Script in _capability_receivers:
		if registered_type == capability_type:
			result.append(registered_type)
		elif include_subclasses and _script_extends_or_equals(registered_type, capability_type):
			result.append(registered_type)
	return result


## 从弱引用索引解析 receiver，失效时清除其索引。
## [br]
## @api private
func _get_receiver_from_id(receiver_id: int) -> Object:
	var receiver_ref: WeakRef = _get_weak_ref_value(GFVariantData.get_option_value(_receiver_refs, receiver_id))
	if receiver_ref == null:
		return null

	var receiver: Object = _get_live_object_from_ref(receiver_ref)
	if receiver != null and _prepare_capability_query(receiver):
		return receiver
	_remove_receiver_index(receiver_id)
	return null


## 全量遍历 receiver 弱引用并清除失效项。
## [br]
## @api private
func _prune_invalid_receivers() -> void:
	var receiver_ids: Array = _receiver_refs.keys()
	for receiver_id: int in receiver_ids:
		var receiver: Object = _get_receiver_from_id(receiver_id)
		if receiver != null:
			continue
	_prune_receiver_cursor = 0


## 从当前游标开始分批检查至多指定数量的 receiver。
## [br]
## @api private
func _prune_invalid_receivers_step(max_count: int) -> void:
	var receiver_ids: Array = _receiver_refs.keys()
	if receiver_ids.is_empty():
		_prune_receiver_cursor = 0
		return

	if _prune_receiver_cursor >= receiver_ids.size():
		_prune_receiver_cursor = 0

	var checked_count: int = 0
	while checked_count < max_count:
		if _prune_receiver_cursor >= receiver_ids.size():
			_prune_receiver_cursor = 0
			break

		var receiver_id: int = GFVariantData.to_int(receiver_ids[_prune_receiver_cursor])
		var receiver: Object = _get_receiver_from_id(receiver_id)
		if receiver != null:
			pass
		_prune_receiver_cursor += 1
		checked_count += 1


## 从 receiver、能力类型和分组索引中清除指定实例 ID。
## [br]
## @api private
func _remove_receiver_index(receiver_id: int) -> void:
	_erase_dictionary_key(_receiver_refs, receiver_id)
	_erase_dictionary_key(_registered_capability_instances, receiver_id)

	for capability_type: Script in _capability_receivers.keys():
		var receiver_ids: Dictionary = GFVariantData.as_dictionary(_capability_receivers[capability_type])
		_erase_dictionary_key(receiver_ids, receiver_id)
		if receiver_ids.is_empty():
			_erase_dictionary_key(_capability_receivers, capability_type)

	for group_name: StringName in _receiver_groups.keys():
		var group_receivers: Dictionary = GFVariantData.as_dictionary(_receiver_groups[group_name])
		_erase_dictionary_key(group_receivers, receiver_id)
		if group_receivers.is_empty():
			_erase_dictionary_key(_receiver_groups, group_name)

	_erase_dictionary_key(_receiver_group_names, receiver_id)


## 为能力及其节点子树中支持注入的对象提供架构依赖。
## [br]
## @api private
func _inject_if_needed(capability: Object) -> void:
	var architecture: GFArchitecture = _get_architecture_or_null()
	if capability == null or architecture == null:
		return

	_inject_object_if_needed(capability, architecture)
	if capability is Node:
		var capability_node: Node = capability
		_inject_node_children_if_needed(capability_node, architecture)


## 遍历能力节点子树并为各节点执行依赖注入。
## [br]
## @api private
func _inject_node_children_if_needed(node: Node, architecture: GFArchitecture) -> void:
	for child: Node in _collect_capability_node_tree(
		node,
		false,
		true,
		"inject dependencies"
	):
		_inject_object_if_needed(child, architecture)


## 收集能力节点子树，超过配置预算时报告错误并返回空数组。
## [br]
## @api private
func _collect_capability_node_tree(
	root: Node,
	include_root: bool,
	include_internal: bool,
	operation: String
) -> Array[Node]:
	var nodes: Array[Node] = GFNodeTreeOps.collect_descendants(
		root,
		null,
		include_root,
		include_internal,
		-1,
		max_capability_tree_nodes + 1
	)
	if nodes.size() <= max_capability_tree_nodes:
		return nodes
	push_error(
		"[GFCapabilityUtility][capability_utility.capability_tree_limit_exceeded] %s failed: the capability node tree exceeds max_capability_tree_nodes=%d."
		% [operation, max_capability_tree_nodes]
	)
	return []


## 对对象依次调用其支持的 inject_dependencies() 与 inject()。
## [br]
## @api private
func _inject_object_if_needed(instance: Object, architecture: GFArchitecture) -> void:
	if instance == null or architecture == null:
		return

	if instance.has_method("inject_dependencies"):
		instance.call("inject_dependencies", architecture)
	if instance.has_method("inject"):
		instance.call("inject", architecture)


## 调用能力对象实现的挂载后钩子。
## [br]
## @api private
func _call_added_hook(receiver: Object, capability: Object) -> void:
	if capability != null and capability.has_method(HOOK_ON_ADDED):
		capability.call(HOOK_ON_ADDED, receiver)


## 对包含 receiver 属性的能力对象写入所属对象。
## [br]
## @api private
func _set_capability_receiver(capability: Object, receiver: Object) -> void:
	if capability != null and "receiver" in capability:
		capability.set("receiver", receiver)


## 读取能力的依赖移除策略，缺失或非法时回退到默认策略。
## [br]
## @api private
func _get_dependency_removal_policy(capability: Object) -> int:
	if capability == null or not capability.has_method(HOOK_GET_DEPENDENCY_REMOVAL_POLICY):
		return DependencyRemovalPolicy.REMOVE_AUTO_DEPENDENCIES

	var raw_policy: Variant = capability.call(HOOK_GET_DEPENDENCY_REMOVAL_POLICY)
	if typeof(raw_policy) != TYPE_INT:
		push_warning("[GFCapabilityUtility][capability_utility.invalid_removal_policy_type] get_dependency_removal_policy() must return an int; the default policy was used.")
		return DependencyRemovalPolicy.REMOVE_AUTO_DEPENDENCIES

	var policy: int = GFVariantData.to_int(raw_policy)
	if (policy != DependencyRemovalPolicy.KEEP_DEPENDENCIES and policy != DependencyRemovalPolicy.REMOVE_AUTO_DEPENDENCIES):
		push_warning("[GFCapabilityUtility][capability_utility.unknown_removal_policy] Unknown dependency removal policy %s; the default policy was used." % policy)
		return DependencyRemovalPolicy.REMOVE_AUTO_DEPENDENCIES
	return policy


## 调用能力对象实现的移除前钩子。
## [br]
## @api private
func _call_removed_hook(receiver: Object, capability: Object) -> void:
	if capability != null and capability.has_method(HOOK_ON_REMOVED):
		capability.call(HOOK_ON_REMOVED, receiver)


## 调用能力对象实现的启停变化钩子。
## [br]
## @api private
func _call_active_changed_hook(
	receiver: Object,
	capability: Object,
	active: bool
) -> void:
	if capability != null and capability.has_method(HOOK_ON_ACTIVE_CHANGED):
		capability.call(
			HOOK_ON_ACTIVE_CHANGED,
			receiver,
			active
		)


## 按未注册实例路径释放或排队释放能力对象。
## [br]
## @api private
func _free_unregistered_capability(capability: Object) -> void:
	_free_capability(capability, false)


## 按已注册实例路径分离节点后释放能力对象。
## [br]
## @api private
func _free_registered_capability(capability: Object) -> void:
	_free_capability(capability, true)


## 根据对象类型和分离选项清理节点、引用计数对象或普通对象。
## [br]
## @api private
func _free_capability(capability: Object, detach_node: bool) -> void:
	if not is_instance_valid(capability):
		return

	if capability is Node:
		var node: Node = capability
		var parent: Node = node.get_parent()
		var tree_exit_in_progress: bool = GFAutoload.is_tree_exit_in_progress()
		if (
			detach_node
			and parent != null
			and not tree_exit_in_progress
			and parent.is_inside_tree()
			and not parent.is_queued_for_deletion()
			and not node.is_queued_for_deletion()
		):
			_detach_capability_node(parent, node)
		if not node.is_queued_for_deletion():
			node.queue_free()
		if (
			detach_node
			and tree_exit_in_progress
			and parent != null
		):
			_free_empty_generated_container(parent)
	elif capability is RefCounted:
		pass
	else:
		capability.free()


## 从父节点移除能力节点，并清理其空生成容器。
## [br]
## @api private
func _detach_capability_node(parent: Node, node: Node) -> void:
	if parent.is_inside_tree() and not parent.is_node_ready():
		_remove_child_deferred.call_deferred(
			parent.get_instance_id(),
			node.get_instance_id()
		)
		_free_empty_generated_container_deferred.call_deferred(parent.get_instance_id())
		return

	parent.remove_child(node)
	_free_empty_generated_container(parent)


## 在容器为空或场景树退出条件满足时移除并排队释放生成容器。
## [br]
## @api private
func _free_empty_generated_container(container: Node) -> void:
	if container == null:
		return
	if container.is_queued_for_deletion():
		return
	if not GFVariantData.to_bool(container.get_meta(META_CAPABILITY_CONTAINER, false)):
		return
	if container.get_child_count(true) > 0:
		if not GFAutoload.is_tree_exit_in_progress():
			return
		for child: Node in container.get_children(true):
			if not child.is_queued_for_deletion():
				return

	if GFAutoload.is_tree_exit_in_progress():
		container.queue_free()
		return

	var parent: Node = container.get_parent()
	if parent != null:
		if parent.is_queued_for_deletion():
			return
		if parent.is_inside_tree() and not parent.is_node_ready():
			_remove_child_deferred.call_deferred(
				parent.get_instance_id(),
				container.get_instance_id()
			)
			container.queue_free()
			return
		parent.remove_child(container)
	container.queue_free()


## 通过实例 ID 解析节点并延迟安全地添加子节点。
## [br]
## @api private
func _add_child_deferred(
	parent_id: int,
	child_id: int,
	internal_mode: int
) -> void:
	var parent: Node = _get_live_node_from_id(parent_id)
	var child: Node = _get_live_node_from_id(child_id)
	if (
		parent == null
		or child == null
		or parent.is_queued_for_deletion()
		or child.is_queued_for_deletion()
		or child.get_parent() != null
	):
		return

	parent.add_child(
		child,
		true,
		internal_mode
	)


## 通过实例 ID 解析节点并延迟安全地移除子节点。
## [br]
## @api private
func _remove_child_deferred(parent_id: int, child_id: int) -> void:
	var parent: Node = _get_live_node_from_id(parent_id)
	var child: Node = _get_live_node_from_id(child_id)
	if (
		parent == null
		or child == null
		or parent.is_queued_for_deletion()
	):
		return
	if child.get_parent() != parent:
		return

	parent.remove_child(child)


## 通过实例 ID 解析生成容器并执行延迟清理。
## [br]
## @api private
func _free_empty_generated_container_deferred(container_id: int) -> void:
	var container: Node = _get_live_node_from_id(container_id)
	if container == null:
		return

	_free_empty_generated_container(container)


## 从实例 ID 解析有效节点。
## [br]
## @api private
func _get_live_node_from_id(instance_id: int) -> Node:
	return _get_live_node_from_instance_id(instance_id)


## 将能力类型键转换为带前缀的实例元数据名。
## [br]
## @api private
func _get_capability_meta_name(capability_type: Script) -> StringName:
	return StringName(_META_CAPABILITY_INSTANCE_PREFIX + _get_script_key(capability_type).md5_text())


## 按全局类名、资源路径或实例 ID 生成脚本键。
## [br]
## @api private
func _get_script_key(script: Script) -> String:
	if script == null:
		return "<null>"

	var global_name: StringName = script.get_global_name()
	if global_name != &"":
		return String(global_name)
	if not script.resource_path.is_empty():
		return script.resource_path
	return str(script.get_instance_id())


## 将脚本类型列表转为排序后的脚本键列表。
## [br]
## @api private
func _script_array_to_keys(scripts: Array[Script]) -> Array[String]:
	var result: Array[String] = []
	for script: Script in scripts:
		result.append(_get_script_key(script))
	result.sort()
	return result


## 将 StringName 列表转换为 String 列表。
## [br]
## @api private
func _string_name_array_to_strings(values: Array[StringName]) -> Array[String]:
	var result: Array[String] = []
	for value: StringName in values:
		result.append(String(value))
	return result


## 组合 receiver 实例 ID 与脚本键生成注册状态键。
## [br]
## @api private
func _get_creation_key(receiver: Object, capability_type: Script) -> String:
	return (
		"%s:%s"
		% [receiver.get_instance_id(), _get_script_key(capability_type)]
	)


## 校验并登记 receiver 与类型对应的生命周期转换。
## [br]
## @api private
func _begin_registration_transition(
	receiver: Object,
	capability_type: Script,
	state: int,
	context: String
) -> String:
	if not is_instance_valid(receiver) or capability_type == null:
		return ""
	var key: String = _get_creation_key(receiver, capability_type)
	if _registration_states.has(key):
		push_error(
			"[GFCapabilityUtility][capability_utility.lifecycle_transaction_active] %s failed: the capability is executing another lifecycle transaction: %s."
			% [context, _get_script_key(capability_type)]
		)
		return ""
	_registration_states[key] = state
	return key


## 移除指定的生命周期转换状态。
## [br]
## @api private
func _end_registration_transition(transition_key: String) -> void:
	if transition_key.is_empty():
		return
	_erase_dictionary_key(_registration_states, transition_key)


## 查询 receiver 与能力类型当前的生命周期转换状态。
## [br]
## @api private
func _get_registration_state(receiver: Object, capability_type: Script) -> int:
	if not is_instance_valid(receiver) or capability_type == null:
		return 0
	return GFVariantData.get_option_int(
		_registration_states,
		_get_creation_key(receiver, capability_type),
		0
	)


## 将待加入键与当前创建栈合并为依赖链文本。
## [br]
## @api private
func _describe_creation_stack(next_key: String) -> String:
	var display_stack: Array[String] = _creation_stack.duplicate()
	display_stack.append(next_key)
	return " -> ".join(display_stack)


# --- 内部类 ---

## 单次能力登记的身份，保留实际登记键以及场景调用者使用的键。
## [br]
## @api private
class _Registration:


	# --- 私有变量 ---

	## 已登记能力的弱引用。
	## [br]
	## @api private
	var _instance: WeakRef

	## 接收者索引中的实际脚本类型。
	## [br]
	## @api private
	var _type: Script

	## 请求此凭证的场景登记键，常规能力登记为空。
	## [br]
	## @api private
	var _scene_key: Script

	## 首次交回凭证时的连续挂载标记，用于识别再次加入容器的子节点。
	## [br]
	## @api private
	var _returned_attachment: RefCounted
