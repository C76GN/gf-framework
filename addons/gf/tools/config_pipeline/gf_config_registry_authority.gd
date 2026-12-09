@tool
# 稳定 ID 登记域的写入方由声明路径旁的一次性归属记录确定。
extends RefCounted


# --- 框架内部方法 ---

## 查找规范登记路径的写入方。尚无归属时，首个实际登记或发布可声明归属。
## [br]
## @api framework_internal
## [br]
## @param path: 经过输出路径策略验证的登记簿 URI。
## [br]
## @return: 登记域的来源和归属。
## [br]
## @schema return: success、path、domain、claimed、catalog（空表示直接登记）或 error。
static func inspect(path: String) -> Dictionary:
	var owner: Dictionary = {
		"success": true,
		"path": path,
		"domain": path.sha256_text(),
		"claimed": false,
		"catalog": "",
	}
	var directory: String = path + ".gf-id-owner"
	if not DirAccess.dir_exists_absolute(directory):
		if FileAccess.file_exists(directory):
			return { "success": false, "error": "invalid_registry_authority" }
		return owner
	var record: Dictionary = GFJsonDocumentReader.read_file(
		directory.path_join("owner.json"),
		GFJsonDocumentReader.Root.OBJECT,
		{ "max_bytes": 8192 }
	)
	var data: Dictionary = GFVariantData.get_option_dictionary(record, "data")
	var domain: String = GFVariantData.get_option_string(data, "domain")
	if (
		not record.ok
		or data.get("format") != "gf.config.registry-owner.v1"
		or not data.get("catalog") is String
		or domain.length() != 64
		or not domain.is_valid_hex_number()
	):
		return { "success": false, "error": "invalid_registry_authority" }
	owner["catalog"] = data.catalog
	owner["domain"] = domain
	owner["claimed"] = true
	return owner


## 在真正写入前声明登记域；原子安装非空目录，已有归属的并发调用只能使用同一来源。
## [br]
## @api framework_internal
## [br]
## @param observed: 本次构建已观察到的规范登记路径和域。
## [br]
## @schema observed: inspect 返回的归属记录，使用 path 和 domain。
## [br]
## @param catalog: 批次目录的 current.json URI；直接登记传入空字符串。
## [br]
## @return: 空字符串表示已持有指定归属，失败时返回诊断。
static func claim(observed: Dictionary, catalog: String) -> String:
	var path: String = GFVariantData.get_option_string(observed, "path")
	var owner: Dictionary = inspect(path)
	if not owner.success:
		return owner.error
	if not is_same(
		owner.domain,
		observed.get("domain")
	):
		return "registry_authority_changed"
	if not owner.claimed:
		var destination: String = path + ".gf-id-owner"
		var temporary: String = destination + "-" + Crypto.new().generate_random_bytes(12).hex_encode()
		if DirAccess.make_dir_recursive_absolute(path.get_base_dir()) != OK or DirAccess.make_dir_absolute(temporary) != OK:
			return "registry_authority_directory_unavailable"
		var record_path: String = temporary.path_join("owner.json")
		var record: Dictionary = {
			"format": "gf.config.registry-owner.v1",
			"catalog": catalog,
			"domain": owner.domain,
		}
		var file: FileAccess = FileAccess.open(record_path, FileAccess.WRITE)
		var written: bool = false
		if file != null:
			written = file.store_string(JSON.stringify(record))
			file.flush()
			written = written and file.get_error() == OK
			file.close()
		if written and DirAccess.rename_absolute(temporary, destination) == OK:
			return ""
		if FileAccess.file_exists(record_path):
			var _removed_file: Error = DirAccess.remove_absolute(record_path)
		var _removed_directory: Error = DirAccess.remove_absolute(temporary)
		owner = inspect(path)
		if not owner.success or not owner.claimed:
			return "registry_authority_unavailable"
	return "" if is_same(owner.catalog, catalog) and is_same(
		owner.domain,
		observed.get("domain")
	) else "registry_authority_changed"
