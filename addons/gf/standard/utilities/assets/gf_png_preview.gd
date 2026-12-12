## 从本地 PNG 生成持有独立 RGBA8 字节的预览，可由项目 worker 调用。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @category runtime_service
class_name GFPngPreview
extends RefCounted


## 按最长边缩小，保持比例并限制解码内存。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param path: 本地 PNG 文件或可从 FileAccess 读取的项目资源。
## [br]
## @param max_edge: 目标最长边，1 到 4096。
## [br]
## @param options: 本次输入、解码和慢路径预算。
## [br]
## @schema options: max_file_bytes、max_source_pixels、max_full_decode_bytes、allow_full_decode 和可选 cancellation_token: GFCancellationToken。
## [br]
## @return: 预览或失败状态。
## [br]
## @schema return: status 为 ok、io、invalid、unsupported、budget 或 cancelled。成功含 source_size、size、rgba8、backend。
static func load_preview(
	path: String,
	max_edge: int,
	options: Dictionary = {}
) -> Dictionary:
	return _preview(
		path,
		PackedByteArray(),
		max_edge,
		options,
		true
	)


## 缩小内存中的 PNG，不写临时文件。当前使用有预算的完整解码，禁用后返回 unsupported。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param bytes: 完整的 PNG 原始数据。
## [br]
## @param max_edge: 最长边，1 到 4096。
## [br]
## @param options: 文件大小预算应用于输入数组。
## [br]
## @schema options: Dictionary，max_file_bytes、max_source_pixels、max_full_decode_bytes、allow_full_decode 和可选 cancellation_token。
## [br]
## @return 与 load_preview 相同的报告。
## [br]
## @schema return: Dictionary，含 status，成功时另含 source_size、size、rgba8、backend。
static func load_preview_bytes(
	bytes: PackedByteArray,
	max_edge: int,
	options: Dictionary = {}
) -> Dictionary:
	return _preview(
		"",
		bytes,
		max_edge,
		options,
		false
	)


# --- 私有/辅助方法 ---

## 路径与内存输入使用同一组尺寸、取消和解码预算。
## [br]
## @api private
static func _preview(
	path: String,
	bytes: PackedByteArray,
	max_edge: int,
	options: Dictionary,
	from_file: bool
) -> Dictionary:
	var token_value: Variant = options.get("cancellation_token")
	var token: GFCancellationToken = token_value if token_value is GFCancellationToken else null
	if token != null and token.is_cancel_requested():
		return { "status": &"cancelled" }
	var byte_limit: int = GFVariantData.get_option_int(
		options,
		"max_file_bytes",
		64 << 20
	)
	var pixel_limit: int = GFVariantData.get_option_int(
		options,
		"max_source_pixels",
		64 << 20
	)
	var slow_limit: int = GFVariantData.get_option_int(
		options,
		"max_full_decode_bytes",
		128 << 20
	)
	if (
		max_edge < 1
		or max_edge > 4096
		or byte_limit < 1
		or pixel_limit < 1
	):
		return { "status": &"budget" }
	var file: FileAccess = null
	if from_file:
		file = FileAccess.open(path, FileAccess.READ)
		if file == null:
			return { "status": &"io" }
	var length: int = file.get_length() if from_file else bytes.size()
	if length > mini(
		byte_limit,
		256 << 20
	):
		return { "status": &"budget" }
	var header: PackedByteArray = file.get_buffer(24) if from_file else bytes.slice(0, 24)
	var info: Dictionary = GFImageHeader.probe(
		header,
		0,
		-1,
		{ "max_file_bytes": byte_limit, "max_source_pixels": pixel_limit, }
	)
	if info.status == &"budget":
		return { "status": &"budget" }
	if info.status != &"ok" or info.format != &"png":
		return { "status": &"invalid" }
	var source: Vector2i = info.size
	var width: int = source.x
	var height: int = source.y
	var major: int = maxi(width, height)
	var scale_factor: float = float(mini(major, max_edge)) / major
	var target: Vector2i = Vector2i(
		maxi(
			1,
			roundi(width * scale_factor)
		),
		maxi(
			1,
			roundi(height * scale_factor)
		)
	)
	var physical: String = ProjectSettings.globalize_path(path) if from_file else ""
	if (
		from_file
		and OS.get_name() == "Windows"
		and Engine.get_architecture_name() == "x86_64"
		and ClassDB.class_exists(&"GfPngPreviewBackend")
		and ClassDB.class_has_method(
			&"GfPngPreviewBackend",
			&"decode_rgba8_rows_v1",
			true
		)
		and FileAccess.file_exists(physical)
	):
		var native: Variant = ClassDB.class_call_static(
			&"GfPngPreviewBackend",
			&"decode_rgba8_rows_v1",
			physical.to_utf8_buffer(),
			max_edge,
			byte_limit,
			pixel_limit,
			width,
			height
		)
		if token != null and token.is_cancel_requested():
			return { "status": &"cancelled" }
		if native is PackedByteArray:
			var pixels: PackedByteArray = native
			if pixels.size() != target.x * target.y * 4:
				return { "status": &"invalid" }
			return {
				"status": &"ok",
				"source_size": source,
				"size": target,
				"rgba8": pixels,
				"backend": &"native",
			}
		if native == null:
			return { "status": &"cancelled" }
		if native == ERR_OUT_OF_MEMORY:
			return { "status": &"budget" }
		if native == ERR_FILE_CANT_READ:
			return { "status": &"io" }
		if native != ERR_UNAVAILABLE:
			return { "status": &"invalid" }
	if not GFVariantData.get_option_bool(
		options,
		"allow_full_decode",
		true
	):
		return { "status": &"unsupported" }
	if length + width * height * 16 + target.x * target.y * 4 > slow_limit:
		return { "status": &"budget" }
	var input: PackedByteArray = bytes
	if from_file:
		file.seek(0)
		input = file.get_buffer(length)
		file.close()
	if token != null and token.is_cancel_requested():
		return { "status": &"cancelled" }
	if input.size() != length or input.slice(0, 24) != header:
		return { "status": &"invalid" }
	var image: Image = Image.new()
	if image.load_png_from_buffer(input) != OK or image.get_size() != source:
		return { "status": &"invalid" }
	image.convert(Image.FORMAT_RGBA8)
	if target != source:
		image.resize(
			target.x,
			target.y,
			Image.INTERPOLATE_BILINEAR
		)
	if token != null and token.is_cancel_requested():
		return { "status": &"cancelled" }
	return {
		"status": &"ok",
		"source_size": source,
		"size": target,
		"rgba8": image.get_data(),
		"backend": &"portable",
	}
