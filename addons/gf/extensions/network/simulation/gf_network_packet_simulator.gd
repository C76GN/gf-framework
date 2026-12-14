## GFNetworkPacketSimulator: 根据虚拟发送时刻生成可重放的单向弱网投递计划。
##
## 不接触实际套接字或消息内容。测试宿主按原始下标投递，自行推进虚拟时钟。
## [br]
## @api public
## [br]
## @category runtime_service
## [br]
## @since unreleased
class_name GFNetworkPacketSimulator
extends RefCounted


# --- 公共方法 ---

## 按发送顺序独立抽取丢包、重复和每个副本的随机延迟。抖动可导致乱序，同一到达时刻保持发送顺序。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param sent_msec: 非负非递减发送时刻，最多 32768 项。
## [br]
## @param seed_value: 确定性种子，不修改全局随机数。
## [br]
## @param delay_msec: 固定延迟，0 至 600000 毫秒。
## [br]
## @param jitter_msec: 在固定延迟上加减的最大抖动，0 至 600000 毫秒。实际延迟最小为零。
## [br]
## @param loss_per_mille: 每千份消息的丢包概率，0 至 1000。
## [br]
## @param duplicate_per_mille: 未丢弃消息额外投递一次的千分概率，0 至 1000。
## [br]
## @return 参数无效则拒绝整个计划。
## [br]
## @schema return: Dictionary，成功含 ok、dropped（原始下标）、deliveries（按到达时间排列的 index、copy、at_msec）。
static func schedule(
	sent_msec: PackedInt64Array,
	seed_value: int,
	delay_msec: int,
	jitter_msec: int = 0,
	loss_per_mille: int = 0,
	duplicate_per_mille: int = 0
) -> Dictionary:
	if (
		sent_msec.size() > 32768
		or delay_msec < 0
		or delay_msec > 600000
		or jitter_msec < 0
		or jitter_msec > 600000
		or loss_per_mille < 0
		or loss_per_mille > 1000
		or duplicate_per_mille < 0
		or duplicate_per_mille > 1000
	):
		return { "ok": false }
	var rng: GFDeterministicRandom = GFDeterministicRandom.from_seed(seed_value)
	var deliveries: Array[Dictionary] = []
	var dropped: PackedInt32Array = PackedInt32Array()
	var previous: int = 0
	for index: int in sent_msec.size():
		var sent: int = sent_msec[index]
		if sent < previous or sent > 9223372036854775807 - delay_msec - jitter_msec:
			return { "ok": false }
		previous = sent
		if rng.next_int_range(0, 999) < loss_per_mille:
			var _added: bool = dropped.append(index)
			continue
		var copies: int = 2 if rng.next_int_range(0, 999) < duplicate_per_mille else 1
		for copy: int in copies:
			var jitter: int = rng.next_int_range(-jitter_msec, jitter_msec)
			var at_msec: int = sent + maxi(
				0,
				delay_msec + jitter
			)
			deliveries.append(
				{
					"index": index,
					"copy": copy,
					"at_msec": at_msec,
				}
			)
	deliveries.sort_custom(_arrives_before)
	return {
		"ok": true,
		"dropped": dropped,
		"deliveries": deliveries,
	}


# --- 私有/辅助方法 ---

## 完整排序键使同一时刻结果不依赖排序稳定性。
## [br]
## @api private
static func _arrives_before(left: Dictionary, right: Dictionary) -> bool:
	if left.at_msec != right.at_msec:
		return left.at_msec < right.at_msec
	if left.index != right.index:
		return left.index < right.index
	return left.copy < right.copy
