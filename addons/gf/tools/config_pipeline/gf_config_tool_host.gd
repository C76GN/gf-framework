# 独立制作进程的入口。只修改子进程内的启动设置，不保存项目设置。
extends SceneTree


# --- Godot 生命周期方法 ---

func _init() -> void:
	for property: Dictionary in ProjectSettings.get_property_list():
		var key: String = property.name
		if key.begins_with("autoload/"):
			ProjectSettings.set_setting(key, null)
