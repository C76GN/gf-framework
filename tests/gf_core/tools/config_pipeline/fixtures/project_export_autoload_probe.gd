# 只在隔离工作台项目安装，用于确认制作入口未启动运行时 Autoload。
extends Node


func _enter_tree() -> void:
	var marker: FileAccess = FileAccess.open("user://runtime_autoload_started", FileAccess.WRITE)
	if marker != null:
		var _stored: bool = marker.store_string(str(OS.get_process_id()))
		marker.close()
