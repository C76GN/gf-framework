# 独立进程持有真实生成器 A，同时把磁盘和可编辑源码改为 B。不要 reload。
extends "res://addons/gf/tools/config_pipeline/gf_config_tool_host.gd"


func _initialize() -> void:
	var args: PackedStringArray = OS.get_cmdline_user_args()
	var generator: Script = load(args[0]) as Script
	var updated: String = generator.source_code.replace("GENERATION_A", "GENERATION_B")
	var file: FileAccess = FileAccess.open(
		args[0],
		FileAccess.WRITE
	)
	if file == null or not file.store_string(updated):
		quit(2)
		return
	file.close()
	generator.source_code = updated
	var result: Dictionary = GFConfigPipelineRunner.new().export_profile_path(
		args[1],
		{
			"targets": ["client"],
			"changed_only": true,
		}
	)
	quit(0 if GFVariantData.get_option_bool(result, "success") else 1)
