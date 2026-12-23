@tool

# 编辑器持有独立项目的发布任务。页面只订阅结果，不持有工作线程。
extends Node


# --- 信号 ---

## 在编辑器主线程通知仍打开的页面。
## [br]
## @api framework_internal
## [br]
## @param report: 本次文件创建结果。
## [br]
## @schema report: Dictionary，含 ok:bool、status:String、path:String、retained:Array[String]。
signal completed(report: Dictionary)


# --- 常量 ---

## 发布任务只接收创建参数，不持有页面或插件。
## [br]
## @api private
const _GENERATOR = preload("res://addons/gf/tools/project_bootstrap/gf_project_bootstrap_generator.gd")


# --- 私有变量 ---

## 仅由编辑器主线程启动和回收。
## [br]
## @api private
var _worker: Thread = Thread.new()

## 只有在当前项目内添加文件才需要编辑器扫描。
## [br]
## @api private
var _refresh: bool = false


# --- Godot 回调方法 ---

## 正常运行时只回收已结束的线程。
## [br]
## @api private
func _process(_delta: float) -> void:
	if not _worker.is_alive():
		_finish(true)
		queue_free()


## 真正退出编辑器时等发布收尾，不能带着未完成的写入退出。
## [br]
## @api private
func _exit_tree() -> void:
	if _worker.is_started():
		_finish(false)


# --- 框架内部方法 ---

## 只把本次选定的值交给发布线程。文件系统刷新和页面操作留在主线程。
## [br]
## @api framework_internal
## [br]
## @param kind: 项目、模块或具体脚本角色。
## [br]
## @param directory: 选中的目标目录。
## [br]
## @param identifier: 模块或功能名称。
## [br]
## @param starter: 独立项目模板。
## [br]
## @return 工作线程成功启动时返回 true。
func start(
	kind: String,
	directory: String,
	identifier: String,
	starter: String
) -> bool:
	_refresh = kind != "project"
	return _worker.start(
		_GENERATOR.create.bind(
			kind,
			directory,
			identifier,
			starter
		)
	) == OK


# --- 私有/辅助方法 ---

## 页面离开后仍将结果和需人工复核的位置交给编辑器输出。
## [br]
## @api private
func _finish(editor_active: bool) -> void:
	var report: Dictionary = _worker.wait_to_finish()
	if (
		editor_active
		and _refresh
		and report["ok"]
	):
		EditorInterface.get_resource_filesystem().scan()
	if not editor_active or completed.get_connections().is_empty():
		print("GF Project Bootstrap ", report)
	else:
		completed.emit(report)
