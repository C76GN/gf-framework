extends SceneTree


func _initialize() -> void:
	for extension: String in ["tres", "res"]:
		var original: String = FileAccess.get_file_as_string("user://original-" + extension + "-uid.txt")
		var destination: String = "res://generated/uid-regression/database." + extension
		if not original.begins_with("uid://") or not ResourceLoader.exists(original):
			quit(1)
			return
		var loaded: Resource = ResourceLoader.load(original)
		if not loaded is GFConfigDatabaseResource:
			quit(1)
			return
		var database: GFConfigDatabaseResource = loaded
		if database.resource_path != destination or database.get_table_resource(&"items") == null:
			quit(1)
			return
	quit(0)
