@tool
# 保留真实编解码和隔离复制，只统计每个解码结果的快照次数。
extends GFStorageCodec

var last_decoded: CountedReadResult


class CountedReadResult extends GFStorageReadResult:
	var snapshot_count: int = 0

	func duplicate_result() -> GFStorageReadResult:
		snapshot_count += 1
		return super.duplicate_result()


func decode(bytes: PackedByteArray, options: Dictionary = {}) -> GFStorageReadResult:
	var decoded: GFStorageReadResult = super.decode(bytes, options)
	var counted: CountedReadResult = CountedReadResult.new()
	counted.apply_dict(decoded.to_dict())
	last_decoded = counted
	return counted
