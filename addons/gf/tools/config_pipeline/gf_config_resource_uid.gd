@tool
# 原生数据库的 UID 属于最终文件。命令行未必有编辑器扫描生成的路径索引。
extends RefCounted


# --- 框架内部方法 ---

## 新建项目资源才分配 UID。已有文件按磁盘身份覆盖，无法确认时返回无效值。
## [br]
## @api framework_internal
## [br]
## @param path: 规范化后的最终目标。
## [br]
## @return: 交付时应保留的 UID，或 ResourceUID.INVALID_ID。
static func for_output(path: String) -> int:
	if FileAccess.file_exists(path):
		return read(path)
	if path.begins_with("res://"):
		return ResourceUID.create_id_for_path(path)
	return ResourceUID.INVALID_ID


## 读取文件自身的身份。非编辑器进程的 get_resource_uid 只查询路径缓存，不能证明当前文件的 UID。
## [br]
## @api framework_internal
## [br]
## @param path: 原生资源的物理位置或项目路径。
## [br]
## @return: 编辑器读取或从已知原生文件头核实的 UID。未知格式拒绝推断。
static func read(path: String) -> int:
	if Engine.is_editor_hint():
		return ResourceLoader.get_resource_uid(path)
	var file: FileAccess = FileAccess.open(path, FileAccess.READ)
	if file == null:
		return ResourceUID.INVALID_ID
	match path.get_extension().to_lower():
		"tres":
			return _text_uid(file)
		"res":
			return _binary_uid(file)
	return ResourceUID.INVALID_ID


## 应用宿主确认的身份，并从暂存字节复核保存器的写入结果。
## [br]
## @api framework_internal
## [br]
## @param candidate: 当前私有暂存文件。
## [br]
## @param uid: 最终路径的预期身份。
## [br]
## @return: 写入且校验通过为 OK。
static func bind(candidate: String, uid: int) -> Error:
	if uid == ResourceUID.INVALID_ID:
		return ERR_INVALID_DATA
	var status: Error = ResourceSaver.set_uid(
		ProjectSettings.globalize_path(candidate),
		uid
	)
	if status != OK:
		return status
	return OK if read(candidate) == uid else ERR_INVALID_DATA


# --- 私有/辅助方法 ---

## 只接受保存器生成的单行资源头。不要误用后面的 ext_resource 或正文里的 uid。
## [br]
## @api private
static func _text_uid(file: FileAccess) -> int:
	var prefix: PackedByteArray = file.get_buffer(
		mini(
			file.get_length(),
			4096
		)
	)
	var end: int = prefix.find(10)
	if end < 0:
		return ResourceUID.INVALID_ID
	var header: String = prefix.slice(0, end).get_string_from_utf8().strip_edges()
	var pattern: RegEx = RegEx.create_from_string('^\\[gd_resource(?: (?:type|script_class)="[a-zA-Z_][a-zA-Z_0-9]*"| (?:format|load_steps)=[0-9]+)* uid="(uid://[a-z0-9]+)"\\]$')
	var result: RegExMatch = pattern.search(header)
	if result == null:
		return ResourceUID.INVALID_ID
	var text: String = result.get_string(1)
	var uid: int = ResourceUID.text_to_id(text)
	return uid if uid != ResourceUID.INVALID_ID and ResourceUID.id_to_text(uid) == text else ResourceUID.INVALID_ID


## Godot 4 的未压缩 RSRC 头。跳过定长版本字段、带长度的原生类名和导入元数据偏移。
## [br]
## @api private
static func _binary_uid(file: FileAccess) -> int:
	if file.get_length() < 48 or file.get_buffer(4).get_string_from_ascii() != "RSRC":
		return ResourceUID.INVALID_ID
	var endian: int = file.get_32()
	if endian > 1:
		return ResourceUID.INVALID_ID
	file.big_endian = endian == 1
	file.seek(12)
	if file.get_32() != 4:
		return ResourceUID.INVALID_ID
	file.seek(20)
	var version: int = file.get_32()
	var length: int = file.get_32()
	if (
		version < 4
		or version > 6
		or length < 1
		or length > 1024
		or file.get_length() < 48 + length
	):
		return ResourceUID.INVALID_ID
	file.seek(28 + length + 8)
	var flags: int = file.get_32()
	if not (flags & 2):
		return ResourceUID.INVALID_ID
	var uid: int = file.get_64()
	return uid if uid >= 0 and file.get_error() == OK else ResourceUID.INVALID_ID
