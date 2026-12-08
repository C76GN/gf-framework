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
	var file: FileAccess = FileAccess.open(path, FileAccess.READ)
	if file == null:
		return { "status": &"io" }
	var length: int = file.get_length()
	if length > mini(
		byte_limit,
		256 << 20
	):
		return { "status": &"budget" }
	var header: PackedByteArray = file.get_buffer(24)
	if header.size() != 24 or header.hex_encode().left(32) != "89504e470d0a1a0a0000000d49484452":
		return { "status": &"invalid" }
	file.big_endian = true
	file.seek(16)
	var width: int = file.get_32()
	var height: int = file.get_32()
	if (
		width <= 0
		or height <= 0
		or width > 65536
		or height > 65536
		or width * height > mini(
			pixel_limit,
			256 << 20
		)
	):
		return { "status": &"budget" }
	var source: Vector2i = Vector2i(width, height)
	var physical: String = ProjectSettings.globalize_path(path)
	if (
		OS.get_name() == "Windows"
		and Engine.has_singleton(&"GfPngPreviewBackend")
		and FileAccess.file_exists(physical)
	):
		var backend: Object = Engine.get_singleton(&"GfPngPreviewBackend")
		if backend.call(&"protocol_version") == 1:
			var result: Array = backend.call(
				&"decode",
				physical,
				max_edge,
				mini(
					byte_limit,
					256 << 20
				),
				mini(
					pixel_limit,
					256 << 20
				)
			)
			if token != null and token.is_cancel_requested():
				return { "status": &"cancelled" }
			if result[0] == "ok":
				if result[1] != source:
					return { "status": &"invalid" }
				return {
					"status": &"ok",
					"source_size": source,
					"size": result[2],
					"rgba8": result[3],
					"backend": &"native",
				}
			if result[0] != "unsupported":
				return { "status": GFVariantData.to_string_name(result[0]) }
	if not GFVariantData.get_option_bool(
		options,
		"allow_full_decode",
		true
	):
		return { "status": &"unsupported" }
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
	if length + width * height * 16 + target.x * target.y * 4 > slow_limit:
		return { "status": &"budget" }
	file.seek(0)
	var input: PackedByteArray = file.get_buffer(length)
	file.close()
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
