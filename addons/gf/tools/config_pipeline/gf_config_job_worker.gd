# 独立制作进程入口。请求目录由工作台创建，发布和 CLI 共用同一个 Command。
extends "gf_config_tool_host.gd"


# --- 常量 ---

## 编解码作业终态的共享协议。
## [br]
## @api private
const _PROTOCOL = preload("gf_config_job_protocol.gd")

## 子进程暂存区。
## [br]
## @api private
const _STAGING = preload("gf_config_export_staging.gd")


# --- 私有/辅助方法 ---

## 工具树初始化后执行暂存操作并交付终态。
## [br]
## @api private
func _initialize() -> void:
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
	var staging: _STAGING = _STAGING.new(directory)
	command._staging = staging
	var result: Dictionary
	if FileAccess.file_exists(directory.path_join("cancel")):
		result = {
			"success": false,
			"error": "cancelled",
			"exit_code": 1,
		}
	elif not staging.read_resource_uids():
		result = {
			"success": false,
			"error": "invalid_resource_uid_plan",
			"exit_code": 1,
		}
	else:
		result = command.run(
			args,
			{ "job_directory": directory, "report_rule_source": true, }
		)
	var file: FileAccess = FileAccess.open(
		directory.path_join("result.tmp"),
		FileAccess.WRITE
	)
	if file == null:
		quit(2)
		return
	var terminal: Dictionary = _PROTOCOL.make_terminal(
		directory.get_file(),
		result
	)
	# 路径准入等失败发生在写入器之前。终态只含有界消息，日志额外保留结构化诊断标识。
	if not GFVariantData.get_option_bool(terminal, "success"):
		var diagnostic: Variant = GFDiagnosticMessage.get_field(result, "error")
		if GFDiagnosticMessage.is_record(diagnostic):
			var record: Dictionary = diagnostic
			print(JSON.stringify({ "diagnostic": GFVariantData.get_option_string(record, "id"), "message": terminal["error"], }))
	terminal["prepared_targets"] = staging.groups
	var serial: String = JSON.stringify(terminal)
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
