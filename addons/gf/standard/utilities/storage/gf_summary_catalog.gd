## GFSummaryCatalog: 在独立命名的记录上枚举、投影和缓存有界摘要。
##
## 每个实例绑定一组来源和投影回调，所有目录调用在同一拥有线程上执行。回调可以挂起。
## 新刷新使旧刷新失效，已经发出的来源操作可以结束，只有最新的完整结果会替换已发布快照。
## [br]
## @api public
## [br]
## @category runtime_service
## [br]
## @since unreleased
class_name GFSummaryCatalog
extends RefCounted


# --- 私有变量 ---

## 填充单次类型化枚举的项目回调。
## [br]
## @api private
var _enumerate: Callable

## 项目提供的读取和摘要投影回调。
## [br]
## @api private
var _read_summary: Callable

## 每份结果的最大条目数。
## [br]
## @api private
var _row_limit: int

## 每份结果中保留的摘要字节总量。
## [br]
## @api private
var _byte_limit: int

## 当前刷新身份，同时持有有界的来源顺序与版本。
## [br]
## @api private
var _active: GFSummaryCatalogListing

## 按来源顺序收集的当前刷新结果。
## [br]
## @api private
var _pending: Dictionary[String, Dictionary] = {}

## 当前刷新已接收的摘要字节数。
## [br]
## @api private
var _pending_bytes: int = 0

## 最近一次完整发布的行，同时用作已核验版本的索引。
## [br]
## @api private
var _published: Dictionary[String, Dictionary] = {}

## 已发布的摘要字节数。
## [br]
## @api private
var _published_bytes: int = 0

## 区分尚未发布和已经发布的完整空列表。
## [br]
## @api private
var _has_snapshot: bool = false


# --- 公共方法 ---

## 为固定来源和投影创建目录。项目可以使用存储查询、普通文件或内存记录。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param enumerate_keys: 接受 GFSummaryCatalogListing 并返回 Error 的回调。成功空集合返回 OK。
## [br]
## @param read_summary: 接受 key: String、remaining_bytes: int，返回成功摘要、非 OK 的 Error 或 null 表示预算不足。可在同一拥有线程恢复异步读取。
## [br]
## @schema read_summary: 成功返回含 summary: PackedByteArray 与可选 revision: String 的 Dictionary。revision 应来自实际读到的内容。编码和内容校验由项目决定。
## [br]
## @param max_rows: 每次刷新最多保留的记录数，必须为正整数。
## [br]
## @param max_summary_bytes: 每次刷新最多保留的摘要载荷总字节数，必须为正整数。
## [br]
## @return: 配置有效时返回新目录，否则返回 null。
static func create(
	enumerate_keys: Callable,
	read_summary: Callable,
	max_rows: int = 256,
	max_summary_bytes: int = 1048576
) -> GFSummaryCatalog:
	if (
		not enumerate_keys.is_valid()
		or not read_summary.is_valid()
		or max_rows <= 0
		or max_summary_bytes <= 0
	):
		return null
	var catalog: GFSummaryCatalog = GFSummaryCatalog.new()
	catalog._enumerate = enumerate_keys
	catalog._read_summary = read_summary
	catalog._row_limit = max_rows
	catalog._byte_limit = max_summary_bytes
	return catalog


## 刷新摘要，按照枚举顺序串行读取。相同的非空已核验版本复用缓存。
## 即使来源为空或不完整，也区分枚举成功、失败和被更新的刷新替代。打开条目时项目仍应重读正文。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @return: 当前调用的独立结果，来源可能挂起时调用方应 await。
## [br]
## @schema return: Dictionary，含 status: String、error: int、summary_bytes: int、rows: Array[Dictionary]。status 为 complete、incomplete、failed、cancelled。行含 key: String、status: String (checked/cached/unreadable)、summary: PackedByteArray、revision: String、error: int。只有 complete 发布。failed 和 cancelled 的行为空。
func refresh() -> Dictionary:
	var _cancelled: bool = cancel_refresh()
	if not _enumerate.is_valid() or not _read_summary.is_valid():
		return _result("failed", ERR_UNCONFIGURED)
	var listing: GFSummaryCatalogListing = GFSummaryCatalogListing.new(_row_limit)
	_active = listing
	var outcome: Variant = await _enumerate.call(listing)
	if _active != listing:
		return _result("cancelled", ERR_SKIP)
	var enumeration: Dictionary = listing.seal_for_framework()
	var error: int = enumeration.error
	if not outcome is int:
		error = ERR_INVALID_DATA
	elif outcome != OK:
		error = outcome
	if error != OK:
		_release_refresh()
		return _result("failed", error)
	var keys: Array[String] = enumeration["keys"]
	var revisions: Dictionary[String, String] = enumeration["revisions"]
	var complete: bool = enumeration.complete
	for key: String in keys:
		var row: Dictionary = _cached_row(
			key,
			revisions[key]
		)
		var remaining: int = _byte_limit - _pending_bytes
		if row.is_empty():
			if not _read_summary.is_valid():
				_release_refresh()
				return _result("failed", ERR_UNAVAILABLE)
			var projection: Variant = await _read_summary.call(key, remaining)
			if _active != listing:
				return _result("cancelled", ERR_SKIP)
			if projection == null:
				complete = false
				break
			row = _projected_row(
				key,
				projection,
				remaining
			)
		if row.is_empty():
			complete = false
			break
		var payload: PackedByteArray = row.summary
		if payload.size() > remaining:
			complete = false
			break
		_pending[key] = row
		_pending_bytes += payload.size()
	var result: Dictionary
	if complete:
		_published = _pending
		_pending = {}
		_published_bytes = _pending_bytes
		_has_snapshot = true
		result = get_snapshot()
	else:
		result = _result(
			"incomplete",
			OK,
			_pending,
			_pending_bytes
		)
	_release_refresh()
	return result


## 使活动刷新失效并释放暂存行。已经开始的来源读取在完成时收到 cancelled 结果。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @return: 有刷新被取消时返回 true。
func cancel_refresh() -> bool:
	if _active == null:
		return false
	_release_refresh()
	return true


## 取得最近完整刷新发布的独立快照。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @return: 首次发布前为 unavailable，成功发布空集合也会返回 complete。
## [br]
## @schema return: Dictionary，含 status: String、error: int、summary_bytes: int 与 rows: Array[Dictionary]。行结构与 refresh 相同。
func get_snapshot() -> Dictionary:
	if not _has_snapshot:
		return _result("unavailable", ERR_UNAVAILABLE)
	return _result(
		"complete",
		OK,
		_published,
		_published_bytes
	)


# --- 私有/辅助方法 ---

## 释放本次刷新枚举与暂存行，只有已经发布的快照继续参与后续缓存。
## [br]
## @api private
func _release_refresh() -> void:
	_active.discard_for_framework()
	_active = null
	_pending.clear()
	_pending_bytes = 0


## 只有相同来源与投影下、与本次枚举相符的已验证版本可以跳过读取。
## [br]
## @api private
func _cached_row(key: String, revision: String) -> Dictionary:
	if revision.is_empty() or not _published.has(key):
		return {}
	var previous: Dictionary = _published[key]
	if previous.revision != revision or previous.error != OK:
		return {}
	var row: Dictionary = previous.duplicate()
	row.status = "cached"
	return row


## 验证投影协议并复制预算内的载荷。空字典表示本次总量已不足，读取失败则保留为可见行。
## [br]
## @api private
static func _projected_row(
	key: String,
	projection: Variant,
	remaining: int
) -> Dictionary:
	var error: int = ERR_INVALID_DATA
	if projection is int and projection != OK:
		error = projection
	elif projection is Dictionary:
		var projected: Dictionary = projection
		var data: Variant = projected.get("summary")
		var revision: Variant = projected.get("revision", "")
		if data is PackedByteArray and revision is String:
			var bytes: PackedByteArray = data
			if bytes.size() > remaining:
				return {}
			return {
				"key": key,
				"status": "checked",
				"summary": bytes.duplicate(),
				"revision": revision,
				"error": OK,
			}
	return {
		"key": key,
		"status": "unreadable",
		"summary": PackedByteArray(),
		"revision": "",
		"error": error,
	}


## 复制交付给调用方的行与可变二进制数据，隔离内部缓存。
## [br]
## @api private
static func _result(
	status: String,
	error: int,
	by_key: Dictionary[String, Dictionary] = {},
	summary_bytes: int = 0
) -> Dictionary:
	var rows: Array[Dictionary] = []
	for key: String in by_key:
		var row: Dictionary = by_key[key].duplicate()
		var bytes: PackedByteArray = row.summary
		row.summary = bytes.duplicate()
		rows.append(row)
	return {
		"status": status,
		"error": error,
		"summary_bytes": summary_bytes,
		"rows": rows,
	}
