# GFWindowLayout

[API Reference](../index.md) / [Standard](../standard.md) / [类索引](index.md)

- 路径：`addons/gf/standard/utilities/display/gf_window_layout.gd`
- 模块：`Standard`
- 继承：`RefCounted`
- API：`public`
- 类别：运行时服务 (`runtime_service`)
- 首次版本：`unreleased`

在内容像素、窗口逻辑单位与 UI 布局单位之间换算。

## 成员概览

| 类型 | 名称 | 签名 |
|---|---|---|
| 方法 | [`preview_expand`](#member-gfwindowlayout-methods-preview_expand) | `static func preview_expand( pixels: Vector2i, reference_size: Vector2i, density: float = 1.0 ) -> Dictionary:` |
| 方法 | [`from_mapping`](#member-gfwindowlayout-methods-from_mapping) | `static func from_mapping(content: Rect2, logical: Rect2) -> Dictionary:` |
| 方法 | [`measure`](#member-gfwindowlayout-methods-measure) | `static func measure(window: Window) -> Dictionary:` |
| 方法 | [`resolve_ui`](#member-gfwindowlayout-methods-resolve_ui) | `static func resolve_ui( logical: Rect2, requested: float, minimum: float, maximum: float ) -> Dictionary:` |
| 方法 | [`resolve_keyboard`](#member-gfwindowlayout-methods-resolve_keyboard) | `static func resolve_keyboard( mapping: Dictionary, safe_pixels: Rect2, keyboard_pixels: Rect2, focus: Rect2 ) -> Dictionary:` |
| 方法 | [`reveal_input`](#member-gfwindowlayout-methods-reveal_input) | `static func reveal_input( scroller: ScrollContainer, field: Control, safe_pixels: Rect2, keyboard_pixels: Rect2 ) -> bool:` |

## 方法

<a id="member-gfwindowlayout-methods-preview_expand"></a>

### `preview_expand`

- API：`public`
- 首次版本：`unreleased`

```gdscript
static func preview_expand( pixels: Vector2i, reference_size: Vector2i, density: float = 1.0 ) -> Dictionary:
```

离线预测 Canvas Items、Expand、分数缩放的窗口。其他模式请用 from_mapping。

参数：

| 名称 | 说明 |
|---|---|
| `pixels` | 正的客户区像素尺寸。 |
| `reference_size` | 项目选定的正参考尺寸。 |
| `density` | 要应用到 Window.content_scale_factor 的正数。 |

返回：与 from_mapping 一致的窗口映射。

结构：

- `return`: Dictionary，ok、content、logical、pixels_per_unit、to_pixels、to_logical。失败仅含 ok。

<a id="member-gfwindowlayout-methods-from_mapping"></a>

### `from_mapping`

- API：`public`
- 首次版本：`unreleased`

```gdscript
static func from_mapping(content: Rect2, logical: Rect2) -> Dictionary:
```

给出同一帧、同一窗口内明确对应的两个矩形，保留黑边偏移和每轴密度。

参数：

| 名称 | 说明 |
|---|---|
| `content` | 窗口内的内容像素矩形。 |
| `logical` | 逻辑可见矩形。 |

返回：成功时包含两个方向的坐标变换。退化或非有限输入失败。

结构：

- `return`: Dictionary，ok 为 bool，content、logical 为 Rect2，pixels_per_unit 为 Vector2，to_pixels、to_logical 为 Transform2D。

<a id="member-gfwindowlayout-methods-measure"></a>

### `measure`

- API：`public`
- 首次版本：`unreleased`

```gdscript
static func measure(window: Window) -> Dictionary:
```

读取目标窗口自己的内容映射，不修改设置。嵌入窗口的像素相对于自身。

参数：

| 名称 | 说明 |
|---|---|
| `window` | 已入树的窗口。 |

返回：仅支持轴对齐的正向映射。

结构：

- `return`: Dictionary，与 from_mapping 相同，成功另含 pixels、reference、density、mode、aspect、stretch。

<a id="member-gfwindowlayout-methods-resolve_ui"></a>

### `resolve_ui`

- API：`public`
- 首次版本：`unreleased`

```gdscript
static func resolve_ui( logical: Rect2, requested: float, minimum: float, maximum: float ) -> Dictionary:
```

将项目请求倍率限制在允许区间，计算均匀缩放时的可用 UI 区域。

参数：

| 名称 | 说明 |
|---|---|
| `logical` | 窗口或安全区的逻辑矩形。 |
| `requested` | 已保存的正倍率。 |
| `minimum` | 可应用的正下限。 |
| `maximum` | 可应用的正上限。 |

返回：不会覆盖偏好。非法区间或退化矩形返回失败。

结构：

- `return`: Dictionary，ok 为 bool，成功含 requested、effective 和 Rect2 类型的 layout。

<a id="member-gfwindowlayout-methods-resolve_keyboard"></a>

### `resolve_keyboard`

- API：`public`
- 首次版本：`unreleased`

```gdscript
static func resolve_keyboard( mapping: Dictionary, safe_pixels: Rect2, keyboard_pixels: Rect2, focus: Rect2 ) -> Dictionary:
```

将安全区与软键盘映射到窗口逻辑坐标，计算让焦点露出的最小纵向滚动量。

参数：

| 名称 | 说明 |
|---|---|
| `mapping` | from_mapping 或 measure 的成功结果。 |
| `safe_pixels` | 窗口局部像素安全区，已扣除系统缩放时可直接传内容区。 |
| `keyboard_pixels` | 窗口局部像素遮挡，无键盘传空矩形。 |
| `focus` | 滚动前焦点控件的窗口逻辑矩形，可在可见区域外。 |

返回：无法通过纵向滚动完整显示时 ok 为 false。

结构：

- `mapping`: Dictionary，含 ok、content 和 to_logical。
- `return`: Dictionary，成功含 ok、visible、occlusion、scroll_delta。正值表示增加垂直滚动偏移。

<a id="member-gfwindowlayout-methods-reveal_input"></a>

### `reveal_input`

- API：`public`
- 首次版本：`unreleased`

```gdscript
static func reveal_input( scroller: ScrollContainer, field: Control, safe_pixels: Rect2, keyboard_pixels: Rect2 ) -> bool:
```

布局完成后将输入框滚入可见区域。只处理同一视口内、未旋转的单层纵向滚动。再次调用前等待下一次布局。

参数：

| 名称 | 说明 |
|---|---|
| `scroller` | 控件所属的滚动容器。 |
| `field` | 需要完整显示的输入控件。 |
| `safe_pixels` | 窗口局部像素安全区。 |
| `keyboard_pixels` | 窗口局部像素键盘遮挡，收起时传空矩形。 |

返回：输入框已完整可见或已滚动到满足祖先裁剪和滚动步长的偏移时为 true。无可达位置时返回 false 并保持原偏移。
