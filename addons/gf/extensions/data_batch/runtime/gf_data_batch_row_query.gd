## GFDataBatchRowQuery: 在项目提供的有序候选和整数列上执行同步成员筛选、关系分组和按组限额选择。
## 每个实例标记一个由生产者串行管理的来源。布局、范围或资格有变时调用 invalidate。
## [br]
## @api public
## [br]
## @category runtime_service
## [br]
## @since unreleased
class_name GFDataBatchRowQuery
extends RefCounted


# --- 常量 ---

## 每个物理列、候选目录及关系键目录各自的最大行数。
## [br]
## @api public
## [br]
## @since unreleased
const MAX_ROWS: int = 1_048_576

## 稠密组号的数量上限。
## [br]
## @api public
## [br]
## @since unreleased
const MAX_GROUPS: int = 65_536

## 一次最早分组可读取的最多关系列数。
## [br]
## @api public
## [br]
## @since unreleased
const MAX_RELATIONS: int = 8

## 每次查询的默认临时及输出数值载荷预算。调用方的输入、历史结果与分配器开销单独计量。
## [br]
## @api public
## [br]
## @since unreleased
const DEFAULT_WORK_BYTES: int = 32 * 1024 * 1024


# --- 私有变量 ---

## 标记来源和资格修订的对象。替换后仍持有旧结果的调用者可以识别失效。
## [br]
## @api private
var _revision: RefCounted = RefCounted.new()

## 本执行器在主线程发现的可选协议服务。工作线程直接执行脚本。
## [br]
## @api private
var _backend: Object = null

## 每次操作在分配输出之前核验的数值工作载荷上界。
## [br]
## @api private
var _work_bytes: int = DEFAULT_WORK_BYTES


# --- 公共方法 ---

## 创建属于一个生产者的查询执行器。直接 new() 使用同样的默认预算并固定使用脚本。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param use_native: 允许在创建时连接主线程中已装入的 GF Native 协议。
## [br]
## @param max_work_bytes: 非负数值载荷预算，单位为字节。
## [br]
## @return: 成功返回执行器，负预算返回 null。
static func create(use_native: bool = true, max_work_bytes: int = DEFAULT_WORK_BYTES) -> GFDataBatchRowQuery:
	if max_work_bytes < 0:
		return null
	var query: GFDataBatchRowQuery = GFDataBatchRowQuery.new()
	query._work_bytes = max_work_bytes
	if (
		use_native
		and Thread.is_main_thread()
		and Engine.has_singleton(&"GfDataBatchQueryBackend")
	):
		var service: Object = Engine.get_singleton(&"GfDataBatchQueryBackend")
		if service.is_class(&"GfDataBatchQueryBackend") and service.has_method(&"protocol_version"):
			var version: Variant = service.call(&"protocol_version")
			if (
				version is int
				and version == 1
				and service.has_method(&"select_members")
				and service.has_method(&"group_first")
				and service.has_method(&"select_ranked")
			):
				query._backend = service
	return query


## 查询当前调用线程是否可使用此实例已连接的原生服务。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @return: 主线程已连接受支持的服务时为 true。
func uses_native() -> bool:
	return Thread.is_main_thread() and is_instance_valid(_backend)


## 推进来源修订。生产者改变行布局、权限、资格或影响查询输入的值后，在下一次读取前调用。
## [br]
## @api public
## [br]
## @since unreleased
func invalidate() -> void:
	_revision = RefCounted.new()


## 验证成功结果属于此实例的当前修订。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param selection: 待使用的行选择。
## [br]
## @return: 结果属于同一来源及当前修订时为 true。
func is_current(selection: GFDataBatchRowSelection) -> bool:
	return validate_current(selection) == OK


## 在按行读取当前来源前检查选择，保留原始失败原因并区分来源或修订过期。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param selection: 待消费的选择。
## [br]
## @return: 当前有效时为 OK。空对象返回 ERR_INVALID_PARAMETER，失败选择返回其 error，其他来源或旧修订返回 ERR_DOES_NOT_EXIST。
func validate_current(selection: GFDataBatchRowSelection) -> Error:
	if selection == null:
		return ERR_INVALID_PARAMETER
	if selection.error != OK:
		return selection.error
	if not GFDataBatchRowSelection._has_source(selection, _revision):
		return ERR_DOES_NOT_EXIST
	return OK


## 保留同时具备所有必备位且没有任何排除位的行。按候选顺序输出，包含符号位在内的全部 64 位均参与判断。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param candidates: 已获准、互异的有效物理行，可按任意稳定顺序排列。
## [br]
## @param flags: 按物理行排列的 64 位成员标记列。
## [br]
## @param required: 全部必备位。
## [br]
## @param excluded: 任一命中即排除的位。
## [br]
## @return: 独立的行选择。输入只读。
func select_members(
	candidates: PackedInt32Array,
	flags: PackedInt64Array,
	required: int,
	excluded: int = 0
) -> GFDataBatchRowSelection:
	var selection: GFDataBatchRowSelection = GFDataBatchRowSelection.new()
	var count: int = candidates.size()
	if _reject_limits(
		selection,
		count,
		flags.size(),
		flags.size() + 8 * count
	):
		return selection
	if uses_native():
		var value: Variant = _backend.call(
			&"select_members",
			candidates,
			flags,
			required,
			excluded
		)
		_accept_native_rows(
			selection,
			value,
			count
		)
	else:
		selection.error = _validate_candidates(
			candidates,
			flags.size()
		)
		if selection.error == OK:
			var rows: PackedInt32Array = PackedInt32Array()
			selection.error = rows.resize(count) as Error
			if selection.error == OK:
				var kept: int = 0
				for row: int in candidates:
					var bits: int = flags[row]
					if (bits & required) == required and (bits & excluded) == 0:
						rows[kept] = row
						kept += 1
				selection.error = rows.resize(kept) as Error
				if selection.error == OK:
					selection.rows = rows
	return _finish(selection)


## 将每行归入它的有效关系键所命中的最早组。组按编号升序，组内按候选顺序，未命中行略过。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param candidates: 互异的有效物理行。
## [br]
## @param key_columns: 一至 MAX_RELATIONS 个等长整数关系列。有效键索引 key_ranks，-1 表示无关系。
## [br]
## @param key_ranks: 按键编号排列的组序。group_count 是未命中标记。
## [br]
## @param group_count: 组数，范围为零至 MAX_GROUPS。
## [br]
## @param guards: 可选的逐关系整型条件列。外层为空表示全部启用，单列为空表示该关系无条件。
## [br]
## @param excluded_values: 提供 guards 时每个关系给一个整数。条件列在该行等于此值时跳过对应关系及其键。
## [br]
## @return: 独立的分组行与半开区间偏移。
func group_first(
	candidates: PackedInt32Array,
	key_columns: Array[PackedInt32Array],
	key_ranks: PackedInt32Array,
	group_count: int,
	guards: Array[PackedInt32Array] = [],
	excluded_values: PackedInt32Array = PackedInt32Array()
) -> GFDataBatchRowSelection:
	var selection: GFDataBatchRowSelection = GFDataBatchRowSelection.new()
	var relations: int = key_columns.size()
	if (
		relations < 1
		or relations > MAX_RELATIONS
		or group_count < 0
		or group_count > MAX_GROUPS
		or key_ranks.size() > MAX_ROWS
	):
		selection.error = ERR_INVALID_PARAMETER
		return selection
	if (
		guards.size() != excluded_values.size()
		or (
			not guards.is_empty()
			and guards.size() != relations
		)
	):
		selection.error = ERR_INVALID_PARAMETER
		return selection
	var capacity: int = key_columns[0].size()
	for index: int in relations:
		if (
			key_columns[index].size() != capacity
			or (
				not guards.is_empty()
				and not guards[index].is_empty()
				and guards[index].size() != capacity
			)
		):
			selection.error = ERR_INVALID_PARAMETER
			return selection
	var count: int = candidates.size()
	if _reject_limits(
		selection,
		count,
		capacity,
		capacity + 12 * count + 16 * (group_count + 1)
	):
		return selection
	if uses_native():
		var value: Variant = _backend.call(
			&"group_first",
			candidates,
			key_columns,
			key_ranks,
			group_count,
			guards,
			excluded_values
		)
		if value is Array:
			var columns: Array = value
			if (
				columns.size() == 2
				and columns[0] is PackedInt32Array
				and columns[1] is PackedInt32Array
			):
				var rows: PackedInt32Array = columns[0]
				var offsets: PackedInt32Array = columns[1]
				if (
					rows.size() <= count
					and offsets.size() == group_count + 1
					and offsets[0] == 0
					and offsets[group_count] == rows.size()
				):
					selection.rows = rows
					selection.offsets = offsets
					return _finish(selection)
		selection.error = _native_error(value)
	else:
		selection.error = _group_script(
			selection,
			candidates,
			key_columns,
			key_ranks,
			group_count,
			guards,
			excluded_values
		)
	return _finish(selection)


## 每组选择配额内的行。先比较有符号整数优先级，再比较完整有符号 64 位平局身份，最后比较源行号，三者都以较小者优先。结果按源行顺序输出。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param groups: 每个可见源行的稠密组号，对应 budgets 的索引。
## [br]
## @param budgets: 逐组非负配额。零配额产生空组。
## [br]
## @param priorities: 与 groups 等长的优先级列。
## [br]
## @param tie_ids: 与 groups 等长的完整业务身份列，允许负数及重复值。
## [br]
## @return: 入选行在本次紧凑输入中的下标。如果输入来自原批次的部分行，采集原批次前须通过调用方保留的行映射转回物理行。
func select_ranked(
	groups: PackedInt32Array,
	budgets: PackedInt32Array,
	priorities: PackedInt64Array,
	tie_ids: PackedInt64Array
) -> GFDataBatchRowSelection:
	var selection: GFDataBatchRowSelection = GFDataBatchRowSelection.new()
	var count: int = groups.size()
	if (
		budgets.size() > MAX_GROUPS
		or priorities.size() != count
		or tie_ids.size() != count
	):
		selection.error = ERR_INVALID_PARAMETER
		return selection
	if _reject_limits(
		selection,
		count,
		count,
		16 * count + 16 * (budgets.size() + 1)
	):
		return selection
	if uses_native():
		var value: Variant = _backend.call(
			&"select_ranked",
			groups,
			budgets,
			priorities,
			tie_ids
		)
		_accept_native_rows(
			selection,
			value,
			count
		)
	else:
		selection.error = _rank_script(
			selection,
			groups,
			budgets,
			priorities,
			tie_ids
		)
	return _finish(selection)


# --- 私有/辅助方法 ---

## 有效前缀和物理列均受行数限制。预算独立于输入的所有权及后端。
## [br]
## @api private
func _reject_limits(
	selection: GFDataBatchRowSelection,
	count: int,
	capacity: int,
	needed: int
) -> bool:
	if count > MAX_ROWS or capacity > MAX_ROWS:
		selection.error = ERR_INVALID_PARAMETER
	elif needed > _work_bytes:
		selection.error = ERR_OUT_OF_MEMORY
	return selection.error != OK


## 只有完全成功的结果绑定到当前来源修订。
## [br]
## @api private
func _finish(selection: GFDataBatchRowSelection) -> GFDataBatchRowSelection:
	if selection.error == OK:
		selection._source_revision = _revision
	return selection


## 原生服务只传播协议定义的错误值，其他返回形状统一视为协议失败。
## [br]
## @api private
static func _native_error(value: Variant) -> Error:
	if value is int and value in [
		ERR_INVALID_PARAMETER,
		ERR_INVALID_DATA,
		ERR_OUT_OF_MEMORY,
	]:
		var code: int = value
		return code as Error
	return FAILED


## 检查可信后端返回值的类型和长度，后端通过独立差分验证逐行语义。
## [br]
## @api private
static func _accept_native_rows(
	selection: GFDataBatchRowSelection,
	value: Variant,
	count: int
) -> void:
	if value is PackedInt32Array:
		var rows: PackedInt32Array = value
		if rows.size() <= count:
			selection.rows = rows
			return
	selection.error = _native_error(value)


## 按物理容量分配有界标记，一次验证候选范围及唯一性。
## [br]
## @api private
static func _validate_candidates(candidates: PackedInt32Array, capacity: int) -> Error:
	var seen: PackedByteArray = PackedByteArray()
	if seen.resize(capacity) != OK:
		return ERR_OUT_OF_MEMORY
	for row: int in candidates:
		if (
			row < 0
			or row >= capacity
			or seen[row] != 0
		):
			return ERR_INVALID_DATA
		seen[row] = 1
	return OK


## 关系逐列扫描，先记候选的最早组，再用稳定计数分组写入连续行号。
## [br]
## @api private
static func _group_script(
	selection: GFDataBatchRowSelection,
	candidates: PackedInt32Array,
	keys: Array[PackedInt32Array],
	ranks: PackedInt32Array,
	group_count: int,
	guards: Array[PackedInt32Array],
	excluded: PackedInt32Array
) -> Error:
	var valid: Error = _validate_candidates(
		candidates,
		keys[0].size()
	)
	if valid != OK:
		return valid
	for rank: int in ranks:
		if rank < 0 or rank > group_count:
			return ERR_INVALID_DATA
	var earliest: PackedInt32Array = PackedInt32Array()
	var offsets: PackedInt32Array = PackedInt32Array()
	if earliest.resize(candidates.size()) != OK or offsets.resize(group_count + 1) != OK:
		return ERR_OUT_OF_MEMORY
	earliest.fill(group_count)
	for relation: int in keys.size():
		var column: PackedInt32Array = keys[relation]
		var guard: PackedInt32Array = guards[relation] if not guards.is_empty() else PackedInt32Array()
		var gated: bool = not guard.is_empty()
		var skip: int = excluded[relation] if gated else 0
		for i: int in candidates.size():
			var row: int = candidates[i]
			if gated and guard[row] == skip:
				continue
			var key: int = column[row]
			if key < -1 or key >= ranks.size():
				return ERR_INVALID_DATA
			if key >= 0:
				earliest[i] = mini(
					earliest[i],
					ranks[key]
				)
	for rank: int in earliest:
		if rank < group_count:
			offsets[rank + 1] += 1
	for group: int in group_count:
		offsets[group + 1] += offsets[group]
	var cursor: PackedInt32Array = offsets.duplicate()
	var rows: PackedInt32Array = PackedInt32Array()
	if cursor.size() != offsets.size() or rows.resize(offsets[group_count]) != OK:
		return ERR_OUT_OF_MEMORY
	for i: int in candidates.size():
		var group: int = earliest[i]
		if group < group_count:
			rows[cursor[group]] = candidates[i]
			cursor[group] += 1
	selection.rows = rows
	selection.offsets = offsets
	return OK


## 先稳定计数分组，只对超额组求排名截点。最后一次顺序扫描恢复源行序。
## [br]
## @api private
static func _rank_script(
	selection: GFDataBatchRowSelection,
	groups: PackedInt32Array,
	budgets: PackedInt32Array,
	priorities: PackedInt64Array,
	ids: PackedInt64Array
) -> Error:
	for budget: int in budgets:
		if budget < 0:
			return ERR_INVALID_DATA
	var offsets: PackedInt32Array = PackedInt32Array()
	if offsets.resize(budgets.size() + 1) != OK:
		return ERR_OUT_OF_MEMORY
	for group: int in groups:
		if group < 0 or group >= budgets.size():
			return ERR_INVALID_DATA
		offsets[group + 1] += 1
	var kept: int = 0
	for group: int in budgets.size():
		kept += mini(
			offsets[group + 1],
			budgets[group]
		)
		offsets[group + 1] += offsets[group]
	if kept == 0:
		return OK
	var rows: PackedInt32Array = PackedInt32Array()
	if kept == groups.size():
		if rows.resize(kept) != OK:
			return ERR_OUT_OF_MEMORY
		for row: int in kept:
			rows[row] = row
		selection.rows = rows
		return OK
	var cursor: PackedInt32Array = offsets.duplicate()
	var indices: PackedInt32Array = PackedInt32Array()
	var mask: PackedByteArray = PackedByteArray()
	if (
		cursor.size() != offsets.size()
		or indices.resize(groups.size()) != OK
		or mask.resize(groups.size()) != OK
	):
		return ERR_OUT_OF_MEMORY
	for row: int in groups.size():
		var group: int = groups[row]
		indices[cursor[group]] = row
		cursor[group] += 1
	for group: int in budgets.size():
		var limit: int = budgets[group]
		if limit == 0:
			continue
		var begin: int = offsets[group]
		var end: int = offsets[group + 1]
		if end - begin <= limit:
			for index: int in range(begin, end):
				mask[indices[index]] = 1
		else:
			var status: Error = _mark_cutoff(
				indices,
				begin,
				end,
				limit,
				priorities,
				ids,
				mask
			)
			if status != OK:
				return status
	if rows.resize(kept) != OK:
		return ERR_OUT_OF_MEMORY
	var out_index: int = 0
	for row: int in groups.size():
		if mask[row] != 0:
			rows[out_index] = row
			out_index += 1
	selection.rows = rows
	return OK


## 复用一列临时数值，先排序优先级，再仅对截点内的平局身份排序。两项都相同的行按原顺序消费余量。
## [br]
## @api private
static func _mark_cutoff(
	indices: PackedInt32Array,
	begin: int,
	end: int,
	limit: int,
	priorities: PackedInt64Array,
	ids: PackedInt64Array,
	mask: PackedByteArray
) -> Error:
	var values: PackedInt64Array = PackedInt64Array()
	if values.resize(end - begin) != OK:
		return ERR_OUT_OF_MEMORY
	for index: int in range(begin, end):
		values[index - begin] = priorities[indices[index]]
	values.sort()
	var cutoff: int = values[limit - 1]
	var remaining: int = limit
	var tied: int = 0
	for index: int in range(begin, end):
		var row: int = indices[index]
		if priorities[row] < cutoff:
			mask[row] = 1
			remaining -= 1
		elif priorities[row] == cutoff:
			values[tied] = ids[row]
			tied += 1
	var tie_cutoff: int = 0
	if tied > remaining:
		if values.resize(tied) != OK:
			return ERR_OUT_OF_MEMORY
		values.sort()
		tie_cutoff = values[remaining - 1]
		remaining -= values.bsearch(tie_cutoff)
	else:
		for index: int in range(begin, end):
			var row: int = indices[index]
			if priorities[row] == cutoff:
				mask[row] = 1
		return OK
	for index: int in range(begin, end):
		var row: int = indices[index]
		if priorities[row] == cutoff:
			if ids[row] < tie_cutoff:
				mask[row] = 1
			elif ids[row] == tie_cutoff and remaining > 0:
				mask[row] = 1
				remaining -= 1
	return OK
