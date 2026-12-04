## GFSummaryCatalogListing: 单次摘要目录枚举的有界收集器。
##
## 枚举回调按展示顺序写入项目拥有的稳定字符串键。可选 revision 是该键当前内容的版本凭据。
## 枚举结束或刷新被替代后，收集器停止接收条目。
## [br]
## @api public
## [br]
## @category runtime_handle
## [br]
## @since unreleased
class_name GFSummaryCatalogListing
extends RefCounted


# --- 私有变量 ---

## 枚举阶段最多保留的条目数。
## [br]
## @api private
var _limit: int

## 按来源顺序排列，用普通字符串保留调用方身份。
## [br]
## @api private
var _keys: Array[String] = []

## 用同一份索引检查重复键并保存可选的版本。
## [br]
## @api private
var _revisions: Dictionary[String, String] = {}

## 当前枚举是否仍在接收该来源的键。
## [br]
## @api private
var _accepting: bool = true

## 来源完整且没有条目因数量上限被省略。
## [br]
## @api private
var _complete: bool = true

## 首个使枚举失效的错误。
## [br]
## @api private
var _error: Error = OK


# --- Godot 生命周期方法 ---

## 固定本次枚举的数量预算。
## [br]
## @api private
func _init(limit: int = 256) -> void:
	_limit = limit
	if limit <= 0:
		_error = ERR_INVALID_PARAMETER


# --- 公共方法 ---

## 取得来源查询可用的行数上限。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @return: 最大行数，可用于有界来源的分页或查询参数。
func get_limit() -> int:
	return _limit


## 添加一个稳定逻辑键，保留来源顺序。键的内容不作为文件路径解释。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param key: 非空且在本次枚举内唯一的字符串。
## [br]
## @param revision: 可选的内容版本。空值表示本行应重新读取。
## [br]
## @return: 已接收返回 true。超限会标记不完整，空键或重复键会使整次枚举失败。
func add(key: String, revision: String = "") -> bool:
	if not _accepting or _error != OK:
		return false
	if key.is_empty() or _revisions.has(key):
		_error = ERR_INVALID_DATA
		return false
	if _keys.size() >= _limit:
		_complete = false
		return false
	_keys.append(key)
	_revisions[key] = revision
	return true


## 来源省略了查询范围内的记录时显式声明截断，可用于分页或存储查询返回的完整性标志。
## [br]
## @api public
## [br]
## @since unreleased
func mark_incomplete() -> void:
	if _accepting:
		_complete = false


# --- 框架内部方法 ---

## 停止接收并返回当前刷新的来源顺序与版本。
## [br]
## @api framework_internal
## [br]
## @return: 枚举结果，仅由当前目录读取。
## [br]
## @schema return: Dictionary，包含 keys: Array[String]、revisions: Dictionary[String, String]、complete: bool 与 error: Error。
func seal_for_framework() -> Dictionary:
	_accepting = false
	return {
		"keys": _keys,
		"revisions": _revisions,
		"complete": _complete,
		"error": _error,
	}


## 撤销写入并释放已封存视图共享的集合，使挂起的旧扫描不再保留整批键。
## [br]
## @api framework_internal
func discard_for_framework() -> void:
	_accepting = false
	_keys.clear()
	_revisions.clear()
