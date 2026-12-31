@tool
extends RefCounted

# 故障注入与读表计数由测试进程持有，跨一次任务内的独立编译单元共享。
static var reads: int = 0
static var visits: Array[String] = []
static var column_writes: Array[bool] = []
static var obstruct_destination: String = ""
static var fail_next_cleanup: bool = false
static var last_completion_pid: int = 0
static var saw_both_outputs: bool = false
static var actual_scan_filesystem: bool = true
static var custom_writes: int = 0
static var scans: int = 0
static var paths: Array[String] = []
static var colors: Array[Color] = []
static var names: Array[String] = []
static var aliases: Array[bool] = []
static var indexed: Array[bool] = []


static func reset_writer() -> void:
	paths.clear()
	colors.clear()
	names.clear()
	aliases.clear()
	indexed.clear()
