# 编辑器应读取保存的音源，游戏运行时才会调用下面的覆写。
@warning_ignore("missing_tool")
extends GFAudioClip


func has_source() -> bool:
	return true
