## 一次固定当前配置发布清单。后续读取使用同一批次的相对路径、摘要和预算。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @category runtime_handle
class_name GFConfigRelease
extends RefCounted


# --- 私有变量 ---

## 这份清单对应的不可变批次目录。
## [br]
## @api private
var _batch_root: String

## 固定读取时取得的目标与产物凭据。
## [br]
## @api private
var _manifest: Dictionary


# --- 公共方法 ---

## 读取并固定一份已提交的清单。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param current_path: 发布根中的 current.json，可使用虚拟或绝对文件路径。
## [br]
## @return: 固定的发布批次，失败为 null。
static func pin(current_path: String) -> GFConfigRelease:
	var read: Dictionary = GFJsonDocumentReader.read_file(
		current_path,
		GFJsonDocumentReader.Root.OBJECT,
		{ "exact_integers": true, "reject_duplicate_members": true }
	)
	if OS.get_name() == "Windows":
		for attempt: int in 8:
			if read.ok or not read.error_kind in ["open_failed", "read_failed"]:
				break
			OS.delay_msec(2)
			read = GFJsonDocumentReader.read_file(
				current_path,
				GFJsonDocumentReader.Root.OBJECT,
				{ "exact_integers": true, "reject_duplicate_members": true }
			)
	if not read.ok:
		return null
	var manifest: Dictionary = read.data
	var id: String = GFVariantData.get_option_string(manifest, "batch_id")
	if (
		manifest.get("format") != "gf.config.release.v1"
		or id.length() != 32
		or not id.is_valid_hex_number()
	):
		return null
	var digest: String = GFVariantData.get_option_string(manifest, "input_digest")
	if digest.length() != 64 or not digest.is_valid_hex_number():
		return null
	if not manifest.get("targets") is Dictionary or not manifest.get("timestamp") is int:
		return null
	var release: GFConfigRelease = GFConfigRelease.new()
	release._batch_root = current_path.get_base_dir().path_join("batches").path_join(id)
	release._manifest = manifest
	return release


## 返回已固定的批次、输入摘要与生成时间。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @return: 本次读取身份。
## [br]
## @schema return: batch_id、input_digest、timestamp。
func get_identity() -> Dictionary:
	return {
		"batch_id": _manifest.batch_id,
		"input_digest": _manifest.input_digest,
		"timestamp": _manifest.timestamp,
	}


## 按固定批次读取并校验一个产物。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param target: 消费方名称。
## [br]
## @param role: database 或 accessor。
## [br]
## @param max_bytes: 单产物最大字节数。
## [br]
## @return: 读取结果。
## [br]
## @schema return: ok、error 或 bytes、destination、sha256。
func read_artifact(
	target: StringName,
	role: StringName = &"database",
	max_bytes: int = 67108864
) -> Dictionary:
	if (
		role not in [&"database", &"accessor"]
		or max_bytes < 1
		or max_bytes > 268435456
	):
		return { "ok": false, "error": "invalid_options" }
	var target_entry: Dictionary = GFVariantData.get_option_dictionary(
		GFVariantData.get_option_dictionary(_manifest, "targets"),
		target
	)
	var receipt: Dictionary = GFVariantData.get_option_dictionary(target_entry, role)
	var relative: String = GFVariantData.get_option_string(receipt, "path")
	var parts: PackedStringArray = relative.split("/")
	var digest: String = GFVariantData.get_option_string(receipt, "sha256")
	if (
		parts.size() != 2
		or parts[0] != "t-" + String(target).sha256_text().left(16)
		or parts[1] not in [
			"database.tres",
			"database.res",
			"database.json",
			"access.gd",
		]
		or digest.length() != 64
	):
		return { "ok": false, "error": "invalid_artifact" }
	var file: FileAccess = FileAccess.open(
		_batch_root.path_join(relative),
		FileAccess.READ
	)
	if file == null:
		return { "ok": false, "error": "open_failed" }
	var length: int = file.get_length()
	if length > max_bytes:
		return { "ok": false, "error": "byte_limit" }
	var bytes: PackedByteArray = file.get_buffer(length)
	var hasher: HashingContext = HashingContext.new()
	if (
		bytes.size() != length
		or hasher.start(HashingContext.HASH_SHA256) != OK
		or hasher.update(bytes) != OK
		or hasher.finish().hex_encode() != digest
	):
		return { "ok": false, "error": "digest_mismatch" }
	return {
		"ok": true,
		"bytes": bytes,
		"destination": receipt.get("destination", ""),
		"sha256": digest,
	}
