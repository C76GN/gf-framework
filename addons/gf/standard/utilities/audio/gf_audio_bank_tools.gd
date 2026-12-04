@tool

## GFAudioBankTools: 音频集合扫描、导入和校验辅助。
##
## 面向编辑器工具和构建脚本复用；它只生成 `GFAudioBank` / `GFAudioClip`
## 配置，不接管运行时播放策略。
## [br]
## @api public
## [br]
## @category tool_api
## [br]
## @since 3.17.0
class_name GFAudioBankTools
extends RefCounted


# --- 枚举 ---

## 从音频路径生成片段 ID 的方式。
## [br]
## @api public
enum ClipIdMode {
	## 使用文件名，不包含扩展名。
	BASENAME,
	## 使用相对 base_path 的路径，不包含扩展名。
	RELATIVE_PATH,
	## 使用完整资源路径，不包含扩展名。
	FULL_PATH,
}


# --- 常量 ---

## 音频扫描和路径 ID 构造共用的路径规范化工具脚本。
## [br]
## @api private
## [br]
const _GF_PATH_TOOLS = preload("res://addons/gf/kernel/core/gf_path_tools.gd")

## 默认音频扩展名白名单，不包含点号。
## [br]
## @api public
## [br]
## @since 3.17.0
const AUDIO_EXTENSIONS: PackedStringArray = [
	"wav",
	"ogg",
	"mp3",
	"opus",
]

## 默认排除的扫描路径。
## [br]
## @api public
const DEFAULT_EXCLUDED_PATHS: PackedStringArray = ["res://addons"]

## 默认递归扫描深度上限。
## [br]
## @api public
const DEFAULT_MAX_SCAN_DEPTH: int = 32

## 默认单次扫描收集的音频路径数量上限。
## [br]
## @api public
const DEFAULT_MAX_AUDIO_PATHS: int = 10000

## 默认单次扫描检查的目录项总数上限。
## [br]
## @api public
## [br]
## @since 11.0.0
const DEFAULT_MAX_SCANNED_ENTRIES: int = 100000

## 单次扫描递归深度的框架绝对硬上限。
## [br]
## @api public
## [br]
## @since 11.0.0
const ABSOLUTE_MAX_SCAN_DEPTH: int = 64

## 单次扫描收集音频路径数量的框架绝对硬上限。
## [br]
## @api public
## [br]
## @since 11.0.0
const ABSOLUTE_MAX_AUDIO_PATHS: int = 100000

## 单次扫描检查目录项总数的框架绝对硬上限。
## [br]
## @api public
## [br]
## @since 11.0.0
const ABSOLUTE_MAX_SCANNED_ENTRIES: int = 1000000


# --- 公共方法 ---

## 判断路径是否指向 GF 默认支持的音频扩展名。
## [br]
## @api public
## [br]
## @param path: 资源路径或文件名。
## [br]
## @param extensions: 可选扩展名白名单，不包含点号。
## [br]
## @return: 是音频路径时返回 true。
static func is_audio_path(path: String, extensions: PackedStringArray = AUDIO_EXTENSIONS) -> bool:
	var extension: String = path.get_extension().to_lower()
	return not extension.is_empty() and extensions.has(extension)


## 递归扫描音频路径。
## [br]
## @api public
## [br]
## @since 5.0.0
## [br]
## @param root_path: 扫描起点，通常是 res:// 下的目录。
## [br]
## 默认跳过 DirAccess 可识别的 symbolic link。三个 `max_*` 预算始终受框架
## 绝对上限约束：正数会被 clamp，0 表示请求框架绝对上限，负数恢复默认值。
## [br]
## @param options: 可选项，支持 recursive、include_addons、excluded_paths、extensions、
## max_scan_depth、max_audio_paths 与 max_scanned_entries。
## [br]
## @return: 按字典序排序的音频路径。
## [br]
## @schema options: Dictionary，可包含 recursive、include_addons、excluded_paths、extensions、max_scan_depth、max_audio_paths 和 max_scanned_entries 字段。
static func scan_audio_paths(root_path: String = "res://", options: Dictionary = {}) -> PackedStringArray:
	var result: PackedStringArray = PackedStringArray()
	var normalized_root: String = _normalize_dir_path(root_path)
	var extensions: PackedStringArray = _get_extensions(options)
	var recursive: bool = GFVariantData.get_option_bool(
		options,
		"recursive",
		true
	)
	var excluded_paths: PackedStringArray = _get_excluded_paths(options)
	var max_scan_depth: int = _resolve_scan_limit(
		GFVariantData.get_option_int(
			options,
			"max_scan_depth",
			DEFAULT_MAX_SCAN_DEPTH
		),
		DEFAULT_MAX_SCAN_DEPTH,
		ABSOLUTE_MAX_SCAN_DEPTH
	)
	var max_audio_paths: int = _resolve_scan_limit(
		GFVariantData.get_option_int(
			options,
			"max_audio_paths",
			DEFAULT_MAX_AUDIO_PATHS
		),
		DEFAULT_MAX_AUDIO_PATHS,
		ABSOLUTE_MAX_AUDIO_PATHS
	)
	var max_scanned_entries: int = _resolve_scan_limit(
		GFVariantData.get_option_int(
			options,
			"max_scanned_entries",
			DEFAULT_MAX_SCANNED_ENTRIES
		),
		DEFAULT_MAX_SCANNED_ENTRIES,
		ABSOLUTE_MAX_SCANNED_ENTRIES
	)
	var scan_state: Dictionary = _make_scan_state()
	_scan_audio_paths_recursive(
		normalized_root,
		recursive,
		excluded_paths,
		extensions,
		result,
		0,
		max_scan_depth,
		max_audio_paths,
		max_scanned_entries,
		scan_state
	)
	result.sort()
	return result


## 从路径列表创建新的音频集合。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @param paths: 音频资源路径列表。
## [br]
## @param options: 可选项，支持 id_mode、base_path、path_separator、strip_extension、bus_name、volume_db、pitch_scale、metadata、metadata_by_path。
## [br]
## @return: 新建的音频集合。
## [br]
## @schema options: Dictionary，可包含 id_mode、base_path、path_separator、strip_extension、bus_name、volume_db、pitch_scale、metadata、metadata_by_path 和 overwrite 字段。
static func create_bank_from_paths(paths: PackedStringArray, options: Dictionary = {}) -> GFAudioBank:
	var bank: GFAudioBank = _make_bank()
	var import_options: Dictionary = GFVariantData.to_dictionary(options)
	import_options["overwrite"] = true
	var _import_report: GFValidationReport = add_paths_to_bank(
		bank,
		paths,
		import_options
	)
	return bank


## 扫描目录并创建新的音频集合。
## [br]
## @api public
## [br]
## @param root_path: 扫描起点，通常是 res://audio。
## [br]
## @param options: 可选项，同时传给 scan_audio_paths() 与 create_bank_from_paths()。
## [br]
## @return: 新建的音频集合。
## [br]
## @schema options: Dictionary，可同时包含扫描选项和片段导入选项。
static func create_bank_from_scan(root_path: String = "res://", options: Dictionary = {}) -> GFAudioBank:
	var paths: PackedStringArray = scan_audio_paths(root_path, options)
	return create_bank_from_paths(paths, options)


## 将路径列表加入音频集合。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @param bank: 要写入的音频集合。
## [br]
## @param paths: 音频资源路径列表。
## [br]
## @param options: 可选项，支持 id_mode、base_path、path_separator、strip_extension、overwrite、bus_name、volume_db、pitch_scale、metadata、metadata_by_path。
## [br]
## @return: 导入报告。
## [br]
## @schema options: Dictionary，可包含 id_mode、base_path、path_separator、strip_extension、overwrite、bus_name、volume_db、pitch_scale、metadata 和 metadata_by_path 字段。
static func add_paths_to_bank(
	bank: GFAudioBank,
	paths: PackedStringArray,
	options: Dictionary = {}
) -> GFValidationReport:
	var report: GFValidationReport = _make_report("GFAudioBankTools.add_paths_to_bank")
	if bank == null:
		var _issue: GFValidationIssue = report.add_diagnostic(
			GFValidationIssue.Severity.ERROR,
			&"missing_audio_bank",
			GFDiagnosticMessage.create("standard_audio.audio_bank_is_null", "Audio bank is null.")
		)
		return report

	var overwrite: bool = GFVariantData.get_option_bool(
		options,
		"overwrite",
		false
	)
	var extensions: PackedStringArray = _get_extensions(options)
	var added_count: int = 0
	var skipped_count: int = 0
	for path: String in paths:
		if not is_audio_path(path, extensions):
			var _issue: GFValidationIssue = report.add_diagnostic(
				GFValidationIssue.Severity.WARNING,
				&"invalid_audio_path",
				GFDiagnosticMessage.create("standard_audio.path_is_not_a_supported_audio_file", "Path is not a supported audio file."),
				path,
				path
			)
			skipped_count += 1
			continue

		var clip_id: StringName = make_clip_id(path, options)
		if clip_id == &"":
			var _issue: GFValidationIssue = report.add_diagnostic(
				GFValidationIssue.Severity.WARNING,
				&"empty_audio_clip_id",
				GFDiagnosticMessage.create("standard_audio.generated_clip_id_is_empty", "Generated clip id is empty."),
				path,
				path
			)
			skipped_count += 1
			continue

		if bank.has_clip(clip_id) and not overwrite:
			var _issue: GFValidationIssue = report.add_diagnostic(
				GFValidationIssue.Severity.WARNING,
				&"audio_clip_id_exists",
				GFDiagnosticMessage.create("standard_audio.audio_clip_id_already_exists_and_overwrite_is", "Audio clip id already exists and overwrite is disabled."),
				clip_id,
				path
			)
			skipped_count += 1
			continue

		var clip: GFAudioClip = _make_clip(path, options)
		bank.set_clip(clip_id, clip)
		added_count += 1

	report.metadata["added_count"] = added_count
	report.metadata["skipped_count"] = skipped_count
	return report


## 扫描目录并同步到已有音频集合。
## [br]
## @api public
## [br]
## @param bank: 要写入的音频集合。
## [br]
## @param root_path: 扫描起点，通常是 res://audio。
## [br]
## @param options: 可选项，同时传给 scan_audio_paths() 与 add_paths_to_bank()。
## [br]
## @return: 导入报告。
## [br]
## @schema options: Dictionary，可同时包含扫描选项和片段导入选项。
static func sync_bank_from_scan(
	bank: GFAudioBank,
	root_path: String = "res://",
	options: Dictionary = {}
) -> GFValidationReport:
	var paths: PackedStringArray = scan_audio_paths(root_path, options)
	var report: GFValidationReport = add_paths_to_bank(
		bank,
		paths,
		options
	)
	report.metadata["root_path"] = root_path
	report.metadata["scanned_count"] = paths.size()
	return report


## 校验音频集合是否适合交给 GFAudioUtility 播放。
## [br]
## @api public
## [br]
## @param bank: 要校验的音频集合。
## [br]
## @param options: 可选项，支持 check_resource_exists、check_bus_exists、extensions。
## [br]
## @return: 校验报告。
## [br]
## @schema options: Dictionary，可包含 check_resource_exists、check_bus_exists 和 extensions 字段。
static func validate_bank_playback(bank: GFAudioBank, options: Dictionary = {}) -> GFValidationReport:
	var report: GFValidationReport = _make_report("GFAudioBankPlayback")
	if bank == null:
		var _issue: GFValidationIssue = report.add_diagnostic(
			GFValidationIssue.Severity.ERROR,
			&"missing_audio_bank",
			GFDiagnosticMessage.create("standard_audio.audio_bank_is_null", "Audio bank is null.")
		)
		return report

	var validation_bank: GFAudioBank = bank
	var bank_script: Script = bank.get_script()
	if Engine.is_editor_hint() and not bank_script.is_tool():
		# 占位资源暴露导出属性，Godot 只允许工具脚本执行项目校验。
		validation_bank = GFAudioBank.new()
		validation_bank.clips = bank.clips
		var _notice: GFValidationIssue = report.add_diagnostic(
			GFValidationIssue.Severity.INFO,
			&"editor_builtin_validation",
			GFDiagnosticMessage.create(
				"standard_audio.editor_builtin_validation",
				"Checking the saved clip data. Mark the bank script @tool to run its own validation in the editor."
			)
		)
	var check_resource_exists: bool = GFVariantData.get_option_bool(
		options,
		"check_resource_exists",
		false
	)
	_merge_report(
		report,
		validation_bank.validate_bank(check_resource_exists),
		true
	)
	var check_bus_exists: bool = GFVariantData.get_option_bool(
		options,
		"check_bus_exists",
		true
	)
	var extensions: PackedStringArray = _get_extensions(options)
	var clip_count: int = 0
	for clip_id_text: String in validation_bank.get_clip_ids():
		var clip_id: StringName = StringName(clip_id_text)
		var clips: Array[GFAudioClip] = validation_bank.get_clips(clip_id)
		clip_count += clips.size()
		for index: int in range(clips.size()):
			_validate_clip_playback(
				report,
				clip_id,
				clips[index],
				index,
				extensions,
				check_bus_exists
			)

	report.metadata["clip_count"] = clip_count
	return report


## 按选项从路径生成稳定片段 ID。
## [br]
## @api public
## [br]
## @param path: 音频资源路径。
## [br]
## @param options: 可选项，支持 id_mode、base_path、path_separator、strip_extension。
## [br]
## @return: 片段 ID。
## [br]
## @schema options: Dictionary，可包含 id_mode、base_path、path_separator 和 strip_extension 字段。
static func make_clip_id(path: String, options: Dictionary = {}) -> StringName:
	var mode: ClipIdMode = _resolve_id_mode(
		GFVariantData.get_option_value(
			options,
			"id_mode",
			ClipIdMode.BASENAME
		)
	)
	var id_text: String = path.replace("\\", "/")
	match mode:
		ClipIdMode.BASENAME:
			id_text = id_text.get_file()
		ClipIdMode.RELATIVE_PATH:
			id_text = _make_relative_path(
				id_text,
				GFVariantData.get_option_string(
					options,
					"base_path",
					"res://"
				)
			)
		ClipIdMode.FULL_PATH:
			pass

	if GFVariantData.get_option_bool(
		options,
		"strip_extension",
		true
	):
		id_text = id_text.get_basename()
	id_text = id_text.replace(
		"/",
		GFVariantData.get_option_string(
			options,
			"path_separator",
			"/"
		)
	).strip_edges()
	return StringName(id_text)


# --- 私有/辅助方法 ---

## 创建空的音频资源集合实例。
## [br]
## @api private
## [br]
static func _make_bank() -> GFAudioBank:
	return GFAudioBank.new()


## 按主题创建音频集合校验报告。
## [br]
## @api private
## [br]
static func _make_report(subject: String) -> GFValidationReport:
	return GFValidationReport.new(subject)


## 从路径和选项创建 clip，并应用总线、音量、音高及元数据。
## [br]
## @api private
## [br]
static func _make_clip(path: String, options: Dictionary) -> GFAudioClip:
	var clip: GFAudioClip = GFAudioClip.new()
	clip.path = path
	clip.bus_name = GFVariantData.get_option_string(
		options,
		"bus_name",
		""
	)
	clip.volume_db = GFVariantData.get_option_float(
		options,
		"volume_db",
		0.0
	)
	clip.pitch_scale = GFVariantData.get_option_float(
		options,
		"pitch_scale",
		1.0
	)
	_apply_clip_metadata(
		clip,
		path,
		options
	)
	return clip


## 复制基础元数据，并将对应路径的元数据合并到 clip。
## [br]
## @api private
## [br]
static func _apply_clip_metadata(
	clip: GFAudioClip,
	path: String,
	options: Dictionary
) -> void:
	var base_metadata: Dictionary = GFVariantData.get_option_dictionary(
		options,
		"metadata",
		{}
	)
	if not base_metadata.is_empty():
		clip.metadata = GFVariantData.duplicate_metadata(base_metadata)

	var metadata_by_path: Dictionary = GFVariantData.get_option_dictionary(
		options,
		"metadata_by_path",
		{}
	)
	if metadata_by_path.is_empty():
		return

	var path_metadata: Dictionary = GFVariantData.get_option_dictionary(
		metadata_by_path,
		path,
		{}
	)
	if path_metadata.is_empty():
		return

	var _merged_metadata: Dictionary = GFVariantData.merge_metadata(
		clip.metadata,
		path_metadata,
		true,
		true
	)


## 检查 clip 的扩展名与可选的音频总线存在性，并记录警告。
## [br]
## @api private
## [br]
static func _validate_clip_playback(
	report: GFValidationReport,
	clip_id: StringName,
	clip: GFAudioClip,
	index: int,
	extensions: PackedStringArray,
	check_bus_exists: bool
) -> void:
	if clip == null:
		return

	var metadata: Dictionary = { "clip_id": clip_id, "index": index, }
	if not clip.path.is_empty() and not is_audio_path(clip.path, extensions):
		var _issue: GFValidationIssue = report.add_diagnostic(
			GFValidationIssue.Severity.WARNING,
			&"unsupported_audio_extension",
			GFDiagnosticMessage.create("standard_audio.audio_clip_path_uses_an_unsupported_extension", "Audio clip path uses an unsupported extension."),
			clip_id,
			clip.path,
			metadata
		)
	if (
		check_bus_exists
		and not clip.bus_name.is_empty()
		and AudioServer.get_bus_index(clip.bus_name) < 0
	):
		var bus_metadata: Dictionary = GFVariantData.duplicate_metadata(metadata)
		bus_metadata["bus_name"] = clip.bus_name
		var _issue: GFValidationIssue = report.add_diagnostic(
			GFValidationIssue.Severity.WARNING,
			&"missing_audio_bus",
			GFDiagnosticMessage.create("standard_audio.audio_clip_references_an_audio_bus_that_does", "Audio clip references an audio bus that does not exist."),
			clip_id,
			clip.path,
			bus_metadata
		)


## 遍历目录收集音频路径，跳过排除目录、隐藏项与符号链接并应用限制。
## [br]
## @api private
## [br]
static func _scan_audio_paths_recursive(
	dir_path: String,
	recursive: bool,
	excluded_paths: PackedStringArray,
	extensions: PackedStringArray,
	result: PackedStringArray,
	depth: int,
	max_scan_depth: int,
	max_audio_paths: int,
	max_scanned_entries: int,
	scan_state: Dictionary
) -> void:
	if not _can_collect_more_audio_paths(result, max_audio_paths):
		_warn_audio_path_limit(max_audio_paths, scan_state)
		return
	if _is_excluded_path(dir_path, excluded_paths):
		return

	var dir: DirAccess = DirAccess.open(dir_path)
	if dir == null:
		return

	var list_error: Error = dir.list_dir_begin()
	if list_error != OK:
		return

	var entry: String = dir.get_next()
	while not entry.is_empty():
		if not _try_consume_scan_entry(max_scanned_entries, scan_state):
			break
		if not _can_collect_more_audio_paths(result, max_audio_paths):
			_warn_audio_path_limit(max_audio_paths, scan_state)
			break

		if entry.begins_with("."):
			entry = dir.get_next()
			continue

		var child_path: String = dir_path.path_join(entry)
		if dir.is_link(entry):
			_warn_scan_link_skipped(child_path, scan_state)
			entry = dir.get_next()
			continue
		if dir.current_is_dir():
			if recursive:
				if _can_scan_deeper(
					child_path,
					depth,
					max_scan_depth,
					scan_state
				):
					_scan_audio_paths_recursive(
						child_path,
						recursive,
						excluded_paths,
						extensions,
						result,
						depth + 1,
						max_scan_depth,
						max_audio_paths,
						max_scanned_entries,
						scan_state
					)
		elif is_audio_path(entry, extensions):
			_append_packed_string(result, child_path)
		entry = dir.get_next()
	dir.list_dir_end()


## 检查当前目录深度是否允许递归，触顶时发出一次深度警告。
## [br]
## @api private
## [br]
static func _can_scan_deeper(
	path: String,
	current_depth: int,
	max_scan_depth: int,
	scan_state: Dictionary
) -> bool:
	if current_depth < max_scan_depth:
		return true
	_warn_scan_depth_limit(
		path,
		max_scan_depth,
		scan_state
	)
	return false


## 检查已收集音频路径数量是否仍低于本次扫描上限。
## [br]
## @api private
## [br]
static func _can_collect_more_audio_paths(result: PackedStringArray, max_audio_paths: int) -> bool:
	return result.size() < max_audio_paths


## 创建追踪扫描项计数和各类单次警告的状态字典。
## [br]
## @api private
## [br]
static func _make_scan_state() -> Dictionary:
	return {
		"scanned_entry_count": 0,
		"count_warning_emitted": false,
		"depth_warning_emitted": false,
		"entry_warning_emitted": false,
		"link_warning_emitted": false,
	}


## 音频路径数触顶时至多发出一次扫描警告。
## [br]
## @api private
## [br]
static func _warn_audio_path_limit(max_audio_paths: int, scan_state: Dictionary) -> void:
	if GFVariantData.get_option_bool(scan_state, "count_warning_emitted"):
		return
	scan_state["count_warning_emitted"] = true
	push_warning("[GFAudioBankTools][audio_bank_tools.audio_path_limit] scan_audio_paths reached max_audio_paths=%d; remaining audio files were skipped." % max_audio_paths)


## 目录深度触顶时至多发出一次警告并指出未展开的目录。
## [br]
## @api private
## [br]
static func _warn_scan_depth_limit(
	path: String,
	max_scan_depth: int,
	scan_state: Dictionary
) -> void:
	if GFVariantData.get_option_bool(scan_state, "depth_warning_emitted"):
		return
	scan_state["depth_warning_emitted"] = true
	push_warning(
		"[GFAudioBankTools][audio_bank_tools.scan_depth_limit] scan_audio_paths reached max_scan_depth=%d; deeper directory skipped: %s."
		% [max_scan_depth, path]
	)


## 消耗一个目录项扫描配额；超过上限时发出警告并返回 false。
## [br]
## @api private
## [br]
static func _try_consume_scan_entry(max_scanned_entries: int, scan_state: Dictionary) -> bool:
	var scanned_entry_count: int = GFVariantData.get_option_int(scan_state, "scanned_entry_count")
	if scanned_entry_count >= max_scanned_entries:
		_warn_scanned_entry_limit(max_scanned_entries, scan_state)
		return false
	scan_state["scanned_entry_count"] = scanned_entry_count + 1
	return true


## 已检查目录项数触顶时至多发出一次扫描警告。
## [br]
## @api private
## [br]
static func _warn_scanned_entry_limit(max_scanned_entries: int, scan_state: Dictionary) -> void:
	if GFVariantData.get_option_bool(scan_state, "entry_warning_emitted"):
		return
	scan_state["entry_warning_emitted"] = true
	push_warning("[GFAudioBankTools][audio_bank_tools.scanned_entry_limit] scan_audio_paths reached max_scanned_entries=%d; remaining directory entries were skipped." % max_scanned_entries)


## 首次跳过符号链接时发出警告并指出该路径。
## [br]
## @api private
## [br]
static func _warn_scan_link_skipped(path: String, scan_state: Dictionary) -> void:
	if GFVariantData.get_option_bool(scan_state, "link_warning_emitted"):
		return
	scan_state["link_warning_emitted"] = true
	push_warning("[GFAudioBankTools][audio_bank_tools.symbolic_link_skipped] scan_audio_paths skips symbolic links by default: %s." % path)


## 负值采用默认限制，零值采用绝对上限，正值不超过绝对上限。
## [br]
## @api private
## [br]
static func _resolve_scan_limit(
	requested_limit: int,
	default_limit: int,
	absolute_limit: int
) -> int:
	if requested_limit < 0:
		return default_limit
	if requested_limit == 0:
		return absolute_limit
	return mini(requested_limit, absolute_limit)


## 从扫描选项读取扩展名并统一规范化。
## [br]
## @api private
## [br]
static func _get_extensions(options: Dictionary) -> PackedStringArray:
	return _normalize_extensions(
		GFVariantData.get_option_packed_string_array(
			options,
			"extensions",
			AUDIO_EXTENSIONS
		)
	)


## 解析排除根目录；启用 addons 扫描时返回空列表。
## [br]
## @api private
## [br]
static func _get_excluded_paths(options: Dictionary) -> PackedStringArray:
	if GFVariantData.get_option_bool(
		options,
		"include_addons",
		false
	):
		return PackedStringArray()
	var paths: PackedStringArray = GFVariantData.get_option_packed_string_array(
		options,
		"excluded_paths",
		DEFAULT_EXCLUDED_PATHS
	)
	return _GF_PATH_TOOLS.normalize_root_paths(paths, false)


## 清理扩展名空白、前导点和大小写，并跳过空值。
## [br]
## @api private
## [br]
static func _normalize_extensions(extensions: PackedStringArray) -> PackedStringArray:
	var result: PackedStringArray = PackedStringArray()
	for extension: String in extensions:
		var normalized: String = extension.strip_edges().to_lower()
		if normalized.begins_with("."):
			normalized = normalized.substr(1)
		if not normalized.is_empty():
			_append_packed_string(result, normalized)
	return result


## 将数字或文本配置映射为 clip ID 模式，未识别值使用 basename。
## [br]
## @api private
## [br]
static func _resolve_id_mode(value: Variant) -> ClipIdMode:
	if (
		value is int
		or value is bool
		or value is float
	):
		var mode_value: int = GFVariantData.to_int(value, ClipIdMode.BASENAME)
		match clampi(
			mode_value,
			ClipIdMode.BASENAME,
			ClipIdMode.FULL_PATH
		):
			ClipIdMode.RELATIVE_PATH:
				return ClipIdMode.RELATIVE_PATH
			ClipIdMode.FULL_PATH:
				return ClipIdMode.FULL_PATH
			_:
				return ClipIdMode.BASENAME

	match GFVariantData.to_text(value).strip_edges().to_lower():
		"relative", "relative_path":
			return ClipIdMode.RELATIVE_PATH
		"full", "full_path", "path":
			return ClipIdMode.FULL_PATH
		_:
			return ClipIdMode.BASENAME


## 生成相对路径；无法生成时回退到规范化的完整资源路径。
## [br]
## @api private
## [br]
static func _make_relative_path(path: String, base_path: String) -> String:
	var relative_path: String = _GF_PATH_TOOLS.make_relative_path(path, base_path)
	if relative_path.is_empty():
		return _GF_PATH_TOOLS.normalize_resource_path(
			path,
			"",
			false
		)
	return relative_path


## 按路径工具规则规范化扫描根目录。
## [br]
## @api private
## [br]
static func _normalize_dir_path(path: String) -> String:
	return _GF_PATH_TOOLS.normalize_root_path(
		path,
		"",
		false
	)


## 委托路径工具检查路径是否位于排除根目录下。
## [br]
## @api private
## [br]
static func _is_excluded_path(path: String, excluded_paths: PackedStringArray) -> bool:
	return _GF_PATH_TOOLS.is_path_excluded(path, excluded_paths)


## 将来源报告合并到目标报告，可选择包含来源元数据。
## [br]
## @api private
## [br]
static func _merge_report(
	target: GFValidationReport,
	source: Variant,
	include_metadata: bool = true
) -> void:
	var _merged_report: RefCounted = target.merge(source, include_metadata)


## 将文本追加到 PackedStringArray，并在追加成功时结束处理。
## [br]
## @api private
## [br]
static func _append_packed_string(target: PackedStringArray, value: String) -> void:
	var appended: bool = target.append(value)
	if appended:
		return
