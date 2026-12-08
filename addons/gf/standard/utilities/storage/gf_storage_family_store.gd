## GFStorageFamilyStore: Storage 私有 family 布局与逻辑 catalog 协作者。
##
## 该类型把 portable logical path 映射为私有、分片、可相互校验的 catalog 与 family。
## descriptor 含有仅供 Storage 协作者使用的物理路径，因此整个类型标记为 framework_internal；
## 该边界不是同进程安全沙箱。此类型不负责业务数据编码、事务提交或异步调度。
## [br]
## @api framework_internal
## [br]
## @category internal_helper
## [br]
## @layer standard/utilities/storage
## [br]
## @since 11.0.0
class_name GFStorageFamilyStore
extends RefCounted


# --- 常量 ---

## 记录当前操作遇到的底层文件或目录错误。
## [br]
## @api private
const _IO_TRACE = preload("res://addons/gf/standard/utilities/storage/gf_storage_io_trace.gd")

## Storage 私有数据目录名。
## [br]
## @api private
## [br]
const _PRIVATE_ROOT_NAME: String = ".gf-storage"

## 当前私有布局目录版本号。
## [br]
## @api private
## [br]
const _LAYOUT_VERSION: int = 1

## 逻辑路径校验规则的稳定标识。
## [br]
## @api private
## [br]
const _PATH_PROFILE: String = "portable-ascii-v1"

## family identity 派生算法的稳定标识。
## [br]
## @api private
## [br]
const _IDENTITY_ALGORITHM: String = "sha256-domain-nul-uuidv8-v1"

## portable logical path 的最大长度。
## [br]
## @api private
## [br]
const _MAX_LOGICAL_PATH_BYTES: int = 255

## 单个 logical path 段的最大长度。
## [br]
## @api private
## [br]
const _MAX_LOGICAL_SEGMENT_BYTES: int = 64

## logical path 可包含的最大段数。
## [br]
## @api private
## [br]
const _MAX_LOGICAL_SEGMENTS: int = 16

## 扩展名过滤 token 的最大长度。
## [br]
## @api private
## [br]
const _MAX_EXTENSION_BYTES: int = 16

## 可读取 manifest JSON 的最大字节数。
## [br]
## @api private
## [br]
const _MAX_MANIFEST_BYTES: int = 16 * 1024

## reset layout 检查时遍历单层目录的最大条目数。
## [br]
## @api private
## [br]
const _MAX_RESET_LAYOUT_INSPECTION_ENTRIES: int = 64

## claim staging 协调时接受的候选目录上限。
## [br]
## @api private
## [br]
const _MAX_CLAIM_STAGING_CANDIDATES: int = 64

## publish pending 协调时接受的候选文件上限。
## [br]
## @api private
## [br]
const _MAX_PUBLISH_PENDING_CANDIDATES: int = 64

## logical family SHA-256 输入前缀中的域分隔文本。
## [br]
## @api private
## [br]
const _IDENTITY_DOMAIN: String = "gf.storage.family/v1"

## 布局 manifest 的 schema 标识。
## [br]
## @api private
## [br]
const _LAYOUT_SCHEMA: String = "gf.storage.layout"

## catalog identity record 的 schema 标识。
## [br]
## @api private
## [br]
const _CATALOG_SCHEMA: String = "gf.storage.catalog-entry"

## family owner identity record 的 schema 标识。
## [br]
## @api private
## [br]
const _OWNER_SCHEMA: String = "gf.storage.family-owner"

## 原子发布暂存文件名中的目标与随机 ID 分隔符。
## [br]
## @api private
## [br]
const _PUBLISH_PENDING_SEPARATOR: String = ".pending-"

## claim staging 目录名中的 family 与随机 ID 分隔符。
## [br]
## @api private
## [br]
const _CLAIM_STAGING_SEPARATOR: String = ".claim-"

## 小写十六进制字符集。
## [br]
## @api private
## [br]
const _HEX_CHARS: String = "0123456789abcdef"

## logical path 段允许使用的 ASCII 字符。
## [br]
## @api private
## [br]
const _ALLOWED_SEGMENT_CHARS: String = "abcdefghijklmnopqrstuvwxyz0123456789._-"

## ASCII 字母和数字字符集。
## [br]
## @api private
## [br]
const _ALNUM_CHARS: String = "abcdefghijklmnopqrstuvwxyz0123456789"

## Windows 保留设备名的段首名称列表。
## [br]
## @api private
## [br]
const _RESERVED_DEVICE_STEMS: Array[String] = [
	"con",
	"prn",
	"aux",
	"nul",
	"com1",
	"com2",
	"com3",
	"com4",
	"com5",
	"com6",
	"com7",
	"com8",
	"com9",
	"lpt1",
	"lpt2",
	"lpt3",
	"lpt4",
	"lpt5",
	"lpt6",
	"lpt7",
	"lpt8",
	"lpt9",
]


# --- 私有变量 ---

## 当前实例绑定的 canonical Storage root。
## [br]
## @api private
## [br]
var _storage_root_path: String = ""

## 创建 schema 2 layout 时临时使用的 incarnation。
## [br]
## @api private
## [br]
var _creation_incarnation: String = ""

## 显式离线 revision upgrade 期间冻结的 intent 记录。
## [br]
## @api private
## [br]
var _revision_upgrade_intent: Dictionary = {}


# --- 框架内部方法 ---

## 判断文件 logical identity 是否满足 portable-ascii-v1。
## [br]
## @api framework_internal
## [br]
## @layer standard/utilities/storage
## [br]
## @param logical_path: 未经改写的调用方输入。
## [br]
## @return 仅在输入本身已经是 canonical logical identity 时返回 true。
static func is_valid_logical_file_path_for_framework(logical_path: String) -> bool:
	return _is_valid_logical_path(logical_path, false)


## 判断逻辑目录 selector 是否满足 portable-ascii-v1；空字符串表示逻辑根。
## [br]
## @api framework_internal
## [br]
## @layer standard/utilities/storage
## [br]
## @param logical_path: 未经改写的目录 selector。
## [br]
## @return selector 合法时返回 true。
static func is_valid_logical_directory_path_for_framework(logical_path: String) -> bool:
	return _is_valid_logical_path(logical_path, true)


## 判断 list 扩展名过滤器是否已经是 canonical lowercase token。
## [br]
## @api framework_internal
## [br]
## @layer standard/utilities/storage
## [br]
## @param extension_filter: 空字符串或不带点号的 lowercase ASCII token。
## [br]
## @return 过滤器合法时返回 true。
static func is_valid_extension_filter_for_framework(extension_filter: String) -> bool:
	if extension_filter.is_empty():
		return true
	if extension_filter.length() > _MAX_EXTENSION_BYTES:
		return false
	if not _is_ascii_alnum(extension_filter.substr(0, 1)):
		return false
	for index: int in range(extension_filter.length()):
		var character: String = extension_filter.substr(index, 1)
		if (
			not _ALNUM_CHARS.contains(character)
			and character != "_"
			and character != "-"
		):
			return false
	return true


## 判断一个框架生成的 private relative path 是否保持在固定 namespace 内。
## [br]
## @api framework_internal
## [br]
## @layer standard/utilities/storage
## [br]
## @param relative_path: 未经改写的 private relative path。
## [br]
## @return 仅接受 `.gf-storage/v1/...` 下无别名、无父段的 ASCII 路径。
static func is_valid_private_relative_path_for_framework(relative_path: String) -> bool:
	if (
		relative_path.length() <= _PRIVATE_ROOT_NAME.length() + 4
		or relative_path.length() > 1024
		or not relative_path.begins_with(
			"%s/v%d/"
			% [_PRIVATE_ROOT_NAME, _LAYOUT_VERSION]
		)
		or relative_path.contains("\\")
	):
		return false
	var segments: PackedStringArray = relative_path.split("/", true)
	if segments.size() < 3:
		return false
	for segment: String in segments:
		if (
			segment.is_empty()
			or segment == "."
			or segment == ".."
		):
			return false
		for index: int in range(segment.length()):
			var character: String = segment.substr(index, 1)
			if not _ALLOWED_SEGMENT_CHARS.contains(character):
				return false
	return true


## 由公开 save_dir_name 构造 canonical `user://` Storage root。
## [br]
## @api framework_internal
## [br]
## @layer standard/utilities/storage
## [br]
## @param save_dir_name: 空字符串或 portable logical directory。
## [br]
## @return 合法 root；非法时返回空字符串。
static func make_storage_root_path_for_framework(save_dir_name: String) -> String:
	if save_dir_name.is_empty():
		return "user://"
	if not is_valid_logical_directory_path_for_framework(save_dir_name):
		return ""
	return "user://" + save_dir_name


## 从 logical identity 确定性派生 opaque UUID v8 family ID。
## [br]
## @api framework_internal
## [br]
## @layer standard/utilities/storage
## [br]
## @param logical_path: portable logical file path。
## [br]
## @return canonical UUID v8；输入非法时返回空字符串。
static func make_family_id_for_framework(logical_path: String) -> String:
	if not is_valid_logical_file_path_for_framework(logical_path):
		return ""
	var digest: String = _make_logical_digest(logical_path)
	if digest.length() != 64:
		return ""
	var raw: String = digest.substr(0, 32)
	var variant_source: int = _HEX_CHARS.find(raw.substr(16, 1))
	var variant_nibble: String = _HEX_CHARS.substr(
		8 | (variant_source & 3),
		1
	)
	return (
		"%s-%s-8%s-%s-%s"
		% [
			raw.substr(0, 8),
			raw.substr(8, 4),
			raw.substr(13, 3),
			variant_nibble + raw.substr(17, 3),
			raw.substr(20, 12),
		]
	)


## 纯计算一个 family descriptor；该方法不读取或创建文件。
## [br]
## @api framework_internal
## [br]
## @layer standard/utilities/storage
## [br]
## @param storage_root_path: canonical `user://` Storage root。
## [br]
## @param logical_path: portable logical file path。
## [br]
## @return 固定物理布局 descriptor；输入非法时为空字典。
## [br]
## @schema return: Dictionary，包含 logical_path、logical_sha256、family_id、file_key、catalog/family/owner、payload/candidate/backup/resource-stage、prepare/commit record 与 pending record 的物理及相对路径。
static func make_family_descriptor_for_framework(storage_root_path: String, logical_path: String) -> Dictionary:
	if not _is_valid_storage_root(storage_root_path):
		return {}
	if not is_valid_logical_file_path_for_framework(logical_path):
		return {}
	var logical_sha256: String = _make_logical_digest(logical_path)
	var family_id: String = make_family_id_for_framework(logical_path)
	if logical_sha256.length() != 64 or family_id.is_empty():
		return {}
	var compact_family_id: String = family_id.replace("-", "")
	var physical_extension: String = _derive_physical_extension(logical_path)
	var catalog_relative_path: String = (
		"%s/v%d/catalog/%s/%s/%s.json"
		% [
			_PRIVATE_ROOT_NAME,
			_LAYOUT_VERSION,
			logical_sha256.substr(0, 2),
			logical_sha256.substr(2, 2),
			logical_sha256,
		]
	)
	var family_relative_path: String = (
		"%s/v%d/families/%s/%s/%s"
		% [
			_PRIVATE_ROOT_NAME,
			_LAYOUT_VERSION,
			compact_family_id.substr(0, 2),
			compact_family_id.substr(2, 2),
			family_id,
		]
	)
	var payload_leaf: String = "payload.%s" % physical_extension
	var candidate_leaf: String = "candidate.%s" % physical_extension
	var backup_leaf: String = "backup.%s" % physical_extension
	var resource_stage_leaf: String = "resource-stage.%s" % physical_extension
	return {
		"logical_path": logical_path,
		"logical_sha256": logical_sha256,
		"family_id": family_id,
		"file_key": storage_root_path + "|gf-family|" + family_id,
		"physical_extension": physical_extension,
		"catalog_relative_path": catalog_relative_path,
		"family_relative_path": family_relative_path,
		"owner_relative_path": family_relative_path + "/owner.json",
		"payload_relative_path": family_relative_path + "/" + payload_leaf,
		"candidate_relative_path": family_relative_path + "/" + candidate_leaf,
		"backup_relative_path": family_relative_path + "/" + backup_leaf,
		"transaction_relative_path": family_relative_path + "/transaction.prepare.json",
		"transaction_pending_relative_path": family_relative_path + "/transaction.prepare.pending.json",
		"transaction_commit_relative_path": family_relative_path + "/transaction.commit.json",
		"transaction_commit_pending_relative_path": family_relative_path + "/transaction.commit.pending.json",
		"resource_stage_relative_path": family_relative_path + "/" + resource_stage_leaf,
		"catalog_path": _join_storage_root(storage_root_path, catalog_relative_path),
		"family_path": _join_storage_root(storage_root_path, family_relative_path),
		"owner_path": _join_storage_root(
			storage_root_path,
			family_relative_path + "/owner.json"
		),
		"payload_path": _join_storage_root(
			storage_root_path,
			family_relative_path + "/" + payload_leaf
		),
		"candidate_path": _join_storage_root(
			storage_root_path,
			family_relative_path + "/" + candidate_leaf
		),
		"backup_path": _join_storage_root(
			storage_root_path,
			family_relative_path + "/" + backup_leaf
		),
		"transaction_path": _join_storage_root(
			storage_root_path,
			family_relative_path + "/transaction.prepare.json"
		),
		"transaction_pending_path": _join_storage_root(
			storage_root_path,
			family_relative_path + "/transaction.prepare.pending.json"
		),
		"transaction_commit_path": _join_storage_root(
			storage_root_path,
			family_relative_path + "/transaction.commit.json"
		),
		"transaction_commit_pending_path": _join_storage_root(
			storage_root_path,
			family_relative_path + "/transaction.commit.pending.json"
		),
		"resource_stage_path": _join_storage_root(
			storage_root_path,
			family_relative_path + "/" + resource_stage_leaf
		),
	}


## 绑定一个 canonical Storage root。
## [br]
## @api framework_internal
## [br]
## @layer standard/utilities/storage
## [br]
## @param storage_root_path: `user://` 或其 portable 子目录。
## [br]
## @return 配置成功时返回 true。
func configure_for_framework(storage_root_path: String) -> bool:
	if not _is_valid_storage_root(storage_root_path):
		return false
	_storage_root_path = storage_root_path
	return true


## 获取当前绑定的 canonical Storage root。
## [br]
## @api framework_internal
## [br]
## @layer standard/utilities/storage
## [br]
## @return 未配置时为空字符串。
func get_storage_root_path_for_framework() -> String:
	return _storage_root_path


## 只读检查当前 Storage root 是否可执行 logical-family reset。
##
## 该入口不会创建 root、layout 或 family。高于当前 v1 的版本返回 future；
## 当前版本中的未知结构返回 corrupt；完全缺失的 layout 返回 missing。
## [br]
## @api framework_internal
## [br]
## @layer standard/utilities/storage
## [br]
## @since 11.0.0
## [br]
## @return layout 状态与 Error，不包含物理路径。
## [br]
## @schema return: Exact Dictionary with status: StringName (current|missing|future|corrupt|io_failed|invalid) and error: int (Error).
func inspect_layout_for_reset_for_framework() -> Dictionary:
	if _storage_root_path.is_empty():
		return _make_layout_inspection(&"invalid", ERR_INVALID_PARAMETER)
	if _path_leaf_is_link(_storage_root_path):
		return _make_layout_inspection(&"corrupt", ERR_FILE_CORRUPT)
	if not DirAccess.dir_exists_absolute(_storage_root_path):
		return _make_layout_inspection(&"missing", ERR_FILE_NOT_FOUND)

	var private_root: String = _join_storage_root(_storage_root_path, _PRIVATE_ROOT_NAME)
	if _path_leaf_is_link(private_root):
		return _make_layout_inspection(&"corrupt", ERR_FILE_CORRUPT)
	if not DirAccess.dir_exists_absolute(private_root):
		return (_make_layout_inspection(&"corrupt", ERR_FILE_CORRUPT) if FileAccess.file_exists(private_root) else _make_layout_inspection(&"missing", ERR_FILE_NOT_FOUND))
	var private_entries: Dictionary = _read_directory_entries_bounded(private_root, _MAX_RESET_LAYOUT_INSPECTION_ENTRIES)
	var private_error: Error = GFVariantData.get_option_int(
		private_entries,
		"error",
		ERR_FILE_CANT_READ
	) as Error
	if private_error != OK:
		return _make_layout_inspection(&"io_failed", private_error)
	var has_current_version: bool = false
	for entry: String in GFVariantData.get_option_array(private_entries, "names"):
		if entry == "v%d" % _LAYOUT_VERSION:
			has_current_version = true
			continue
		if entry.begins_with("v"):
			var version_text: String = entry.trim_prefix("v")
			if version_text.is_valid_int() and version_text.to_int() > _LAYOUT_VERSION:
				return _make_layout_inspection(&"future", ERR_UNAVAILABLE)
		return _make_layout_inspection(&"corrupt", ERR_FILE_CORRUPT)
	if not has_current_version:
		return _make_layout_inspection(&"missing", ERR_FILE_NOT_FOUND)

	var version_root: String = private_root.path_join("v%d" % _LAYOUT_VERSION)
	if _path_leaf_is_link(version_root):
		return _make_layout_inspection(&"corrupt", ERR_FILE_CORRUPT)
	if not DirAccess.dir_exists_absolute(version_root):
		return _make_layout_inspection(&"corrupt", ERR_FILE_CORRUPT)
	var version_entries: Dictionary = _read_directory_entries_bounded(version_root, _MAX_RESET_LAYOUT_INSPECTION_ENTRIES)
	var version_error: Error = GFVariantData.get_option_int(
		version_entries,
		"error",
		ERR_FILE_CANT_READ
	) as Error
	if version_error != OK:
		return _make_layout_inspection(&"io_failed", version_error)
	for entry: String in GFVariantData.get_option_array(version_entries, "names"):
		if entry in [
			"layout.json",
			"catalog",
			"families",
		]:
			continue
		if not _is_publish_pending_leaf(entry, "layout.json"):
			return _make_layout_inspection(&"corrupt", ERR_FILE_CORRUPT)
		var pending_path: String = version_root.path_join(entry)
		if (
			_path_leaf_is_link(pending_path)
			or not FileAccess.file_exists(pending_path)
			or DirAccess.dir_exists_absolute(pending_path)
		):
			return _make_layout_inspection(&"corrupt", ERR_FILE_CORRUPT)
		var pending_result: Dictionary = _read_json_dictionary(pending_path)
		if (
			not GFVariantData.get_option_bool(pending_result, "ok")
			or not _records_match_expected(
				GFVariantData.get_option_dictionary(pending_result, "data"),
				_make_layout_manifest()
			)
		):
			return _make_layout_inspection(&"corrupt", ERR_FILE_CORRUPT)

	var layout_path: String = version_root.path_join("layout.json")
	if (
		_path_leaf_is_link(layout_path)
		or not FileAccess.file_exists(layout_path)
		or DirAccess.dir_exists_absolute(layout_path)
	):
		return _make_layout_inspection(&"corrupt", ERR_FILE_CORRUPT)
	var layout_result: Dictionary = _read_json_dictionary(layout_path)
	if not GFVariantData.get_option_bool(layout_result, "ok"):
		var layout_error: Error = GFVariantData.get_option_int(
			layout_result,
			"error",
			ERR_FILE_CORRUPT
		) as Error
		return _make_layout_inspection(
			&"corrupt" if layout_error == ERR_FILE_CORRUPT else &"io_failed",
			layout_error
		)
	var layout: Dictionary = GFVariantData.get_option_dictionary(layout_result, "data")
	var schema_version: int = GFVariantData.to_exact_int(
		layout.get("schema_version"),
		-1
	)
	if schema_version > 2:
		return _make_layout_inspection(&"future", ERR_UNAVAILABLE)
	if not _is_valid_layout_manifest(layout):
		return _make_layout_inspection(&"corrupt", ERR_FILE_CORRUPT)
	var catalog_root: String = version_root.path_join("catalog")
	var families_root: String = version_root.path_join("families")
	if (
		_path_leaf_is_link(catalog_root)
		or _path_leaf_is_link(families_root)
		or not DirAccess.dir_exists_absolute(catalog_root)
		or not DirAccess.dir_exists_absolute(families_root)
	):
		return _make_layout_inspection(&"corrupt", ERR_FILE_CORRUPT)
	return _make_layout_inspection(&"current", OK)


## 只读检查一次 reset recreate 已精确发布的 claim 成员。
## [br]
## @api framework_internal
## [br]
## @layer standard/utilities/storage
## [br]
## @since 11.0.0
## [br]
## @param descriptor: make_family_descriptor_for_framework() 的精确结果。
## [br]
## @schema descriptor: Dictionary，必须精确匹配 make_family_descriptor_for_framework() 的固定字段与派生路径。
## [br]
## @return exact claim 状态、已发布成员数与下一失败成员；不返回任何物理路径。
## [br]
## @schema return: Exact Dictionary with error: int (Error), state: StringName (empty|owner_only|complete|conflict), recreated_member_count: int, and failed_member: StringName (none|family_container|owner|catalog).
func inspect_reset_claim_for_framework(descriptor: Dictionary) -> Dictionary:
	var descriptor_error: Error = _validate_descriptor(descriptor)
	if descriptor_error != OK:
		return {
			"error": int(descriptor_error),
			"state": &"conflict",
			"recreated_member_count": 0,
			"failed_member": &"family_container",
		}
	var family_path: String = GFVariantData.get_option_string(descriptor, "family_path")
	var owner_path: String = GFVariantData.get_option_string(descriptor, "owner_path")
	var catalog_path: String = GFVariantData.get_option_string(descriptor, "catalog_path")
	var family_leaf_exists: bool = _path_leaf_exists(family_path)
	var catalog_leaf_exists: bool = _path_leaf_exists(catalog_path)
	var family_installed: bool = (DirAccess.dir_exists_absolute(family_path) and not _path_leaf_is_link(family_path))
	var owner_installed: bool = false
	var owner_read_error: Error = OK
	if (
		family_installed
		and FileAccess.file_exists(owner_path)
		and not _path_leaf_is_link(owner_path)
	):
		var owner_result: Dictionary = _read_json_dictionary(owner_path)
		owner_read_error = GFVariantData.get_option_int(
			owner_result,
			"error",
			ERR_FILE_CORRUPT
		) as Error
		if owner_read_error == ERR_FILE_NOT_FOUND:
			owner_read_error = ERR_FILE_CORRUPT
		owner_installed = (
			GFVariantData.get_option_bool(owner_result, "ok")
			and _matches_identity_record(
				GFVariantData.get_option_dictionary(owner_result, "data"),
				_OWNER_SCHEMA,
				descriptor
			)
		)
	var catalog_installed: bool = false
	var catalog_read_error: Error = OK
	if FileAccess.file_exists(catalog_path) and not _path_leaf_is_link(catalog_path):
		var catalog_result: Dictionary = _read_json_dictionary(catalog_path)
		catalog_read_error = GFVariantData.get_option_int(
			catalog_result,
			"error",
			ERR_FILE_CORRUPT
		) as Error
		if catalog_read_error == ERR_FILE_NOT_FOUND:
			catalog_read_error = ERR_FILE_CORRUPT
		catalog_installed = (
			GFVariantData.get_option_bool(catalog_result, "ok")
			and _matches_identity_record(
				GFVariantData.get_option_dictionary(catalog_result, "data"),
				_CATALOG_SCHEMA,
				descriptor
			)
		)
	var family_entries_clean: bool = false
	var family_entries_error: Error = OK
	if family_installed:
		var family_entries: Dictionary = _read_directory_entries_bounded(family_path, 16)
		family_entries_error = GFVariantData.get_option_int(
			family_entries,
			"error",
			ERR_FILE_CANT_READ
		) as Error
		family_entries_clean = (family_entries_error == OK and GFVariantData.get_option_array(family_entries, "names") == ["owner.json"])
	var recreated_member_count: int = int(family_installed) + int(owner_installed) + int(catalog_installed)
	var claim_state: StringName = &"conflict"
	if not family_leaf_exists and not catalog_leaf_exists:
		claim_state = &"empty"
	elif (
		family_installed
		and owner_installed
		and family_entries_clean
		and not catalog_leaf_exists
	):
		claim_state = &"owner_only"
	elif (
		family_entries_clean
		and owner_installed
		and catalog_installed
	):
		claim_state = &"complete"
	var failed_member: StringName = &"none"
	if claim_state == &"complete":
		pass
	elif claim_state == &"owner_only":
		failed_member = &"catalog"
	elif not family_installed or not family_entries_clean:
		failed_member = &"family_container"
	elif not owner_installed:
		failed_member = &"owner"
	else:
		failed_member = &"catalog"
	var inspection_error: Error = family_entries_error
	if inspection_error == OK and owner_read_error != OK:
		inspection_error = owner_read_error
	if inspection_error == OK and catalog_read_error != OK:
		inspection_error = catalog_read_error
	return {
		"error": int(inspection_error),
		"state": claim_state,
		"recreated_member_count": recreated_member_count,
		"failed_member": failed_member,
	}


## 确保 private v1 layout manifest 与分片目录存在并严格匹配。
## [br]
## @api framework_internal
## [br]
## @layer standard/utilities/storage
## [br]
## @return Godot Error；未知或损坏布局返回 ERR_FILE_CORRUPT。
func ensure_layout_for_framework() -> Error:
	if _storage_root_path.is_empty():
		return ERR_INVALID_PARAMETER
	if not _revision_upgrade_intent.is_empty():
		return _validate_revision_upgrade_layout()
	var root_error: Error = _ensure_directory(_storage_root_path)
	if root_error != OK:
		return root_error
	var private_root: String = _join_storage_root(_storage_root_path, _PRIVATE_ROOT_NAME)
	var version_root: String = private_root.path_join("v%d" % _LAYOUT_VERSION)
	var layout_path: String = version_root.path_join("layout.json")
	if DirAccess.dir_exists_absolute(private_root):
		var private_entries: Dictionary = _read_directory_entries_bounded(private_root, _MAX_RESET_LAYOUT_INSPECTION_ENTRIES)
		if GFVariantData.get_option_int(
			private_entries,
			"error",
			OK
		) != OK:
			return GFVariantData.get_option_int(
				private_entries,
				"error",
				ERR_FILE_CANT_READ
			) as Error
		for entry: String in GFVariantData.get_option_array(private_entries, "names"):
			if entry != "v%d" % _LAYOUT_VERSION:
				return ERR_FILE_CORRUPT
	else:
		var private_error: Error = _ensure_directory(private_root)
		if private_error != OK:
			return private_error
	var version_error: Error = _ensure_directory(version_root)
	if version_error != OK:
		return version_error
	var version_entries: Dictionary = _read_directory_entries_bounded(version_root, _MAX_RESET_LAYOUT_INSPECTION_ENTRIES)
	if GFVariantData.get_option_int(
		version_entries,
		"error",
		OK
	) != OK:
		return GFVariantData.get_option_int(
			version_entries,
			"error",
			ERR_FILE_CANT_READ
		) as Error
	for entry: String in GFVariantData.get_option_array(version_entries, "names"):
		if (
			entry == "layout.json"
			or entry == "catalog"
			or entry == "families"
		):
			continue
		if not _is_publish_pending_leaf(entry, "layout.json"):
			return ERR_FILE_CORRUPT
		if DirAccess.dir_exists_absolute(version_root.path_join(entry)):
			return ERR_FILE_CORRUPT
	var expected_layout: Dictionary = _make_layout_manifest()
	if FileAccess.file_exists(layout_path):
		var layout_read: Dictionary = _read_json_dictionary(layout_path)
		if not GFVariantData.get_option_bool(layout_read, "ok"):
			return GFVariantData.get_option_int(
				layout_read,
				"error",
				ERR_FILE_CORRUPT
			) as Error
		var existing_layout: Dictionary = GFVariantData.get_option_dictionary(layout_read, "data")
		if not _is_valid_layout_manifest(existing_layout):
			return ERR_FILE_CORRUPT
		expected_layout = existing_layout
	elif not _creation_incarnation.is_empty():
		expected_layout = _make_revision_layout_manifest(_creation_incarnation)
	else:
		# 完整 schema 2 pending 是此前显式创建的证据；恢复它不等于升级已有 schema 1。
		for entry: String in GFVariantData.get_option_array(version_entries, "names"):
			if not _is_publish_pending_leaf(entry, "layout.json"):
				continue
			var pending_read: Dictionary = _read_json_dictionary(version_root.path_join(entry))
			var pending_layout: Dictionary = GFVariantData.get_option_dictionary(pending_read, "data")
			if (
				GFVariantData.get_option_bool(pending_read, "ok")
				and _is_valid_layout_manifest(pending_layout)
				and not GFVariantData.get_option_string(pending_layout, "storage_incarnation").is_empty()
			):
				expected_layout = pending_layout
				break
	var publish_error: Error = _publish_json_if_absent(layout_path, expected_layout)
	if publish_error != OK:
		return publish_error
	var layout_entries: Dictionary = _read_directory_entries_bounded(version_root, _MAX_RESET_LAYOUT_INSPECTION_ENTRIES)
	if GFVariantData.get_option_int(
		layout_entries,
		"error",
		OK
	) != OK:
		return GFVariantData.get_option_int(
			layout_entries,
			"error",
			ERR_FILE_CANT_READ
		) as Error
	for entry: String in GFVariantData.get_option_array(layout_entries, "names"):
		if (
			entry != "layout.json"
			and entry != "catalog"
			and entry != "families"
		):
			return ERR_FILE_CORRUPT
	var catalog_error: Error = _ensure_directory(version_root.path_join("catalog"))
	if catalog_error != OK:
		return catalog_error
	return _ensure_directory(version_root.path_join("families"))


## 显式创建 schema 2，或续建严格空前缀 / 一致完整的 schema 2 layout pending；不迁移已有存储。
## [br]
## @api framework_internal
## [br]
## @return 已有 layout 或其他非空证据返回 ERR_ALREADY_EXISTS；损坏证据失败关闭，默认 ensure 仍创建 schema 1。
func create_revision_layout_for_framework() -> Error:
	if _storage_root_path.is_empty():
		return ERR_INVALID_PARAMETER
	var private_root: String = _join_storage_root(_storage_root_path, _PRIVATE_ROOT_NAME)
	var prefix: Dictionary = _inspect_revision_creation_prefix(private_root)
	var prefix_error: Error = GFVariantData.get_option_int(
		prefix,
		"error",
		ERR_FILE_CORRUPT
	) as Error
	if prefix_error != OK:
		return prefix_error
	_creation_incarnation = GFVariantData.get_option_string(prefix, "incarnation")
	if _creation_incarnation.is_empty():
		_creation_incarnation = GFUuid.generate_v4()
	var result: Error = ensure_layout_for_framework()
	_creation_incarnation = ""
	return result


## 读取已经验证的布局 incarnation；不会创建或迁移布局。
## [br]
## @api framework_internal
## [br]
## @return schema 2 的 UUID v4；schema 1 或不合法布局为空。调用者必须先检查 layout error。
func get_revision_incarnation_for_framework() -> String:
	if not _revision_upgrade_intent.is_empty():
		return GFVariantData.get_option_string(_revision_upgrade_intent, "storage_incarnation")
	if _path_leaf_exists(_join_storage_root(_storage_root_path, ".gf-storage/v1/upgrade.intent.json")):
		return ""
	var layout_path: String = _join_storage_root(_storage_root_path, ".gf-storage/v1/layout.json")
	var result: Dictionary = _read_json_dictionary(layout_path)
	var layout: Dictionary = GFVariantData.get_option_dictionary(result, "data")
	if not GFVariantData.get_option_bool(result, "ok") or not _is_valid_layout_manifest(layout):
		return ""
	return GFVariantData.get_option_string(layout, "storage_incarnation")


## 为显式离线迁移实例开启已持久化 intent 对应的临时布局检查。
## [br]
## @api framework_internal
## [br]
## @layer standard/utilities/storage
## [br]
## @since 12.0.0
## [br]
## @param intent: 已读取的迁移记录；必须与固定位置的完整记录精确一致。
## [br]
## @schema intent: 精确 Dictionary，包含 schema: String、schema_version: int、old_layout_hash: String、storage_incarnation: String。
## [br]
## @return 仅当前实例允许迁移叶及临时 state；错误不保留迁移上下文。
func begin_revision_upgrade_for_framework(intent: Dictionary) -> Error:
	if not _revision_upgrade_intent.is_empty():
		return ERR_BUSY
	var incarnation: String = GFVariantData.get_option_string(intent, "storage_incarnation")
	var old_layout_hash: String = GFVariantData.get_option_string(intent, "old_layout_hash")
	if not GFUuid.is_valid(incarnation, 4) or old_layout_hash.length() != 64:
		return ERR_FILE_CORRUPT
	for character: String in old_layout_hash:
		if not _HEX_CHARS.contains(character):
			return ERR_FILE_CORRUPT
	var expected: Dictionary = {
		"schema": "gf.storage.revision-upgrade",
		"schema_version": 1,
		"old_layout_hash": old_layout_hash,
		"storage_incarnation": incarnation,
	}
	if not _records_match_expected(intent, expected):
		return ERR_FILE_CORRUPT
	_revision_upgrade_intent = intent.duplicate(true)
	var result: Error = _validate_revision_upgrade_layout()
	if result != OK:
		_revision_upgrade_intent.clear()
	return result


## 关闭当前实例的离线迁移布局上下文。
## [br]
## @api framework_internal
## [br]
## @layer standard/utilities/storage
## [br]
## @since 12.0.0
func end_revision_upgrade_for_framework() -> void:
	_revision_upgrade_intent.clear()


## 构造离线迁移使用的完整 schema 2 布局记录。
## [br]
## @api framework_internal
## [br]
## @layer standard/utilities/storage
## [br]
## @since 12.0.0
## [br]
## @param incarnation: 迁移 intent 中已持久化的 UUID v4。
## [br]
## @return 无效 incarnation 返回空字典。
## [br]
## @schema return: Dictionary，schema 2 layout 的六个固定字段。
static func make_revision_upgrade_layout_for_framework(incarnation: String) -> Dictionary:
	return _make_revision_layout_manifest(incarnation) if GFUuid.is_valid(incarnation, 4) else {}


## 原子、幂等地 claim 一个 descriptor 的 owner 与 catalog。
## [br]
## @api framework_internal
## [br]
## @layer standard/utilities/storage
## [br]
## @param descriptor: make_family_descriptor_for_framework() 的结果。
## [br]
## @schema descriptor: Dictionary，必须精确匹配 make_family_descriptor_for_framework() 的固定字段与派生路径。
## [br]
## @return 已有同一 claim 也返回 OK；任何漂移或冲突失败关闭。
func claim_family_for_framework(descriptor: Dictionary) -> Error:
	var descriptor_error: Error = _validate_descriptor(descriptor)
	if descriptor_error != OK:
		return descriptor_error
	var layout_error: Error = ensure_layout_for_framework()
	if layout_error != OK:
		return layout_error
	var catalog_path: String = GFVariantData.get_option_string(descriptor, "catalog_path")
	var family_path: String = GFVariantData.get_option_string(descriptor, "family_path")
	var family_parent_error: Error = _ensure_directory(family_path.get_base_dir())
	if family_parent_error != OK:
		return family_parent_error
	var staging_recovery_error: Error = _reconcile_claim_staging(descriptor)
	if staging_recovery_error != OK:
		return staging_recovery_error
	var catalog_exists: bool = _path_leaf_exists(catalog_path)
	var family_exists: bool = _path_leaf_exists(family_path)
	if catalog_exists and family_exists:
		if (
			not FileAccess.file_exists(catalog_path)
			or _path_leaf_is_link(catalog_path)
			or not DirAccess.dir_exists_absolute(family_path)
			or _path_leaf_is_link(family_path)
		):
			return ERR_FILE_CORRUPT
		return validate_family_for_framework(descriptor)
	if catalog_exists and not family_exists:
		return ERR_FILE_CORRUPT
	if family_exists:
		if not DirAccess.dir_exists_absolute(family_path) or _path_leaf_is_link(family_path):
			return ERR_FILE_CORRUPT
		var owner_recovery_error: Error = _validate_owner_only_claim(descriptor)
		if owner_recovery_error != OK:
			return owner_recovery_error
		var catalog_recovery_error: Error = _publish_json_if_absent(
			catalog_path,
			_make_identity_record(_CATALOG_SCHEMA, descriptor)
		)
		if catalog_recovery_error != OK:
			return catalog_recovery_error
		return validate_family_for_framework(descriptor)

	var staging_path: String = family_path + _CLAIM_STAGING_SEPARATOR + GFUuid.generate_v4()
	var staging_error: Error = _ensure_directory(staging_path)
	if staging_error != OK:
		return staging_error
	var staging_owner_path: String = staging_path.path_join("owner.json")
	var owner_write_error: Error = _write_json_direct(
		staging_owner_path,
		_make_identity_record(_OWNER_SCHEMA, descriptor)
	)
	if owner_write_error != OK:
		var _staging_cleanup_error: Error = _remove_claim_staging(staging_path)
		return owner_write_error
	var install_error: Error = _IO_TRACE.rename(staging_path, family_path)
	if install_error != OK:
		var _staging_cleanup_error_after_race: Error = _remove_claim_staging(staging_path)
		if not DirAccess.dir_exists_absolute(family_path):
			return install_error
		var raced_owner_error: Error = _validate_owner_only_claim(descriptor)
		if raced_owner_error != OK:
			return raced_owner_error
	var catalog_publish_error: Error = _publish_json_if_absent(
		catalog_path,
		_make_identity_record(_CATALOG_SCHEMA, descriptor)
	)
	if catalog_publish_error != OK:
		return catalog_publish_error
	return validate_family_for_framework(descriptor)


## 严格校验 descriptor、catalog、owner 与 family 固定条目。
## [br]
## @api framework_internal
## [br]
## @layer standard/utilities/storage
## [br]
## @param descriptor: 待验证 descriptor。
## [br]
## @schema descriptor: Dictionary，必须精确匹配 make_family_descriptor_for_framework() 的固定字段与派生路径。
## [br]
## @return family 不存在返回 ERR_FILE_NOT_FOUND；漂移或损坏返回 ERR_FILE_CORRUPT。
func validate_family_for_framework(descriptor: Dictionary) -> Error:
	var descriptor_error: Error = _validate_descriptor(descriptor)
	if descriptor_error != OK:
		return descriptor_error
	var catalog_path: String = GFVariantData.get_option_string(descriptor, "catalog_path")
	var family_path: String = GFVariantData.get_option_string(descriptor, "family_path")
	var owner_path: String = GFVariantData.get_option_string(descriptor, "owner_path")
	if (
		_path_leaf_is_link(catalog_path)
		or _path_leaf_is_link(family_path)
		or _path_leaf_is_link(owner_path)
	):
		return ERR_FILE_CORRUPT
	if not FileAccess.file_exists(catalog_path) and not DirAccess.dir_exists_absolute(family_path):
		return ERR_FILE_NOT_FOUND
	if not FileAccess.file_exists(catalog_path) or not DirAccess.dir_exists_absolute(family_path):
		return ERR_FILE_CORRUPT
	if (
		DirAccess.dir_exists_absolute(catalog_path)
		or not FileAccess.file_exists(owner_path)
		or DirAccess.dir_exists_absolute(owner_path)
	):
		return ERR_FILE_CORRUPT
	var catalog_result: Dictionary = _read_json_dictionary(catalog_path)
	var owner_result: Dictionary = _read_json_dictionary(owner_path)
	if not GFVariantData.get_option_bool(catalog_result, "ok"):
		var catalog_error: Error = GFVariantData.get_option_int(
			catalog_result,
			"error",
			ERR_FILE_CORRUPT
		) as Error
		return ERR_FILE_CORRUPT if catalog_error == ERR_FILE_NOT_FOUND else catalog_error
	if not GFVariantData.get_option_bool(owner_result, "ok"):
		var owner_error: Error = GFVariantData.get_option_int(
			owner_result,
			"error",
			ERR_FILE_CORRUPT
		) as Error
		return ERR_FILE_CORRUPT if owner_error == ERR_FILE_NOT_FOUND else owner_error
	if not _matches_identity_record(
		GFVariantData.get_option_dictionary(catalog_result, "data"),
		_CATALOG_SCHEMA,
		descriptor
	):
		return ERR_FILE_CORRUPT
	if not _matches_identity_record(
		GFVariantData.get_option_dictionary(owner_result, "data"),
		_OWNER_SCHEMA,
		descriptor
	):
		return ERR_FILE_CORRUPT
	return _validate_family_entries(descriptor)


## 从分片 catalog 投影 logical files。
## [br]
## @api framework_internal
## [br]
## @layer standard/utilities/storage
## [br]
## @param directory_name: 空或 portable logical directory。
## [br]
## @param extension_filter: 空或 canonical extension token。
## [br]
## @param recursive: 是否包含逻辑后代目录。
## [br]
## @param max_scan_depth: 相对 selector 的最大逻辑目录深度；0 表示不限制。
## [br]
## @param max_file_count: 最大结果数；0 表示不限制。
## [br]
## @return Dictionary，包含 error、排序后的 PackedStringArray files 与查询范围内的完整性。
## [br]
## @schema return: Dictionary，包含 error: Error、files: PackedStringArray 和 complete: bool；失败时 files 为空且 complete 为 false，成功时只有 max_file_count 实际截断才为 false。
func list_files_for_framework(
	directory_name: String,
	extension_filter: String,
	recursive: bool,
	max_scan_depth: int,
	max_file_count: int
) -> Dictionary:
	var empty_result: Dictionary = {
		"error": OK,
		"files": PackedStringArray(),
		"complete": false,
	}
	if (not is_valid_logical_directory_path_for_framework(directory_name) or not is_valid_extension_filter_for_framework(extension_filter)):
		empty_result["error"] = ERR_INVALID_PARAMETER
		return empty_result
	var layout_error: Error = ensure_layout_for_framework()
	if layout_error != OK:
		empty_result["error"] = layout_error
		return empty_result
	var descriptors_result: Dictionary = list_claimed_family_descriptors_for_framework()
	var descriptors_error: Error = GFVariantData.get_option_int(
		descriptors_result,
		"error",
		OK
	) as Error
	if descriptors_error != OK:
		empty_result["error"] = descriptors_error
		return empty_result
	var result: PackedStringArray = PackedStringArray()
	for descriptor_value: Variant in GFVariantData.get_option_array(descriptors_result, "descriptors"):
		var descriptor: Dictionary = GFVariantData.as_dictionary(descriptor_value)
		var logical_path: String = GFVariantData.get_option_string(descriptor, "logical_path")
		if not FileAccess.file_exists(GFVariantData.get_option_string(descriptor, "payload_path")):
			continue
		if not _matches_list_selector(
			logical_path,
			directory_name,
			recursive,
			max_scan_depth
		):
			continue
		if not extension_filter.is_empty() and logical_path.get_extension() != extension_filter:
			continue
		var _appended: bool = result.append(logical_path)
	result.sort()
	var complete: bool = max_file_count <= 0 or result.size() <= max_file_count
	if not complete:
		var _resized: bool = result.resize(max_file_count)
	return {
		"error": OK,
		"files": result,
		"complete": complete,
	}


## 枚举并严格校验 catalog-authoritative family descriptor。
## [br]
## @api framework_internal
## [br]
## @layer standard/utilities/storage
## [br]
## @return Dictionary，包含 error 与按 logical_path 排序的 descriptors。
## [br]
## @schema return: Dictionary，包含 error: Error 和 descriptors: Array[Dictionary]。
func list_claimed_family_descriptors_for_framework() -> Dictionary:
	var empty_result: Dictionary = { "error": OK, "descriptors": [] }
	var layout_error: Error = ensure_layout_for_framework()
	if layout_error != OK:
		empty_result["error"] = layout_error
		return empty_result
	var catalog_root: String = _join_storage_root(
		_storage_root_path,
		"%s/v%d/catalog"
		% [_PRIVATE_ROOT_NAME, _LAYOUT_VERSION]
	)
	var pending_recovery_error: Error = _reconcile_catalog_publish_residue(catalog_root)
	if pending_recovery_error != OK:
		empty_result["error"] = pending_recovery_error
		return empty_result
	var catalog_paths_result: Dictionary = _collect_catalog_paths(catalog_root)
	var collect_error: Error = GFVariantData.get_option_int(
		catalog_paths_result,
		"error",
		OK
	) as Error
	if collect_error != OK:
		empty_result["error"] = collect_error
		return empty_result
	var descriptors: Array[Dictionary] = []
	for catalog_path: String in GFVariantData.get_option_array(catalog_paths_result, "paths"):
		var catalog_result: Dictionary = _read_json_dictionary(catalog_path)
		if not GFVariantData.get_option_bool(catalog_result, "ok"):
			return { "error": ERR_FILE_CORRUPT, "descriptors": [] }
		var catalog: Dictionary = GFVariantData.get_option_dictionary(catalog_result, "data")
		var logical_path: String = GFVariantData.get_option_string(catalog, "logical_path")
		var descriptor: Dictionary = make_family_descriptor_for_framework(_storage_root_path, logical_path)
		if (
			descriptor.is_empty()
			or GFVariantData.get_option_string(descriptor, "catalog_path") != catalog_path
			or validate_family_for_framework(descriptor) != OK
		):
			return { "error": ERR_FILE_CORRUPT, "descriptors": [] }
		descriptors.append(descriptor)
	descriptors.sort_custom(
		func(left: Dictionary, right: Dictionary) -> bool:
			return (GFVariantData.get_option_string(left, "logical_path") < GFVariantData.get_option_string(right, "logical_path"))
	)
	return { "error": OK, "descriptors": descriptors }


## 判断一个已 claim family 是否有 committed payload。
## [br]
## @api framework_internal
## [br]
## @layer standard/utilities/storage
## [br]
## @param descriptor: family descriptor。
## [br]
## @schema descriptor: Dictionary，必须精确匹配 make_family_descriptor_for_framework() 的固定字段与派生路径。
## [br]
## @return catalog/owner 有效且 payload 存在时返回 true。
func has_file_for_framework(descriptor: Dictionary) -> bool:
	return (validate_family_for_framework(descriptor) == OK and FileAccess.file_exists(GFVariantData.get_option_string(descriptor, "payload_path")))


# --- 私有/辅助方法 ---

## 校验 logical path 长度、段数及每段的 portable 规则，可按参数允许空根 selector。
## [br]
## @api private
## [br]
static func _is_valid_logical_path(logical_path: String, allow_empty: bool) -> bool:
	if logical_path.is_empty():
		return allow_empty
	if logical_path.length() > _MAX_LOGICAL_PATH_BYTES:
		return false
	var segments: PackedStringArray = logical_path.split("/", true)
	if segments.is_empty() or segments.size() > _MAX_LOGICAL_SEGMENTS:
		return false
	for segment: String in segments:
		if not _is_valid_logical_segment(segment):
			return false
	return true


## 校验单段长度、首尾字符、允许字符及 Windows 保留设备名。
## [br]
## @api private
## [br]
static func _is_valid_logical_segment(segment: String) -> bool:
	if segment.is_empty() or segment.length() > _MAX_LOGICAL_SEGMENT_BYTES:
		return false
	if not _is_ascii_alnum(segment.substr(0, 1)):
		return false
	if not _is_ascii_alnum(
		segment.substr(
			segment.length() - 1,
			1
		)
	):
		return false
	for index: int in range(segment.length()):
		if not _ALLOWED_SEGMENT_CHARS.contains(segment.substr(index, 1)):
			return false
	var stem: String = segment.get_slice(".", 0)
	return not _RESERVED_DEVICE_STEMS.has(stem)


## 判断单个字符是否属于小写 ASCII 字母或数字集合。
## [br]
## @api private
## [br]
static func _is_ascii_alnum(character: String) -> bool:
	return character.length() == 1 and _ALNUM_CHARS.contains(character)


## 接受精确 user:// 根，或其下符合 portable logical directory 规则的路径。
## [br]
## @api private
## [br]
static func _is_valid_storage_root(storage_root_path: String) -> bool:
	if storage_root_path == "user://":
		return true
	if not storage_root_path.begins_with("user://"):
		return false
	var relative_root: String = storage_root_path.trim_prefix("user://")
	return is_valid_logical_directory_path_for_framework(relative_root)


## 按域文本、NUL 分隔字节和 logical path 顺序计算 SHA-256 十六进制摘要。
## [br]
## @api private
## [br]
static func _make_logical_digest(logical_path: String) -> String:
	var hashing: HashingContext = HashingContext.new()
	var start_error: Error = hashing.start(HashingContext.HASH_SHA256)
	if start_error != OK:
		return ""
	var domain_error: Error = hashing.update(_IDENTITY_DOMAIN.to_utf8_buffer())
	if domain_error != OK:
		return ""
	var separator_error: Error = hashing.update(PackedByteArray([0]))
	if separator_error != OK:
		return ""
	var logical_error: Error = hashing.update(logical_path.to_utf8_buffer())
	if logical_error != OK:
		return ""
	return hashing.finish().hex_encode()


## 保留合法 lowercase 扩展名；缺失或不合法时使用 bin。
## [br]
## @api private
## [br]
static func _derive_physical_extension(logical_path: String) -> String:
	var extension: String = logical_path.get_extension()
	if not is_valid_extension_filter_for_framework(extension):
		return "bin"
	return extension if not extension.is_empty() else "bin"


## 将相对私有路径拼到 root；user:// 根单独处理以避免多余分隔符。
## [br]
## @api private
## [br]
static func _join_storage_root(storage_root_path: String, relative_path: String) -> String:
	if storage_root_path == "user://":
		return "user://" + relative_path
	return storage_root_path + "/" + relative_path


## 创建包含 schema、版本、路径 profile、identity 算法和私有命名空间的基础 manifest。
## [br]
## @api private
## [br]
static func _make_layout_manifest() -> Dictionary:
	return {
		"schema": _LAYOUT_SCHEMA,
		"schema_version": _LAYOUT_VERSION,
		"path_profile": _PATH_PROFILE,
		"identity_algorithm": _IDENTITY_ALGORITHM,
		"private_namespace": _PRIVATE_ROOT_NAME,
	}


## 只读检查 revision 创建前缀，并验证 layout pending 候选的结构及 incarnation 一致性。
## [br]
## @api private
## [br]
func _inspect_revision_creation_prefix(private_root: String) -> Dictionary:
	# Utility 在进入前验证 user:// 到 private root 的所有祖先；这里不跟随待续建目录或记录的链接。
	if _path_leaf_is_link(private_root):
		return { "error": ERR_FILE_CORRUPT }
	if not _path_leaf_exists(private_root):
		return { "error": OK }
	if not DirAccess.dir_exists_absolute(private_root):
		return { "error": ERR_FILE_CORRUPT }
	var private_entries: Dictionary = _read_directory_entries_bounded(private_root, _MAX_RESET_LAYOUT_INSPECTION_ENTRIES)
	var private_error: Error = GFVariantData.get_option_int(
		private_entries,
		"error",
		ERR_FILE_CORRUPT
	) as Error
	if private_error != OK:
		return { "error": private_error }
	var private_names: Array = GFVariantData.get_option_array(private_entries, "names")
	if private_names.is_empty():
		return { "error": OK }
	if private_names != ["v%d" % _LAYOUT_VERSION]:
		return { "error": ERR_ALREADY_EXISTS }
	var version_root: String = private_root.path_join("v%d" % _LAYOUT_VERSION)
	if _path_leaf_is_link(version_root) or not DirAccess.dir_exists_absolute(version_root):
		return { "error": ERR_FILE_CORRUPT }
	var version_entries: Dictionary = _read_directory_entries_bounded(version_root, _MAX_RESET_LAYOUT_INSPECTION_ENTRIES)
	var version_error: Error = GFVariantData.get_option_int(
		version_entries,
		"error",
		ERR_FILE_CORRUPT
	) as Error
	if version_error != OK:
		return { "error": version_error }
	var incarnation: String = ""
	for entry: String in GFVariantData.get_option_array(version_entries, "names"):
		if not _is_publish_pending_leaf(entry, "layout.json"):
			return { "error": ERR_ALREADY_EXISTS }
		var pending_path: String = version_root.path_join(entry)
		if _path_leaf_is_link(pending_path) or not FileAccess.file_exists(pending_path):
			return { "error": ERR_FILE_CORRUPT }
		var pending_read: Dictionary = _read_json_dictionary(pending_path)
		if not GFVariantData.get_option_bool(pending_read, "ok"):
			return {
				"error": GFVariantData.get_option_int(
					pending_read,
					"error",
					ERR_FILE_CORRUPT
				),
			}
		var pending_layout: Dictionary = GFVariantData.get_option_dictionary(pending_read, "data")
		var pending_incarnation: String = GFVariantData.get_option_string(pending_layout, "storage_incarnation")
		if not _is_valid_layout_manifest(pending_layout) or pending_incarnation.is_empty():
			return { "error": ERR_FILE_CORRUPT }
		if not incarnation.is_empty() and incarnation != pending_incarnation:
			return { "error": ERR_FILE_CORRUPT }
		incarnation = pending_incarnation
	# 在所有候选均验证成功前，不发布 layout、不删除 pending，也不生成替代 incarnation。
	return { "error": OK, "incarnation": incarnation }


## 接受精确基础 manifest，或携带合法 UUID v4 incarnation 的 schema 2 manifest。
## [br]
## @api private
## [br]
static func _is_valid_layout_manifest(manifest: Dictionary) -> bool:
	if _records_match_expected(
		manifest,
		_make_layout_manifest()
	):
		return true
	var incarnation: String = GFVariantData.get_option_string(manifest, "storage_incarnation")
	return (
		GFUuid.is_valid(incarnation, 4)
		and _records_match_expected(
			manifest,
			_make_revision_layout_manifest(incarnation)
		)
	)


## 从基础 manifest 构造 schema_version 为 2 并写入 incarnation 的布局记录。
## [br]
## @api private
## [br]
static func _make_revision_layout_manifest(incarnation: String) -> Dictionary:
	var result: Dictionary = _make_layout_manifest()
	result["schema_version"] = 2
	result["storage_incarnation"] = incarnation
	return result


## 组装 reset layout 检查使用的 status 与 Error 字段。
## [br]
## @api private
## [br]
static func _make_layout_inspection(status: StringName, error: Error) -> Dictionary:
	return { "status": status, "error": int(error), }


## 按给定 schema 和 descriptor 构造含 logical identity 摘要及 payload leaf 的固定记录。
## [br]
## @api private
## [br]
static func _make_identity_record(schema: String, descriptor: Dictionary) -> Dictionary:
	return {
		"schema": schema,
		"schema_version": _LAYOUT_VERSION,
		"path_profile": _PATH_PROFILE,
		"identity_algorithm": _IDENTITY_ALGORITHM,
		"logical_path": GFVariantData.get_option_string(descriptor, "logical_path"),
		"logical_sha256": GFVariantData.get_option_string(descriptor, "logical_sha256"),
		"family_id": GFVariantData.get_option_string(descriptor, "family_id"),
		"payload_leaf": GFVariantData.get_option_string(descriptor, "payload_path").get_file(),
	}


## 将记录与由 schema 和 descriptor 派生的固定 identity 字段逐项比较。
## [br]
## @api private
## [br]
static func _matches_identity_record(
	record: Dictionary,
	schema: String,
	descriptor: Dictionary
) -> bool:
	return _records_match_expected(
		record,
		_make_identity_record(schema, descriptor)
	)


## 要求记录键数量和集合与 expected 完全一致，并按类型比较各字段值。
## [br]
## @api private
## [br]
static func _records_match_expected(record: Dictionary, expected: Dictionary) -> bool:
	if record.size() != expected.size():
		return false
	for key: Variant in expected.keys():
		if not record.has(key):
			return false
		var expected_value: Variant = expected[key]
		var actual_value: Variant = record[key]
		if expected_value is int:
			if GFVariantData.to_exact_int(actual_value, -1) != expected_value:
				return false
		elif typeof(actual_value) != typeof(expected_value) or actual_value != expected_value:
			return false
	return true


## 重新派生 descriptor 并要求其与当前 root 下的完整预期字典相等。
## [br]
## @api private
## [br]
func _validate_descriptor(descriptor: Dictionary) -> Error:
	if _storage_root_path.is_empty():
		return ERR_INVALID_PARAMETER
	var logical_path: String = GFVariantData.get_option_string(descriptor, "logical_path")
	var expected: Dictionary = make_family_descriptor_for_framework(_storage_root_path, logical_path)
	if expected.is_empty() or descriptor != expected:
		return ERR_INVALID_PARAMETER
	return OK


## 在 revision upgrade 上下文中检查固定目录、intent 与旧/暂存 layout 记录。
## [br]
## @api private
## [br]
func _validate_revision_upgrade_layout() -> Error:
	if _storage_root_path.is_empty() or _revision_upgrade_intent.is_empty():
		return ERR_INVALID_PARAMETER
	var private_root: String = _join_storage_root(_storage_root_path, _PRIVATE_ROOT_NAME)
	var version_root: String = private_root.path_join("v1")
	for directory_path: String in [
		_storage_root_path,
		private_root,
		version_root,
		version_root.path_join("catalog"),
		version_root.path_join("families"),
	]:
		if _path_leaf_is_link(directory_path) or not DirAccess.dir_exists_absolute(directory_path):
			return ERR_FILE_CORRUPT
	var private_entries: Dictionary = _read_directory_entries_bounded(private_root, 2)
	if GFVariantData.get_option_int(
		private_entries,
		"error",
		ERR_FILE_CORRUPT
	) != OK:
		return GFVariantData.get_option_int(
			private_entries,
			"error",
			ERR_FILE_CORRUPT
		) as Error
	if GFVariantData.get_option_array(private_entries, "names") != ["v1"]:
		return ERR_FILE_CORRUPT
	var entries: Dictionary = _read_directory_entries_bounded(version_root, 8)
	if GFVariantData.get_option_int(
		entries,
		"error",
		ERR_FILE_CORRUPT
	) != OK:
		return GFVariantData.get_option_int(
			entries,
			"error",
			ERR_FILE_CORRUPT
		) as Error
	for leaf: String in GFVariantData.get_option_array(entries, "names"):
		if leaf in ["catalog", "families"]:
			continue
		if (
			leaf
			not in [
				"layout.json",
				"upgrade.intent.json",
				"upgrade.cursor.json",
				"upgrade.cursor.pending.json",
				"upgrade.layout.json",
			]
		):
			return ERR_FILE_CORRUPT
		var leaf_path: String = version_root.path_join(leaf)
		if _path_leaf_is_link(leaf_path) or not FileAccess.file_exists(leaf_path):
			return ERR_FILE_CORRUPT
	var intent_read: Dictionary = _read_json_dictionary(version_root.path_join("upgrade.intent.json"))
	if (
		not GFVariantData.get_option_bool(intent_read, "ok")
		or not _records_match_expected(
			GFVariantData.get_option_dictionary(intent_read, "data"),
			_revision_upgrade_intent
		)
	):
		return ERR_FILE_CORRUPT
	var incarnation: String = GFVariantData.get_option_string(_revision_upgrade_intent, "storage_incarnation")
	var layout_path: String = version_root.path_join("layout.json")
	var layout_read: Dictionary = _read_json_dictionary(layout_path)
	var layout: Dictionary = GFVariantData.get_option_dictionary(layout_read, "data")
	if GFVariantData.get_option_bool(layout_read, "ok"):
		if _records_match_expected(
			layout,
			_make_revision_layout_manifest(incarnation)
		):
			return OK
		if (
			_records_match_expected(
				layout,
				_make_layout_manifest()
			)
			and (FileAccess.get_sha256(layout_path) == GFVariantData.get_option_string(_revision_upgrade_intent, "old_layout_hash"))
		):
			return OK
		return ERR_FILE_CORRUPT
	if GFVariantData.get_option_int(
		layout_read,
		"error",
		ERR_FILE_CORRUPT
	) != ERR_FILE_NOT_FOUND:
		return GFVariantData.get_option_int(
			layout_read,
			"error",
			ERR_FILE_CORRUPT
		) as Error
	var staged_read: Dictionary = _read_json_dictionary(version_root.path_join("upgrade.layout.json"))
	return (
		OK
		if (
			GFVariantData.get_option_bool(staged_read, "ok")
			and _records_match_expected(
				GFVariantData.get_option_dictionary(staged_read, "data"),
				_make_revision_layout_manifest(incarnation)
			)
		)
		else ERR_FILE_CORRUPT
	)


## 校验 family 目录仅含匹配 descriptor 的 owner.json。
## [br]
## @api private
## [br]
func _validate_owner_only_claim(descriptor: Dictionary) -> Error:
	var family_path: String = GFVariantData.get_option_string(descriptor, "family_path")
	var owner_path: String = GFVariantData.get_option_string(descriptor, "owner_path")
	if (
		not DirAccess.dir_exists_absolute(family_path)
		or _path_leaf_is_link(family_path)
		or not FileAccess.file_exists(owner_path)
		or _path_leaf_is_link(owner_path)
	):
		return ERR_FILE_CORRUPT
	var entries: Dictionary = _read_directory_entries_bounded(family_path, 2)
	if GFVariantData.get_option_int(
		entries,
		"error",
		OK
	) != OK:
		return GFVariantData.get_option_int(
			entries,
			"error",
			ERR_FILE_CANT_READ
		) as Error
	var names: Array = GFVariantData.get_option_array(entries, "names")
	if names != ["owner.json"]:
		return ERR_FILE_CORRUPT
	var owner_result: Dictionary = _read_json_dictionary(owner_path)
	if not GFVariantData.get_option_bool(owner_result, "ok"):
		return ERR_FILE_CORRUPT
	if not _matches_identity_record(
		GFVariantData.get_option_dictionary(owner_result, "data"),
		_OWNER_SCHEMA,
		descriptor
	):
		return ERR_FILE_CORRUPT
	return OK


## 在单写者根目录契约下枚举并验证有限数量的 claim 暂存目录；未发布的空或截断写入可清理。
## 目标 family 尚不存在时提升排序后的首个合法暂存目录，再清理其余暂存；非法命名、链接或未知内容均返回错误。
## [br]
## @api private
func _reconcile_claim_staging(descriptor: Dictionary) -> Error:
	var family_path: String = GFVariantData.get_option_string(descriptor, "family_path")
	var family_parent: String = family_path.get_base_dir()
	var prefix: String = family_path.get_file() + _CLAIM_STAGING_SEPARATOR
	var staging_paths: Array[String] = []
	var family_directory: DirAccess = _IO_TRACE.open_directory(family_parent)
	if family_directory == null:
		return ERR_FILE_CANT_OPEN
	var begin_error: Error = family_directory.list_dir_begin()
	if begin_error != OK:
		return begin_error
	var entry: String = family_directory.get_next()
	while not entry.is_empty():
		if not entry.begins_with(prefix):
			entry = family_directory.get_next()
			continue
		if staging_paths.size() >= _MAX_CLAIM_STAGING_CANDIDATES:
			family_directory.list_dir_end()
			return ERR_OUT_OF_MEMORY
		var claim_id: String = entry.trim_prefix(prefix)
		if (
			not GFUuid.is_valid(claim_id, 4)
			or family_directory.is_link(entry)
			or not family_directory.current_is_dir()
		):
			family_directory.list_dir_end()
			return ERR_FILE_CORRUPT
		staging_paths.append(family_parent.path_join(entry))
		entry = family_directory.get_next()
	family_directory.list_dir_end()
	staging_paths.sort()
	var valid_staging_paths: Array[String] = []
	for staging_path: String in staging_paths:
		var staging_error: Error = _validate_claim_staging(descriptor, staging_path)
		if staging_error == ERR_FILE_NOT_FOUND:
			# staging 尚未发布；在单写者 root 契约下，空目录或截断的 owner 写入可安全丢弃。
			var incomplete_cleanup_error: Error = _remove_claim_staging(staging_path)
			if incomplete_cleanup_error != OK:
				return incomplete_cleanup_error
			continue
		if staging_error != OK:
			return staging_error
		valid_staging_paths.append(staging_path)
	if not _path_leaf_exists(family_path) and not valid_staging_paths.is_empty():
		var promoted_path: String = valid_staging_paths[0]
		var promote_error: Error = _IO_TRACE.rename(promoted_path, family_path)
		if promote_error != OK and not _path_leaf_exists(family_path):
			return promote_error
	for staging_path: String in valid_staging_paths:
		if _path_leaf_exists(staging_path):
			var cleanup_error: Error = _remove_claim_staging(staging_path)
			if cleanup_error != OK:
				return cleanup_error
	return OK


## 校验 claim staging 目录、owner.json 形状及其 descriptor identity。
## [br]
## @api private
## [br]
func _validate_claim_staging(descriptor: Dictionary, staging_path: String) -> Error:
	if (not DirAccess.dir_exists_absolute(staging_path) or _path_leaf_is_link(staging_path)):
		return ERR_FILE_CORRUPT
	var entries: Dictionary = _read_directory_entries_bounded(staging_path, 2)
	var entries_error: Error = GFVariantData.get_option_int(
		entries,
		"error",
		OK
	) as Error
	if entries_error != OK:
		return entries_error
	var names: Array = GFVariantData.get_option_array(entries, "names")
	if names.is_empty():
		return ERR_FILE_NOT_FOUND
	if names != ["owner.json"]:
		return ERR_FILE_CORRUPT
	var owner_path: String = staging_path.path_join("owner.json")
	if not FileAccess.file_exists(owner_path) or _path_leaf_is_link(owner_path):
		return ERR_FILE_CORRUPT
	var owner_result: Dictionary = _read_json_dictionary(owner_path)
	if not GFVariantData.get_option_bool(owner_result, "ok"):
		var owner_error: Error = GFVariantData.get_option_int(
			owner_result,
			"error",
			ERR_FILE_CORRUPT
		) as Error
		return ERR_FILE_NOT_FOUND if owner_error in [ERR_FILE_NOT_FOUND, ERR_FILE_CORRUPT] else owner_error
	return (
		OK
		if _matches_identity_record(
			GFVariantData.get_option_dictionary(owner_result, "data"),
			_OWNER_SCHEMA,
			descriptor
		)
		else ERR_FILE_CORRUPT
	)


## 限制 family 目录中的文件名集合，并拒绝链接或子目录成员。
## [br]
## @api private
## [br]
func _validate_family_entries(descriptor: Dictionary) -> Error:
	var family_path: String = GFVariantData.get_option_string(descriptor, "family_path")
	var entries: Dictionary = _read_directory_entries_bounded(family_path, 16)
	var entries_error: Error = GFVariantData.get_option_int(
		entries,
		"error",
		OK
	) as Error
	if entries_error != OK:
		return entries_error
	var allowed: Dictionary = {
		"owner.json": true,
		GFVariantData.get_option_string(descriptor, "payload_path").get_file(): true,
		GFVariantData.get_option_string(descriptor, "candidate_path").get_file(): true,
		GFVariantData.get_option_string(descriptor, "backup_path").get_file(): true,
		"transaction.prepare.json": true,
		"transaction.prepare.pending.json": true,
		"transaction.commit.json": true,
		"transaction.commit.pending.json": true,
		GFVariantData.get_option_string(descriptor, "resource_stage_path").get_file(): true,
	}
	if not get_revision_incarnation_for_framework().is_empty():
		allowed["committed-state.json"] = true
	for entry: String in GFVariantData.get_option_array(entries, "names"):
		if not allowed.has(entry):
			return ERR_FILE_CORRUPT
		var child_path: String = family_path.path_join(entry)
		if _path_leaf_is_link(child_path) or DirAccess.dir_exists_absolute(child_path):
			return ERR_FILE_CORRUPT
	return OK


## 遍历两级十六进制 shard，校验 catalog leaf 形状并返回排序后的路径数组。
## [br]
## @api private
## [br]
func _collect_catalog_paths(catalog_root: String) -> Dictionary:
	var result: Array[String] = []
	var first_level: Dictionary = _read_directory_entries(catalog_root)
	var first_error: Error = GFVariantData.get_option_int(
		first_level,
		"error",
		OK
	) as Error
	if first_error != OK:
		return { "error": first_error, "paths": result }
	for first_shard: String in GFVariantData.get_option_array(first_level, "names"):
		if not _is_hex_shard(first_shard):
			return { "error": ERR_FILE_CORRUPT, "paths": [] }
		var first_path: String = catalog_root.path_join(first_shard)
		if not DirAccess.dir_exists_absolute(first_path):
			return { "error": ERR_FILE_CORRUPT, "paths": [] }
		var second_level: Dictionary = _read_directory_entries(first_path)
		var second_error: Error = GFVariantData.get_option_int(
			second_level,
			"error",
			OK
		) as Error
		if second_error != OK:
			return { "error": second_error, "paths": [] }
		for second_shard: String in GFVariantData.get_option_array(second_level, "names"):
			if not _is_hex_shard(second_shard):
				return { "error": ERR_FILE_CORRUPT, "paths": [] }
			var second_path: String = first_path.path_join(second_shard)
			if not DirAccess.dir_exists_absolute(second_path):
				return { "error": ERR_FILE_CORRUPT, "paths": [] }
			var leaf_entries: Dictionary = _read_directory_entries(second_path)
			var leaf_error: Error = GFVariantData.get_option_int(
				leaf_entries,
				"error",
				OK
			) as Error
			if leaf_error != OK:
				return { "error": leaf_error, "paths": [] }
			for leaf_name: String in GFVariantData.get_option_array(leaf_entries, "names"):
				if not _is_catalog_leaf(
					leaf_name,
					first_shard,
					second_shard
				):
					return { "error": ERR_FILE_CORRUPT, "paths": [] }
				if DirAccess.dir_exists_absolute(second_path.path_join(leaf_name)):
					return { "error": ERR_FILE_CORRUPT, "paths": [] }
				result.append(second_path.path_join(leaf_name))
	result.sort()
	return { "error": OK, "paths": result }


## 扫描 catalog 分片中的 pending 记录，验证逻辑身份后按目标路径排序并发布。
## [br]
## @api private
## [br]
func _reconcile_catalog_publish_residue(catalog_root: String) -> Error:
	var pending_targets: Dictionary = {}
	var first_level: Dictionary = _read_directory_entries(catalog_root)
	var first_error: Error = GFVariantData.get_option_int(
		first_level,
		"error",
		OK
	) as Error
	if first_error != OK:
		return first_error
	for first_shard: String in GFVariantData.get_option_array(first_level, "names"):
		if not _is_hex_shard(first_shard):
			return ERR_FILE_CORRUPT
		var first_path: String = catalog_root.path_join(first_shard)
		if not DirAccess.dir_exists_absolute(first_path):
			return ERR_FILE_CORRUPT
		var second_level: Dictionary = _read_directory_entries(first_path)
		var second_error: Error = GFVariantData.get_option_int(
			second_level,
			"error",
			OK
		) as Error
		if second_error != OK:
			return second_error
		for second_shard: String in GFVariantData.get_option_array(second_level, "names"):
			if not _is_hex_shard(second_shard):
				return ERR_FILE_CORRUPT
			var second_path: String = first_path.path_join(second_shard)
			if not DirAccess.dir_exists_absolute(second_path):
				return ERR_FILE_CORRUPT
			var leaf_entries: Dictionary = _read_directory_entries(second_path)
			var leaf_error: Error = GFVariantData.get_option_int(
				leaf_entries,
				"error",
				OK
			) as Error
			if leaf_error != OK:
				return leaf_error
			for leaf_name: String in GFVariantData.get_option_array(leaf_entries, "names"):
				if _is_catalog_leaf(
					leaf_name,
					first_shard,
					second_shard
				):
					continue
				var separator_index: int = leaf_name.find(_PUBLISH_PENDING_SEPARATOR)
				if separator_index <= 0:
					return ERR_FILE_CORRUPT
				var target_leaf: String = leaf_name.substr(0, separator_index)
				if (
					not _is_catalog_leaf(
						target_leaf,
						first_shard,
						second_shard
					)
					or not _is_publish_pending_leaf(leaf_name, target_leaf)
				):
					return ERR_FILE_CORRUPT
				var pending_path: String = second_path.path_join(leaf_name)
				if DirAccess.dir_exists_absolute(pending_path):
					return ERR_FILE_CORRUPT
				var pending_result: Dictionary = _read_json_dictionary(pending_path)
				if not GFVariantData.get_option_bool(pending_result, "ok"):
					return ERR_FILE_CORRUPT
				var pending_record: Dictionary = GFVariantData.get_option_dictionary(pending_result, "data")
				var logical_path: String = GFVariantData.get_option_string(pending_record, "logical_path")
				var descriptor: Dictionary = make_family_descriptor_for_framework(_storage_root_path, logical_path)
				var target_path: String = second_path.path_join(target_leaf)
				var expected: Dictionary = _make_identity_record(_CATALOG_SCHEMA, descriptor)
				if (
					descriptor.is_empty()
					or GFVariantData.get_option_string(descriptor, "catalog_path") != target_path
					or not _records_match_expected(pending_record, expected)
				):
					return ERR_FILE_CORRUPT
				pending_targets[target_path] = expected
	var target_paths: Array[String] = []
	for target_path_value: Variant in pending_targets.keys():
		target_paths.append(GFVariantData.to_text(target_path_value))
	target_paths.sort()
	for target_path: String in target_paths:
		var publish_error: Error = _publish_json_if_absent(
			target_path,
			GFVariantData.get_option_dictionary(pending_targets, target_path)
		)
		if publish_error != OK:
			return publish_error
	return OK


## 判断 shard 名是否恰为两个小写十六进制字符。
## [br]
## @api private
## [br]
static func _is_hex_shard(value: String) -> bool:
	if value.length() != 2:
		return false
	return _HEX_CHARS.contains(value.substr(0, 1)) and _HEX_CHARS.contains(value.substr(1, 1))


## 校验 catalog leaf 是以给定两级 shard 开头的 64 位小写 SHA-256 JSON 文件名。
## [br]
## @api private
## [br]
static func _is_catalog_leaf(
	leaf_name: String,
	first_shard: String,
	second_shard: String
) -> bool:
	if not leaf_name.ends_with(".json"):
		return false
	var digest: String = leaf_name.trim_suffix(".json")
	if digest.length() != 64 or not digest.begins_with(first_shard + second_shard):
		return false
	for index: int in range(digest.length()):
		if not _HEX_CHARS.contains(digest.substr(index, 1)):
			return false
	return true


## 校验 pending leaf 使用目标文件名、固定分隔符和 UUID v4 后缀。
## [br]
## @api private
## [br]
static func _is_publish_pending_leaf(leaf_name: String, target_leaf: String) -> bool:
	var prefix: String = target_leaf + _PUBLISH_PENDING_SEPARATOR
	if not leaf_name.begins_with(prefix):
		return false
	return GFUuid.is_valid(
		leaf_name.trim_prefix(prefix),
		4
	)


## 按目录前缀、recursive 标志和最大相对深度筛选 logical path。
## [br]
## @api private
## [br]
static func _matches_list_selector(
	logical_path: String,
	directory_name: String,
	recursive: bool,
	max_scan_depth: int
) -> bool:
	var remainder: String = logical_path
	if not directory_name.is_empty():
		var prefix: String = directory_name + "/"
		if not logical_path.begins_with(prefix):
			return false
		remainder = logical_path.trim_prefix(prefix)
	var directory_depth: int = maxi(
		remainder.get_slice_count("/") - 1,
		0
	)
	if not recursive and directory_depth > 0:
		return false
	return max_scan_depth <= 0 or directory_depth <= max_scan_depth


## 在目标缺失时写入并验证 pending JSON 后重命名发布；已有目标必须与预期记录相同。
## [br]
## @api private
## [br]
func _publish_json_if_absent(path: String, data: Dictionary) -> Error:
	if path.is_empty():
		return ERR_INVALID_PARAMETER
	var parent_error: Error = _ensure_directory(path.get_base_dir())
	if parent_error != OK:
		return parent_error
	var pending_recovery_error: Error = _reconcile_publish_pending_files(path, data)
	if pending_recovery_error != OK:
		return pending_recovery_error
	if _path_leaf_exists(path):
		if not FileAccess.file_exists(path) or _path_leaf_is_link(path):
			return ERR_FILE_CORRUPT
		var existing: Dictionary = _read_json_dictionary(path)
		if not GFVariantData.get_option_bool(existing, "ok"):
			return ERR_FILE_CORRUPT
		return (
			OK
			if _records_match_expected(
				GFVariantData.get_option_dictionary(existing, "data"),
				data
			)
			else ERR_FILE_CORRUPT
		)
	var pending_path: String = path + _PUBLISH_PENDING_SEPARATOR + GFUuid.generate_v4()
	var write_error: Error = _write_json_direct(pending_path, data)
	if write_error != OK:
		return write_error
	var pending_result: Dictionary = _read_json_dictionary(pending_path)
	if (
		not GFVariantData.get_option_bool(pending_result, "ok")
		or not _records_match_expected(
			GFVariantData.get_option_dictionary(pending_result, "data"),
			data
		)
	):
		var _invalid_pending_cleanup: Error = _remove_file_if_exists(pending_path)
		return ERR_FILE_CORRUPT
	var publish_error: Error = _IO_TRACE.rename(pending_path, path)
	if publish_error != OK:
		var _pending_cleanup_after_race: Error = _remove_file_if_exists(pending_path)
		if not FileAccess.file_exists(path):
			return publish_error
		var raced: Dictionary = _read_json_dictionary(path)
		if (
			not GFVariantData.get_option_bool(raced, "ok")
			or not _records_match_expected(
				GFVariantData.get_option_dictionary(raced, "data"),
				data
			)
		):
			return ERR_FILE_CORRUPT
	return OK


## 扫描目标旁的 pending 文件，验证候选、恢复缺失目标并清理其余候选。
## [br]
## @api private
## [br]
func _reconcile_publish_pending_files(path: String, expected: Dictionary) -> Error:
	var parent_path: String = path.get_base_dir()
	var target_leaf: String = path.get_file()
	var prefix: String = target_leaf + _PUBLISH_PENDING_SEPARATOR
	var candidate_paths: Array[String] = []
	var parent_directory: DirAccess = _IO_TRACE.open_directory(parent_path)
	if parent_directory == null:
		return ERR_FILE_CANT_OPEN
	parent_directory.include_hidden = true
	var begin_error: Error = parent_directory.list_dir_begin()
	if begin_error != OK:
		return begin_error
	var entry: String = parent_directory.get_next()
	while not entry.is_empty():
		if not entry.begins_with(prefix):
			entry = parent_directory.get_next()
			continue
		if candidate_paths.size() >= _MAX_PUBLISH_PENDING_CANDIDATES:
			parent_directory.list_dir_end()
			return ERR_OUT_OF_MEMORY
		if (
			not _is_publish_pending_leaf(entry, target_leaf)
			or parent_directory.is_link(entry)
			or parent_directory.current_is_dir()
		):
			parent_directory.list_dir_end()
			return ERR_FILE_CORRUPT
		candidate_paths.append(parent_path.path_join(entry))
		entry = parent_directory.get_next()
	parent_directory.list_dir_end()
	candidate_paths.sort()
	var pending_paths: Array[String] = []
	var malformed_pending_paths: Array[String] = []
	for pending_path: String in candidate_paths:
		if DirAccess.dir_exists_absolute(pending_path) or _path_leaf_is_link(pending_path):
			return ERR_FILE_CORRUPT
		var pending_result: Dictionary = _read_json_dictionary(pending_path)
		if not GFVariantData.get_option_bool(pending_result, "ok"):
			malformed_pending_paths.append(pending_path)
			continue
		if not _records_match_expected(
			GFVariantData.get_option_dictionary(pending_result, "data"),
			expected
		):
			return ERR_FILE_CORRUPT
		pending_paths.append(pending_path)
	pending_paths.sort()
	malformed_pending_paths.sort()
	if _path_leaf_exists(path):
		if not FileAccess.file_exists(path) or _path_leaf_is_link(path):
			return ERR_FILE_CORRUPT
		var existing: Dictionary = _read_json_dictionary(path)
		if (
			not GFVariantData.get_option_bool(existing, "ok")
			or not _records_match_expected(
				GFVariantData.get_option_dictionary(existing, "data"),
				expected
			)
		):
			return ERR_FILE_CORRUPT
		for malformed_path: String in malformed_pending_paths:
			var malformed_cleanup_error: Error = _remove_file_if_exists(malformed_path)
			if malformed_cleanup_error != OK:
				return malformed_cleanup_error
		for pending_path: String in pending_paths:
			var cleanup_error: Error = _remove_file_if_exists(pending_path)
			if cleanup_error != OK:
				return cleanup_error
		return OK
	for malformed_path: String in malformed_pending_paths:
		var malformed_cleanup_error: Error = _remove_file_if_exists(malformed_path)
		if malformed_cleanup_error != OK:
			return malformed_cleanup_error
	if pending_paths.is_empty():
		return OK
	var promoted_path: String = pending_paths[0]
	var promote_error: Error = _IO_TRACE.rename(promoted_path, path)
	if promote_error != OK and not FileAccess.file_exists(path):
		return promote_error
	var published: Dictionary = _read_json_dictionary(path)
	if (
		not GFVariantData.get_option_bool(published, "ok")
		or not _records_match_expected(
			GFVariantData.get_option_dictionary(published, "data"),
			expected
		)
	):
		return ERR_FILE_CORRUPT
	for pending_path: String in pending_paths:
		if pending_path == promoted_path:
			continue
		var cleanup_error: Error = _remove_file_if_exists(pending_path)
		if cleanup_error != OK:
			return cleanup_error
	return OK


## 将字典 JSON 写入目标文件、flush 并关闭后返回文件 I/O 错误码。
## [br]
## @api private
## [br]
static func _write_json_direct(path: String, data: Dictionary) -> Error:
	if path.is_empty():
		return ERR_INVALID_PARAMETER
	var file: FileAccess = _IO_TRACE.open(path, FileAccess.WRITE)
	if file == null:
		return FileAccess.get_open_error()
	var _stored: bool = file.store_string(JSON.stringify(data, "\t")) != null
	file.flush()
	var write_error: Error = file.get_error()
	file.close()
	return write_error


## 读取不超过 manifest 上限的 JSON 文件，并仅接受顶层 Dictionary。
## [br]
## @api private
## [br]
static func _read_json_dictionary(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {
			"ok": false,
			"error": ERR_FILE_NOT_FOUND,
			"data": {},
		}
	var file: FileAccess = _IO_TRACE.open(path, FileAccess.READ)
	if file == null:
		return {
			"ok": false,
			"error": FileAccess.get_open_error(),
			"data": {},
		}
	var length: int = file.get_length()
	if length <= 0 or length > _MAX_MANIFEST_BYTES:
		file.close()
		return {
			"ok": false,
			"error": ERR_FILE_CORRUPT,
			"data": {},
		}
	var text: String = file.get_as_text()
	var read_error: Error = file.get_error()
	file.close()
	if read_error != OK:
		return {
			"ok": false,
			"error": read_error,
			"data": {},
		}
	var parser: JSON = JSON.new()
	if parser.parse(text) != OK:
		return {
			"ok": false,
			"error": ERR_FILE_CORRUPT,
			"data": {},
		}
	var parsed: Variant = parser.data
	if not parsed is Dictionary:
		return {
			"ok": false,
			"error": ERR_FILE_CORRUPT,
			"data": {},
		}
	var data: Dictionary = parsed
	return {
		"ok": true,
		"error": OK,
		"data": data,
	}


## 确保路径目录存在；空路径返回参数错误，否则递归创建缺失目录。
## [br]
## @api private
## [br]
static func _ensure_directory(path: String) -> Error:
	if path.is_empty():
		return ERR_INVALID_PARAMETER
	if DirAccess.dir_exists_absolute(path):
		return OK
	return _IO_TRACE.mkdir(path)


## 文件不存在时返回 OK；存在时调用 DirAccess.remove_absolute。
## [br]
## @api private
## [br]
static func _remove_file_if_exists(path: String) -> Error:
	if not FileAccess.file_exists(path):
		return OK
	return DirAccess.remove_absolute(path)


## 校验 staging 目录与 owner 项形状后移除 owner 文件和 staging 目录。
## [br]
## @api private
## [br]
static func _remove_claim_staging(staging_path: String) -> Error:
	if _path_leaf_is_link(staging_path):
		return ERR_FILE_CORRUPT
	if not _path_leaf_exists(staging_path):
		return OK
	if not DirAccess.dir_exists_absolute(staging_path):
		return ERR_FILE_CORRUPT
	var owner_path: String = staging_path.path_join("owner.json")
	var owner_error: Error = OK
	if _path_leaf_is_link(owner_path):
		owner_error = DirAccess.remove_absolute(owner_path)
	elif DirAccess.dir_exists_absolute(owner_path):
		owner_error = ERR_FILE_CORRUPT
	else:
		owner_error = _remove_file_if_exists(owner_path)
	if owner_error != OK:
		return owner_error
	return DirAccess.remove_absolute(staging_path)


## 读取目录全部条目并按名称排序，返回 names 与 Error。
## [br]
## @api private
## [br]
static func _read_directory_entries(path: String) -> Dictionary:
	var dir: DirAccess = _IO_TRACE.open_directory(path)
	if dir == null:
		return { "error": ERR_FILE_CANT_OPEN, "names": [] }
	# Catalog 库存必须包含全部物理证据，再由调用方校验形状和归属。
	dir.include_hidden = true
	var begin_error: Error = dir.list_dir_begin()
	if begin_error != OK:
		return { "error": begin_error, "names": [] }
	var names: Array[String] = []
	var entry: String = dir.get_next()
	while not entry.is_empty():
		names.append(entry)
		entry = dir.get_next()
	dir.list_dir_end()
	names.sort()
	return { "error": OK, "names": names }


## 包含隐藏条目读取目录；超过 max_entries 或参数无效时返回错误和空 names。
## [br]
## @api private
## [br]
static func _read_directory_entries_bounded(path: String, max_entries: int) -> Dictionary:
	if max_entries <= 0:
		return { "error": ERR_INVALID_PARAMETER, "names": [] }
	var dir: DirAccess = _IO_TRACE.open_directory(path)
	if dir == null:
		return { "error": ERR_FILE_CANT_OPEN, "names": [] }
	# 隐藏条目同样属于物理证据，必须参与布局白名单和数量上限检查。
	dir.include_hidden = true
	var begin_error: Error = dir.list_dir_begin()
	if begin_error != OK:
		return { "error": begin_error, "names": [] }
	var names: Array[String] = []
	var entry: String = dir.get_next()
	while not entry.is_empty():
		if names.size() >= max_entries:
			dir.list_dir_end()
			return { "error": ERR_OUT_OF_MEMORY, "names": [] }
		names.append(entry)
		entry = dir.get_next()
	dir.list_dir_end()
	names.sort()
	return { "error": OK, "names": names }


## 通过父目录 DirAccess 检查目标 leaf 是否为链接。
## [br]
## @api private
## [br]
static func _path_leaf_is_link(path: String) -> bool:
	var parent_path: String = path.get_base_dir()
	var leaf_name: String = path.get_file()
	if parent_path.is_empty() or leaf_name.is_empty():
		return false
	var parent: DirAccess = _IO_TRACE.open_directory(parent_path)
	return parent != null and parent.is_link(leaf_name)


## 检查目标是否为文件、目录或链接。
## [br]
## @api private
## [br]
static func _path_leaf_exists(path: String) -> bool:
	return (
		FileAccess.file_exists(path)
		or DirAccess.dir_exists_absolute(path)
		or _path_leaf_is_link(path)
	)
