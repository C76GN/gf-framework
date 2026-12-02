# GFShakePreset

[API Reference](../index.md) / [Feedback](../extensions-feedback.md) / [类索引](index.md)

- 路径：`addons/gf/extensions/feedback/resources/gf_shake_preset.gd`
- 模块：`Feedback`
- 继承：`Resource`
- API：`public`
- 类别：资源定义 (`resource_definition`)
- 首次版本：`3.17.0`

通用反馈采样预设。 描述一段可采样的位移、旋转和缩放偏移，不绑定相机、角色、UI 或业务事件。

## 成员概览

| 类型 | 名称 | 签名 |
|---|---|---|
| 属性 | [`duration_seconds`](#member-gfshakepreset-properties-duration_seconds) | `var duration_seconds: float = 0.25` |
| 属性 | [`tracks`](#member-gfshakepreset-properties-tracks) | `var tracks: Array[GFShakeTrack] = [GFShakeTrack.new()]` |
| 方法 | [`get_duration_seconds`](#member-gfshakepreset-methods-get_duration_seconds) | `func get_duration_seconds() -> float:` |
| 方法 | [`sample`](#member-gfshakepreset-methods-sample) | `func sample( elapsed_seconds: float, strength: float = 1.0, phase_offset: float = 0.0 ) -> Dictionary:` |
| 方法 | [`sample_at_progress`](#member-gfshakepreset-methods-sample_at_progress) | `func sample_at_progress( progress: float, elapsed_seconds: float, strength: float = 1.0, phase_offset: float = 0.0 ) -> Dictionary:` |
| 方法 | [`add_track`](#member-gfshakepreset-methods-add_track) | `func add_track(track: GFShakeTrack) -> bool:` |
| 方法 | [`clear_tracks`](#member-gfshakepreset-methods-clear_tracks) | `func clear_tracks() -> void:` |
| 方法 | [`has_tracks`](#member-gfshakepreset-methods-has_tracks) | `func has_tracks() -> bool:` |
| 方法 | [`zero_sample`](#member-gfshakepreset-methods-zero_sample) | `static func zero_sample() -> Dictionary:` |
| 方法 | [`combine_samples`](#member-gfshakepreset-methods-combine_samples) | `static func combine_samples(samples: Array[Dictionary]) -> Dictionary:` |

## 属性

<a id="member-gfshakepreset-properties-duration_seconds"></a>

### `duration_seconds`

- API：`public`
- 首次版本：`3.17.0`

```gdscript
@export_range(0.0, 60.0, 0.001, "or_greater")
var duration_seconds: float = 0.25
```

持续时间，单位秒。

<a id="member-gfshakepreset-properties-tracks"></a>

### `tracks`

- API：`public`
- 首次版本：`3.17.0`

```gdscript
@export
var tracks: Array[GFShakeTrack] = [GFShakeTrack.new()]
```

按顺序合成反馈轨道。新预设带一条独立的基础轨，空数组产生零偏移。 disabled、null 或当前进度范围外的轨道不参与合成，轨道采样出的数值零仍是有效贡献。

结构：

- `tracks`: Array[GFShakeTrack]，按顺序采样并根据每个轨道 blend_mode 合成。

## 方法

<a id="member-gfshakepreset-methods-get_duration_seconds"></a>

### `get_duration_seconds`

- API：`public`
- 首次版本：`3.17.0`

```gdscript
func get_duration_seconds() -> float:
```

获取有效持续时间。

返回：持续时间，最小为 0。

<a id="member-gfshakepreset-methods-sample"></a>

### `sample`

- API：`public`
- 首次版本：`3.17.0`

```gdscript
func sample( elapsed_seconds: float, strength: float = 1.0, phase_offset: float = 0.0 ) -> Dictionary:
```

按时间采样反馈偏移。

参数：

| 名称 | 说明 |
|---|---|
| `elapsed_seconds` | 已经过的秒数。 |
| `strength` | 本次播放强度倍率。 |
| `phase_offset` | 相位偏移，用于同一预设多次播放时错开采样。 |

返回：采样结果字典。

结构：

- `return`: Dictionary，包含 position: Vector3、rotation_degrees: Vector3、scale: Vector3、intensity: float 与 progress: float。

<a id="member-gfshakepreset-methods-sample_at_progress"></a>

### `sample_at_progress`

- API：`public`
- 首次版本：`3.17.0`

```gdscript
func sample_at_progress( progress: float, elapsed_seconds: float, strength: float = 1.0, phase_offset: float = 0.0 ) -> Dictionary:
```

按归一化进度采样反馈偏移。

参数：

| 名称 | 说明 |
|---|---|
| `progress` | 归一化进度，范围 0 到 1。 |
| `elapsed_seconds` | 已经过的秒数。 |
| `strength` | 本次播放强度倍率。 |
| `phase_offset` | 相位偏移。 |

返回：采样结果字典。

结构：

- `return`: Dictionary，包含 position: Vector3、rotation_degrees: Vector3、scale: Vector3、intensity: float 与 progress: float。

<a id="member-gfshakepreset-methods-add_track"></a>

### `add_track`

- API：`public`
- 首次版本：`3.17.0`

```gdscript
func add_track(track: GFShakeTrack) -> bool:
```

添加反馈轨道。

参数：

| 名称 | 说明 |
|---|---|
| `track` | 反馈轨道。 |

返回：添加成功返回 true。

<a id="member-gfshakepreset-methods-clear_tracks"></a>

### `clear_tracks`

- API：`public`
- 首次版本：`3.17.0`

```gdscript
func clear_tracks() -> void:
```

清空反馈轨道。

<a id="member-gfshakepreset-methods-has_tracks"></a>

### `has_tracks`

- API：`public`
- 首次版本：`3.17.0`

```gdscript
func has_tracks() -> bool:
```

检查是否存在已启用的非空轨道。该查询不决定采样模式；非空 tracks 始终使用轨道模式。

返回：存在已启用的非空轨道返回 true。

<a id="member-gfshakepreset-methods-zero_sample"></a>

### `zero_sample`

- API：`public`
- 首次版本：`3.17.0`

```gdscript
static func zero_sample() -> Dictionary:
```

创建空采样结果。

返回：空采样结果字典。

结构：

- `return`: Dictionary，包含零值 position、rotation_degrees、scale、intensity 与 progress。

<a id="member-gfshakepreset-methods-combine_samples"></a>

### `combine_samples`

- API：`public`
- 首次版本：`3.17.0`

```gdscript
static func combine_samples(samples: Array[Dictionary]) -> Dictionary:
```

合并多个反馈采样。

参数：

| 名称 | 说明 |
|---|---|
| `samples` | 采样结果数组。 |

返回：合并后的采样结果。

结构：

- `samples`: Array[Dictionary]，每项包含 position、rotation_degrees、scale、intensity 与 progress。
- `return`: Dictionary，合并后的反馈采样，包含 position、rotation_degrees、scale、intensity 与 progress。
