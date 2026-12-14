## GFSpatialQueryIndex2D: 2D 空间查询策略 facade。
##
## 在统一 API 后面封装线性扫描、批量 BVH 与显式四叉树索引，让项目可按数据规模切换策略。
## 它只维护调用方提供的 Rect2、metadata 和 GFSpatialQueryIdentity，不解释玩法过滤规则。
## [br]
## @api public
## [br]
## @category runtime_service
## [br]
## @since 7.0.0
class_name GFSpatialQueryIndex2D
extends RefCounted


# --- 枚举 ---

## 记录当前输入的建树结果。两种线性回退状态都在下次输入变化前复用。
## [br]
## @api private
## [br]
enum _QuadTreeState {
	DIRTY,
	BOUNDS_UNAVAILABLE,
	READY,
	BUILD_FAILED,
}


# --- 常量 ---

## 根据实体数量和 bounds 自动选择策略。
## [br]
## @api public
## [br]
## @since 7.0.0
const STRATEGY_AUTO: StringName = &"auto"

## 使用线性扫描。
## [br]
## @api public
## [br]
## @since 7.0.0
const STRATEGY_LINEAR: StringName = &"linear"

## 使用 GFQuadTreeUtility。
## [br]
## @api public
## [br]
## @since 7.0.0
const STRATEGY_QUADTREE: StringName = &"quadtree"

## 使用按中心分布切分、每个实体只存入一个叶子的批量包围盒树。
## [br]
## @api public
## [br]
## @since unreleased
const STRATEGY_BVH: StringName = &"bvh"

## 为调试快照提供 JSON 兼容值转换的内部编解码器。
## [br]
## @api private
## [br]
const _GF_REPORT_VALUE_CODEC_SCRIPT = preload("res://addons/gf/kernel/core/gf_report_value_codec.gd")

## 提供 Rect2 规范化和有限性检查的空间数学工具。
## [br]
## @api private
## [br]
const _SPATIAL_BOUNDS_MATH = preload("res://addons/gf/standard/foundation/math/gf_spatial_bounds_math.gd")


# --- 公共变量 ---

## 当前策略。
## [br]
## @api public
## [br]
## @since 7.0.0
var strategy: StringName = STRATEGY_AUTO:
	set(value):
		strategy = _normalize_strategy(value)
		_mark_index_dirty()

## 索引世界边界。
## [br]
## @api public
## [br]
## @since 7.0.0
var bounds: Rect2 = Rect2():
	set(value):
		var normalized: Rect2 = _normalize_rect(value)
		if not _SPATIAL_BOUNDS_MATH.is_finite_rect2(normalized):
			push_error("[GFSpatialQueryIndex2D][spatial_query_index2d.bounds_non_finite] bounds must contain only finite values.")
			return
		bounds = normalized
		_mark_index_dirty()

## auto 策略切换到批量 BVH的实体数量阈值。
## [br]
## @api public
## [br]
## @since unreleased
var auto_index_threshold: int = 64:
	set(value):
		auto_index_threshold = maxi(value, 1)
		_mark_index_dirty()

## 四叉树最大深度。
## [br]
## @api public
## [br]
## @since 7.0.0
var quadtree_max_depth: int = GFQuadTreeUtility.DEFAULT_MAX_DEPTH:
	set(value):
		quadtree_max_depth = maxi(value, 0)
		_mark_index_dirty()

## 四叉树单节点实体上限。
## [br]
## @api public
## [br]
## @since 7.0.0
var quadtree_max_entities: int = GFQuadTreeUtility.DEFAULT_MAX_ENTITIES:
	set(value):
		quadtree_max_entities = maxi(value, 1)
		_mark_index_dirty()


# --- 私有变量 ---

## 按空间身份键保存实体、包围矩形和元数据的记录。
## [br]
## @api private
## [br]
var _records: Dictionary = {}

## 只保存带弱引用的记录键。记录表拥有对应弱引用和实体数据。
## [br]
## @api private
## [br]
var _weak_entity_keys: Dictionary[String, bool] = {}

## 延迟构建的四叉树查询后端；线性策略下可为空。
## [br]
## @api private
## [br]
var _quad_tree: GFQuadTreeUtility

## 深度优先排列的树节点。每棵子树的节点和条目各占一段连续区间。
## [br]
## @api private
var _bvh_nodes: Array[_BatchNode] = []

## 按叶子顺序排列的矩形下标，每个下标只出现一次。
## [br]
## @api private
var _bvh_order: Array[int] = []

## 叶内下标对应的原始矩形，供候选精查使用。
## [br]
## @api private
var _bvh_rects: Array[Rect2] = []

## 与矩形共用下标的身份键，便于直接返回结果。
## [br]
## @api private
var _bvh_keys: Array[String] = []

## 将四叉树整数代理 ID 映射回实体身份键。
## [br]
## @api private
## [br]
var _quad_tree_key_by_id: Dictionary = {}

## 只有 READY 状态才能使用缓存的树和代理键。
## [br]
## @api private
## [br]
var _quad_tree_state: _QuadTreeState = _QuadTreeState.DIRTY


# --- 公共方法 ---

## 配置索引。
## [br]
## @api public
## [br]
## @since 7.0.0
## [br]
## @param world_bounds: 索引世界边界。
## [br]
## @param p_strategy: 查询策略。
## [br]
## @param options: 配置选项，支持 auto_index_threshold、quadtree_max_depth 和 quadtree_max_entities。
## [br]
## @schema options: Dictionary，可包含 auto_index_threshold、quadtree_max_depth 和 quadtree_max_entities。
## [br]
## @return 当前索引。
func configure(
	world_bounds: Rect2,
	p_strategy: StringName = STRATEGY_AUTO,
	options: Dictionary = {}
) -> GFSpatialQueryIndex2D:
	bounds = world_bounds
	strategy = p_strategy
	auto_index_threshold = GFVariantData.get_option_int(
		options,
		"auto_index_threshold",
		auto_index_threshold
	)
	quadtree_max_depth = GFVariantData.get_option_int(
		options,
		"quadtree_max_depth",
		quadtree_max_depth
	)
	quadtree_max_entities = GFVariantData.get_option_int(
		options,
		"quadtree_max_entities",
		quadtree_max_entities
	)
	_mark_index_dirty()
	return self


## 插入或更新实体 Rect2。
## [br]
## @api public
## [br]
## @since 7.0.0
## [br]
## @param entity: 实体标识或 Object。
## [br]
## @schema entity: Object, StringName, String, or int identity stored by value or weak Object reference.
## [br]
## @param rect: 实体包围矩形。
## [br]
## @param p_metadata: 调用方元数据。
## [br]
## @schema p_metadata: Dictionary copied into entity record metadata.
## [br]
## @return 成功时返回 true。
func upsert(
	entity: Variant,
	rect: Rect2,
	p_metadata: Dictionary = {}
) -> bool:
	var entity_record: Dictionary = _make_record(
		entity,
		rect,
		p_metadata
	)
	if entity_record.is_empty():
		return false
	var entity_key: String = entity_record.identity.key
	_records[entity_key] = entity_record
	if entity_record.get("entity_ref") is WeakRef:
		_weak_entity_keys[entity_key] = true
	_mark_index_dirty()
	return true


## 插入或更新以点和半径表示的实体。
## [br]
## @api public
## [br]
## @since 7.0.0
## [br]
## @param entity: 实体标识或 Object。
## [br]
## @schema entity: Object, StringName, String, or int identity stored by value or weak Object reference.
## [br]
## @param position: 实体位置。
## [br]
## @param radius: 包围半径。
## [br]
## @param p_metadata: 调用方元数据。
## [br]
## @schema p_metadata: Dictionary copied into entity record metadata.
## [br]
## @return 成功时返回 true。
func upsert_point(
	entity: Variant,
	position: Vector2,
	radius: float = 0.0,
	p_metadata: Dictionary = {}
) -> bool:
	if not _SPATIAL_BOUNDS_MATH.is_finite_vector2(position) or not _SPATIAL_BOUNDS_MATH.is_finite_float(radius):
		return false
	var safe_radius: float = maxf(radius, 0.0)
	return upsert(
		entity,
		Rect2(
			position - Vector2(safe_radius, safe_radius),
			Vector2(
				safe_radius * 2.0,
				safe_radius * 2.0
			)
		),
		p_metadata
	)


## 移除实体。
## [br]
## @api public
## [br]
## @since 7.0.0
## [br]
## @param entity: 实体标识或 Object。
## [br]
## @schema entity: Object, StringName, String, or int identity stored by value or weak Object reference.
## [br]
## @return 找到并移除时返回 true。
func remove(entity: Variant) -> bool:
	var entity_key: String = _make_entity_key(entity)
	if entity_key.is_empty() or not _records.has(entity_key):
		return false
	_erase_record(entity_key)
	_mark_index_dirty()
	return true


## 清空索引。
## [br]
## @api public
## [br]
## @since 7.0.0
func clear() -> void:
	_weak_entity_keys.clear()
	_records.clear()
	_quad_tree = null
	_quad_tree_key_by_id.clear()
	_mark_index_dirty()


## 检查实体是否存在。
## [br]
## @api public
## [br]
## @since 7.0.0
## [br]
## @param entity: 实体标识或 Object。
## [br]
## @schema entity: Object, StringName, String, or int identity stored by value or weak Object reference.
## [br]
## @return 存在时返回 true。
func has_entity(entity: Variant) -> bool:
	var entity_key: String = _make_entity_key(entity)
	if entity_key.is_empty():
		return false
	prune_invalid_entities()
	return _records.has(entity_key)


## 获取实体数量。
## [br]
## @api public
## [br]
## @since 7.0.0
## [br]
## @return 实体数量。
func get_entity_count() -> int:
	prune_invalid_entities()
	return _records.size()


## 清理已释放 Object 实体。
## [br]
## @api public
## [br]
## @since 8.0.0
func prune_invalid_entities() -> void:
	if _weak_entity_keys.is_empty():
		return

	var keys_to_remove: Array[String] = []
	for entity_key: String in _weak_entity_keys:
		var entity_record: Dictionary = GFVariantData.as_dictionary(_records[entity_key])
		if not _record_is_valid(entity_record):
			keys_to_remove.append(entity_key)

	if keys_to_remove.is_empty():
		return
	for entity_key: String in keys_to_remove:
		_erase_record(entity_key)
	_mark_index_dirty()


## 获取实体记录副本。
## [br]
## @api public
## [br]
## @since 7.0.0
## [br]
## @param entity: 实体标识或 Object。
## [br]
## @schema entity: Object, StringName, String, or int identity stored by value or weak Object reference.
## [br]
## @return 实体记录；不存在时为空字典。
## [br]
## @schema return: Dictionary，包含 identity、entity、bounds 和 metadata；int 身份会额外包含 entity_id。
func get_entity_record(entity: Variant) -> Dictionary:
	var entity_key: String = _make_entity_key(entity)
	if entity_key.is_empty() or not _records.has(entity_key):
		return {}
	return _record_to_snapshot(GFVariantData.as_dictionary(_records[entity_key]))


## 查询与 Rect2 相交的实体。
## [br]
## @api public
## [br]
## @since 7.0.0
## [br]
## @param area: 查询矩形。
## [br]
## @return 匹配实体数组。
## [br]
## @schema return: Array[Variant]，实体值来自调用方传入的 entity。
func query_rect(area: Rect2) -> Array[Variant]:
	var result: Array[Variant] = []
	return query_rect_into(area, result)


## 查询与 Rect2 相交的实体，并写入调用方提供的数组。
## [br]
## @api public
## [br]
## @since 7.0.0
## [br]
## @param area: 查询矩形。
## [br]
## @param out_entities: 接收匹配实体的数组。
## [br]
## @schema out_entities: Array[Variant]，实体值来自调用方传入的 entity。
## [br]
## @param clear_output: 为 true 时先清空 out_entities。
## [br]
## @return 同一个 out_entities 数组。
## [br]
## @schema return: Array[Variant]，同一个 out_entities 数组。
func query_rect_into(
	area: Rect2,
	out_entities: Array,
	clear_output: bool = true
) -> Array:
	if clear_output:
		out_entities.clear()
	var records: Array[Dictionary] = []
	var _query_records_rect_result: Array[Dictionary] = query_records_rect_into(area, records)
	for entity_record: Dictionary in records:
		out_entities.append(GFVariantData.get_option_value(entity_record, "entity"))
	return out_entities


## 查询与圆相交的实体。
## [br]
## @api public
## [br]
## @since 7.0.0
## [br]
## @param center: 圆心。
## [br]
## @param radius: 半径。
## [br]
## @return 匹配实体数组。
## [br]
## @schema return: Array[Variant]，实体值来自调用方传入的 entity。
func query_radius(center: Vector2, radius: float) -> Array[Variant]:
	var result: Array[Variant] = []
	return query_radius_into(
		center,
		radius,
		result
	)


## 查询与圆相交的实体，并写入调用方提供的数组。
## [br]
## @api public
## [br]
## @since 7.0.0
## [br]
## @param center: 圆心。
## [br]
## @param radius: 半径。
## [br]
## @param out_entities: 接收匹配实体的数组。
## [br]
## @schema out_entities: Array[Variant]，实体值来自调用方传入的 entity。
## [br]
## @param clear_output: 为 true 时先清空 out_entities。
## [br]
## @return 同一个 out_entities 数组。
## [br]
## @schema return: Array[Variant]，同一个 out_entities 数组。
func query_radius_into(
	center: Vector2,
	radius: float,
	out_entities: Array,
	clear_output: bool = true
) -> Array:
	if clear_output:
		out_entities.clear()
	var records: Array[Dictionary] = []
	var _query_records_radius_result: Array[Dictionary] = query_records_radius_into(
		center,
		radius,
		records
	)
	for entity_record: Dictionary in records:
		out_entities.append(GFVariantData.get_option_value(entity_record, "entity"))
	return out_entities


## 查询包含点的实体。
## [br]
## @api public
## [br]
## @since 7.0.0
## [br]
## @param point: 查询点。
## [br]
## @return 匹配实体数组。
## [br]
## @schema return: Array[Variant]，实体值来自调用方传入的 entity。
func query_point(point: Vector2) -> Array[Variant]:
	var result: Array[Variant] = []
	return query_point_into(point, result)


## 查询包含点的实体，并写入调用方提供的数组。
## [br]
## @api public
## [br]
## @since 7.0.0
## [br]
## @param point: 查询点。
## [br]
## @param out_entities: 接收匹配实体的数组。
## [br]
## @schema out_entities: Array[Variant]，实体值来自调用方传入的 entity。
## [br]
## @param clear_output: 为 true 时先清空 out_entities。
## [br]
## @return 同一个 out_entities 数组。
## [br]
## @schema return: Array[Variant]，同一个 out_entities 数组。
func query_point_into(
	point: Vector2,
	out_entities: Array,
	clear_output: bool = true
) -> Array:
	if clear_output:
		out_entities.clear()
	var records: Array[Dictionary] = []
	_append_records_for_keys(
		_query_point_candidate_keys(point),
		records
	)
	for entity_record: Dictionary in records:
		out_entities.append(GFVariantData.get_option_value(entity_record, "entity"))
	return out_entities


## 查询与 Rect2 相交的实体记录。
## [br]
## @api public
## [br]
## @since 7.0.0
## [br]
## @param area: 查询矩形。
## [br]
## @return 匹配实体记录数组。
## [br]
## @schema return: Array[Dictionary]，每个元素包含 identity、entity、bounds 和 metadata；int 身份会额外包含 entity_id。
func query_records_rect(area: Rect2) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	return query_records_rect_into(area, result)


## 查询与 Rect2 相交的实体记录，并写入调用方提供的数组。
## [br]
## @api public
## [br]
## @since 7.0.0
## [br]
## @param area: 查询矩形。
## [br]
## @param out_records: 接收匹配实体记录的数组。
## [br]
## @param clear_output: 为 true 时先清空 out_records。
## [br]
## @return 同一个 out_records 数组。
## [br]
## @schema return: Array[Dictionary]，同一个 out_records 数组；每个元素包含 identity、entity、bounds 和 metadata。
## [br]
## @schema out_records: Array[Dictionary]，每个元素包含 identity、entity、bounds 和 metadata。
func query_records_rect_into(
	area: Rect2,
	out_records: Array[Dictionary],
	clear_output: bool = true
) -> Array[Dictionary]:
	if clear_output:
		out_records.clear()
	var normalized_area: Rect2 = _normalize_rect(area)
	if not _SPATIAL_BOUNDS_MATH.is_finite_rect2(normalized_area):
		return out_records
	_append_records_for_keys(
		_query_rect_candidate_keys(normalized_area),
		out_records
	)
	return out_records


## 查询与圆相交的实体记录。
## [br]
## @api public
## [br]
## @since 7.0.0
## [br]
## @param center: 圆心。
## [br]
## @param radius: 半径。
## [br]
## @return 匹配实体记录数组。
## [br]
## @schema return: Array[Dictionary]，每个元素包含 identity、entity、bounds 和 metadata；int 身份会额外包含 entity_id。
func query_records_radius(center: Vector2, radius: float) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	return query_records_radius_into(
		center,
		radius,
		result
	)


## 查询与圆相交的实体记录，并写入调用方提供的数组。
## [br]
## @api public
## [br]
## @since 7.0.0
## [br]
## @param center: 圆心。
## [br]
## @param radius: 半径。
## [br]
## @param out_records: 接收匹配实体记录的数组。
## [br]
## @param clear_output: 为 true 时先清空 out_records。
## [br]
## @return 同一个 out_records 数组。
## [br]
## @schema return: Array[Dictionary]，同一个 out_records 数组；每个元素包含 identity、entity、bounds 和 metadata。
## [br]
## @schema out_records: Array[Dictionary]，每个元素包含 identity、entity、bounds 和 metadata。
func query_records_radius_into(
	center: Vector2,
	radius: float,
	out_records: Array[Dictionary],
	clear_output: bool = true
) -> Array[Dictionary]:
	if clear_output:
		out_records.clear()
	if not _SPATIAL_BOUNDS_MATH.is_finite_vector2(center) or not _SPATIAL_BOUNDS_MATH.is_finite_float(radius):
		return out_records
	var safe_radius: float = maxf(radius, 0.0)
	if safe_radius == 0.0:
		_append_records_for_keys(
			_query_point_candidate_keys(center),
			out_records
		)
		return out_records
	_append_records_for_keys(
		_query_radius_candidate_keys(center, safe_radius),
		out_records
	)
	return out_records


## 获取调试快照。
## [br]
## @api public
## [br]
## @since 7.0.0
## [br]
## @return 调试快照。
## [br]
## @schema return: Dictionary，含 strategy、active_strategy、bounds、entity_count、index_dirty 和 backend_build_failed。bvh_node_count 和 bvh_stored_entries 分别为当前 BVH 节点数与叶内条目总数，其他策略为零。
func get_debug_snapshot() -> Dictionary:
	prune_invalid_entities()
	var active_strategy: StringName = _get_active_strategy()
	# 边界不可用时，调试状态仍显示索引尚未尝试构建。
	var needs_build: bool = _bvh_nodes.is_empty() and _quad_tree_state == _QuadTreeState.DIRTY
	var invalid_bounds: bool = _quad_tree_state == _QuadTreeState.BOUNDS_UNAVAILABLE
	return {
		"strategy": strategy,
		"active_strategy": active_strategy,
		"bounds": bounds,
		"entity_count": _records.size(),
		"index_dirty": needs_build or invalid_bounds,
		"bvh_node_count": _bvh_nodes.size(),
		"bvh_stored_entries": _bvh_order.size(),
		"backend_build_failed": _quad_tree_state == _QuadTreeState.BUILD_FAILED,
		"auto_index_threshold": auto_index_threshold,
		"quadtree_max_depth": quadtree_max_depth,
		"quadtree_max_entities": quadtree_max_entities,
	}


## 获取 JSON.stringify() 安全的调试快照。
## [br]
## @api public
## [br]
## @since 8.0.0
## [br]
## @param options: 报告编码选项，透传给 GFReportValueCodec。
## [br]
## @return: JSON 兼容调试快照。
## [br]
## @schema options: Dictionary with GFReportValueCodec options.
## [br]
## @schema return: Dictionary safe for JSON.stringify().
func get_json_compatible_debug_snapshot(options: Dictionary = {}) -> Dictionary:
	return GFVariantData.as_dictionary(
		_GF_REPORT_VALUE_CODEC_SCRIPT.to_json_compatible(
			get_debug_snapshot(),
			options
		)
	)


# --- 框架内部方法 ---

## 原子替换一批仅含名称与边界的实体。全部记录通过校验后才使旧索引失效。
## [br]
## @api framework_internal
## [br]
## @param removals: 必须已经存在的名称集合。
## [br]
## @schema removals: Dictionary[StringName, bool]，以待删除实体名为键，值为 true。
## [br]
## @param updates: 新增或替换的名称与矩形，不能同时移除同名实体。
## [br]
## @schema updates: Dictionary[StringName, Rect2]，以实体名为键，值为规范化后端点有限的矩形。
## [br]
## @return: 失败时保留原记录和进行中的遍历。
func _apply_name_edits(removals: Dictionary[StringName, bool], updates: Dictionary[StringName, Rect2]) -> bool:
	if removals.is_empty() and updates.is_empty():
		return true
	var removed_keys: Array[String] = []
	for id: StringName in removals:
		var key: String = _make_entity_key(id)
		if not _records.has(key) or updates.has(id):
			return false
		removed_keys.append(key)
	var prepared: Dictionary[String, Dictionary] = {}
	for id: StringName in updates:
		var record: Dictionary = _make_record(
			id,
			updates[id],
			{}
		)
		if record.is_empty():
			return false
		prepared[record.identity.key] = record
	for key: String in removed_keys:
		_erase_record(key)
	_records.merge(prepared, true)
	_mark_index_dirty()
	return true


## 为自行排序的调用方返回去重的 StringName 身份，无需构造公开的记录快照。
## [br]
## @api framework_internal
## [br]
## @param center: 已验证的世界坐标。
## [br]
## @param radius: 非负世界半径，零半径沿用点查询边界。
## [br]
## @return 无序的 StringName 身份。
func _query_name_ids_in_radius(center: Vector2, radius: float) -> Array[StringName]:
	if radius == 0.0:
		return _unique_name_ids(_query_point_candidate_keys(center))
	return _unique_name_ids(_query_radius_candidate_keys(center, radius))


## 获取矩形内的名称身份，调用方已规范化矩形。
## [br]
## @api framework_internal
## [br]
## @param area: 有限非负矩形。
## [br]
## @return 无序的 StringName 身份。
func _query_name_ids_in_rect(area: Rect2) -> Array[StringName]:
	return _unique_name_ids(_query_rect_candidate_keys(area))


## 仅供全部实体为 StringName 的画布使用。只借用现成树，无树或整树覆盖时交给调用方线扫。
## [br]
## @api framework_internal
## [br]
## @param area: 规范化后的有限世界矩形。
## [br]
## @param contained: 是否要求完整包含条目。
## [br]
## @return: 独立的分页函数，接收工作量与结果量。空 Callable 表示线扫。
func _begin_name_rect_walk(area: Rect2, contained: bool) -> Callable:
	if _bvh_nodes.is_empty():
		return Callable()
	var root: _BatchNode = _bvh_nodes[0]
	if (
		root._inside(area.position, area.end)
		or (
			root._node_count == 1
			and root._overlaps(area.position, area.end)
		)
	):
		return Callable()
	var walk: _RectWalk = _RectWalk.new()
	walk._root = weakref(root)
	return _read_name_rect_page.bind(
		walk,
		area,
		contained
	)


# --- 私有/辅助方法 ---

## 每次循环只推进一个节点或一个条目。先核对建树代次，再使用区间下标。
## [br]
## @api private
func _read_name_rect_page(
	max_work: int,
	max_results: int,
	walk: _RectWalk,
	area: Rect2,
	contained: bool
) -> Dictionary:
	if _bvh_nodes.is_empty() or walk._root.get_ref() != _bvh_nodes[0]:
		return {}
	var ids: PackedStringArray = PackedStringArray()
	var nodes: int = 0
	var items: int = 0
	while nodes + items < max_work and ids.size() < max_results:
		if walk._entry < walk._stop:
			var slot: int = _bvh_order[walk._entry]
			walk._entry += 1
			items += 1
			var rect: Rect2 = _bvh_rects[slot]
			if (
				rect.intersects(area)
				and (
					not contained
					or area.encloses(rect)
				)
			):
				var record: Dictionary = _records[_bvh_keys[slot]]
				var id: StringName = record.entity
				var _appended: bool = ids.append(String(id))
			continue
		if walk._next == _bvh_nodes.size():
			break
		nodes += walk._advance(
			_bvh_nodes,
			area.position,
			area.end,
			max_work - nodes - items
		)
	var done: bool = walk._next == _bvh_nodes.size() and walk._entry == walk._stop
	return {
		"status": &"done" if done else &"more",
		"nodes_visited": nodes,
		"items_examined": items,
		"ids": ids,
	}


## 同步矩形查询和分页共用连续子树区间，完全覆盖时直接借用现有槽号。
## [br]
## @api private
func _collect_rect_slots(low: Vector2, high: Vector2) -> Array[int]:
	if _bvh_nodes[0]._inside(low, high):
		return _bvh_order
	var result: Array[int] = []
	var walk: _RectWalk = _RectWalk.new()
	while walk._next < _bvh_nodes.size():
		var _visited: int = walk._advance(
			_bvh_nodes,
			low,
			high,
			_bvh_nodes.size()
		)
		if walk._entry < walk._stop:
			result.append_array(_bvh_order.slice(walk._entry, walk._stop))
			walk._entry = walk._stop
	return result


## 点和圆都保留闭合边界。零半径直接比较端点，正半径用子树距离下界剪枝。
## [br]
## @api private
func _collect_radius_slots(center: Vector2, radius_sq: float) -> Array[int]:
	var result: Array[int] = []
	var index: int = 0
	while index < _bvh_nodes.size():
		var node: _BatchNode = _bvh_nodes[index]
		var overlaps: bool
		if radius_sq == 0.0:
			overlaps = node._overlaps(center, center)
		else:
			overlaps = _SPATIAL_BOUNDS_MATH.distance_squared_to_extents_2d(
				center,
				node._lower,
				node._upper_x,
				node._upper_y
			) <= radius_sq
		if not overlaps:
			index += node._node_count
			continue
		if node._node_count == 1:
			result.append_array(
				_bvh_order.slice(
					node._start,
					node._start + node._entry_count
				)
			)
		index += 1
	return result


## 清理失效实体，使用树剪枝后按原矩形检查严格相交。
## [br]
## @api private
## [br]
func _query_rect_candidate_keys(area: Rect2) -> Array[String]:
	prune_invalid_entities()
	var active: StringName = _get_active_strategy()
	if active == STRATEGY_BVH:
		var slots: Array[int] = _collect_rect_slots(area.position, area.end)
		var result: Array[String] = []
		for slot: int in slots:
			if _bvh_rects[slot].intersects(area):
				result.append(_bvh_keys[slot])
		return result
	if active == STRATEGY_QUADTREE:
		return _surrogate_ids_to_entity_keys(_quad_tree.query_rect(area))
	return _query_rect_linear_keys(area)


## 清理失效实体后，按活动策略查询圆形候选身份键。
## [br]
## @api private
## [br]
func _query_radius_candidate_keys(center: Vector2, radius: float) -> Array[String]:
	prune_invalid_entities()
	var active: StringName = _get_active_strategy()
	if active == STRATEGY_BVH:
		var radius_sq: float = radius * radius
		var slots: Array[int] = _collect_radius_slots(center, radius_sq)
		var result: Array[String] = []
		for slot: int in slots:
			if _SPATIAL_BOUNDS_MATH.distance_squared_to_rect2(
				center,
				_bvh_rects[slot]
			) <= radius_sq:
				result.append(_bvh_keys[slot])
		return result
	if active == STRATEGY_QUADTREE:
		return _surrogate_ids_to_entity_keys(_quad_tree.query_radius(center, radius))
	return _query_radius_linear_keys(center, radius)


## 清理失效实体并拒绝非有限点，再按活动策略获取点查询候选键。
## [br]
## @api private
## [br]
func _query_point_candidate_keys(point: Vector2) -> Array[String]:
	prune_invalid_entities()
	if not _SPATIAL_BOUNDS_MATH.is_finite_vector2(point):
		return []
	var active: StringName = _get_active_strategy()
	if active == STRATEGY_BVH:
		var slots: Array[int] = _collect_radius_slots(point, 0.0)
		var result: Array[String] = []
		for slot: int in slots:
			if _rect_contains_point(
				_bvh_rects[slot],
				point
			):
				result.append(_bvh_keys[slot])
		return result
	if active == STRATEGY_QUADTREE:
		return _surrogate_ids_to_entity_keys(_quad_tree.query_point(point, false))
	return _query_point_linear_keys(point)


## 扫描全部记录，返回包围矩形与查询区域相交的身份键。
## [br]
## @api private
## [br]
func _query_rect_linear_keys(area: Rect2) -> Array[String]:
	var result: Array[String] = []
	for entity_key: String in _records.keys():
		var entity_record: Dictionary = GFVariantData.as_dictionary(_records[entity_key])
		var entity_bounds: Rect2 = _get_record_bounds(entity_record)
		if entity_bounds.intersects(area):
			result.append(entity_key)
	return result


## 以最近点距离扫描实体矩形，包含与查询圆相切的边和角。
## [br]
## @api private
## [br]
func _query_radius_linear_keys(center: Vector2, radius: float) -> Array[String]:
	var result: Array[String] = []
	var radius_sq: float = radius * radius
	for entity_key: String in _records:
		var entity_record: Dictionary = GFVariantData.as_dictionary(_records[entity_key])
		var entity_bounds: Rect2 = _get_record_bounds(entity_record)
		if _SPATIAL_BOUNDS_MATH.distance_squared_to_rect2(center, entity_bounds) <= radius_sq:
			result.append(entity_key)
	return result


## 扫描全部记录，返回包含查询点的实体身份键。
## [br]
## @api private
## [br]
func _query_point_linear_keys(point: Vector2) -> Array[String]:
	var result: Array[String] = []
	for entity_key: String in _records.keys():
		var entity_record: Dictionary = GFVariantData.as_dictionary(_records[entity_key])
		if _rect_contains_point(
			_get_record_bounds(entity_record),
			point
		):
			result.append(entity_key)
	return result


## 只提取以 StringName 写入的实体身份，不把可变记录或索引私有键暴露给查询方。
## [br]
## @api private
func _unique_name_ids(keys: Array[String]) -> Array[StringName]:
	var result: Array[StringName] = []
	var seen: Dictionary[StringName, bool] = {}
	for key: String in keys:
		var record: Dictionary = _records.get(key, {})
		var value: Variant = record.get("entity")
		if value is StringName and not seen.has(value):
			seen[value] = true
			result.append(value)
	return result


## 对身份键排序并去重，将仍存在的记录快照追加到输出数组。
## [br]
## @api private
## [br]
func _append_records_for_keys(entity_keys: Array[String], out_records: Array[Dictionary]) -> void:
	var sorted_keys: Array[String] = entity_keys.duplicate()
	sorted_keys.sort_custom(GFSpatialQueryIdentity.sort_keys)
	var seen: Dictionary = {}
	for entity_key: String in sorted_keys:
		if seen.has(entity_key) or not _records.has(entity_key):
			continue
		seen[entity_key] = true
		out_records.append(_record_to_snapshot(GFVariantData.as_dictionary(_records[entity_key])))


## 首次需要四叉树时求有效边界并尝试建树，直至索引失效前复用结果。
## [br]
## @api private
## [br]
func _ensure_quad_tree() -> bool:
	if _quad_tree_state != _QuadTreeState.DIRTY:
		return _quad_tree_state == _QuadTreeState.READY

	_quad_tree = null
	_quad_tree_key_by_id.clear()
	var world_bounds: Rect2 = _get_effective_bounds()
	if not _SPATIAL_BOUNDS_MATH.is_finite_rect2(world_bounds) or not _rect_has_area(world_bounds):
		_quad_tree_state = _QuadTreeState.BOUNDS_UNAVAILABLE
		return false

	var candidate_tree: GFQuadTreeUtility = GFQuadTreeUtility.new()
	candidate_tree.init()
	candidate_tree.setup(
		world_bounds,
		quadtree_max_depth,
		quadtree_max_entities
	)
	var candidate_keys: Dictionary = {}
	var surrogate_id: int = 0
	for entity_key: String in _records.keys():
		var entity_record: Dictionary = GFVariantData.as_dictionary(_records[entity_key])
		candidate_keys[surrogate_id] = entity_key
		if not candidate_tree.insert(
			surrogate_id,
			_get_record_bounds(entity_record)
		):
			_quad_tree_state = _QuadTreeState.BUILD_FAILED
			return false
		surrogate_id += 1
	_quad_tree = candidate_tree
	_quad_tree_key_by_id = candidate_keys
	_quad_tree_state = _QuadTreeState.READY
	return true


## 将四叉树命中返回的整数代理 ID 转换为实体身份键。
## [br]
## @api private
## [br]
func _surrogate_ids_to_entity_keys(surrogate_ids: Array[int]) -> Array[String]:
	var result: Array[String] = []
	for surrogate_id: int in surrogate_ids:
		var entity_key: String = GFVariantData.get_option_string(_quad_tree_key_by_id, surrogate_id)
		if not entity_key.is_empty():
			result.append(entity_key)
	return result


## 合并所有记录矩形得到数据边界；没有记录时返回空矩形。
## [br]
## @api private
## [br]
func _derive_bounds_from_records() -> Rect2:
	var initialized: bool = false
	var result: Rect2 = Rect2()
	for entity_value: Variant in _records.values():
		var entity_record: Dictionary = GFVariantData.as_dictionary(entity_value)
		var entity_bounds: Rect2 = _get_record_bounds(entity_record)
		if not initialized:
			result = entity_bounds
			initialized = true
		else:
			result = result.merge(entity_bounds)
	return result


## 将正面积配置边界与记录边界合并，或返回其中唯一的有效边界。
## [br]
## @api private
## [br]
func _get_effective_bounds() -> Rect2:
	var record_bounds: Rect2 = _derive_bounds_from_records()
	if _rect_has_area(bounds) and _rect_has_area(record_bounds):
		return bounds.merge(record_bounds)
	if _rect_has_area(bounds):
		return bounds
	return record_bounds


## 根据配置与当前有效条数选择后端，无法使用四叉树时回退到线性扫描。
## [br]
## @api private
## [br]
func _get_active_strategy() -> StringName:
	if strategy == STRATEGY_LINEAR:
		return STRATEGY_LINEAR
	if strategy == STRATEGY_AUTO and _records.size() < auto_index_threshold:
		return STRATEGY_LINEAR
	if strategy != STRATEGY_QUADTREE:
		if _records.is_empty():
			return STRATEGY_LINEAR
		if _bvh_nodes.is_empty():
			var slots: Array[int] = []
			for key: String in _records:
				slots.append(slots.size())
				_bvh_keys.append(key)
				var record: Dictionary = _records[key]
				_bvh_rects.append(_get_record_bounds(record))
			var root: _BatchNode = _BatchNode.new()
			root._build(
				slots,
				_bvh_rects,
				0,
				_bvh_nodes,
				_bvh_order
			)
		return STRATEGY_BVH
	if _ensure_quad_tree():
		return STRATEGY_QUADTREE
	return STRATEGY_LINEAR


## 从实体身份和矩形构造记录；对象以弱引用保存，值身份按身份定义保存。
## [br]
## @api private
## [br]
func _make_record(
	entity: Variant,
	rect: Rect2,
	p_metadata: Dictionary
) -> Dictionary:
	rect = _normalize_rect(rect)
	if not _SPATIAL_BOUNDS_MATH.is_finite_rect2(rect):
		return {}
	var identity: GFSpatialQueryIdentity = GFSpatialQueryIdentity.from_value(entity)
	if identity.key.is_empty():
		return {}
	if identity.kind == GFSpatialQueryIdentity.KIND_OBJECT:
		var object: Object = identity.get_object()
		if object == null:
			return {}
		return {
			"identity": identity.to_dictionary(),
			"entity_ref": weakref(object),
			"entity": null,
			"bounds": rect,
			"metadata": p_metadata.duplicate(true),
		}
	return {
		"identity": identity.to_dictionary(),
		"entity_ref": null,
		"entity": identity.get_value(),
		"bounds": rect,
		"metadata": p_metadata.duplicate(true),
	}


## 生成记录快照并复制身份与元数据；整数身份额外投影为 entity_id。
## [br]
## @api private
## [br]
func _record_to_snapshot(entity_record: Dictionary) -> Dictionary:
	var identity: Dictionary = GFVariantData.get_option_dictionary(entity_record, "identity").duplicate(true)
	var snapshot: Dictionary = {
		"identity": identity,
		"entity": _record_to_entity(entity_record),
		"bounds": _get_record_bounds(entity_record),
		"metadata": GFVariantData.get_option_dictionary(entity_record, "metadata").duplicate(true),
	}
	if GFVariantData.get_option_string_name(identity, "kind") == GFSpatialQueryIdentity.KIND_INT:
		snapshot["entity_id"] = GFVariantData.get_option_int(identity, "entity_id")
	return snapshot


## 从对象弱引用解析实体，或返回记录中保存的值身份。
## [br]
## @api private
## [br]
func _record_to_entity(entity_record: Dictionary) -> Variant:
	var entity_ref_variant: Variant = GFVariantData.get_option_value(entity_record, "entity_ref")
	if entity_ref_variant is WeakRef:
		var entity_ref: WeakRef = _variant_to_weak_ref(entity_ref_variant)
		return entity_ref.get_ref()
	return GFVariantData.get_option_value(entity_record, "entity")


## 拒绝空记录及其对象弱引用已失效的记录；值身份记录有效。
## [br]
## @api private
## [br]
func _record_is_valid(entity_record: Dictionary) -> bool:
	if entity_record.is_empty():
		return false
	var entity_ref_variant: Variant = GFVariantData.get_option_value(entity_record, "entity_ref")
	if entity_ref_variant is WeakRef:
		var entity_ref: WeakRef = _variant_to_weak_ref(entity_ref_variant)
		return entity_ref.get_ref() != null
	return true


## 从记录读取 Rect2 bounds 字段；缺失或类型不符时返回空矩形。
## [br]
## @api private
## [br]
func _get_record_bounds(entity_record: Dictionary) -> Rect2:
	var value: Variant = GFVariantData.get_option_value(
		entity_record,
		"bounds",
		Rect2()
	)
	if value is Rect2:
		var rect: Rect2 = value
		return rect
	return Rect2()


## 委托空间身份工具生成实体键。
## [br]
## @api private
## [br]
func _make_entity_key(entity: Variant) -> String:
	return GFSpatialQueryIdentity.make_key(entity)


## 同步移除主记录和弱引用键，由调用方在一批移除完成后使索引失效。
## [br]
## @api private
## [br]
func _erase_record(entity_key: String) -> void:
	var _weak_key_erased: bool = _weak_entity_keys.erase(entity_key)
	var _record_erased: bool = _records.erase(entity_key)


## 输入变更后在下次需要四叉树时重新评估边界并建树。
## [br]
## @api private
## [br]
func _mark_index_dirty() -> void:
	if not _bvh_nodes.is_empty():
		_bvh_nodes.clear()
		_bvh_order.clear()
		_bvh_rects.clear()
		_bvh_keys.clear()
	_quad_tree_state = _QuadTreeState.DIRTY


## 接受显式索引策略；其他值规范化为 auto。
## [br]
## @api private
## [br]
func _normalize_strategy(value: StringName) -> StringName:
	match value:
		STRATEGY_LINEAR, STRATEGY_QUADTREE, STRATEGY_BVH:
			return value
		_:
			return STRATEGY_AUTO


## 检查矩形宽高是否都严格大于零。
## [br]
## @api private
## [br]
func _rect_has_area(rect: Rect2) -> bool:
	return rect.size.x > 0.0 and rect.size.y > 0.0


## 使用包含边界的比较判断矩形是否覆盖指定点。
## [br]
## @api private
## [br]
func _rect_contains_point(rect: Rect2, point: Vector2) -> bool:
	return (
		point.x >= rect.position.x
		and point.y >= rect.position.y
		and point.x <= rect.position.x + rect.size.x
		and point.y <= rect.position.y + rect.size.y
	)


## 委托空间边界工具规范化 Rect2。
## [br]
## @api private
## [br]
func _normalize_rect(rect: Rect2) -> Rect2:
	return _SPATIAL_BOUNDS_MATH.normalize_rect2(rect)


## 将 Variant 收窄为 WeakRef；类型不符时返回 null。
## [br]
## @api private
## [br]
func _variant_to_weak_ref(value: Variant) -> WeakRef:
	if value is WeakRef:
		var entity_ref: WeakRef = value
		return entity_ref
	return null


# --- 内部类 ---

## 独立矩形游标只保存下一节点与尚未读完的条目区间，不持有索引快照。
## [br]
## @api private
class _RectWalk:


	# --- 私有变量 ---

	## 建树代次身份，失效游标不延长旧树寿命。
	## [br]
	## @api private
	var _root: WeakRef

	## 尚未访问的首个节点。
	## [br]
	## @api private
	var _next: int = 0

	## 当前子树尚未精查的首个条目。
	## [br]
	## @api private
	var _entry: int = 0

	## 当前子树条目区间的开区间终点。
	## [br]
	## @api private
	var _stop: int = 0


	# --- 私有/辅助方法 ---

	## 消耗有限节点预算，找到下一个相交叶子或完整覆盖的子树后暂停。
	## [br]
	## @api private
	func _advance(
		nodes: Array[_BatchNode],
		low: Vector2,
		high: Vector2,
		budget: int
	) -> int:
		var visited: int = 0
		while _next < nodes.size() and visited < budget:
			var node: _BatchNode = nodes[_next]
			visited += 1
			if not node._overlaps(low, high):
				_next += node._node_count
			elif node._node_count == 1 or node._inside(low, high):
				_entry = node._start
				_stop = node._start + node._entry_count
				_next += node._node_count
				break
			else:
				_next += 1
		return visited


## 用闭合端点剪枝，保持点和相切圆的边界命中。每个下标只属于一个叶子。
## [br]
## @api private
class _BatchNode:


	# --- 私有变量 ---

	## 子树所有原矩形的最小端点。
	## [br]
	## @api private
	var _lower: Vector2

	## 子树内最大的 position.x + size.x，保留距离精查使用的标量精度。
	## [br]
	## @api private
	var _upper_x: float

	## 子树内最大的 position.y + size.y，保留距离精查使用的标量精度。
	## [br]
	## @api private
	var _upper_y: float

	## 当前子树在深度优先条目表中的起点。
	## [br]
	## @api private
	var _start: int = 0

	## 包含本节点在内的子树节点数。
	## [br]
	## @api private
	var _node_count: int = 1

	## 子树中实际写入叶子的槽号总数。
	## [br]
	## @api private
	var _entry_count: int = 0


	# --- 私有/辅助方法 ---

	## 对非空槽号区间沿中心跨度最大的轴分组，中心重合或达到深度界限时停止。
	## [br]
	## @api private
	func _build(
		slots: Array[int],
		rects: Array[Rect2],
		depth: int,
		nodes: Array[_BatchNode],
		order: Array[int]
	) -> void:
		nodes.append(self)
		_start = order.size()
		_entry_count = slots.size()
		var first: Rect2 = rects[slots[0]]
		_lower = first.position
		_upper_x = first.position.x + first.size.x
		_upper_y = first.position.y + first.size.y
		var low_center: Vector2 = first.get_center()
		var high_center: Vector2 = low_center
		for slot: int in slots:
			var rect: Rect2 = rects[slot]
			_lower = _lower.min(rect.position)
			_upper_x = maxf(
				_upper_x,
				rect.position.x + rect.size.x
			)
			_upper_y = maxf(
				_upper_y,
				rect.position.y + rect.size.y
			)
			low_center = low_center.min(rect.get_center())
			high_center = high_center.max(rect.get_center())
		if (
			slots.size() > 8
			and depth < 32
			and low_center != high_center
		):
			var axis: int = (high_center - low_center).max_axis_index()
			var split: float = (float(low_center[axis]) + float(high_center[axis])) * 0.5
			var left: Array[int] = []
			var right: Array[int] = []
			for slot: int in slots:
				if rects[slot].get_center()[axis] < split:
					left.append(slot)
				else:
					right.append(slot)
			if not left.is_empty() and not right.is_empty():
				for part: Array[int] in [left, right]:
					var child: _BatchNode = _BatchNode.new()
					child._build(
						part,
						rects,
						depth + 1,
						nodes,
						order
					)
					_node_count += child._node_count
				return
		order.append_array(slots)


	## 使用闭合端点保留点、贴边和退化矩形候选。
	## [br]
	## @api private
	func _overlaps(low: Vector2, high: Vector2) -> bool:
		return (
			low.x <= _upper_x
			and low.y <= _upper_y
			and high.x >= _lower.x
			and high.y >= _lower.y
		)


	## 完整覆盖允许顺序读取整段条目，不改变条目级的相交和包含判定。
	## [br]
	## @api private
	func _inside(low: Vector2, high: Vector2) -> bool:
		return (
			low.x <= _lower.x
			and low.y <= _lower.y
			and high.x >= _upper_x
			and high.y >= _upper_y
		)
