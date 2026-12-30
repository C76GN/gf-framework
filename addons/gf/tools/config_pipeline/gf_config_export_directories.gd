@tool
# 单次导出批次的目录边界。没有跨批次登记，也不从已有产物推断权限。
extends RefCounted


# --- 私有常量 ---

## 框架保留的作业目录与普通声明共用物理路径检查。
## [br]
## @api private
const _JOB = preload("gf_config_job_protocol.gd")

## 取实际存储的外部资源，内嵌资源按宿主文件处理。
## [br]
## @api private
const _EVIDENCE = preload("gf_config_declaration_evidence.gd")

## 与文件事务复用同一套路径与链接检查。
## [br]
## @api private
const _ARTIFACT = preload("res://addons/gf/kernel/editor/gf_generated_artifact_report.gd")

## 与提交事务共用合法路径分段规则。
## [br]
## @api private
const _FILES = preload("res://addons/gf/kernel/core/gf_file_operations.gd")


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

## 计划中的具体文件位置，保留原始寻址方式以便交付前再次核验。
## [br]
## @api private
var _destinations: Dictionary = {}

## 已登记产物到所属生成目录的映射，发布时只复核本目标相对全部输入的隔离。
## [br]
## @api private
var _destination_roots: Dictionary = {}

## 每轮物理判等时兄弟路径可以在已检查的公共父目录停止上溯。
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
## @schema captured: Dictionary，包含 success、files、directory_declaration。
## [br]
## @param outputs: 回填当前和已存声明图中每份发布任务的产物角色。
## [br]
## @schema outputs: Array of records with producer, target_id, output_path and access_output_path.
## [br]
## @return: 冲突位置。空串表示可继续。
func admit(
	profile: GFConfigPipelineProfile,
	captured: Dictionary,
	outputs: Array[Dictionary] = []
) -> String:
	if (
		profile == null
		or _fs == null
		or not GFVariantData.get_option_bool(captured, "success")
	):
		return "profile"
	_checked_paths.clear()
	var files: Dictionary = GFVariantData.as_dictionary(captured.get("files"))
	var declaration: Dictionary = GFVariantData.as_dictionary(captured.get("directory_declaration"))
	if (
		declaration.is_empty()
		or profile.generated_root != GFVariantData.get_option_string(declaration, "generated_root")
		or profile.input_roots != GFVariantData.get_option_packed_string_array(declaration, "input_roots")
		or profile.resource_path.get_slice("::", 0) != GFVariantData.get_option_string(declaration, "origin")
	):
		return "profile"
	if profile.template_only or GFVariantData.get_option_bool(declaration, "template_only"):
		return "template_only"
	var invalid: String = admit_dependencies(PackedStringArray(files.keys()))
	if not invalid.is_empty():
		return invalid
	return _include_graph(
		declaration,
		files,
		outputs
	)


## 返回本次捕获声明中的规范生成目录，供导出计划绑定权限。
## [br]
## @api framework_internal
## [br]
## @param captured: 本次输入凭据。
## [br]
## @schema captured: Dictionary with success and directory_declaration.
## [br]
## @return: 规范生成目录，凭据无效时为空。
static func captured_root(captured: Dictionary) -> String:
	if not GFVariantData.get_option_bool(captured, "success"):
		return ""
	var declaration: Dictionary = GFVariantData.as_dictionary(captured.get("directory_declaration"))
	return _directory(GFVariantData.get_option_string(declaration, "generated_root"))


## 将本次实际使用的作者文件或编译器依赖纳入批次保护。依赖和任务可按任意顺序加入。
## [br]
## @api framework_internal
## [br]
## @param paths: 已捕获的文件路径。
## [br]
## @return: 首个冲突的依赖路径。空串表示可继续。
func admit_dependencies(paths: PackedStringArray) -> String:
	_checked_paths.clear()
	var parents: Dictionary = {}
	for path: String in paths:
		if path.is_empty():
			return "dependency"
		var file: String = _dependency_path(path)
		if file.is_empty() or _fs == null:
			return path
		if _contains(
			_absolute(_JOB.JOBS_ROOT),
			file
		):
			return path
		if _files.has(file):
			continue
		if not _plain_file(file, parents) or _aliases(file, _destinations):
			return path
		for output: String in _outputs:
			if _contains(output, file):
				return path
		_files[file] = path
	return ""


## 登记实际交付的文件，检查目录以下的链接及已有文件的物理别名。
## [br]
## @api framework_internal
## [br]
## @param root: 已准入的规范生成目录。
## [br]
## @param paths: 该任务已解析的产物路径。
## [br]
## @return: 首个无法证明隔离的位置，成功时为空。
func admit_destinations(root: String, paths: PackedStringArray) -> String:
	if _fs == null or not _outputs.has(_absolute(root)):
		return "generated_root"
	var parents: Dictionary = {}
	for path: String in paths:
		if not path.begins_with(root + "/") or not _canonical(path):
			return path if not path.is_empty() else "destination"
		var file: String = _absolute(path)
		if not _plain_file(file, parents) or _aliases(file, _files):
			return path
		if not _destinations.has(file) and _aliases(file, _destinations):
			return path
		_destinations[file] = path
		_destination_roots[file] = _absolute(root)
	return ""


## 发布前重新核验物理边界，不复用上次预检的目录身份或缺失状态。
## [br]
## @api framework_internal
## [br]
## @param paths: 当前交付的已登记文件，空列表表示复核整个批次。
## [br]
## @return: 首个无法确认隔离的路径，成功时为空。
func recheck(paths: PackedStringArray = []) -> String:
	if _fs == null:
		return "profile"
	var outputs: Dictionary = _outputs if paths.is_empty() else {}
	var targets: Dictionary = _destinations if paths.is_empty() else {}
	for path: String in paths:
		var file: String = _absolute(path)
		if not _destinations.has(file) or _destinations[file] != path:
			return path if not path.is_empty() else "destination"
		var root: String = _destination_roots[file]
		outputs[root] = _outputs[root]
		targets[file] = path
	_checked_paths.clear()
	var parents: Dictionary = {}
	for roots: Dictionary in [_inputs, outputs]:
		for absolute: String in roots:
			var path: String = roots[absolute]
			if _absolute(path) != absolute or not _plain_directory(absolute, parents):
				return path
	for output: String in outputs:
		for input: String in _inputs:
			if _contains(output, input) or _contains(input, output):
				return _inputs[input]
		for file: String in _files:
			if _contains(output, file):
				return _files[file]
	for files: Dictionary in [_files, targets]:
		for absolute: String in files:
			var path: String = files[absolute]
			if _absolute(path) != absolute or not _plain_file(absolute, parents):
				return path
	for destination: String in targets:
		if _aliases(destination, _files) or _aliases(destination, _destinations):
			return targets[destination]
	return ""


## 已声明但未发布的文件也不能被其他角色复用或替换为上级目录。
## [br]
## @api framework_internal
## [br]
## @param path: 计划写入的规范文件路径。
## [br]
## @param reserved: 其他角色已保留的规范文件路径。
## [br]
## @param parents: 仅限本次核验复用的已检查父目录。
## [br]
## @schema parents: Dictionary mapping checked absolute directories to true.
## [br]
## @return: 两个文件位置相互独立时返回 true。
func separate_files(
	path: String,
	reserved: String,
	parents: Dictionary
) -> bool:
	var file: String = _absolute(path)
	var other: String = _absolute(reserved)
	if (
		file.nocasecmp_to(other) == 0
		or file.to_lower().begins_with(other.to_lower() + "/")
		or other.to_lower().begins_with(file.to_lower() + "/")
	):
		return false
	if _fs == null or not _plain_file(other, parents):
		return false
	return not FileAccess.file_exists(file) or not _fs.is_equivalent(file, other)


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

## 允许动态来源使用本机绝对路径。只接受含义明确的文件名，保留检查前的分段。
## [br]
## @api private
static func _dependency_path(value: String) -> String:
	var path: String = value.replace("\\", "/")
	if path.contains("://"):
		return _absolute(path) if _canonical(path) else ""
	if not path.is_absolute_path() or path.simplify_path() != path:
		return ""
	var local: String = path.substr(3) if path.substr(1, 2) == ":/" else path.trim_prefix("/")
	for component: String in local.split("/"):
		if not _FILES._valid_component(component):
			return ""
	return path


## 缺失的可选依赖也要完整核验其各级父目录，不能只判断文件本身。
## [br]
## @api private
func _plain_file(file: String, parents: Dictionary) -> bool:
	if _fs.is_link(file) or DirAccess.dir_exists_absolute(file):
		return false
	return _plain_directory(
		file.get_base_dir(),
		parents
	)


## 单次复核中只检查一次共有祖先。父级可暂时缺失，已有目录必须可打开且不是联接。
## [br]
## @api private
func _plain_directory(path: String, parents: Dictionary) -> bool:
	var current: String = path
	while not current.is_empty() and not parents.has(current):
		if _fs.is_link(current) or FileAccess.file_exists(current):
			return false
		if DirAccess.dir_exists_absolute(current) and DirAccess.open(current) == null:
			return false
		parents[current] = true
		var parent: String = current.get_base_dir()
		if parent == current:
			break
		current = parent
	return not path.is_empty()


## 多个不同路径也可能指向同一文件，如硬链接。只判断物理身份，不绑定可替换产物的旧字节。
## [br]
## @api private
func _aliases(file: String, candidates: Dictionary) -> bool:
	if candidates.is_empty() or not FileAccess.file_exists(file):
		return false
	for other: String in candidates:
		if file != other and _fs.is_equivalent(file, other):
			return true
	return false


## 当前和已存任务共用一套权限判断。只读已计入摘要的声明宿主，每个文件还原一次。
## [br]
## @api private
func _include_graph(
	declaration: Dictionary,
	files: Dictionary,
	outputs: Array[Dictionary]
) -> String:
	var scopes: Array[Dictionary] = [declaration]
	var nested: Array[Dictionary] = declaration.nested
	scopes.append_array(nested)
	var live_count: int = scopes.size()
	var stored: Dictionary = {}
	var index: int = 0
	while index < scopes.size():
		var scope: Dictionary = scopes[index]
		index += 1
		var hosts: PackedStringArray = GFVariantData.get_option_packed_string_array(scope, "hosts")
		var origin: String = GFVariantData.get_option_string(scope, "origin")
		if not origin.is_empty():
			var _added: bool = hosts.append(origin)
		for path: String in hosts:
			if stored.has(path):
				continue
			if not files.has(path):
				return path
			var saved: Dictionary = _read_host(path)
			if saved.is_empty():
				return path
			stored[path] = saved
			scopes.append(saved)
			var children: Array[Dictionary] = saved.nested
			scopes.append_array(children)
	for position: int in scopes.size():
		var entry: Dictionary = scopes[position]
		var conflict: String = _include_declaration(
			entry,
			stored if position >= live_count else {}
		)
		if not conflict.is_empty():
			return conflict
		if entry.has("outputs"):
			conflict = _collect_outputs(
				entry,
				stored,
				outputs
			)
			if not conflict.is_empty():
				return conflict
	return ""


## 每份任务只认领自己和直属目标的路径。独立保存的目标须同时保留其磁盘版本。
## [br]
## @api private
static func _collect_outputs(
	declaration: Dictionary,
	stored: Dictionary,
	outputs: Array[Dictionary]
) -> String:
	var origin: String = declaration.resource_path
	var rows: Array[Dictionary] = []
	var visited: Dictionary = {}
	for row: Dictionary in declaration.outputs:
		var path: String = row.origin
		if row.has("target_id"):
			rows.append(row)
		if (
			path.is_empty()
			or path == origin
			or visited.has(path)
		):
			continue
		visited[path] = true
		var saved: Array = _stored_rows(stored, path)
		if saved.is_empty() and not row.has("target_id"):
			return path
		rows.append_array(saved)
	for row: Dictionary in rows:
		outputs.append(row.merged({ "producer": declaration.producer }))
	return ""


## 使用已经通过文件预算并独立还原的宿主，资源子路径只在对应宿主内查找。
## [br]
## @api private
static func _stored_rows(stored: Dictionary, path: String) -> Array:
	var host: Dictionary = GFVariantData.as_dictionary(stored.get(path.get_slice("::", 0)))
	var entries: Dictionary = GFVariantData.as_dictionary(host.get("stored_outputs"))
	return GFVariantData.as_array(entries.get(path))


## 读取自身时忽略缓存。外部声明沿文件边独立还原，避免重载使用中的校验脚本。
## [br]
## @api private
static func _read_host(path: String) -> Dictionary:
	var host: Resource = ResourceLoader.load(
		path,
		"",
		ResourceLoader.CACHE_MODE_IGNORE
	)
	if host == null or host.resource_path != path:
		return {}
	var evidence: _EVIDENCE = _EVIDENCE.new(host, path)
	# 已存声明也必须可完整表示，不能把无法编码的扩展字段当作空声明。
	if evidence.hash_profile(
		[],
		{ "allow_floats": true }
	).is_empty():
		return {}
	return evidence.get_directory_declaration()


## 每份声明只用自己的输入范围授权。没有任务声明的独立宿主只保护旧表，不授予读取范围。
## [br]
## @api private
func _include_declaration(scope: Dictionary, stored: Dictionary) -> String:
	if not scope.has("input_roots"):
		return admit_dependencies(GFVariantData.get_option_packed_string_array(scope, "sources"))
	var inputs: PackedStringArray = GFVariantData.get_option_packed_string_array(scope, "input_roots")
	var template: bool = GFVariantData.get_option_bool(scope, "template_only")
	if inputs.is_empty() and not template:
		return "input_roots"
	var roots: PackedStringArray = []
	for value: String in inputs:
		var root: String = _directory(value)
		if root.is_empty():
			return value if not value.is_empty() else "input_roots"
		var _added: bool = roots.append(root)
		var directory: String = _absolute(root)
		if _overlaps_jobs(directory):
			return root
		if _inputs.has(directory):
			continue
		for output: String in _outputs:
			if _contains(output, directory) or _contains(directory, output):
				return root
		_inputs[directory] = root
	if not template:
		var output: String = _directory(GFVariantData.get_option_string(scope, "generated_root"))
		if output.is_empty():
			return "generated_root"
		var conflict: String = _include_output(output)
		if not conflict.is_empty():
			return conflict
	return _authorize_inputs(
		scope,
		roots,
		stored
	)


## 原表和作者资源必须处在所属任务的输入范围内，已存任务只沿磁盘声明边取值。
## [br]
## @api private
func _authorize_inputs(
	scope: Dictionary,
	roots: PackedStringArray,
	stored: Dictionary
) -> String:
	var pending: Array[Dictionary] = [scope]
	var visited: Dictionary = {}
	var index: int = 0
	while index < pending.size():
		var entry: Dictionary = pending[index]
		index += 1
		var sources: PackedStringArray = GFVariantData.get_option_packed_string_array(entry, "sources")
		for source: String in sources:
			if source.is_empty():
				return "source_path"
			if not _authorized(source, roots):
				return source
		# 已存任务的旧原表可能没有参与本次构建，仍须在发布前复核其完整路径。
		var conflict: String = admit_dependencies(sources)
		if not conflict.is_empty():
			return conflict
		for path: String in GFVariantData.get_option_packed_string_array(entry, "hosts"):
			if visited.has(path):
				continue
			visited[path] = true
			if not _authorized(path, roots):
				return path
			if stored.has(path):
				var child: Dictionary = stored[path]
				if not child.has("input_roots"):
					pending.append(child)
	return ""


## 新增目录只与此前登记的输入比较，避免在每次准入时重扫已检查的关系。
## [br]
## @api private
func _include_output(value: String) -> String:
	var output: String = _absolute(value)
	if _overlaps_jobs(output):
		return value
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
		if not _FILES._valid_component(segment) or segment != segment.strip_edges():
			return false
	return true


## 保留真实大小写供文件系统判等。
## [br]
## @api private
static func _absolute(path: String) -> String:
	return ProjectSettings.globalize_path(path).replace("\\", "/").simplify_path()


## 未创建的目录也要预留，避免后台首次运行时改变同一声明的准入结果。
## [br]
## @api private
func _overlaps_jobs(directory: String) -> bool:
	var jobs: String = _absolute(_JOB.JOBS_ROOT)
	return _contains(jobs, directory) or _contains(directory, jobs)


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
		# 没有链接的目录不会等价于自身的严格祖先。
		if root.begins_with(current + "/"):
			break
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
