@tool

# GFResourcePathEditorProperty: 用窗口安全的路径控件编辑 String 形式的资源引用。
extends EditorProperty


# --- 常量 ---

## 直接读取内核诊断协议，支持工作区启动时生成报告。
## [br]
## @api private
const _DIAGNOSTIC_MESSAGE_SCRIPT = preload("res://addons/gf/kernel/core/gf_diagnostic_message.gd")

## 声明核验与显式加载共用的只读资源类型证据。
## [br]
## @api private
const _SCRIPT_IDENTITY = preload("res://addons/gf/kernel/editor/workspace/gf_resource_script_identity.gd")

## 默认资源基类名。
## [br]
## @api framework_internal
## [br]
## @layer kernel/editor
const DEFAULT_BASE_TYPE: String = "Resource"

## Godot 资源 UID 路径前缀。
## [br]
## @api framework_internal
## [br]
## @layer kernel/editor
const UID_PREFIX: String = "uid://"

## Godot 项目资源路径前缀。
## [br]
## @api framework_internal
## [br]
## @layer kernel/editor
const RESOURCE_PREFIX: String = "res://"

## 资源路径状态结果中的空输入值。
## [br]
## @api private
const _STATUS_EMPTY: String = "empty"

## 资源路径通过检查时使用的状态值。
## [br]
## @api private
const _STATUS_OK: String = "ok"

## 当前文件头或加载结果不足以确认类型。依赖修复后可在原地址重新核验。
## [br]
## @api framework_internal
const STATUS_UNVERIFIED: String = "unverified_type"

## UID 文本无法解析或 UID 未登记时使用的状态值。
## [br]
## @api private
const _STATUS_INVALID_UID: String = "invalid_uid"

## 目标缺失或资源类型不匹配时使用的状态值。
## [br]
## @api private
const _STATUS_MISSING_OR_TYPE_MISMATCH: String = "missing_or_type_mismatch"

## 不支持的路径 scheme 对应的状态值。
## [br]
## @api private
const _STATUS_UNSUPPORTED_SCHEME: String = "unsupported_scheme"

## 有效路径状态和普通信息提示使用的颜色。
## [br]
## @api private
const _INFO_TEXT_COLOR: Color = Color(
	0.62,
	0.66,
	0.72,
	1.0
)

## 无效路径状态使用的颜色。
## [br]
## @api private
const _WARNING_TEXT_COLOR: Color = Color(
	1.0,
	0.58,
	0.30,
	1.0
)

## 提供 GF 资源路径 hint 常量的脚本。
## [br]
## @api private
const _GF_RESOURCE_PATH_HINT_SCRIPT = preload("res://addons/gf/kernel/editor/gf_resource_path_hint.gd")

## 提供资源路径选择器控件的脚本。
## [br]
## @api private
const _GF_RESOURCE_PATH_PICKER_CONTROL_SCRIPT = preload("res://addons/gf/kernel/editor/gf_resource_path_picker_control.gd")

## 提供普通属性 Tooltip 的脚本。
## [br]
## @api private
const _GF_EDITOR_PROPERTY_PLAIN_TOOLTIP_SCRIPT = preload("res://addons/gf/kernel/editor/gf_editor_property_plain_tooltip.gd")

## 按已知文件扩展名推导的资源基类映射。
## [br]
## @api private
const _RESOURCE_EXTENSIONS: Dictionary = {
	"gd": "Script",
	"gdshader": "Shader",
	"shader": "Shader",
	"scn": "PackedScene",
	"tscn": "PackedScene",
	"glb": "PackedScene",
	"gltf": "PackedScene",
	"ogg": "AudioStream",
	"opus": "AudioStream",
	"mp3": "AudioStream",
	"wav": "AudioStream",
	"bmp": "Texture2D",
	"exr": "Texture2D",
	"hdr": "Texture2D",
	"jpeg": "Texture2D",
	"jpg": "Texture2D",
	"ktx": "Texture2D",
	"ktx2": "Texture2D",
	"png": "Texture2D",
	"svg": "Texture2D",
	"tga": "Texture2D",
	"webp": "Texture2D",
	"res": DEFAULT_BASE_TYPE,
	"tres": DEFAULT_BASE_TYPE,
}


# --- 私有变量 ---

## 资源路径属性编辑器的根容器。
## [br]
## @api private
var _root: VBoxContainer

## 由 GF 选择器脚本创建的单路径编辑控件。
## [br]
## @api private
var _picker: Control

## 显示资源路径状态说明的标签。
## [br]
## @api private
var _status_label: Label

## ResourcePicker 接受的基础资源类型。
## [br]
## @api private
var _base_type: String = DEFAULT_BASE_TYPE

## 选择资源时是否优先使用 uid:// 路径。
## [br]
## @api private
var _prefer_uid: bool = true

## 业务明确要求 UID 时，缺失或冲突的 UID 不可用于覆盖原字段。
## [br]
## @api private
var _require_uid: bool = false

## 当前属性的显式检查结论。只保留值与来源凭据，不持有资源。
## [br]
## @api private
var _submitted: Dictionary = {}

## 属性值更新期间的信号抑制标记。
## [br]
## @api private
var _is_updating: bool = false


# --- Godot 生命周期方法 ---

## 构建资源路径选择器和状态标签，订阅路径修改以接入属性编辑。
## [br]
## @api private
func _init() -> void:
	auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_root = VBoxContainer.new()
	_root.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_child(_root)

	var picker_value: Variant = _GF_RESOURCE_PATH_PICKER_CONTROL_SCRIPT.new()
	if not picker_value is Control:
		return
	_picker = picker_value
	_picker.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var _path_submitted_connected: Error = _picker.connect(&"path_submitted", _on_path_submitted)
	_root.add_child(_picker)

	_status_label = Label.new()
	_status_label.visible = false
	_status_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_status_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_status_label.autowrap_mode = TextServer.AUTOWRAP_OFF
	_root.add_child(_status_label)


# --- Godot 回调方法 ---

## 从当前被编辑对象读取属性并同步路径与状态；同步期间设置更新标记，避免回传同一次刷新。
## [br]
## @api private
func _update_property() -> void:
	var edited_object: Object = get_edited_object()
	if edited_object == null:
		return

	var property_name: String = get_edited_property()
	var current_path: String = _to_path_string(edited_object.get(property_name))
	_is_updating = true
	_picker.call(&"set_path", current_path)
	_submitted = get_resource_path_status(
		current_path,
		_base_type,
		_submitted
	)
	_apply_status(_submitted)
	_is_updating = false


## 通过统一的纯文本提示构造器为当前属性创建提示控件。
## [br]
## @api private
func _make_custom_tooltip(_for_text: String) -> Object:
	return _GF_EDITOR_PROPERTY_PLAIN_TOOLTIP_SCRIPT.make_tooltip(self)


# --- 框架内部方法 ---

## 配置 ResourcePicker 的基础资源类型和路径写入策略。
## [br]
## @api framework_internal
## [br]
## @layer kernel/editor
## [br]
## @param base_type: ResourcePicker 接受的资源基类。
## [br]
## @param prefer_uid: 保存资源路径时是否优先写入 uid://。
## [br]
## @param require_uid: 非空提交必须能转换为指向所选文件的 UID。
func setup(
	base_type: String = DEFAULT_BASE_TYPE,
	prefer_uid: bool = true,
	require_uid: bool = false
) -> void:
	_base_type = base_type if not base_type.strip_edges().is_empty() else DEFAULT_BASE_TYPE
	_prefer_uid = prefer_uid
	_require_uid = require_uid
	if _picker != null:
		_picker.call(
			&"setup",
			get_resource_file_filters(_base_type)
		)


## 判断属性是否适合用资源路径编辑器接管。
## [br]
## @api framework_internal
## [br]
## @layer kernel/editor
## [br]
## @param type: Godot 属性类型。
## [br]
## @param hint_type: Godot 属性 hint 类型。
## [br]
## @param hint_string: Godot 属性 hint 字符串。
## [br]
## @return 适合接管时返回 true。
static func should_handle_property(
	type: Variant.Type,
	hint_type: int,
	hint_string: String
) -> bool:
	if type != TYPE_STRING:
		return false
	if hint_type != PROPERTY_HINT_FILE and hint_type != _GF_RESOURCE_PATH_HINT_SCRIPT.RESOURCE_PATH:
		return false
	return not get_base_type_for_hint(hint_type, hint_string).is_empty()


## 从资源路径 hint 推导 ResourcePicker 基础类型。
## [br]
## @api framework_internal
## [br]
## @layer kernel/editor
## [br]
## @param hint_type: Godot 属性 hint 类型或 GFResourcePathHint 常量。
## [br]
## @param hint_string: Godot 属性 hint 字符串。
## [br]
## @return 可用于 EditorResourcePicker.base_type 的类型名；无法安全推导时返回空字符串。
static func get_base_type_for_hint(hint_type: int, hint_string: String) -> String:
	if not _is_resource_path_hint(hint_type):
		return ""

	var direct_type: String = hint_string.strip_edges()
	if direct_type.is_empty() and hint_type != PROPERTY_HINT_FILE:
		return DEFAULT_BASE_TYPE
	if _is_resource_class(direct_type):
		return direct_type

	var base_type: String = ""
	for extension: String in _extract_extensions(hint_string):
		var mapped_type: String = _get_string_option(_RESOURCE_EXTENSIONS, extension)
		if mapped_type.is_empty():
			continue
		if base_type.is_empty():
			base_type = mapped_type
		elif base_type != mapped_type:
			return DEFAULT_BASE_TYPE
	return base_type


## 获取资源类型对应的 EditorFileDialog 过滤器。
## [br]
## @api framework_internal
## [br]
## @layer kernel/editor
## [br]
## @param base_type: Resource 原生类型或 GDScript 全局资源类型。
## [br]
## @return 可直接赋给 FileDialog.filters 的过滤器列表。
static func get_resource_file_filters(base_type: String) -> PackedStringArray:
	var normalized_base_type: String = _normalize_base_type(base_type)
	var extensions: PackedStringArray = ResourceLoader.get_recognized_extensions_for_type(_get_loader_hint(normalized_base_type))
	var normalized_extensions: PackedStringArray = PackedStringArray()
	for extension: String in extensions:
		var normalized_extension: String = extension.strip_edges().trim_prefix(".").to_lower()
		if normalized_extension.is_empty() or normalized_extensions.has(normalized_extension):
			continue
		var _append_extension_result: bool = normalized_extensions.append(normalized_extension)
	normalized_extensions.sort()
	if normalized_extensions.is_empty():
		return PackedStringArray()

	var patterns: PackedStringArray = PackedStringArray()
	for extension: String in normalized_extensions:
		var _append_pattern_result: bool = patterns.append("*.%s" % extension)
	return PackedStringArray(
		[
			"%s ; %s"
			% [", ".join(patterns), normalized_base_type],
		]
	)


## 把资源转换为可保存的稳定路径。
## [br]
## @api framework_internal
## [br]
## @layer kernel/editor
## [br]
## @param resource: 选中的资源。
## [br]
## @param prefer_uid: 是否优先使用 uid://。
## [br]
## @return 稳定资源路径；资源未保存时返回空字符串。
static func get_stable_resource_path(resource: Resource, prefer_uid: bool = true) -> String:
	if resource == null:
		return ""

	return _stable_address(
		resource.resource_path.strip_edges(),
		prefer_uid
	)


## 脚本路径无需实例化脚本即可取得与普通资源相同的持久地址。
## [br]
## @api private
static func _stable_address(resource_path: String, prefer_uid: bool) -> String:
	if resource_path.is_empty():
		return ""
	if prefer_uid:
		var uid: int = ResourceLoader.get_resource_uid(resource_path)
		if _uid_matches(uid, resource_path):
			return ResourceUID.id_to_text(uid)
	return resource_path


## 复制出的文件在重扫前可携带其他文件的 UID。只有双向一致时才转换。
## [br]
## @api private
static func _uid_matches(uid: int, path: String) -> bool:
	return (
		uid != ResourceUID.INVALID_ID
		and ResourceUID.has_id(uid)
		and ResourceUID.get_id_path(uid).simplify_path() == path.simplify_path()
	)


## 解析资源路径对应的 `res://` 路径。
## [br]
## @api framework_internal
## [br]
## @layer kernel/editor
## [br]
## @param path: `res://` 或 `uid://` 资源路径。
## [br]
## @param base_type: 类型提示。
## [br]
## @return 可加载资源的 `res://` 路径；无法解析或类型不匹配时返回空字符串。
static func get_resolved_resource_path(path: String, base_type: String = DEFAULT_BASE_TYPE) -> String:
	var status: Dictionary = get_resource_path_status(path, base_type)
	return _get_string_option(status, "resolved_path") if _get_bool_option(status, "valid") else ""


## 描述资源路径的编辑器状态。
## [br]
## @api framework_internal
## [br]
## @layer kernel/editor
## [br]
## @param path: `res://` 或 `uid://` 资源路径。
## [br]
## @param base_type: 类型提示。
## [br]
## @param submitted: 此属性先前对该地址的显式检查结论。
## [br]
## @schema submitted: validate_submission 返回的状态字典，首次刷新为空。
## [br]
## @return 路径状态字典。
## [br]
## @schema return: Dictionary with `path: String`, `resolved_path: String`, `valid: bool`, `state: String`, and `message: String`. `state` is one of `empty`, `ok`, `unverified_type`, `invalid_uid`, `missing_or_type_mismatch`, or `unsupported_scheme`.
static func get_resource_path_status(
	path: String,
	base_type: String = DEFAULT_BASE_TYPE,
	submitted: Dictionary = {}
) -> Dictionary:
	var expected: String = _normalize_base_type(base_type)
	var current: Dictionary = _inspect_path(path, expected)
	var digest: String = _get_string_option(submitted, "source_sha256")
	var resolved: String = _get_string_option(current, "resolved_path")
	if (
		not digest.is_empty()
		and _get_string_option(current, "state") in [STATUS_UNVERIFIED, _STATUS_OK]
		and _get_string_option(current, "path") == _get_string_option(submitted, "path")
		and expected == _get_string_option(submitted, "base_type")
		and resolved == _get_string_option(submitted, "resolved_path")
		and _script_bindings_match(submitted.get("script_bindings"))
		and FileAccess.get_sha256(resolved.get_slice("::", 0)) == digest
		and _script_sources_match(submitted.get("script_sha256"))
		and _compiled_types_match(
			submitted.get("script_types"),
			submitted.get("script_sha256")
		)
	):
		# 缓存只证明类型。UID 绑定可能在资源内容未变化时被编辑器重新分配。
		if _get_bool_option(submitted, "valid"):
			var refreshed: Dictionary = submitted.duplicate()
			var _removed: bool = refreshed.erase("uid_conflict")
			_DIAGNOSTIC_MESSAGE_SCRIPT.set_field(
				refreshed,
				"message",
				""
			)
			refreshed.merge(
				_type_status(
					_get_string_option(current, "path"),
					resolved,
					_STATUS_OK
				),
				true
			)
			return refreshed
		return submitted
	return current


## 显式核验当前地址。Godot 原生资源文件只读类型声明，其他格式按加载器结果核验。
## [br]
## @api framework_internal
## [br]
## @param path: 用户提交的资源路径或 UID。
## [br]
## @param base_type: 要求的资源类型。
## [br]
## @param prefer_uid: 有效资源优先保存为 UID。
## [br]
## @param require_uid: 业务要求稳定 UID 时，非空地址不能安全转换会返回 rejected。
## [br]
## @return 显式检查后的路径与诊断，不保留资源强引用。
## [br]
## @schema return: 需跨帧复核时，路径状态字典另含 base_type、source_sha256、script_sha256（继承链的源码摘要）、script_types（已核实的直接继承关系）和 script_bindings（脚本 UID 到解析路径）。
static func validate_submission(
	path: String,
	base_type: String,
	prefer_uid: bool,
	require_uid: bool = false
) -> Dictionary:
	var result: Dictionary = _validate_address(
		path,
		base_type,
		prefer_uid or require_uid
	)
	if not require_uid or path.strip_edges().is_empty():
		return result
	if _get_bool_option(result, "valid") and _get_string_option(result, "path").begins_with(UID_PREFIX):
		return result
	result["rejected"] = true
	if _get_bool_option(result, "valid"):
		result["valid"] = false
		result["state"] = "uid_required"
		_DIAGNOSTIC_MESSAGE_SCRIPT.set_field(
			result,
			"message",
			_DIAGNOSTIC_MESSAGE_SCRIPT.create(
				"editor.resource_path_editor_property.uid_required",
				"该字段要求 UID。请先确认 UID 指向所选文件并重新扫描：%s",
				[path]
			)
		)
	return result


## 核验文件与类型，保留用户实际选定的资源身份。
## [br]
## @api private
static func _validate_address(
	path: String,
	base_type: String,
	prefer_uid: bool
) -> Dictionary:
	var expected: String = _normalize_base_type(base_type)
	var status: Dictionary = _inspect_path(path, expected)
	var state: String = _get_string_option(status, "state")
	if state != _STATUS_OK and state != STATUS_UNVERIFIED:
		return status
	var resolved: String = _get_string_option(status, "resolved_path")
	var scripts: Dictionary[String, String] = {}
	var bindings: Dictionary[int, String] = {}
	var types: Dictionary[String, PackedStringArray] = {}
	var native_type: String = ResourceLoader.get_resource_type(resolved)
	var verified: String = state
	var address: String = _get_string_option(status, "path")
	# 单独的脚本和 Godot 容器都可能包含工具代码。类型核验不执行它们。
	var host: String = resolved.get_slice("::", 0)
	if host != resolved:
		# 主文件的类型声明不足以证明内嵌对象的类型。
		verified = STATUS_UNVERIFIED
	elif host.get_extension().to_lower() in [
		"tscn",
		"scn",
		"tres",
		"res",
	]:
		verified = _declared_type_state(
			resolved.simplify_path(),
			native_type,
			expected,
			scripts,
			bindings,
			types
		)
	elif not ClassDB.class_exists(native_type) or not ClassDB.is_parent_class(native_type, &"Script"):
		# 其他格式由对应加载器确认，只忽略当前文件的缓存。
		var resource: Resource = ResourceLoader.load(
			resolved,
			_get_loader_hint(expected),
			ResourceLoader.CACHE_MODE_IGNORE
		)
		verified = _loaded_type_state(
			resource,
			expected,
			scripts,
			bindings,
			types
		)
		if verified == _STATUS_OK:
			resolved = resource.resource_path
	if verified == _STATUS_OK:
		resolved = resolved.simplify_path()
		address = _stable_address(resolved, prefer_uid)
	var result: Dictionary = _type_status(
		address,
		resolved,
		verified
	)
	# 只记录静态检查无法重现的结论。文件头能识别类型时，正文核验失败仍须保留待核实状态。
	if state != verified:
		result["base_type"] = expected
		result["source_sha256"] = FileAccess.get_sha256(resolved.get_slice("::", 0))
		result["script_sha256"] = scripts
		result["script_bindings"] = bindings
		result["script_types"] = types
	return result


## 按路径加载 ResourcePicker 当前值。
## [br]
## @api framework_internal
## [br]
## @layer kernel/editor
## [br]
## @param path: `res://` 或 `uid://` 资源路径。
## [br]
## @param base_type: 类型提示。
## [br]
## @return 加载出的资源；失败时返回 null。
static func load_resource_from_path(path: String, base_type: String = DEFAULT_BASE_TYPE) -> Resource:
	var normalized_base_type: String = _normalize_base_type(base_type)
	var status: Dictionary = get_resource_path_status(path, normalized_base_type)
	var state: String = _get_string_option(status, "state")
	if state != _STATUS_OK and state != STATUS_UNVERIFIED:
		return null
	var resource: Resource = ResourceLoader.load(
		_get_string_option(status, "resolved_path"),
		_get_loader_hint(normalized_base_type)
	)
	var scripts: Dictionary[String, String] = {}
	var bindings: Dictionary[int, String] = {}
	return resource if _loaded_type_state(
		resource,
		normalized_base_type,
		scripts,
		bindings
	) == _STATUS_OK else null


## 静态刷新和显式提交都基于当前磁盘来源。旧缓存可能属于同一路径下已被替换的文件。
## [br]
## @api private
static func _inspect_path(path: String, normalized_base_type: String) -> Dictionary:
	var normalized_path: String = path.strip_edges()
	if normalized_path.is_empty():
		return _make_resource_path_status(
			normalized_path,
			"",
			true,
			_STATUS_EMPTY,
			""
		)

	var resolved_path: String = normalized_path
	if normalized_path.begins_with(UID_PREFIX):
		var uid: int = ResourceUID.text_to_id(normalized_path)
		if uid == ResourceUID.INVALID_ID or not ResourceUID.has_id(uid):
			return _make_resource_path_status(
				normalized_path,
				"",
				false,
				_STATUS_INVALID_UID,
				_DIAGNOSTIC_MESSAGE_SCRIPT.create(
					"editor.resource_path_editor_property.could_not_resolve_the_uid_resource_path",
					"无法解析 UID 资源路径: %s",
					[normalized_path]
				)
			)
		resolved_path = ResourceUID.get_id_path(uid)
	elif not normalized_path.begins_with(RESOURCE_PREFIX):
		return _make_resource_path_status(
			normalized_path,
			"",
			false,
			_STATUS_UNSUPPORTED_SCHEME,
			_DIAGNOSTIC_MESSAGE_SCRIPT.create(
				"editor.resource_path_editor_property.only_res_or_uid_resource_paths_are_supported",
				"只支持 res:// 或 uid:// 资源路径: %s",
				[normalized_path]
			)
		)
	var state: String = _resource_type_state(resolved_path, normalized_base_type)
	return _type_status(
		normalized_path,
		resolved_path,
		state
	)


## 将确定的类型结论格式化为控件状态，不重新查询缓存。
## [br]
## @api private
static func _type_status(
	normalized_path: String,
	resolved_path: String,
	state: String
) -> Dictionary:
	if state == STATUS_UNVERIFIED:
		return _make_resource_path_status(
			normalized_path,
			resolved_path,
			false,
			state,
			_DIAGNOSTIC_MESSAGE_SCRIPT.create(
				"editor.resource_path_editor_property.type_unverified",
				"资源类型待核实: %s",
				[normalized_path]
			)
		)
	if state != _STATUS_OK:
		return _make_resource_path_status(
			normalized_path,
			resolved_path,
			false,
			state,
			_DIAGNOSTIC_MESSAGE_SCRIPT.create(
				"editor.resource_path_editor_property.resource_missing_or_type_mismatch",
				"资源不存在或类型不匹配: %s",
				[normalized_path]
			)
		)
	if normalized_path.begins_with(RESOURCE_PREFIX):
		var uid: int = ResourceLoader.get_resource_uid(resolved_path)
		if uid != ResourceUID.INVALID_ID and not _uid_matches(uid, resolved_path):
			var conflict: Dictionary = _make_resource_path_status(
				normalized_path,
				resolved_path,
				true,
				state,
				_DIAGNOSTIC_MESSAGE_SCRIPT.create(
					"editor.resource_path_editor_property.uid_conflict",
					"UID 未指向所选文件，已保留路径。请重新扫描并确认：%s",
					[resolved_path]
				)
			)
			conflict["uid_conflict"] = true
			return conflict
	var message: String = (
		"%s -> %s"
		% [normalized_path, resolved_path]
	) if resolved_path != normalized_path else ""
	return _make_resource_path_status(
		normalized_path,
		resolved_path,
		true,
		state,
		message
	)


## 文件筛选与加载使用相同提示。通用 Resource 必须允许 Script、Shader 等专用加载器参与。
## [br]
## @api private
static func _get_loader_hint(base_type: String) -> String:
	var native_type: String = _get_native_resource_base_type(base_type)
	return "" if native_type == DEFAULT_BASE_TYPE else native_type


# --- 私有/辅助方法 ---

## 文件头的父类关系无法证明实际对象具有更具体的类型。
## [br]
## @api private
static func _resource_type_state(path: String, base_type: String) -> String:
	if (
		path.is_empty()
		or not FileAccess.file_exists(path.get_slice("::", 0))
		or not ResourceLoader.exists(path)
	):
		return _STATUS_MISSING_OR_TYPE_MISMATCH
	if base_type == DEFAULT_BASE_TYPE:
		return _STATUS_OK
	if not _is_resource_class(base_type):
		return _STATUS_MISSING_OR_TYPE_MISMATCH
	var actual: String = ResourceLoader.get_resource_type(path)
	if actual.is_empty() or not ClassDB.class_exists(actual):
		return STATUS_UNVERIFIED
	var expected: String = _get_native_resource_base_type(base_type)
	if ClassDB.is_parent_class(actual, expected):
		return _STATUS_OK if expected == base_type else STATUS_UNVERIFIED
	return STATUS_UNVERIFIED if ClassDB.is_parent_class(expected, actual) else _STATUS_MISSING_OR_TYPE_MISMATCH


## 核验容器边界和根类型。场景中的节点脚本、子资源和属性都无需实例化。
## [br]
## @api private
static func _declared_type_state(
	path: String,
	native_type: String,
	expected: String,
	scripts: Dictionary[String, String],
	bindings: Dictionary[int, String],
	types: Dictionary[String, PackedStringArray]
) -> String:
	var descriptor: Dictionary = _SCRIPT_IDENTITY.read_root_script(path)
	if descriptor.is_empty() or not ClassDB.class_exists(native_type):
		return STATUS_UNVERIFIED
	if ClassDB.class_exists(expected):
		return _STATUS_OK if ClassDB.is_parent_class(native_type, expected) else _STATUS_MISSING_OR_TYPE_MISMATCH
	if descriptor.has("native_type"):
		return _STATUS_MISSING_OR_TYPE_MISMATCH
	var base: String = _SCRIPT_IDENTITY.describe_script(
		path,
		descriptor,
		scripts,
		bindings,
		types
	)
	if (
		base.is_empty()
		or not ClassDB.is_parent_class(native_type, base)
		or not _script_bindings_match(bindings)
		or not _compiled_types_match(types, scripts)
	):
		return STATUS_UNVERIFIED
	for script_path: String in types:
		if types[script_path][0] == expected:
			return _STATUS_OK
	return _STATUS_MISSING_OR_TYPE_MISMATCH


## 仅记录决定类型的脚本链。没有 class_name 的中间脚本也能改变继承关系。
## [br]
## @api private
static func _loaded_type_state(
	resource: Resource,
	base_type: String,
	scripts: Dictionary[String, String],
	bindings: Dictionary[int, String],
	types: Dictionary[String, PackedStringArray] = {}
) -> String:
	if resource == null:
		return STATUS_UNVERIFIED
	if ClassDB.class_exists(base_type):
		return _STATUS_OK if resource.is_class(base_type) else _STATUS_MISSING_OR_TYPE_MISMATCH
	var attached: Variant = resource.get_script()
	if not attached is Script:
		# 缺少依赖时，编辑器仍可能返回未挂载脚本的主资源。
		# 只有磁盘声明也确认没有脚本，才可据此判定脚本类型不匹配。
		var path: String = resource.resource_path
		if path.get_extension().to_lower() in ["tres", "res"] and not _SCRIPT_IDENTITY.read_root_script(path).has("native_type"):
			return STATUS_UNVERIFIED
		return _STATUS_MISSING_OR_TYPE_MISMATCH
	var script: Script = attached
	# 缺失父脚本时仍可能挂载脚本，但无法解析原生基类。
	# 不能用 can_instantiate() 代替，编辑器中的普通非工具脚本也会返回 false。
	if script.get_instance_base_type().is_empty():
		return STATUS_UNVERIFIED
	var state: String = _STATUS_MISSING_OR_TYPE_MISMATCH
	var chain: Array[Script] = GFScriptTypeInspector.get_inheritance_chain(script)
	if not _SCRIPT_IDENTITY.matches_compiled_chain(chain):
		return STATUS_UNVERIFIED
	for current: Script in chain:
		if current.is_built_in():
			# 只有主资源中的内嵌脚本才能由主文件摘要覆盖。
			if current.resource_path.get_slice("::", 0) != resource.resource_path.get_slice("::", 0):
				return STATUS_UNVERIFIED
		elif current.has_source_code():
			types[current.resource_path] = _type_signature(current)
			scripts[current.resource_path] = current.source_code.sha256_text()
			var uid: int = ResourceLoader.get_resource_uid(current.resource_path)
			if uid != ResourceUID.INVALID_ID:
				bindings[uid] = current.resource_path
		else:
			return STATUS_UNVERIFIED
		if current.get_global_name() == StringName(base_type):
			state = _STATUS_OK
	# 挂载脚本的声明 UID 可能已失效，加载器仍会通过备用路径找到脚本。
	# 只在显式核验时检查主文件的直接引用，不在 Inspector 刷新时遍历依赖。
	for entry: String in ResourceLoader.get_dependencies(resource.resource_path.get_slice("::", 0)):
		if not entry.begins_with(UID_PREFIX):
			continue
		var uid: int = ResourceUID.text_to_id(entry.get_slice("::", 0))
		var target: String = ResourceUID.get_id_path(uid) if ResourceUID.has_id(uid) else ""
		if scripts.has(target):
			bindings[uid] = target
		elif entry.get_slice("::", 2) == script.resource_path:
			return STATUS_UNVERIFIED
	return state if _script_bindings_match(bindings) and _script_sources_match(scripts) else STATUS_UNVERIFIED


## 只保存决定本次类型判断的值，不延长脚本的生命周期。
## [br]
## @api private
static func _type_signature(script: Script) -> PackedStringArray:
	var parent: Script = script.get_base_script()
	return PackedStringArray(
		[
			String(script.get_global_name()),
			String(script.get_instance_base_type()),
			parent.resource_path if parent != null else "",
		]
	)


## 刷新时只查询仍在缓存中的编译对象。文件不变也可能发生内存重编译。
## [br]
## @api private
static func _compiled_types_match(value: Variant, sources: Variant) -> bool:
	if not value is Dictionary[String, PackedStringArray] or not sources is Dictionary[String, String]:
		return false
	var types: Dictionary[String, PackedStringArray] = value
	var hashes: Dictionary[String, String] = sources
	for path: String in types:
		var current: Script = ResourceLoader.get_cached_ref(path) as Script
		if current == null:
			continue
		if _type_signature(current) != types[path] or current.source_code.sha256_text() != hashes.get(path):
			return false
	return true


## 即使原文件内容未变，编辑器重扫也可能将 UID 绑定到另一份脚本。
## [br]
## @api private
static func _script_bindings_match(value: Variant) -> bool:
	if not value is Dictionary[int, String]:
		return false
	var bindings: Dictionary[int, String] = value
	for uid: int in bindings:
		if not ResourceUID.has_id(uid) or ResourceUID.get_id_path(uid) != bindings[uid]:
			return false
	return true


## 脚本源码与磁盘内容都按文本核验，允许加载器去除文件开头的 UTF-8 BOM。
## [br]
## @api private
static func _script_sources_match(value: Variant) -> bool:
	if not value is Dictionary[String, String]:
		return false
	var scripts: Dictionary[String, String] = value
	for path: String in scripts:
		var file: FileAccess = FileAccess.open(path, FileAccess.READ)
		if file == null or file.get_as_text().sha256_text() != scripts[path]:
			return false
	return true


## 修剪基础类型首尾空白；结果为空时回退到默认 Resource 类型。
## [br]
## @api private
static func _normalize_base_type(base_type: String) -> String:
	var normalized_base_type: String = base_type.strip_edges()
	return normalized_base_type if not normalized_base_type.is_empty() else DEFAULT_BASE_TYPE


## 判断 hint 是否为 Godot 文件 hint 或 GF 单/多路径资源 hint。
## [br]
## @api private
static func _is_resource_path_hint(hint_type: int) -> bool:
	return (
		hint_type == PROPERTY_HINT_FILE
		or hint_type == _GF_RESOURCE_PATH_HINT_SCRIPT.RESOURCE_PATH
		or hint_type == _GF_RESOURCE_PATH_HINT_SCRIPT.RESOURCE_PATH_ARRAY
	)


## 使用空访问集合检查类型是否为 Resource 子类或继承自该类的 global class。
## [br]
## @api private
static func _is_resource_class(type_name: String) -> bool:
	return _is_resource_class_with_seen(type_name, {})


## 使用空访问集合解析类型对应的原生 Resource 基类名。
## [br]
## @api private
static func _get_native_resource_base_type(type_name: String) -> String:
	return _get_native_resource_base_type_with_seen(type_name, {})


## 递归解析 global class 的 base；遇到空名、已访问类型或非 Resource 类时返回默认 Resource。
## [br]
## @api private
static func _get_native_resource_base_type_with_seen(type_name: String, seen_types: Dictionary) -> String:
	if type_name.is_empty() or seen_types.has(type_name):
		return DEFAULT_BASE_TYPE
	seen_types[type_name] = true
	if ClassDB.class_exists(type_name):
		return type_name if ClassDB.is_parent_class(type_name, DEFAULT_BASE_TYPE) else DEFAULT_BASE_TYPE

	for global_class_info: Dictionary in ProjectSettings.get_global_class_list():
		if _get_string_option(global_class_info, "class") != type_name:
			continue
		var base_type: String = _get_string_option(global_class_info, "base").strip_edges()
		return _get_native_resource_base_type_with_seen(base_type, seen_types)
	return DEFAULT_BASE_TYPE


## 递归检查 ClassDB 类或 global class 的继承链是否到达 Resource。
## 已访问的 global class 名称再次出现时返回 false。
## [br]
## @api private
static func _is_resource_class_with_seen(type_name: String, seen_types: Dictionary) -> bool:
	if type_name.is_empty():
		return false
	if type_name == DEFAULT_BASE_TYPE:
		return true
	if ClassDB.class_exists(type_name):
		return ClassDB.is_parent_class(type_name, DEFAULT_BASE_TYPE)
	if seen_types.has(type_name):
		return false
	seen_types[type_name] = true

	for global_class_info: Dictionary in ProjectSettings.get_global_class_list():
		if _get_string_option(global_class_info, "class") != type_name:
			continue
		var base_type: String = _get_string_option(global_class_info, "base").strip_edges()
		return _is_resource_class_with_seen(base_type, seen_types)
	return false


## 将分号和逗号分隔的 hint 扩展名拆成小写 token，并去掉可选通配符和点前缀。
## 不在此处去重。
## [br]
## @api private
static func _extract_extensions(hint_string: String) -> PackedStringArray:
	var result: PackedStringArray = PackedStringArray()
	var normalized: String = hint_string.replace(";", ",")
	for raw_token: String in normalized.split(",", false):
		var token: String = raw_token.strip_edges()
		if token.contains(" "):
			token = token.get_slice(" ", 0).strip_edges()
		token = token.trim_prefix("*").trim_prefix(".").strip_edges().to_lower()
		if token.is_empty():
			continue
		var _append_result: bool = result.append(token)
	return result


## 将 String 或 StringName 修剪为空白后的文本；其他 Variant 转为空字符串。
## [br]
## @api private
static func _to_path_string(value: Variant) -> String:
	if value is String:
		var text_value: String = value
		return text_value.strip_edges()
	if value is StringName:
		var name_value: StringName = value
		return String(name_value).strip_edges()
	return ""


## 从字典读取 String 或 StringName 字段；其他类型或缺失键返回空字符串，不修剪文本。
## [br]
## @api private
static func _get_string_option(options: Dictionary, key: String) -> String:
	var value: Variant = options.get(key, "")
	if value is String:
		var text_value: String = value
		return text_value
	if value is StringName:
		var name_value: StringName = value
		return String(name_value)
	return ""


## 从字典读取 bool 字段；其他类型或缺失键返回 false。
## [br]
## @api private
static func _get_bool_option(options: Dictionary, key: String) -> bool:
	var value: Variant = options.get(key, false)
	if value is bool:
		var bool_value: bool = value
		return bool_value
	return false


## 组装包含原路径、解析路径、有效标记、状态值和说明文本的状态字典。
## [br]
## @api private
static func _make_resource_path_status(
	path: String,
	resolved_path: String,
	valid: bool,
	state: String,
	message: Variant
) -> Dictionary:
	var report: Dictionary = {
		"path": path,
		"resolved_path": resolved_path,
		"valid": valid,
		"state": state,
	}
	_DIAGNOSTIC_MESSAGE_SCRIPT.set_field(
		report,
		"message",
		message
	)
	return report


## 将状态说明写入选择器和状态标签，并按 valid 值切换可见性与颜色。
## 空说明时选择器 Tooltip 回退为路径文本。
## [br]
## @api private
func _apply_status(status: Dictionary) -> void:
	var path: String = _get_string_option(status, "path")
	var message: String = GFEditorText.report_field(
		"editor",
		status,
		"message"
	)
	var valid: bool = _get_bool_option(status, "valid")

	_picker.tooltip_text = message if not message.is_empty() else path
	_status_label.text = message
	_status_label.tooltip_text = message
	_status_label.visible = not message.is_empty()
	var pending: bool = _get_string_option(status, "state") == STATUS_UNVERIFIED
	var accepted: bool = valid and not _get_bool_option(status, "uid_conflict")
	_status_label.modulate = _INFO_TEXT_COLOR if accepted or pending else _WARNING_TEXT_COLOR


# --- 信号处理函数 ---

## 忽略程序性更新；否则修剪新路径，资源可加载时改用稳定路径，再更新控件并发出属性变更。
## [br]
## @api private
func _on_path_submitted(path: String) -> void:
	if _is_updating:
		return

	var property_name: String = get_edited_property()
	var submitted: Dictionary = validate_submission(
		path,
		_base_type,
		_prefer_uid,
		_require_uid
	)
	if _get_bool_option(submitted, "rejected"):
		_update_property()
		_apply_status(submitted)
		return
	_submitted = submitted
	var next_path: String = _get_string_option(_submitted, "path")
	_picker.call(&"set_path", next_path)
	_apply_status(_submitted)
	var edited: Object = get_edited_object()
	if edited == null or next_path != _to_path_string(edited.get(property_name)):
		emit_changed(property_name, next_path)
