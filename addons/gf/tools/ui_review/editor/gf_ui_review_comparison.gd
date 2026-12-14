@tool

## GFUIReviewComparison: 比较同尺寸未压缩图像的 RGBA8 通道，原图保持不变。
## [br]
## @api public
## [br]
## @category tool_api
## [br]
## @since unreleased
class_name GFUIReviewComparison
extends RefCounted


# --- 公共方法 ---

## 统计任一通道超过阈值的像素，每个像素只计一次。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param actual: 当前截图，最多 8388608 像素。
## [br]
## @param baseline: 基线图与容差。
## [br]
## @schema baseline: Dictionary，image 为 Image，tolerance 为 0 至 255 的整数，allowed_pixels 为非负整数，默认均为零。
## [br]
## @return 变化像素数未超出限额时 ok 为 true。
## [br]
## @schema return: Dictionary，含 ok、status，比较完成时还含 changed、total、peak。
static func compare_images(actual: Image, baseline: Dictionary) -> Dictionary:
	var candidate: Variant = baseline.get("image")
	if not candidate is Image:
		return { "ok": false, "status": "missing_image" }
	var expected: Image = candidate
	var tolerance: Variant = baseline.get("tolerance", 0)
	var allowed: Variant = baseline.get("allowed_pixels", 0)
	if (
		expected == null
		or expected.is_empty()
		or actual == null
		or actual.is_empty()
	):
		return { "ok": false, "status": "missing_image" }
	if (
		not tolerance is int
		or not allowed is int
		or tolerance < 0
		or tolerance > 255
		or allowed < 0
	):
		return { "ok": false, "status": "invalid_threshold" }
	if actual.get_size() != expected.get_size():
		return { "ok": false, "status": "different_dimensions" }
	var count: int = actual.get_width() * actual.get_height()
	if (
		count > 8388608
		or actual.is_compressed()
		or expected.is_compressed()
	):
		return { "ok": false, "status": "unsupported_image" }
	var buffers: Array[PackedByteArray] = []
	for original: Image in [actual, expected]:
		var copy: Image = original.duplicate() as Image
		copy.clear_mipmaps()
		copy.convert(Image.FORMAT_RGBA8)
		buffers.append(copy.get_data())
	var changed: int = 0
	var peak: int = 0
	var a: PackedByteArray = buffers[0]
	var b: PackedByteArray = buffers[1]
	if a != b:
		for offset: int in range(
			0,
			count * 4,
			4
		):
			var difference: int = 0
			for channel: int in 4:
				difference = maxi(
					difference,
					absi(a[offset + channel] - b[offset + channel])
				)
			peak = maxi(peak, difference)
			if difference > tolerance:
				changed += 1
	return {
		"ok": changed <= allowed,
		"status": "passed" if changed <= allowed else "pixel_mismatch",
		"changed": changed,
		"total": count,
		"peak": peak,
	}
