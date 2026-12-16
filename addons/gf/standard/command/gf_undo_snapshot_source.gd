## GFUndoSnapshotSource: 跨帧捕获的独占输入。交出整个无环图及其嵌套引用的写权限，收回前调用方不得再通过任何别名写入。
## [br]
## @api public
## [br]
## @category runtime_handle
## [br]
## @since 13.0.0
class_name GFUndoSnapshotSource
extends RefCounted


# --- 私有变量 ---

## 独占期内由来源保管的原图。
## [br]
## @api private
var _data: Variant

## 每次移交只能启动一个操作。
## [br]
## @api private
var _claim: WeakRef

## 调用方收回写权限后，旧操作永久失效。
## [br]
## @api private
var _released: bool = true


# --- 公共方法 ---

## 交出整张图的独占写权限，直到 reclaim() 前禁止通过保留的根或嵌套别名编辑。
## [br]
## @api public
## [br]
## @since 13.0.0
## [br]
## @param data: 由调用方保证独占的输入。不会在接管时遍历、冻结或深拷贝。
## [br]
## @schema data: Exclusive pure graph including all keys, values and packed arrays.
## [br]
## @return 可供一次捕获使用的独占来源。
static func take_exclusive(data: Variant) -> GFUndoSnapshotSource:
	var source: GFUndoSnapshotSource = GFUndoSnapshotSource.new()
	source._data = data
	source._released = false
	return source


## 先撤销读取资格，再把整张图交还调用方。重复收回返回 null。
## [br]
## @api public
## [br]
## @since 13.0.0
## [br]
## @return 最初移交的数据。
## [br]
## @schema return: Original graph or null after release.
func reclaim() -> Variant:
	if _released:
		return null
	# 终态通知可同步重入。先完成所有权转移，再通知原操作。
	var data: Variant = _data
	_data = null
	_released = true
	if _claim != null:
		var operation: GFUndoSnapshotOperation = _claim.get_ref()
		_claim = null
		if operation != null:
			operation.release_source_for_framework()
	return data


## 查询独占输入是否已收回。
## [br]
## @api public
## [br]
## @since 13.0.0
## [br]
## @return 收回后为 true。
func is_released() -> bool:
	return _released


# --- 框架内部方法 ---

## 为一次捕获保留独占读取资格。
## [br]
## @api framework_internal
## [br]
## @param operation: 认领本次输入的捕获操作。
## [br]
## @return 尚未认领且未被收回时返回 true。
func claim_for_framework(operation: GFUndoSnapshotOperation) -> bool:
	if _released or _claim != null:
		return false
	_claim = weakref(operation)
	return true


## 为已认领的操作提供输入。
## [br]
## @api framework_internal
## [br]
## @return 仍在保护期内的原图。
## [br]
## @schema return: Exclusively held graph.
func data_for_framework() -> Variant:
	return _data
