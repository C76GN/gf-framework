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

## 从一次原子读取的发布目录中固定一份已提交清单。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param current_path: 发布根中的 current.json。
## [br]
## @param targets: 指定曾一起发布的目标集合；空数组选择最近一次完整发布。目标顺序无关。
## [br]
## @return: 固定的不可变批次；所选集合尚未发布或凭据无效时返回 null。只发布过子集时，省略目标返回 null。
static func pin(current_path: String, targets: PackedStringArray = []) -> GFConfigRelease:
	var read: Dictionary = read_metadata_for_framework(current_path)
	if OS.get_name() == "Windows":
		for attempt: int in 8:
			if read.ok or not read.error_kind in ["open_failed", "read_failed"]:
				break
			OS.delay_msec(2)
			read = read_metadata_for_framework(current_path)
	if not read.ok:
		return null
	var catalog: Dictionary = read.data
	if catalog.get("format") != "gf.config.catalog.v2":
		return null
	var group: String = GFVariantData.get_option_string(catalog, "default_group")
	if not targets.is_empty():
		var names: PackedStringArray = targets.duplicate()
		names.sort()
		group = "\n".join(names).sha256_text()
	var receipt: Dictionary = GFVariantData.get_option_dictionary(
		GFVariantData.get_option_dictionary(catalog, "groups"),
		group
	)
	var root: String = current_path.get_base_dir()
	var manifest: Dictionary = read_manifest_for_framework(root, receipt)
	if manifest.is_empty():
		return null
	var release: GFConfigRelease = GFConfigRelease.new()
	release._batch_root = root.path_join("batches").path_join(GFVariantData.get_option_string(manifest, "batch_id"))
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
		or (
			role == &"database"
			and parts[1] not in [
				"database.tres",
				"database.res",
				"database.json",
			]
		)
		or (
			role == &"accessor"
			and parts[1] != "access.gd"
		)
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


# --- 框架内部方法 ---

## 按目录中的摘要读取不可变清单，供运行时和制作端固定同一份内容。
## [br]
## @api framework_internal
## [br]
## @param root: 发布根。
## [br]
## @param receipt: 批次与清单摘要。
## [br]
## @schema receipt: batch_id 和 sha256。
## [br]
## @return: 有效批次清单，失败返回空字典。
## [br]
## @schema return: format、batch_id、timestamp、input_digest、targets 及候选发布凭据。
static func read_manifest_for_framework(root: String, receipt: Dictionary) -> Dictionary:
	var id: String = GFVariantData.get_option_string(receipt, "batch_id")
	var expected: String = GFVariantData.get_option_string(receipt, "sha256")
	if (
		id.length() != 32
		or not id.is_valid_hex_number()
		or expected.length() != 64
	):
		return {}
	var path: String = root.path_join("batches").path_join(id).path_join("manifest.json")
	var read: Dictionary = read_metadata_for_framework(path)
	if not read.ok or read.content_sha256 != expected:
		return {}
	var manifest: Dictionary = read.data
	var digest: String = GFVariantData.get_option_string(manifest, "input_digest")
	if (
		manifest.get("format") != "gf.config.release.v2"
		or manifest.get("batch_id") != id
		or digest.length() != 64
		or not digest.is_valid_hex_number()
		or not manifest.get("timestamp") is int
		or not manifest.get("targets") is Dictionary
	):
		return {}
	return manifest


## 发布目录与批次清单共享的 JSON 协议预算，供制作端最终提交时使用。
## [br]
## @api framework_internal
## [br]
## @return: UTF-8 字节数、节点、容器深度及单个字符串的上限，以及严格解析开关。
## [br]
## @schema return: max_bytes、max_nodes、max_depth、max_string_chars、exact_integers、reject_duplicate_members、include_content_sha256。
static func metadata_options_for_framework() -> Dictionary:
	return {
		"max_bytes": 1048576,
		"max_nodes": 131072,
		"max_depth": 64,
		"max_string_chars": 1048576,
		"exact_integers": true,
		"reject_duplicate_members": true,
		"include_content_sha256": true,
	}


## 按发布协议读取有界元数据，并对实际读取的字节计算摘要。
## [br]
## @api framework_internal
## [br]
## @param path: 发布目录或批次清单路径。
## [br]
## @return: JSON 文档读取结果。
## [br]
## @schema return: GFJsonDocumentReader 的 ok、data、error_kind、content_sha256 和预算报告。
static func read_metadata_for_framework(path: String) -> Dictionary:
	return GFJsonDocumentReader.read_file(
		path,
		GFJsonDocumentReader.Root.OBJECT,
		metadata_options_for_framework()
	)
