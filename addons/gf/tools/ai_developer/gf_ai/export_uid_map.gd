# 手动导出项目的 Godot UID 映射，供外部只读审计使用。
# @api private
# @layer tools/ai_developer
extends SceneTree


# --- 常量 ---

## 导入状态只取摘要，缓存格式由引擎处理。
## [br]
## @api private
const _CACHE: String = "res://.godot/uid_cache.bin"

## 供外部工具读取的临时映射。
## [br]
## @api private
const _OUTPUT: String = "res://.godot/gf_uid_map.json"

## 单次遍历的目录项上限。
## [br]
## @api private
const _MAX_ENTRIES: int = 100_000

## 与工具的 JSON 读取上限一致。
## [br]
## @api private
const _MAX_BYTES: int = 16 * 1024 * 1024


# --- 私有/辅助方法 ---

## 编辑器模式逐个读取资源的 UID，运行时缓存只保留冲突路径之一。
## [br]
## @api private
func _initialize() -> void:
	if not Engine.is_editor_hint():
		printerr("UID export requires --headless --editor --script.")
		quit(1)
		return
	await process_frame
	var filesystem: EditorFileSystem = EditorInterface.get_resource_filesystem()
	while filesystem.is_scanning() or filesystem.is_importing():
		await process_frame
	if not _export():
		printerr("UID export failed. Check project paths and run Godot --headless --import first.")
		quit(1)
		return
	quit()


## 导出前后核对工程和导入状态，再替换完整文件。
## [br]
## @api private
func _export() -> bool:
	var project_dir: DirAccess = DirAccess.open("res://")
	if (
		project_dir == null
		or project_dir.is_link(".godot")
		or project_dir.is_link("project.godot")
		or project_dir.is_link(_CACHE)
	):
		return false
	var cache: String = FileAccess.get_sha256(_CACHE)
	var project: String = FileAccess.get_sha256("res://project.godot")
	if cache.is_empty() or project.is_empty():
		return false
	var entries: Dictionary = {}
	if (
		not _collect(entries)
		or FileAccess.get_sha256(_CACHE) != cache
		or FileAccess.get_sha256("res://project.godot") != project
	):
		return false
	var version: Dictionary = Engine.get_version_info()
	var payload: String = JSON.stringify(
		{
			"schema_version": 1,
			"godot_version": "%s.%s.%s"
			% [
				version["major"],
				version["minor"],
				version["patch"],
			],
			"project_sha256": project,
			"cache_sha256": cache,
			"entries": entries,
		}
	)
	if payload.to_utf8_buffer().size() > _MAX_BYTES:
		return false
	var temporary: String = (
		"%s.%s.tmp"
		% [_OUTPUT, OS.get_process_id()]
	)
	if (
		project_dir.is_link(_OUTPUT)
		or project_dir.is_link(temporary)
		or FileAccess.file_exists(temporary)
	):
		return false
	var output: FileAccess = FileAccess.open(temporary, FileAccess.WRITE)
	if output == null:
		return false
	var written: bool = output.store_string(payload)
	output.close()
	if not written or DirAccess.rename_absolute(temporary, _OUTPUT) != OK:
		var _cleanup: Error = DirAccess.remove_absolute(temporary)
		return false
	print(
		"Exported %d UID mappings to %s"
		% [entries.size(), _OUTPUT]
	)
	return true


## 双向核对 UID 归属。重复或无法核实的映射保留为未决。
## [br]
## @api private
func _collect(entries: Dictionary) -> bool:
	var pending: Array[String] = ["res://"]
	var remaining: int = _MAX_ENTRIES
	while not pending.is_empty():
		var folder: String = pending[-1]
		pending.remove_at(pending.size() - 1)
		var directory: DirAccess = DirAccess.open(folder)
		if directory == null:
			return false
		if FileAccess.file_exists(folder.path_join(".gdignore")):
			continue
		for leaf: String in ResourceLoader.list_directory(folder):
			remaining -= 1
			if remaining < 0:
				return false
			if leaf.begins_with(".") or directory.is_link(leaf.trim_suffix("/")):
				continue
			var path: String = folder.path_join(leaf)
			if leaf.ends_with("/"):
				pending.append(path)
				continue
			if directory.is_link(leaf + ".uid") or directory.is_link(leaf + ".import"):
				continue
			var id: int = ResourceLoader.get_resource_uid(path)
			if id == ResourceUID.INVALID_ID:
				continue
			var uid: String = ResourceUID.id_to_text(id)
			if (
				entries.has(uid)
				or not ResourceUID.has_id(id)
				or ResourceUID.get_id_path(id) != path
			):
				entries[uid] = null
				continue
			entries[uid] = {
				"path": path,
				"source": FileAccess.get_sha256(path),
				"uid": _optional_hash(path + ".uid"),
				"import": _optional_hash(path + ".import"),
			}
	return true


## 记录可选的 UID 或导入旁车文件。
## [br]
## @api private
func _optional_hash(path: String) -> String:
	return FileAccess.get_sha256(path) if FileAccess.file_exists(path) else ""
