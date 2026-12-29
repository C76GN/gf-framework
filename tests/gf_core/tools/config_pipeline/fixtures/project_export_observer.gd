@tool
extends RefCounted

# 故障注入与读表计数由测试进程持有，跨一次任务内的独立编译单元共享。
static var reads: int = 0
static var column_writes: Array[bool] = []
static var obstruct_destination: String = ""
static var fail_next_cleanup: bool = false
static var last_completion_pid: int = 0
