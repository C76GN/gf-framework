@tool
# 监督一个独立的 headless 编译进程。取消通过本次作业目录传递。
extends RefCounted


# --- 常量 ---

## 制作作业的独立文件交接协议。
## [br]
## @api private
const _DELIVERY = preload("gf_config_export_delivery.gd")


# --- 常量 ---

## 接收方核对作业身份和导出状态的协议。
## [br]
## @api private
const _PROTOCOL = preload("../gf_config_job_protocol.gd")


# --- 公共变量 ---

## 当前作业独有的进度、取消与结果目录。
## [br]
## @api framework_internal
var directory: String = ""

## 操作系统分配给独立编译进程的编号。
## [br]
## @api framework_internal
var pid: int = -1


# --- 私有变量 ---

## 宿主固定的目标集合以及最终文件事务拥有者。
## [br]
## @api private
var _delivery: _DELIVERY = _DELIVERY.new()

## 已完成的终态。轮询多次不能再次提交文件。
## [br]
## @api private
var _result: Dictionary = {}


# --- 框架内部方法 ---

## 创建独立作业目录并启动同一 Godot 程序的 headless 编译入口。
## [br]
## @api framework_internal
## [br]
## @param arguments: 已保存 Profile 对应的命令参数。
## [br]
## @return: 工作进程是否成功启动。
func start(arguments: PackedStringArray) -> bool:
	directory = "user://gf-config/jobs/" + Crypto.new().generate_random_bytes(16).hex_encode()
	if DirAccess.make_dir_recursive_absolute(directory) != OK:
		return false
	_delivery.prepare(arguments, directory)
	_result = _delivery.pending_result()
	if not _result.is_empty():
		return true
	var args: PackedStringArray = [
		"--headless",
		"--path",
		ProjectSettings.globalize_path("res://"),
		"--log-file",
		ProjectSettings.globalize_path(directory.path_join("worker.log")),
		"-s",
		"res://addons/gf/tools/config_pipeline/gf_config_job_worker.gd",
		"--",
		directory,
	]
	args.append_array(arguments)
	pid = OS.create_process(
		OS.get_executable_path(),
		args
	)
	return pid > 0


## 读取已完成的命令报告，并识别未写出报告就退出的进程。
## [br]
## @api framework_internal
## [br]
## @return: 完整结果，运行中返回空字典。
## [br]
## @schema return: success、error 及命令的 runner_result，意外退出时带工作日志路径。
func poll() -> Dictionary:
	if not _result.is_empty():
		return _result
	var result: String = directory.path_join("result.json")
	if not FileAccess.file_exists(result) and OS.is_process_running(pid):
		return {}
	if FileAccess.file_exists(result):
		var parsed: Dictionary = GFJsonDocumentReader.read_file(
			result,
			GFJsonDocumentReader.Root.OBJECT,
			{
				"exact_integers": true,
				"max_bytes": 8388608,
				"max_nodes": 262144,
			}
		)
		if parsed.ok and _PROTOCOL.is_valid(
			GFVariantData.get_option_dictionary(parsed, "data"),
			directory.get_file()
		):
			if FileAccess.file_exists(directory.path_join("cancel")):
				_result = {
					"success": false,
					"error": "cancelled",
					"exit_code": 1,
				}
			else:
				_result = _delivery.finish(GFVariantData.get_option_dictionary(parsed, "data"))
			_clear_files()
			return _result
	return {
		"success": false,
		"progress": progress(),
		"exit_code": 2,
		"error": "invalid_or_missing_worker_terminal",
		"log": directory.path_join("worker.log"),
	}


## 读取工作进程上报的当前阶段。
## [br]
## @api framework_internal
## [br]
## @return: 最近可读取的进度或空字典。
## [br]
## @schema return: batch_id、stage、table 或 target、completed 和 total。
func progress() -> Dictionary:
	var path: String = directory.path_join("progress.json")
	if FileAccess.file_exists(path):
		var report: Dictionary = GFJsonDocumentReader.read_file(path, GFJsonDocumentReader.Root.OBJECT)
		if report.ok:
			return report.data
	return {}


## 在本次作业目录发送取消信号，供编译和提交阶段检查。
## [br]
## @api framework_internal
func cancel() -> void:
	if pid <= 0 or directory.is_empty():
		return
	var file: FileAccess = FileAccess.open(
		directory.path_join("cancel"),
		FileAccess.WRITE
	)
	if file != null:
		file.close()


# --- 私有/辅助方法 ---

## 仅清理作业自有的暂存产物；保留日志与终态供诊断。
## [br]
## @api private
func _clear_files() -> void:
	var root: String = directory.path_join("files")
	for directory_name: String in DirAccess.get_directories_at(root) if DirAccess.dir_exists_absolute(root) else PackedStringArray():
		var folder: String = root.path_join(directory_name)
		for leaf: String in DirAccess.get_files_at(folder):
			var _file_removed: Error = DirAccess.remove_absolute(folder.path_join(leaf))
		var _removed: Error = DirAccess.remove_absolute(folder)
	if DirAccess.dir_exists_absolute(root):
		var _removed: Error = DirAccess.remove_absolute(root)
