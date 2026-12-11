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

## 已检查的槽位数。
## [br]
## @api private
var _offset: int = 0

## 已完成枚举的终态。
## [br]
## @api private
var _done: bool = false


# --- 公共方法 ---

## 推进一次枚举，画布变更或被释放时返回 stale。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param max_checked: 本页最多检查的记录数，1 至 65536。
## [br]
## @param max_results: 本页最多返回的 ID 数，1 至 16384。
## [br]
## @return: 本次独立的枚举页。
## [br]
## @schema return: Dictionary，status 为 more、done、stale 或 invalid_budget，examined 为本页检查量，ids 为 PackedStringArray。
func read_page(max_checked: int = 256, max_results: int = 128) -> Dictionary:
	if (
		max_checked < 1
		or max_checked > 65536
		or max_results < 1
		or max_results > 16384
	):
		return {
			"status": &"invalid_budget",
			"examined": 0,
			"ids": PackedStringArray(),
		}
	if _done:
		return {
			"status": &"done",
			"examined": 0,
			"ids": PackedStringArray(),
		}
	if not _reader.is_valid():
		return {
			"status": &"stale",
			"examined": 0,
			"ids": PackedStringArray(),
		}
	var page: Dictionary = _reader.call(
		_offset,
		max_checked,
		max_results
	)
	_offset += GFVariantData.get_option_int(page, "examined")
	_done = page.status == &"done"
	return page


# --- 框架内部方法 ---

## 在首次使用前绑定画布提供的只读分页函数。
## [br]
## @api framework_internal
## [br]
## @layer standard/utilities/spatial_canvas
## [br]
## @param reader: 输入槽位、检查量、返回量，返回枚举页。
func bind_for_framework(reader: Callable) -> void:
	if _reader.is_null():
		_reader = reader
