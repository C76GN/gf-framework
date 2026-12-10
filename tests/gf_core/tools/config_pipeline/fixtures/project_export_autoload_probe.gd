# 只在隔离工作台项目安装，用于确认制作入口未启动运行时 Autoload。
extends Node


# --- 常量 ---

## 编译代次标记。每次 GDScript 重编译都会创建新的只读数组。
## [br]
## @api private
const _PROJECT_EXPORT_AUTOLOAD_PROBE_UNIT: Array[StringName] = []


# --- Godot 生命周期方法 ---

## 记录本编译单元的执行来源，供制作工具按需核验。
## [br]
## @api private
static func _static_init() -> void:
	GFCompiledScriptSource.capture(_static_init, &"_PROJECT_EXPORT_AUTOLOAD_PROBE_UNIT")


func _enter_tree() -> void:
	var marker: FileAccess = FileAccess.open("user://runtime_autoload_started", FileAccess.WRITE)
	if marker != null:
		var _stored: bool = marker.store_string(str(OS.get_process_id()))
		marker.close()
