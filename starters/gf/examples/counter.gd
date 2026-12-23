# 项目持有启动顺序。示例只启动 GF 和本场景。
extends Button


# --- Godot 回调方法 ---

## 准备好框架后才开放交互。
## [br]
## @api private
func _ready() -> void:
	if await Gf.init():
		var _connection: int = pressed.connect(_on_pressed)
		disabled = false
	else:
		push_error("GF initialization failed.")


# --- 信号处理函数 ---

## 在本场景内处理一次点击。
## [br]
## @api private
func _on_pressed() -> void:
	text = str(text.to_int() + 1)
