# SFX 与音频片段

## 播放路径

`GFAudioUtility` 会优先借助 `GFAssetUtility` 异步加载音频资源；未注册时退回同步 `load()`。普通 SFX 的 `AudioStreamPlayer` 由音频工具自行缓存：停止后清空音频流、留在播放根节点下，下次播放直接复用。无需注册通用对象池，已加载片段仍可同步取得播放句柄。

```gdscript
var audio := Gf.get_utility(GFAudioUtility) as GFAudioUtility

audio.play_sfx("res://audio/sfx/hit.wav")

var clip := GFAudioClip.new()
clip.stream = preload("res://audio/sfx/confirm.wav")
clip.bus_name = "SFX"
clip.volume_db = -3.0
audio.play_sfx_clip(clip)
```

需要从片段中间开始或声明循环点时，设置 `GFAudioClip.playback_region`。该类型化契约同样用于 BGM、环境音和 2D/3D 空间 SFX，并在请求开始时冻结为私有快照；支持矩阵与失败语义见[类型化播放区间与循环点](playback-regions.md)。

## 元数据

`GFAudioClip.metadata` 是留给导入器、编辑器工具或项目层的通用字典。GF 不解释其中的键，也不会把它变成播放策略；需要时可以用 `set_metadata_value()`、`get_metadata_value()` 和 `duplicate_metadata()` 做安全写入和复制。

项目工具需要统一标题、艺人、专辑、曲目号、BPM、时长或 ID3v2 文本帧时，可使用 `GFAudioMetadataTools.read_clip_metadata()` 读取合并报告，或用 `apply_clip_metadata()` 写回规范化后的 `metadata`。默认写回会保留片段上已有字段，避免自动扫描覆盖人工整理的标签。

需要从已经采集或解码好的 PCM 样本估算音高时，使用 `GFAudioPitchAnalysisTools.analyze_mono_samples()` 或 `analyze_stereo_frames()`。它会返回频率、音名、cents 偏差、RMS、lag、置信度和 issue 列表：

```gdscript
var pitch := GFAudioPitchAnalysisTools.analyze_mono_samples(samples, 44100.0, {
	"min_frequency_hz": 80.0,
	"max_frequency_hz": 1000.0,
	"max_sample_count": 131072,
	"max_window_size": 8192,
	"max_lag_count": 4096,
	"max_correlation_operations": 1000000,
})
```

该工具不读取麦克风、不创建 `AudioEffectCapture`，也不决定校音器 UI、节拍检测或语音识别流程；项目层负责采集样本、窗口切分和展示策略。分析入口默认限制样本数、窗口和 lag 数，超限时返回 issue 而不是无界复制或执行 O(window * lag) 扫描。`max_correlation_operations` 是严格调用预算：它小于一个完整 lag 所需的 sample window 时，报告以 `insufficient_operation_budget`、0 次 operation 失败关闭，并公开 `minimum_required_correlation_operations`；框架不会为了产生结果静默抬高 `max_*`。

## 空间音频

`GFAudioClip.spatial_settings` 可引用 `GFAudioSpatialSettings`，但只会在 `play_sfx_clip_2d()` / `play_sfx_clip_3d()` 等空间 SFX 路径中应用。普通 SFX、BGM 和环境音仍只读取 stream/path、bus、音量、pitch 和 pitch 随机范围。

空间设置为空时，GF 仍会把空间播放器的 `area_mask` 设为 layer 1；项目需要关闭 Area 音频总线覆盖时，应显式提供 `GFAudioSpatialSettings` 并把对应掩码设为 0。

## 生命周期

`GFAudioEmitterHandle` 绑定的是一次播放 session，不直接拥有可复用播放器。`stop()` 即使在异步资源返回前调用，也会终结该 session；自然结束、加载失败、显式停止和 fade 完成都会以同一 session 身份收敛，旧 handle、完成回调或旧 tween 不能命中已经复用并播放新片段的 node。`stop_all_sfx()` 会停止普通 SFX 和 2D/3D 空间 SFX，并阻止尚未返回的异步 SFX 继续落地。`dispose()` 还会释放全部活动与空闲播放器。

读取普通 SFX 句柄的 `get_start_error()` 可以区分本次启动失败、正常停止和等待加载。启动失败返回原因，后两种情况返回空标识。`GFAudioAction` 在服务返回时读取这项结果。已受理的异步加载稍后失败时，句柄可查询到原因，动作先前发布的成功结论保持有效。

普通播放器在停止和再次播放前恢复框架基线：name、停止态、stream、autoplay、pause、max polyphony、bus、音量、pitch、mix target 和 playback type。复用不触发离树或重新挂载。项目通过 `GFAudioEmitterHandle.get_player()` 取得的是当前 session 的 live Godot player，适合只读诊断或当前播放内的高级配置；handle 终结后不得继续修改或控制该 Node。框架不会猜测并清除项目自行增加的 metadata、自定义 signal connection、脚本状态或未来 Godot 新属性，项目若写入这些状态必须在当前播放终结前自行对称撤销。写入音量、pitch、effect 和 tween 时间的公开入口会拒绝 `NaN` / `Inf`，避免非有限数进入 AudioServer 或 Tween 状态。
