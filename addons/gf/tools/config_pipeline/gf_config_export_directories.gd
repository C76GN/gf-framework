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

## 每个根只记一个已确认无交集的路径，兄弟路径可以在公共父目录停止磁盘判等。
## [br]
## @api private
var _checked_paths: Dictionary = {}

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
	_checked_paths.clear()
	var files: Dictionary = GFVariantData.get_option_dictionary(captured, "files")
	var stored_sources: Dictionary = {}
	var invalid: String = _include_declaration(
		profile,
		files,
		stored_sources,
		false
	)
	if not invalid.is_empty():
		return invalid
	var path: String = profile.resource_path
	if not path.is_empty():
		if not files.has(path):
			return path
		# 只绕过声明文件自身的缓存，避免递归重载改变正在使用的校验脚本。
		var saved: GFConfigPipelineProfile = ResourceLoader.load(
			path,
			"",
			ResourceLoader.CACHE_MODE_IGNORE
		) as GFConfigPipelineProfile
		if saved == null:
			return path
		invalid = _include_declaration(
			saved,
			files,
			stored_sources,
			true
		)
		if not invalid.is_empty():
			return invalid
	return admit_dependencies(PackedStringArray(files.keys()))


## 将本次实际使用的作者文件或编译器依赖纳入批次保护。依赖和任务可按任意顺序加入。
## [br]
## @api framework_internal
## [br]
## @param paths: 已捕获的文件路径。
## [br]
## @return: 首个冲突的依赖路径。空串表示可继续。
func admit_dependencies(paths: PackedStringArray) -> String:
	_checked_paths.clear()
	for path: String in paths:
		if path.is_empty():
			return "dependency"
		var file: String = _absolute(path)
		if _files.has(file):
			continue
		for output: String in _outputs:
			if _contains(output, file):
				return path
		_files[file] = path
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
func _include_declaration(
	profile: GFConfigPipelineProfile,
	files: Dictionary,
	stored_sources: Dictionary,
	from_disk: bool
) -> String:
	if profile.input_roots.is_empty():
		return "input_roots"
	var roots: PackedStringArray = []
	for value: String in profile.input_roots:
		var root: String = _directory(value)
		if root.is_empty():
			return value if not value.is_empty() else "input_roots"
		var _added: bool = roots.append(root)
		var directory: String = _absolute(root)
		if _inputs.has(directory):
			continue
		for output: String in _outputs:
			if _contains(output, directory) or _contains(directory, output):
				return root
		_inputs[directory] = root
	var output: String = _directory(profile.generated_root)
	if output.is_empty():
		return "generated_root"
	var conflict: String = _include_output(output)
	if not conflict.is_empty():
		return conflict
	var evidence: _EVIDENCE = _EVIDENCE.new(profile)
	for external: String in evidence.get_external_source_paths():
		if stored_sources.has(external):
			continue
		if not files.has(external):
			return external
		var stored: GFConfigPipelineTableSource = ResourceLoader.load(
			external,
			"",
			ResourceLoader.CACHE_MODE_IGNORE
		) as GFConfigPipelineTableSource
		if stored == null or stored.source_path.is_empty():
			return external
		# 外部来源自身就是磁盘声明。即使宿主是临时任务，旧表仍是受保护的输入。
		conflict = admit_dependencies(PackedStringArray([stored.source_path]))
		if not conflict.is_empty():
			return conflict
		stored_sources[external] = stored
	var restored: bool = false
	for index: int in profile.sources.size():
		var source: GFConfigPipelineTableSource = profile.sources[index]
		if source == null:
			return "source_path"
		if from_disk and stored_sources.has(source.resource_path):
			# 仅在独立读取的磁盘任务中使用原始来源，当前任务仍按临时换源后的值执行。
			source = stored_sources[source.resource_path]
			profile.sources[index] = source
			restored = true
		if source.source_path.is_empty():
			return "source_path"
		if not _authorized(source.source_path, roots):
			return source.source_path
	if restored:
		evidence = _EVIDENCE.new(profile)
	for path: String in evidence.get_backing_paths():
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


## 新增目录只与此前登记的输入比较，避免在每次准入时重扫已检查的关系。
## [br]
## @api private
func _include_output(value: String) -> String:
	var output: String = _absolute(value)
	if _outputs.has(output):
		return ""
	for input: String in _inputs:
		if _contains(output, input) or _contains(input, output):
			return _inputs[input]
	for file: String in _files:
		if _contains(output, file):
			return _files[file]
	_outputs[output] = value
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
	var checked: String = GFVariantData.get_option_string(_checked_paths, root)
	var current: String = path
	while not current.is_empty():
		if current == checked or checked.begins_with(current + "/"):
			break
		if DirAccess.dir_exists_absolute(current) and _fs.is_equivalent(root, current):
			return true
		var parent: String = current.get_base_dir()
		if parent == current:
			break
		current = parent
	_checked_paths[root] = path
	return false
