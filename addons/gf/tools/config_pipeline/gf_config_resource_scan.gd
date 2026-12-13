@tool
# 编辑器资源发现。已在扫描时合并后续请求，避免漏掉扫描开始后写入的路径。
extends RefCounted


# --- 私有变量 ---

## 已有请求等待当前扫描结束。
## [br]
## @api private
static var _waiting: bool = false


# --- 框架内部方法 ---

## 请求编辑器发现新目录、资源和脚本全局类型。运行时和命令行不扫描。
## [br]
## @api framework_internal
static func request() -> void:
	if not Engine.is_editor_hint() or _waiting:
		return
	var filesystem: EditorFileSystem = EditorInterface.get_resource_filesystem()
	if filesystem == null:
		return
	_waiting = true
	_scan_when_idle.call_deferred(filesystem)


## 资源扫描会重写子进程启动时读取的全局脚本类清单。包含已排队但尚未开始的扫描。
## [br]
## @api framework_internal
## [br]
## @return: 是否需要推迟下一个独立编译进程。
static func is_pending() -> bool:
	if not Engine.is_editor_hint():
		return false
	if _waiting:
		return true
	var filesystem: EditorFileSystem = EditorInterface.get_resource_filesystem()
	return filesystem != null and filesystem.is_scanning()


# --- 私有/辅助方法 ---

## 已在运行的扫描可能不会发现刚写入的文件。等它结束，再扫描这一批。
## [br]
## @api private
static func _scan_when_idle(filesystem: EditorFileSystem) -> void:
	while is_instance_valid(filesystem) and filesystem.is_scanning():
		await filesystem.get_tree().process_frame
	_waiting = false
	if is_instance_valid(filesystem):
		filesystem.scan()
