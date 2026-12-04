## GFAudioAction: 将一次 SFX 播放包装为视觉队列动作。
##
## 音频服务受理请求时动作即成功；播放和异步加载可在步骤结束后继续。
## [br]
## @api public
## [br]
## @category runtime_handle
## [br]
## @since 3.17.0
class_name GFAudioAction
extends GFVisualAction


# --- 公共变量 ---

## 要播放的音频资源路径。
## [br]
## @api public
var path: String = ""

## 要播放的音频片段配置。优先级高于 path。
## [br]
## @api public
var clip: GFAudioClip = null

## 要播放的音频集合。与 clip_id 配合使用，优先级高于 clip。
## [br]
## @api public
var bank: GFAudioBank = null

## 音频集合中的片段标识。
## [br]
## @api public
var clip_id: StringName = &""


# --- Godot 生命周期方法 ---

func _init(p_path: String = "", p_clip: GFAudioClip = null) -> void:
	path = p_path
	clip = p_clip


# --- 公共方法 ---

## 执行动作并通过 GFAudioUtility 播放一次 SFX。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @return 音频服务成功受理播放请求时成功，拒绝时包含原因。
func execute() -> GFActionExecution:
	var architecture: GFArchitecture = _get_architecture_or_null()
	if architecture == null:
		push_warning("[GFAudioAction][audio_action.missing_architecture] Cannot play audio: GFArchitecture is required.")
		return GFActionExecution.failure("missing_audio_service")

	var audio: GFAudioUtility = _get_audio_utility_value(architecture.get_utility(GFAudioUtility))
	if audio == null:
		push_warning("[GFAudioAction][audio_action.missing_audio_utility] Cannot play audio: GFAudioUtility is required.")
		return GFActionExecution.failure("missing_audio_service")

	var handle: GFAudioEmitterHandle = null
	if bank != null and clip_id != &"":
		handle = audio.play_sfx_from_bank_handle(bank, clip_id)
	elif clip != null:
		handle = audio.play_sfx_clip_handle(clip)
	elif not path.is_empty():
		handle = audio.play_sfx_handle(path)

	if handle == null:
		return GFActionExecution.failure("playback_rejected")
	var reason: StringName = handle.get_start_error()
	if reason != &"":
		return GFActionExecution.failure(String(reason))
	return GFActionExecution.success()


# --- 私有/辅助方法 ---

## 将 Variant 收窄为 GFAudioUtility；类型不符时返回 null。
## [br]
## @api private
func _get_audio_utility_value(value: Variant) -> GFAudioUtility:
	if value is GFAudioUtility:
		var audio: GFAudioUtility = value
		return audio
	return null
