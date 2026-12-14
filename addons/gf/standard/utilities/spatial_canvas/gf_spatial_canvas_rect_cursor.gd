## 在固定画布索引修订上分步枚举可见条目。每个游标独立消费，未完成的空页仍可继续。
## [br]
## @api public
## [br]
## @category runtime_handle
## [br]
## @since unreleased
class_name GFSpatialCanvasRectCursor
extends RefCounted


# --- 私有变量 ---

## 绑定源画布、区域与修订；画布释放后自动失效。
## [br]
## @api private
var _reader: Callable = Callable()

## 累计检查的条目数，线扫以此作为下一槽位。
## [br]
## @api private
var _offset: int = 0

## 已完成枚举的终态。
## [br]
## @api private
var _done: bool = false


# --- 公共方法 ---

## 推进一次无序枚举。条目变更或画布被释放后，未完成的游标返回 stale，应丢弃已有结果。
## more 页允许为空。非法预算不改变进度。完成后再次读取返回空的 done 页。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param max_work: 本页最多访问的节点与条目总数，1 至 65536。
## [br]
## @param max_results: 本页最多返回的 ID 数，1 至 16384。
## [br]
## @return: 本次独立的枚举页。
## [br]
## @schema return: Dictionary，status 为 more、done、stale 或 invalid_budget，nodes_visited 与 items_examined 分别为本页访问的节点和条目数，两者之和不超过 max_work，ids 为 PackedStringArray。
func read_page(max_work: int = 256, max_results: int = 128) -> Dictionary:
	if (
		max_work < 1
		or max_work > 65536
		or max_results < 1
		or max_results > 16384
	):
		return _empty_page(&"invalid_budget")
	if _done:
		return _empty_page(&"done")
	if not _reader.is_valid():
		return _empty_page(&"stale")
	var page: Dictionary = _reader.call(
		_offset,
		max_work,
		max_results
	)
	if page.is_empty():
		return _empty_page(&"stale")
	_offset += GFVariantData.get_option_int(page, "items_examined")
	_done = page.status == &"done"
	return page


# --- 框架内部方法 ---

## 在首次使用前绑定画布提供的只读分页函数。
## [br]
## @api framework_internal
## [br]
## @layer standard/utilities/spatial_canvas
## [br]
## @param reader: 输入累计检查的条目数、检查量、返回量。失效返回空字典。
func bind_for_framework(reader: Callable) -> void:
	if _reader.is_null():
		_reader = reader


# --- 私有/辅助方法 ---

## 没有推进遍历时也保持统一的枚举页结构。
## [br]
## @api private
func _empty_page(status: StringName) -> Dictionary:
	return {
		"status": status,
		"nodes_visited": 0,
		"items_examined": 0,
		"ids": PackedStringArray(),
	}
