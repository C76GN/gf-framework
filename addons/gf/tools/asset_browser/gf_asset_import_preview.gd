@tool

## GFAssetImportPreview: 隔离图片预览和单次确认状态，可独立于资产浏览器使用。
##
## 只预检可信本地文件和项目属性。项目负责解码、资源落盘、文档版本与外部副作用。
## [br]
## @api public
## [br]
## @category tool_api
## [br]
## @since unreleased
class_name GFAssetImportPreview
extends RefCounted


# --- 私有变量 ---

## 当前待确认的候选批次。
## [br]
## @api private
var _pending_import: Dictionary = {}

## 调用方可通过 discard 使旧凭证失效。
## [br]
## @api private
var _import_serial: int = 0


# --- 公共方法 ---

## 预检本地 PNG、JPEG 素材及拟写入的项目属性。只读文件头与摘要，不解码、不写磁盘。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param paths: 项目明确选择的 1 至 64 个可信本地路径。
## [br]
## @param changes: 将作为一次编辑器操作提交的属性变更。
## [br]
## @schema changes: Array[Dictionary]，格式与 GFEditorPropertyBatchCommand.configure 一致。
## [br]
## @param revision: 项目文档当前版本。
## [br]
## @return 成功后持有一份待确认预览。调用方对目标资源内部变化也应更新版本。
## [br]
## @schema return: Dictionary，含 ok，成功含 ticket、images、entries，失败含 status。
func prepare(
	paths: PackedStringArray,
	changes: Array[Dictionary],
	revision: int
) -> Dictionary:
	discard()
	var serial: int = _import_serial
	if (
		revision < 0
		or changes.is_empty()
		or changes.size() > 1024
	):
		return { "ok": false, "status": &"invalid_request" }
	var images: Dictionary = _image_versions(paths)
	if images.is_empty():
		return { "ok": false, "status": &"invalid_image" }
	var command: GFEditorPropertyBatchCommand = GFEditorPropertyBatchCommand.new().configure(changes)
	var report: Dictionary = command.validate()
	if not report.ok or serial != _import_serial:
		return { "ok": false, "status": &"unavailable" }
	var ticket: String = (
		"%d/%d"
		% [get_instance_id(), serial]
	)
	var entries: Array = report.entries
	_pending_import = {
		"command": command,
		"revision": revision,
		"ticket": ticket,
		"paths": paths.duplicate(),
		"images": images,
		"entries": entries.duplicate(true),
	}
	return {
		"ok": true,
		"ticket": ticket,
		"images": images.duplicate(true),
		"entries": entries,
	}


## 重新检查版本、源文件摘要和属性快照，匹配时将整批变更交给同一撤销会话。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param ticket: 当前预览的单次凭证。
## [br]
## @param revision: 提交时重新读取的项目文档版本。
## [br]
## @param session: 保存批量命令的会话。
## [br]
## @param context: 可选的编辑器撤销管理上下文。
## [br]
## @return 过期返回失败，匹配后返回会话提交结果。
## [br]
## @schema return: Dictionary，含 ok 和 status。
func commit(
	ticket: String,
	revision: int,
	session: GFEditorCommandSession,
	context: GFEditorToolContext = null
) -> Dictionary:
	var stale: Dictionary = { "ok": false, "status": &"stale_preview" }
	if _pending_import.is_empty() or _pending_import.ticket != ticket:
		return stale
	var pending: Dictionary = _pending_import
	_pending_import = {}
	if session == null or pending.revision != revision:
		return stale
	var command: GFEditorPropertyBatchCommand = pending.command
	var entries: Array = pending.entries
	return session.commit_property_preview(
		command,
		entries,
		context,
		_check_version.bind(_import_serial, pending)
	)


## 作废旧票据并释放待提交命令。可在取消、切换目录或关闭文档时调用。
## [br]
## @api public
## [br]
## @since unreleased
func discard() -> void:
	_pending_import.clear()
	_import_serial += 1


# --- 私有/辅助方法 ---

## 属性读取可能同步触发新预览，回调后还须检查当前代次。
## [br]
## @api private
func _check_version(serial: int, pending: Dictionary) -> bool:
	var paths: PackedStringArray = pending.paths
	return serial == _import_serial and _image_versions(paths) == pending.images


## 限量探测图片并对同一文件内容计算版本摘要。
## [br]
## @api private
static func _image_versions(paths: PackedStringArray) -> Dictionary:
	var images: Dictionary = {}
	if paths.is_empty() or paths.size() > 64:
		return {}
	var remaining: int = 128 << 20
	for path: String in paths:
		if images.has(path) or not FileAccess.file_exists(path):
			return {}
		var version: Dictionary = GFFileVersion.capture(
			path,
			mini(
				64 << 20,
				remaining
			),
			1 << 20
		)
		if not version.ok:
			return {}
		remaining -= version.size_bytes
		var prefix: PackedByteArray = version.prefix
		var header: Dictionary = GFImageHeader.probe(prefix)
		if header.status != &"ok":
			return {}
		images[path] = {
			"size": header.size,
			"format": header.format,
			"sha256": version.sha256,
			"bytes": version.size_bytes,
		}
	return images
