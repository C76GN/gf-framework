@tool
# 单次导出批次的目录边界。没有跨批次登记，也不从已有产物推断权限。
extends RefCounted


# --- 私有常量 ---

## 取实际存储的外部资源，内嵌资源按宿主文件处理。
## [br]
## @api private
const _EVIDENCE = preload("gf_config_declaration_evidence.gd")

## 与文件事务复用同一套路径与链接检查。
## [br]
## @api private
const _ARTIFACT = preload("res://addons/gf/kernel/editor/gf_generated_artifact_report.gd")


# --- 私有变量 ---

## 本批次所有声明，包含尚未由磁盘上的新声明替换的旧值。
## [br]
## @api private
var _inputs: Dictionary = {}

## 所有当前和已保存的生成目录。
## [br]
## @api private
var _outputs: Dictionary = {}

## 声明文件和脚本等也不能写进生成目录。
## [br]
## @api private
var _files: Dictionary = {}

## 从同一个目录句柄检查文件系统身份，传入绝对路径。
## [br]
## @api private
var _fs: DirAccess = DirAccess.open("res://")


# --- 框架内部方法 ---

## 在作者文件已通过摘要预算检查后加入一项任务。失败应丢弃整个批次。
## [br]
## @api framework_internal
## [br]
## @param profile: 当前内存声明。
## [br]
## @param captured: 本次输入凭据。
## [br]
## @schema captured: Dictionary，包含 success、files。
## [br]
## @return: 冲突位置。空串表示可继续。
func admit(profile: GFConfigPipelineProfile, captured: Dictionary) -> String:
	if (
		profile == null
		or _fs == null
		or not GFVariantData.get_option_bool(captured, "success")
	):
		return "profile"
	var files: Dictionary = GFVariantData.get_option_dictionary(captured, "files")
	var invalid: String = _include_declaration(profile, files)
	if not invalid.is_empty():
		return invalid
	var path: String = profile.resource_path
	if not path.is_empty():
		if not files.has(path):
			return path
		# 逐个绕过声明文件自身的缓存。递归重载还会刷新正在使用的校验脚本，改变本次输入凭据。
		var saved: GFConfigPipelineProfile = ResourceLoader.load(
			path,
			"",
			ResourceLoader.CACHE_MODE_IGNORE
		) as GFConfigPipelineProfile
		if saved == null:
			return path
		for index: int in saved.sources.size():
			var source: GFConfigPipelineTableSource = saved.sources[index]
			if source == null:
				return path
			var external: String = source.resource_path
			if external.is_empty() or external.get_slice("::", 0) == path:
				continue
			if not files.has(external):
				return external
			var stored: GFConfigPipelineTableSource = ResourceLoader.load(
				external,
				"",
				ResourceLoader.CACHE_MODE_IGNORE
			) as GFConfigPipelineTableSource
			if stored == null:
				return external
			saved.sources[index] = stored
		invalid = _include_declaration(saved, files)
		if not invalid.is_empty():
			return invalid
	for file: String in files:
		_files[_absolute(file)] = file
	for output: String in _outputs:
		for input: String in _inputs:
			if _contains(output, input) or _contains(input, output):
				return _inputs[input]
		for file: String in _files:
			if _contains(output, file):
				return _files[file]
	return ""


## 同步和批次出口提供相同的纠正提示。
## [br]
## @api framework_internal
## [br]
## @param path: 触发拒绝的目录、文件或缺失的声明字段。
## [br]
## @return: 可本地化的错误消息。
## [br]
## @schema return: Dictionary，包含 id、source 和参数。
static func diagnostic(path: String) -> Dictionary:
	return GFDiagnosticMessage.create(
		"config_pipeline.invalid_directory_declaration",
		"请检查输入目录声明和生成目录的隔离，冲突或未声明的路径为 %s。",
		[path]
	)


# --- 私有/辅助方法 ---

## 每份声明只用自己的输入范围授权。不能从其他任务借用目录。
## [br]
## @api private
func _include_declaration(profile: GFConfigPipelineProfile, files: Dictionary) -> String:
	if profile.input_roots.is_empty():
		return "input_roots"
	var roots: PackedStringArray = []
	for value: String in profile.input_roots:
		var root: String = _directory(value)
		if root.is_empty():
			return value if not value.is_empty() else "input_roots"
		var _added: bool = roots.append(root)
		_inputs[_absolute(root)] = root
	var output: String = _directory(profile.generated_root)
	if output.is_empty():
		return "generated_root"
	_outputs[_absolute(output)] = output
	for source: GFConfigPipelineTableSource in profile.sources:
		if source == null or source.source_path.is_empty():
			return "source_path"
		if not _authorized(source.source_path, roots):
			return source.source_path
	for path: String in _EVIDENCE.new(profile).get_backing_paths():
		if not files.has(path):
			return path
		if path == profile.resource_path or path.get_extension().to_lower() in [
			"gd",
			"gdc",
			"cs",
			"gdextension",
		]:
			continue
		if not _authorized(path, roots):
			return path
	return ""


## 目录可以尚未创建。拒绝根路径、无效分段、链接和已有普通文件。
## [br]
## @api private
static func _directory(value: String) -> String:
	var path: String = value.strip_edges().replace("\\", "/").trim_suffix("/")
	if not _canonical(path) or FileAccess.file_exists(path):
		return ""
	var base: String = "res://" if path.begins_with("res://") else "user://"
	if not _ARTIFACT.destination_matches(
		path,
		{
			"allowed_roots": PackedStringArray([base]),
		}
	):
		return ""
	return path


## 表路径保留原始分段，禁止通过父级跳转绕过检查。
## [br]
## @api private
static func _authorized(value: String, roots: PackedStringArray) -> bool:
	var path: String = value.replace("\\", "/")
	for root: String in roots:
		var candidate: String = path
		if path.is_absolute_path() and not path.contains("://"):
			var base: String = _absolute(root)
			if not path.begins_with(base + "/"):
				continue
			candidate = root + path.substr(base.length())
		if candidate.begins_with(root + "/") and _canonical(candidate):
			return _ARTIFACT.destination_matches(
				candidate,
				{
					"allowed_roots": PackedStringArray([root]),
				}
			)
	return false


## 仅接受项目内及用户数据目录中的具体子路径。
## [br]
## @api private
static func _canonical(path: String) -> bool:
	if not path.begins_with("res://") and not path.begins_with("user://"):
		return false
	for segment: String in path.trim_prefix("res://").trim_prefix("user://").split("/"):
		if (
			not segment.is_valid_filename()
			or segment.ends_with(".")
			or segment != segment.strip_edges()
		):
			return false
	return true


## 保留真实大小写供文件系统判等。
## [br]
## @api private
static func _absolute(path: String) -> String:
	return ProjectSettings.globalize_path(path).replace("\\", "/").simplify_path()


## 路径分段比较覆盖尚不存在的目录，已存在目录另按磁盘身份比较各级父目录。
## [br]
## @api private
func _contains(root: String, path: String) -> bool:
	if root.nocasecmp_to(path) == 0 or path.to_lower().begins_with(root.to_lower() + "/"):
		return true
	if not DirAccess.dir_exists_absolute(root):
		return false
	var current: String = path
	while not current.is_empty():
		if DirAccess.dir_exists_absolute(current) and _fs.is_equivalent(root, current):
			return true
		var parent: String = current.get_base_dir()
		if parent == current:
			break
		current = parent
	return false
