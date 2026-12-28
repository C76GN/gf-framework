@tool
extends Resource

# 复制时空数组的内容不变，脚本类型却变化。
@export_storage var columns: Dictionary = {}:
	set(value):
		columns = value.duplicate()
		if columns.has("rows"):
			var replacement: Array[GFConfigTableSchema] = []
			columns["rows"] = replacement
