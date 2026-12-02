## 在内存中按槽位发布完整记录，适用于无磁盘会话与后端契约测试。
## [br]
## @api public
## [br]
## @category runtime_service
## [br]
## @since unreleased
class_name GFMemorySaveSlotStore
extends GFSaveSlotStore


# --- 常量 ---

## 保留内存文档及未发生变化的分区来源。
## [br]
## @api private
const _MEMORY_READ = preload("res://addons/gf/extensions/save/slots/gf_memory_save_document_read.gd")


# --- 私有变量 ---

## 每个索引关联一次提交的正文与摘要，按记录整体替换。
## [br]
## @api private
var _records: Dictionary[int, Dictionary] = {}


# --- 可重写钩子 / 虚方法 ---

## 以一次提交发布正文和摘要，失败时保留上一份完整记录。
## [br]
## @api protected
## [br]
## @since unreleased
## [br]
## @param slot_index: 槽位索引。
## [br]
## @param document: 已验证的版本化正文。
## [br]
## @param metadata: 已验证的摘要。
## [br]
## @return: 提交结果。
## [br]
## @schema metadata: 含槽位、模式和更新时间的摘要。
func _commit_slot(
	slot_index: int,
	document: GFSaveDocument,
	metadata: Dictionary
) -> Error:
	_records[slot_index] = { "document": _MEMORY_READ.new(document), "metadata": metadata.duplicate(true) }
	return OK


## 读取槽位正文并报告缺失和损坏。
## [br]
## @api protected
## [br]
## @since unreleased
## [br]
## @param slot_index: 槽位索引。
## [br]
## @return: 读取观察。
func _read_document(slot_index: int) -> GFSaveStoreRead:
	if not _records.has(slot_index):
		return GFSaveStoreRead.new(
			GFSaveStoreRead.Status.MISSING,
			{},
			ERR_FILE_NOT_FOUND,
			"Slot does not exist."
		)
	return _records[slot_index]["document"]


## 读取槽位摘要并报告缺失和损坏。
## [br]
## @api protected
## [br]
## @since unreleased
## [br]
## @param slot_index: 槽位索引。
## [br]
## @return: 读取观察。
func _read_metadata(slot_index: int) -> GFSaveStoreRead:
	if not _records.has(slot_index):
		return GFSaveStoreRead.new(
			GFSaveStoreRead.Status.MISSING,
			{},
			ERR_FILE_NOT_FOUND,
			"Slot does not exist."
		)
	return GFSaveStoreRead.new(
		GFSaveStoreRead.Status.LOADED,
		GFVariantData.get_option_dictionary(
			_records[slot_index],
			"metadata"
		)
	)


## 检查正文与摘要是否齐全。
## [br]
## @api protected
## [br]
## @since unreleased
## [br]
## @param slot_index: 槽位索引。
## [br]
## @return: 完整记录存在时为 true。
func _contains_slot(slot_index: int) -> bool:
	return _records.has(slot_index)


## 删除完整记录，报告缺失或残缺的槽位。
## [br]
## @api protected
## [br]
## @since unreleased
## [br]
## @param slot_index: 槽位索引。
## [br]
## @return: 删除结果。
func _remove_slot(slot_index: int) -> Error:
	return OK if _records.erase(slot_index) else ERR_FILE_NOT_FOUND


## 枚举正文和摘要均存在的槽位，每个索引只出现一次。
## [br]
## @api protected
## [br]
## @since unreleased
## [br]
## @return: 完整槽位的索引。
func _list_indices() -> Array[int]:
	return _records.keys()
