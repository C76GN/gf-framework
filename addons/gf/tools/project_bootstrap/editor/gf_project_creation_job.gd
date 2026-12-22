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

## 发布任务只接收目录字符串，不持有页面或插件。
## [br]
## @api private
const _GENERATOR = preload("res://addons/gf/tools/project_bootstrap/gf_project_bootstrap_generator.gd")


# --- 私有变量 ---

## 仅由编辑器主线程启动和回收。
## [br]
## @api private
var _worker: Thread = Thread.new()


# --- Godot 回调方法 ---

## 正常运行时只回收已结束的线程。
## [br]
## @api private
func _process(_delta: float) -> void:
	if not _worker.is_alive():
		_finish()
		queue_free()


## 真正退出编辑器时等发布收尾，不能带着未完成的写入退出。
## [br]
## @api private
func _exit_tree() -> void:
	if _worker.is_started():
		_finish()


# --- 框架内部方法 ---

## 提交一次独立项目创建。
## [br]
## @api framework_internal
## [br]
## @param directory: 用户选择的空目录。
## [br]
## @return 工作线程成功启动时返回 true。
func start(directory: String) -> bool:
	return _worker.start(_GENERATOR.create.bind("project", directory)) == OK


# --- 私有/辅助方法 ---

## 页面离开后仍将结果和需人工复核的位置交给编辑器输出。
## [br]
## @api private
func _finish() -> void:
	var report: Dictionary = _worker.wait_to_finish()
	if completed.get_connections().is_empty() or not is_inside_tree():
		print("GF Project Bootstrap ", report)
	else:
		completed.emit(report)
