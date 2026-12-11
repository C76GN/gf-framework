@tool
# 只拥有一个 worker 的退出等待与暂存路径，无权交付文件。
extends RefCounted


# --- 私有变量 ---

## 启动工作进程时取得的 PID。
## [br]
## @api private
var _pid: int

## 本次导出独有的作业目录。
## [br]
## @api private
var _directory: String

## 持有清理回调的制作宿主。
## [br]
## @api private
var _tree: SceneTree


# --- 框架内部方法 ---

## 通知子进程取消，即使写入标记失败也由宿主继续等待并清理。
## [br]
## @api framework_internal
## [br]
## @param child_pid: 已撤回交付资格的 worker。
## [br]
## @param directory: 此 worker 的作业目录。
func cancel_and_retire(child_pid: int, directory: String) -> void:
	var file: FileAccess = FileAccess.open(
		directory.path_join("cancel"),
		FileAccess.WRITE
	)
	if file != null:
		file.close()
	retire(child_pid, directory)


## 子进程退出后清理；仍在运行时由 SceneTree 的帧连接持有此对象，直到清理完成或宿主退出。
## [br]
## @api framework_internal
## [br]
## @param child_pid: 由宿主启动的 worker 进程号。
## [br]
## @param directory: 创建该 worker 时分配的私有作业目录。
func retire(child_pid: int, directory: String) -> void:
	_pid = child_pid
	_directory = directory
	if not OS.is_process_running(_pid) and _clear_files():
		return
	_tree = Engine.get_main_loop() as SceneTree
	if (
		_tree == null
		or _tree.root == null
		or not _tree.root.is_inside_tree()
	):
		_drain()
		return
	var _connected: int = _tree.process_frame.connect(_on_frame.bind(self))
	_connected = _tree.root.tree_exiting.connect(_drain, CONNECT_ONE_SHOT)


# --- 私有/辅助方法 ---

## 整个制作宿主正常退出时没有后续帧，在此处等待子进程停止写入。
## [br]
## @api private
func _drain() -> void:
	while OS.is_process_running(_pid):
		OS.delay_msec(10)
	if not _clear_files():
		push_warning("[GFConfigStagingCleanup][config_staging_cleanup.remove_failed] Could not remove staged export files in %s." % _directory)


## 移除本作业 files/ 下的产物，不跟随链接，不影响日志、终态或其他作业。
## [br]
## @api private
func _clear_files() -> bool:
	var parent: DirAccess = DirAccess.open(_directory.get_base_dir())
	if parent != null and parent.is_link(_directory.get_file()):
		return true
	var job: DirAccess = DirAccess.open(_directory)
	if job == null:
		return not DirAccess.dir_exists_absolute(_directory)
	if job.is_link("files"):
		return job.remove("files") == OK
	if not job.dir_exists("files"):
		return true
	var root: DirAccess = DirAccess.open(_directory.path_join("files"))
	if root == null:
		return false
	root.include_hidden = true
	for bucket_name: String in root.get_directories():
		if not root.is_link(bucket_name):
			var bucket: DirAccess = DirAccess.open(root.get_current_dir().path_join(bucket_name))
			if bucket == null:
				return false
			bucket.include_hidden = true
			for leaf: String in bucket.get_files():
				if bucket.remove(leaf) != OK:
					return false
		if root.remove(bucket_name) != OK:
			return false
	for leaf: String in root.get_files():
		if root.remove(leaf) != OK:
			return false
	return job.remove("files") == OK


# --- 信号处理函数 ---

## 工作者停止后才回收；暂时不能移除的文件由后续帧重试。
## [br]
## @api private
func _on_frame(_keep_alive: RefCounted) -> void:
	if OS.is_process_running(_pid) or not _clear_files():
		return
	_tree.root.tree_exiting.disconnect(_drain)
	_tree.process_frame.disconnect(_on_frame.bind(self))
