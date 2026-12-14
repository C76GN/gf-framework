## GFFileVersion: 限量读取可信本地文件，使用同一文件句柄计算原始字节摘要并保留指定前缀。
##
## 不提供跨进程锁或原子快照保证。调用方负责授权与后续版本复核。
## [br]
## @api public
## [br]
## @category value_object
## [br]
## @since unreleased
class_name GFFileVersion
extends RefCounted


# --- 公共方法 ---

## 同步读取并计算 SHA-256。只需要摘要时不保存正文，读取过程中发现长度变化则拒绝。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param path: 调用方授权的 FileAccess 路径。
## [br]
## @param max_bytes: 总字节预算，1 字节至 256 MiB。
## [br]
## @param prefix_bytes: 需要保留的开头字节数，非负且不超过 256 MiB。
## [br]
## @return 读取成功时返回独立的前缀、文件长度和原始字节摘要。
## [br]
## @schema return: Dictionary，含 ok 和 status。成功另含 size_bytes、sha256、prefix。失败状态为 budget、io、changed 或 hash_error。
static func capture(
	path: String,
	max_bytes: int,
	prefix_bytes: int = 0
) -> Dictionary:
	if (
		max_bytes <= 0
		or max_bytes > (256 << 20)
		or prefix_bytes < 0
		or prefix_bytes > (256 << 20)
	):
		return { "ok": false, "status": &"budget" }
	var file: FileAccess = FileAccess.open(path, FileAccess.READ)
	if file == null:
		return { "ok": false, "status": &"io" }
	var length: int = file.get_length()
	if length < 0 or length > max_bytes:
		return { "ok": false, "status": &"budget" }
	var context: HashingContext = HashingContext.new()
	if context.start(HashingContext.HASH_SHA256) != OK:
		return { "ok": false, "status": &"hash_error" }
	var prefix: PackedByteArray = PackedByteArray()
	var remaining: int = length
	var keep: int = mini(length, prefix_bytes)
	while remaining > 0:
		var count: int = keep if keep > 0 else mini(
			remaining,
			64 << 10
		)
		var part: PackedByteArray = file.get_buffer(count)
		if part.size() != count:
			return { "ok": false, "status": &"io" }
		if context.update(part) != OK:
			return { "ok": false, "status": &"hash_error" }
		if keep > 0:
			prefix = part
			keep = 0
		remaining -= count
	if file.get_length() != length:
		return { "ok": false, "status": &"changed" }
	file.close()
	var digest: PackedByteArray = context.finish()
	if digest.size() != 32:
		return { "ok": false, "status": &"hash_error" }
	return {
		"ok": true,
		"status": &"ok",
		"size_bytes": length,
		"sha256": digest.hex_encode(),
		"prefix": prefix,
	}
