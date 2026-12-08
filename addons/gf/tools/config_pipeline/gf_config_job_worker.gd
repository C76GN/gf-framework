# 独立制作进程入口。请求目录由工作台创建，发布和 CLI 共用同一个 Command。
extends SceneTree


# --- 常量 ---

## 编解码作业终态的共享协议。
## [br]
## @api private
const _PROTOCOL = preload("gf_config_job_protocol.gd")


# --- Godot 生命周期方法 ---

func _init() -> void:
	var args: PackedStringArray = OS.get_cmdline_user_args()
	if (
		args.is_empty()
		or not args[0].begins_with("user://gf-config/jobs/")
		or args[0].contains("..")
	):
		quit(2)
		return
	var directory: String = args[0]
	args.remove_at(0)
	var command: GFConfigPipelineCommand = GFConfigPipelineCommand.new()
	var result: Dictionary
	if FileAccess.file_exists(directory.path_join("cancel")):
		result = {
			"success": false,
			"error": "cancelled",
			"exit_code": 1,
		}
	else:
		result = command.run(
			args,
			{
				"job_directory": directory,
				"build_options": { "include_rule_source": true },
			}
		)
	var file: FileAccess = FileAccess.open(
		directory.path_join("result.tmp"),
		FileAccess.WRITE
	)
	if file == null:
		quit(2)
		return
	var serial: String = JSON.stringify(
		_PROTOCOL.make_terminal(
			directory.get_file(),
			result
		)
	)
	var ok: bool = file.store_string(serial)
	file.close()
	if not ok or DirAccess.rename_absolute(
		directory.path_join("result.tmp"),
		directory.path_join("result.json")
	) != OK:
		quit(2)
		return
	quit(
		GFVariantData.get_option_int(
			result,
			"exit_code",
			1
		)
	)
