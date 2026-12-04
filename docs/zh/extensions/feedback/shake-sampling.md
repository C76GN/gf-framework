# 反馈采样

表现层如果需要相机抖动、UI 冲击、节点轻微扰动或任意按时间采样的反馈偏移，可以使用 `GFShakePreset` 描述曲线和轴权重，再由 `GFShakeUtility` 管理命名 channel 上的播放状态。

```gdscript
var shake := Gf.get_utility(GFShakeUtility) as GFShakeUtility

var preset := GFShakePreset.new()
preset.duration_seconds = 0.18
preset.tracks[0].frequency = 18.0
preset.tracks[0].sample_seed = 7
preset.tracks[0].position_axis = Vector3(6.0, 4.0, 0.0)
preset.tracks[0].rotation_axis_degrees = Vector3(0.0, 0.0, 1.2)

shake.play_shake(&"camera", preset, 1.0, { "source": "impact" })
var sample := shake.sample_channel(&"camera")
```

每个新预设自带一条独立轨道。简单反馈编辑 `tracks[0]`，多段反馈按需添加 `GFShakeTrack`。每条轨道可独立设置时间区间、包络和混合方式。

```gdscript
var track := GFShakeTrack.new()
track.start_progress = 0.0
track.end_progress = 0.35
track.position_axis = Vector3(4.0, 0.0, 0.0)
track.rotation_axis_degrees = Vector3.ZERO
preset.add_track(track)
```

清空轨道、禁用所有轨道，或所有轨道都在当前进度之外时，合成结果为零。已经参与的轨道即使采样值恰好为零，仍按其 `blend_mode` 参与，这让显式 `OVERRIDE` 零值与“未参与”保持不同语义。

播放中的 preset 是共享 Resource。若运行时把持续时间改为 0、负数或非有限值，`GFShakeUtility` 会在下一次 `tick()` 终止该实例，不把非法时长解释为无限反馈。

## 迁移已有项目资源

从升级前的资源副本读取数据，再保存到新格式。已有轨道的预设保留原轨道和顺序。旧预设的轨道列表为空时，建立一条完整时段的 ADD 轨道，将 `amplitude`、`frequency`、`waveform`、`position_axis`、`rotation_axis_degrees`、`scale_axis`、`wave_curve` 和 `sample_seed` 原值写入，`decay_curve` 对应 `envelope_curve`。时长仍在预设上。已转换的资源保留现有轨道。只有升级前的资源清单参加转换，这样新项目明确保存的空轨道仍代表零反馈。

## 场景接收器

`GFShakeReceiver2D` / `GFShakeReceiver3D` 可把 channel 采样叠加到场景节点。配置 `target_path` 后，目标节点暂时删除不会让路径绑定永久失效；同一路径重新创建兼容节点时，receiver 会自动重绑、清除旧目标偏移记录，并按 `capture_on_ready` 为新目标捕获基准。采样回调中换绑目标、换回原目标或让 receiver 离树，会使该次 `apply_current_sample()` 返回 `false`，不提交旧采样的变换和偏移记录；换绑后的后续调用使用新绑定。

正常采样使用差量偏移，可保留两帧之间的外部 transform 变化；但已捕获基准的 `reset_to_base()` 会恢复完整快照。多个 transform producer 应通过父子节点或项目合成器分层，不要让多个 receiver 同时拥有同一节点的完整基准恢复权。

receiver 离树时先按 `restore_on_exit` 处理旧目标，再释放路径绑定缓存。再次挂载后的处理帧会重新解析当前 `target_path`，因此树外改路径不需要额外调用 `request_ready()`。

## 查询与报告

`sample_channel()` / `sample_channels()` 返回运行时采样结果，适合直接叠加到相机、节点或项目自定义表现对象。`get_shake_info()` 与 `get_debug_snapshot()` 返回 JSON-safe 报告，metadata 中的 Object / Resource 会被转换为脱敏 marker，可直接交给诊断、日志、CLI 或 `JSON.stringify()`。
