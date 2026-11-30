## GFProjectileBinding: definition 与完整场景实例之间的拓扑快照。
## 直接 `new()` 得到封闭的 unconfigured invalid value，其原因为 `INTERNAL_FAILURE`；
## 只有 typed definition 的 `bind_instance()` 才能构造有效 topology。
## [br]
## @api public
## [br]
## @category value_object
## [br]
## @since 11.0.0
class_name GFProjectileBinding
extends RefCounted


# --- 枚举 ---

## 定义 binding 拒绝或失效的封闭原因。
## [br]
## @api public
## [br]
## @since 11.0.0
enum FailureReason {
	## Topology 完整有效。
	NONE = 0,
	## Definition 缺少可用 scene、声明无效，或绑定来自其他定义。
	INVALID_DEFINITION = 1,
	## 实例 root 为空、已失效，或绑定指向其他实例。
	INVALID_ROOT = 2,
	## Root 类型与 definition 维度不一致。
	ROOT_DIMENSION_MISMATCH = 3,
	## Root 尚未进入 SceneTree。
	ROOT_NOT_IN_TREE = 4,
	## Definition 未声明 runtime path。
	MISSING_RUNTIME_PATH = 5,
	## 实例树内没有对应维度 runtime。
	MISSING_RUNTIME = 6,
	## 实例树内存在多个对应维度 runtime。
	AMBIGUOUS_RUNTIME = 7,
	## 显式 runtime path 未指向唯一 runtime。
	RUNTIME_PATH_MISMATCH = 8,
	## Runtime path 解析到实例 root 之外。
	RUNTIME_OUTSIDE_ROOT = 9,
	## Runtime 节点维度错误。
	RUNTIME_DIMENSION_MISMATCH = 10,
	## Runtime 已有 ACTIVE session 或 launch claim。
	RUNTIME_BUSY = 11,
	## Definition 未配置 motion。
	MISSING_MOTION = 12,
	## Typed definition 未配置 body adapter。
	MISSING_BODY_ADAPTER = 13,
	## Body adapter 不支持该 root。
	UNSUPPORTED_MOTION_BODY = 14,
	## Impact source 路径或节点类型无效。
	INVALID_IMPACT_SOURCE = 15,
	## 显式 impact source 路径不存在。
	MISSING_IMPACT_SOURCE = 16,
	## Impact source 路径重复。
	DUPLICATE_IMPACT_SOURCE = 17,
	## Impact source 位于实例 root 之外。
	IMPACT_SOURCE_OUTSIDE_ROOT = 18,
	## Impact source 与 definition 维度不一致。
	IMPACT_SOURCE_DIMENSION_MISMATCH = 19,
	## Binding topology 已不再 current。
	STALE_BINDING = 20,
	## Motion 拒绝创建 per-session state。
	MOTION_STATE_CREATION_FAILED = 21,
	## Reservation 在消费前失效。
	RESERVATION_INVALIDATED = 22,
	## 公开默认构造但尚未由 typed definition 初始化的封闭 invalid 状态。
	INTERNAL_FAILURE = 23,
}


# --- 私有变量 ---

## 记录 binding 当前冻结的首个失败原因；未失败时为 `NONE`。
## [br]
## @api private
var _failure_reason: FailureReason = FailureReason.INTERNAL_FAILURE

## 保留创建此 binding 的 typed definition，以便检查其声明是否仍一致。
## [br]
## @api private
var _definition: GFProjectileDefinition = null

## 以弱引用保存实例根节点，避免快照延长场景实例寿命。
## [br]
## @api private
var _root_ref: WeakRef = null

## 以弱引用保存 definition 对应的唯一 runtime。
## [br]
## @api private
var _runtime_ref: WeakRef = null

## 按 definition 声明顺序保存 impact source 的弱引用。
## [br]
## @api private
var _impact_source_refs: Array[WeakRef] = []

## 保存绑定时选定的维度专用 body adapter。
## [br]
## @api private
var _body_adapter: GFProjectileBodyAdapter = null

## 保存绑定时的场景资源身份，用于识别 definition 声明变更。
## [br]
## @api private
var _scene_snapshot: PackedScene = null

## 保存绑定时的 runtime 路径声明。
## [br]
## @api private
var _runtime_path_snapshot: NodePath = NodePath("")

## 保存绑定时按顺序复制的 impact source 路径声明。
## [br]
## @api private
var _impact_source_paths_snapshot: Array[NodePath] = []

## 保存绑定时的 motion resource 身份。
## [br]
## @api private
var _motion_snapshot: GFProjectileMotion = null

## 保存绑定时的 lifetime policy 身份；definition 可不配置该策略。
## [br]
## @api private
var _lifetime_snapshot: GFProjectileLifetimePolicy = null


# --- 公共方法 ---

## 返回 topology 是否已完整绑定。
## [br]
## @api public
## [br]
## @since 11.0.0
## [br]
## @return: binding 是否有效。
func is_valid() -> bool:
	return _failure_reason == FailureReason.NONE


## 返回首个绑定失败原因。
## [br]
## @api public
## [br]
## @since 11.0.0
## [br]
## @return: 有效 binding 返回 `NONE`；默认 `new()` 返回 `INTERNAL_FAILURE`；其余返回首个确定失败原因。
func get_failure_reason() -> FailureReason:
	return _failure_reason


## 返回创建本快照的 typed definition。
## [br]
## @api public
## [br]
## @since 11.0.0
## [br]
## @return: definition；准入前失败时可能为 null。
func get_definition() -> GFProjectileDefinition:
	return _definition


## 返回绑定的完整实例根节点。
## [br]
## @api public
## [br]
## @since 11.0.0
## [br]
## @return: live root；已释放时返回 null。
func get_instance_root() -> Node:
	return _node_from_ref(_root_ref)


## 返回唯一 runtime 节点。
## [br]
## @api public
## [br]
## @since 11.0.0
## [br]
## @return: live runtime；已释放时返回 null。
func get_runtime() -> Node:
	return _node_from_ref(_runtime_ref)


## 返回 definition 声明顺序的 live impact source 快照。
## [br]
## @api public
## [br]
## @since 11.0.0
## [br]
## @return: 当前仍存活的 impact source。
## [br]
## @schema return: Array[Node]，definition 声明顺序的同维 GFHitBox/GFHitScan 显式 union；调用方可修改返回数组。
func get_impact_sources() -> Array[Node]:
	var result: Array[Node] = []
	for source_ref: WeakRef in _impact_source_refs:
		var source: Node = _node_from_ref(source_ref)
		if source != null:
			result.append(source)
	return result


## 返回本次绑定冻结的 dimension-specific body adapter。
## [br]
## @api public
## [br]
## @since 11.0.0
## [br]
## @return: `GFProjectileBodyAdapter2D` 或 `GFProjectileBodyAdapter3D`。
func get_body_adapter() -> Resource:
	return _body_adapter


## 检查弱引用 topology 是否仍与实例树一致。
## [br]
## @api public
## [br]
## @since 11.0.0
## [br]
## @return: root、runtime 与所有 source 仍存活且位于同一实例树时返回 true。
func is_current() -> bool:
	if not is_valid():
		return false
	if not is_topology_current_for_framework():
		return false
	if not _declaration_is_current():
		_failure_reason = FailureReason.STALE_BINDING
		return false
	return true


# --- 框架内部方法 ---

## 检查自定义定义返回的绑定是否属于本次发射。
## [br]
## @api framework_internal
## [br]
## @param binding: 定义返回的绑定，可以为空。
## [br]
## @param definition: 当前请求选择的定义。
## [br]
## @param root: 当前租约持有的实例根节点，租约失效时为空。
## [br]
## @return: 绑定自身的失败原因、归属错误或 NONE。
static func get_emission_failure_reason_for_framework(
	binding: GFProjectileBinding,
	definition: GFProjectileDefinition,
	root: Node
) -> FailureReason:
	if binding == null:
		return FailureReason.INTERNAL_FAILURE
	if not binding.is_valid():
		var reason: FailureReason = binding.get_failure_reason()
		return reason if reason != FailureReason.NONE else FailureReason.INTERNAL_FAILURE
	if binding.get_definition() != definition:
		return FailureReason.INVALID_DEFINITION
	if root == null or binding.get_instance_root() != root:
		return FailureReason.INVALID_ROOT
	return FailureReason.NONE


## 检查 ACTIVE session 使用的冻结实例 topology，不重读 mutable definition 声明。
## [br]
## @api framework_internal
## [br]
## @since 11.0.0
## [br]
## @return: root、runtime 与全部 source identity 仍存活并保持同根时返回 true。
func is_topology_current_for_framework() -> bool:
	if (_failure_reason != FailureReason.NONE and _failure_reason != FailureReason.STALE_BINDING):
		return false
	var root: Node = get_instance_root()
	var runtime: Node = get_runtime()
	if (
		root == null
		or runtime == null
		or root.is_queued_for_deletion()
		or runtime.is_queued_for_deletion()
		or not root.is_inside_tree()
	):
		return false
	if runtime != root and not root.is_ancestor_of(runtime):
		return false
	if get_impact_sources().size() != _impact_source_refs.size():
		return false
	for source: Node in get_impact_sources():
		if source.is_queued_for_deletion():
			return false
		if source != root and not root.is_ancestor_of(source):
			return false
	return true


## 以 first-wins 语义冻结运行期准入失败。
## [br]
## @api framework_internal
## [br]
## @since 11.0.0
## [br]
## @param failure_reason: 非 NONE 的稳定失败原因。
## [br]
## @return: 本调用是否首次冻结失败。
func fail_for_framework(failure_reason: FailureReason) -> bool:
	if _failure_reason != FailureReason.NONE or failure_reason == FailureReason.NONE:
		return false
	_failure_reason = failure_reason
	return true


## 将尚未使用的快照绑定到发放它的定义及实例根节点。
## [br]
## @api framework_internal
## [br]
## @param definition: 已通过对应定义公开入口准入的声明。
## [br]
## @param root: 待校验的实例根节点。
func initialize_for_framework(definition: GFProjectileDefinition, root: Node) -> void:
	if _failure_reason != FailureReason.INTERNAL_FAILURE or _definition != null:
		return
	_failure_reason = FailureReason.INVALID_DEFINITION
	_failure_reason = _bind_instance(definition, root)
	_capture_declaration_snapshot()


## 验证类型化读取方法是否支持此定义。
## [br]
## @api framework_internal
## [br]
## @param _definition_value: 待验证的声明或运行节点。
## [br]
## @return: 能否返回与此绑定类型匹配的定义。
func _accepts_definition_for_framework(_definition_value: GFProjectileDefinition) -> bool:
	return false


## 验证此绑定是否能向调用方返回该运行节点。
## [br]
## @api framework_internal
## [br]
## @param _runtime_value: 待验证的声明或运行节点。
## [br]
## @return: 能否返回与此绑定类型匹配的运行节点。
func _accepts_runtime_for_framework(_runtime_value: GFProjectileRuntime) -> bool:
	return false


# --- 私有/辅助方法 ---

## 校验定义、实例和唯一运行节点，只为完整通过的绑定记录拓扑。
## [br]
## @api private
func _bind_instance(definition: GFProjectileDefinition, root: Node) -> FailureReason:
	if not _accepts_definition_for_framework(definition):
		return FailureReason.INVALID_DEFINITION
	var dimension: GFProjectileSession.Dimension = definition.get_dimension_for_framework()
	var scene_snapshot: PackedScene = definition.scene
	var runtime_path_snapshot: NodePath = definition.runtime_path
	var source_paths_snapshot: Array[NodePath] = definition.impact_source_paths.duplicate()
	var motion_snapshot: GFProjectileMotion = definition.get_motion_for_framework()
	var lifetime_snapshot: GFProjectileLifetimePolicy = definition.lifetime_policy
	var adapter_snapshot: GFProjectileBodyAdapter = definition.get_body_adapter_for_framework()
	if (
		root == null
		or not is_instance_valid(root)
		or root.is_queued_for_deletion()
	):
		return FailureReason.INVALID_ROOT
	if not _root_matches_dimension(root, dimension):
		return FailureReason.ROOT_DIMENSION_MISMATCH
	if not root.is_inside_tree():
		return FailureReason.ROOT_NOT_IN_TREE
	if scene_snapshot == null or not is_instance_valid(scene_snapshot):
		return FailureReason.INVALID_DEFINITION
	if runtime_path_snapshot == NodePath(""):
		return FailureReason.MISSING_RUNTIME_PATH
	if motion_snapshot == null or not is_instance_valid(motion_snapshot):
		return FailureReason.MISSING_MOTION
	if adapter_snapshot == null or not is_instance_valid(adapter_snapshot):
		return FailureReason.MISSING_BODY_ADAPTER
	if lifetime_snapshot != null and not is_instance_valid(lifetime_snapshot):
		return FailureReason.INVALID_DEFINITION
	var adapter_validation: Error = adapter_snapshot.validate_root(root)
	if not is_instance_valid(root) or root.is_queued_for_deletion():
		return FailureReason.INVALID_ROOT
	if not root.is_inside_tree():
		return FailureReason.ROOT_NOT_IN_TREE
	if not _root_matches_dimension(root, dimension):
		return FailureReason.ROOT_DIMENSION_MISMATCH
	if not is_instance_valid(adapter_snapshot):
		return FailureReason.MISSING_BODY_ADAPTER
	if not _bind_fence_is_current(
		definition,
		root,
		dimension,
		scene_snapshot,
		runtime_path_snapshot,
		source_paths_snapshot,
		motion_snapshot,
		lifetime_snapshot,
		adapter_snapshot
	):
		return FailureReason.INVALID_DEFINITION
	if adapter_validation != OK:
		return FailureReason.UNSUPPORTED_MOTION_BODY

	var resolved_runtime: Node = root.get_node_or_null(runtime_path_snapshot)
	if (
		resolved_runtime != null
		and resolved_runtime != root
		and not root.is_ancestor_of(resolved_runtime)
	):
		return FailureReason.RUNTIME_OUTSIDE_ROOT
	if resolved_runtime is GFProjectileRuntime:
		var typed_runtime: GFProjectileRuntime = resolved_runtime
		if not _accepts_runtime_for_framework(typed_runtime):
			return FailureReason.RUNTIME_DIMENSION_MISMATCH
	var runtime_candidates: Array[GFProjectileRuntime] = []
	_collect_runtimes(root, runtime_candidates)
	if runtime_candidates.is_empty():
		return FailureReason.MISSING_RUNTIME
	if runtime_candidates.size() > 1:
		return FailureReason.AMBIGUOUS_RUNTIME
	var runtime: GFProjectileRuntime = runtime_candidates[0]
	if not is_instance_valid(runtime) or runtime.is_queued_for_deletion():
		return FailureReason.MISSING_RUNTIME
	if resolved_runtime != runtime:
		return FailureReason.RUNTIME_PATH_MISMATCH
	var runtime_claimed: bool = (
		runtime.is_active()
		or not is_instance_valid(runtime)
		or runtime.has_launch_claim_for_framework()
	)
	if not is_instance_valid(root) or root.is_queued_for_deletion():
		return FailureReason.INVALID_ROOT
	if not root.is_inside_tree():
		return FailureReason.ROOT_NOT_IN_TREE
	if not is_instance_valid(runtime) or runtime.is_queued_for_deletion():
		return FailureReason.MISSING_RUNTIME
	if runtime != root and not root.is_ancestor_of(runtime):
		return FailureReason.RUNTIME_OUTSIDE_ROOT
	if not _bind_fence_is_current(
		definition,
		root,
		dimension,
		scene_snapshot,
		runtime_path_snapshot,
		source_paths_snapshot,
		motion_snapshot,
		lifetime_snapshot,
		adapter_snapshot
	):
		return FailureReason.INVALID_DEFINITION
	if runtime_claimed:
		return FailureReason.RUNTIME_BUSY

	var impact_sources: Array[Node] = []
	var seen_paths: Dictionary = {}
	var seen_source_ids: Dictionary = {}
	for source_path: NodePath in source_paths_snapshot:
		if source_path == NodePath(""):
			return FailureReason.INVALID_IMPACT_SOURCE
		var path_key: String = String(source_path)
		if seen_paths.has(path_key):
			return FailureReason.DUPLICATE_IMPACT_SOURCE
		seen_paths[path_key] = true
		var source: Node = root.get_node_or_null(source_path)
		if source == null:
			return FailureReason.MISSING_IMPACT_SOURCE
		if not is_instance_valid(source) or source.is_queued_for_deletion():
			return FailureReason.INVALID_IMPACT_SOURCE
		var source_id: int = source.get_instance_id()
		if seen_source_ids.has(source_id):
			return FailureReason.DUPLICATE_IMPACT_SOURCE
		seen_source_ids[source_id] = true
		if source != root and not root.is_ancestor_of(source):
			return FailureReason.IMPACT_SOURCE_OUTSIDE_ROOT
		var spatial_source: bool = source is Node2D or source is Node3D
		if spatial_source and not _root_matches_dimension(source, dimension):
			return FailureReason.IMPACT_SOURCE_DIMENSION_MISMATCH
		if not definition.accepts_impact_source_for_framework(source):
			return FailureReason.INVALID_IMPACT_SOURCE
		impact_sources.append(source)
	_definition = definition
	_root_ref = weakref(root)
	_runtime_ref = weakref(runtime)
	for source: Node in impact_sources:
		_impact_source_refs.append(weakref(source))
	_body_adapter = adapter_snapshot
	return FailureReason.NONE


## 在拓扑解析步骤之间比对 root 与 definition 的当前声明是否仍等于入口快照。
## [br]
## @api private
func _bind_fence_is_current(
	definition: GFProjectileDefinition,
	root: Node,
	dimension: GFProjectileSession.Dimension,
	scene_snapshot: PackedScene,
	runtime_path_snapshot: NodePath,
	source_paths_snapshot: Array[NodePath],
	motion_snapshot: GFProjectileMotion,
	lifetime_snapshot: GFProjectileLifetimePolicy,
	adapter_snapshot: Resource
) -> bool:
	if (
		not is_instance_valid(definition)
		or root == null
		or not is_instance_valid(root)
		or root.is_queued_for_deletion()
		or not root.is_inside_tree()
		or not _root_matches_dimension(root, dimension)
		or definition.scene != scene_snapshot
		or scene_snapshot == null
		or not is_instance_valid(scene_snapshot)
		or definition.runtime_path != runtime_path_snapshot
		or definition.impact_source_paths != source_paths_snapshot
		or definition.get_motion_for_framework() != motion_snapshot
		or motion_snapshot == null
		or not is_instance_valid(motion_snapshot)
		or definition.lifetime_policy != lifetime_snapshot
		or (
			lifetime_snapshot != null
			and not is_instance_valid(lifetime_snapshot)
		)
		or adapter_snapshot == null
		or not is_instance_valid(adapter_snapshot)
	):
		return false
	return definition.get_body_adapter_for_framework() == adapter_snapshot


## 判断 root 的 2D/3D 节点类型是否与请求维度匹配。
## [br]
## @api private
func _root_matches_dimension(root: Node, dimension: GFProjectileSession.Dimension) -> bool:
	return (
		(
			root is Node2D
			and dimension == GFProjectileSession.Dimension.TWO_D
		)
		or (
			root is Node3D
			and dimension == GFProjectileSession.Dimension.THREE_D
		)
	)


## 深度遍历实例子树并收集未排队删除的 2D/3D projectile runtime。
## [br]
## @api private
func _collect_runtimes(node: Node, result: Array[GFProjectileRuntime]) -> void:
	for child: Node in node.get_children():
		if not is_instance_valid(child) or child.is_queued_for_deletion():
			continue
		if child is GFProjectileRuntime:
			result.append(child)
		_collect_runtimes(child, result)


## 从弱引用取回仍可用且未排队删除的节点。
## [br]
## @api private
func _node_from_ref(weak_reference: WeakRef) -> Node:
	if weak_reference == null:
		return null
	var value: Variant = weak_reference.get_ref()
	if value is Node:
		var node: Node = value
		if node.is_queued_for_deletion():
			return null
		return node
	return null


## 清空旧声明快照，并在成功 binding 上复制当前 definition 声明。
## [br]
## @api private
func _capture_declaration_snapshot() -> void:
	_scene_snapshot = null
	_runtime_path_snapshot = NodePath("")
	_impact_source_paths_snapshot.clear()
	_motion_snapshot = null
	_lifetime_snapshot = null
	if (
		_failure_reason != FailureReason.NONE
		or _definition == null
		or not is_instance_valid(_definition)
	):
		return
	_scene_snapshot = _definition.scene
	_runtime_path_snapshot = _definition.runtime_path
	_impact_source_paths_snapshot = _definition.impact_source_paths.duplicate()
	_motion_snapshot = _definition.get_motion_for_framework()
	_lifetime_snapshot = _definition.lifetime_policy


## 比较 definition 的场景、路径与资源身份是否仍等于绑定时快照。
## [br]
## @api private
func _declaration_is_current() -> bool:
	if (
		_definition == null
		or not is_instance_valid(_definition)
		or _scene_snapshot == null
		or not is_instance_valid(_scene_snapshot)
		or _definition.scene != _scene_snapshot
		or _definition.runtime_path != _runtime_path_snapshot
		or _definition.impact_source_paths != _impact_source_paths_snapshot
		or _motion_snapshot == null
		or not is_instance_valid(_motion_snapshot)
		or _definition.get_motion_for_framework() != _motion_snapshot
		or _definition.lifetime_policy != _lifetime_snapshot
		or (
			_lifetime_snapshot != null
			and not is_instance_valid(_lifetime_snapshot)
		)
		or _body_adapter == null
		or not is_instance_valid(_body_adapter)
	):
		return false
	return _definition.get_body_adapter_for_framework() == _body_adapter
