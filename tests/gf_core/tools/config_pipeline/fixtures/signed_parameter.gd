# 复现快照赋值时方向的符号被重置。
extends Resource


# --- 公共变量 ---

var normalize: bool = true
@export var direction: Vector2:
	set(value):
		direction = Vector2(
			value.x,
			absf(value.y)
		) if normalize else value
