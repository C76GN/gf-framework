# 内存槽的一次文档快照，同时保留原始编码中用于恢复 Godot 属性的数值。
extends GFSaveStoreRead


# --- 私有变量 ---

## 入库时带有原始编码来源的分区副本。
## [br]
## @api private
var _projected: Array[GFSaveSection] = []


# --- Godot 生命周期方法 ---

## 复制文档正文并记录可供再次恢复的已编码分区。
## [br]
## @api private
## [br]
## @param document: 经过槽位用例校验的文档。
func _init(document: GFSaveDocument) -> void:
	super(
		Status.LOADED,
		document.to_dict()
	)
	for section: GFSaveSection in document.get_sections():
		if section.has_native_slot_payload_for_framework() or not section.get_storage_json_projection_for_framework().is_empty():
			_projected.append(section)


# --- 框架内部方法 ---

## 仅为仍保持原始内容的分区交接精确数值来源。
## [br]
## @api framework_internal
## [br]
## @since unreleased
## [br]
## @param document: 已经通过校验或迁移的读取结果。
func bind_document_projection_for_framework(document: GFSaveDocument) -> void:
	for source: GFSaveSection in _projected:
		var section: GFSaveSection = document.get_section(source.get_section_id())
		if section != null and section.inherit_matching_projection_for_framework(source):
			var _set: bool = document.set_section(section)
