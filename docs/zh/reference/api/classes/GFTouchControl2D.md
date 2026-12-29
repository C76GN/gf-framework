# GFTouchControl2D

[API Reference](../index.md) / [Standard](../standard.md) / [类索引](index.md)

- 路径：`addons/gf/standard/input/touch/gf_touch_control_2d.gd`
- 模块：`Standard`
- 继承：`Node2D`
- API：`public`
- 类别：运行时句柄 (`runtime_handle`)
- 首次版本：`8.0.0`

触屏 Node2D 控件共享底座。 提供触点捕获、隐藏/离树/process mode 禁用释放、屏幕坐标到画布坐标转换和输入 handled 标记。 具体按钮、摇杆、滑条或项目自定义触屏控件仍负责自己的形状、输出和业务无关配置。 直接调用 set_process_input(false) 不会产生可拦截的 Node 禁用通知；调用方必须先 release()。

## 成员概览

| 类型 | 名称 | 签名 |
|---|---|---|
| 方法 | [`handle_pointer_input`](#member-gftouchcontrol2d-methods-handle_pointer_input) | `func handle_pointer_input(event: InputEvent, emulated_only: bool = false) -> void:` |
| 方法 | [`release`](#member-gftouchcontrol2d-methods-release) | `func release() -> void:` |
| 方法 | [`is_touch_active`](#member-gftouchcontrol2d-methods-is_touch_active) | `func is_touch_active() -> bool:` |
| 方法 | [`get_active_touch_index`](#member-gftouchcontrol2d-methods-get_active_touch_index) | `func get_active_touch_index() -> int:` |
| 方法 | [`get_active_touch_device`](#member-gftouchcontrol2d-methods-get_active_touch_device) | `func get_active_touch_device() -> int:` |
| 方法 | [`_accepts_mouse_input`](#member-gftouchcontrol2d-methods-_accepts_mouse_input) | `func _accepts_mouse_input() -> bool:` |
| 方法 | [`_handle_pointer_input`](#member-gftouchcontrol2d-methods-_handle_pointer_input) | `func _handle_pointer_input(_event: InputEvent) -> void:` |
| 方法 | [`_try_capture_mouse`](#member-gftouchcontrol2d-methods-_try_capture_mouse) | `func _try_capture_mouse(event: InputEventMouseButton) -> bool:` |
| 方法 | [`_try_capture_touch`](#member-gftouchcontrol2d-methods-_try_capture_touch) | `func _try_capture_touch(event: InputEventScreenTouch) -> bool:` |
| 方法 | [`_release_touch_capture`](#member-gftouchcontrol2d-methods-_release_touch_capture) | `func _release_touch_capture(event: InputEvent = null) -> bool:` |
| 方法 | [`_touch_matches`](#member-gftouchcontrol2d-methods-_touch_matches) | `func _touch_matches(event: InputEvent) -> bool:` |
| 方法 | [`_screen_to_global_position`](#member-gftouchcontrol2d-methods-_screen_to_global_position) | `func _screen_to_global_position(screen_position: Vector2) -> Vector2:` |
| 方法 | [`_mark_input_as_handled`](#member-gftouchcontrol2d-methods-_mark_input_as_handled) | `func _mark_input_as_handled() -> void:` |

## 方法

<a id="member-gftouchcontrol2d-methods-handle_pointer_input"></a>

### `handle_pointer_input`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func handle_pointer_input(event: InputEvent, emulated_only: bool = false) -> void:
```

将视口指针分派到触控控件，手动与自动入口都要求控件可见且 can_process()。 手动转发可关闭自动输入。暂停菜单应显式配置允许暂停期间运行的 process_mode。

参数：

| 名称 | 说明 |
|---|---|
| `event` | 视口坐标输入事件。 |
| `emulated_only` | 仅转发模拟指针时整段传 true。 |

<a id="member-gftouchcontrol2d-methods-release"></a>

### `release`

- API：`public`
- 首次版本：`8.0.0`

```gdscript
func release() -> void:
```

手动释放触屏控件。 子类在重写时调用 super.release() 清除触摸和鼠标捕获，并清理自己的输出。

<a id="member-gftouchcontrol2d-methods-is_touch_active"></a>

### `is_touch_active`

- API：`public`
- 首次版本：`8.0.0`

```gdscript
func is_touch_active() -> bool:
```

检查当前是否捕获了触点。

返回：有活动触点捕获时返回 true。

<a id="member-gftouchcontrol2d-methods-get_active_touch_index"></a>

### `get_active_touch_index`

- API：`public`
- 首次版本：`8.0.0`

```gdscript
func get_active_touch_index() -> int:
```

获取当前活动触点 index。

返回：当前活动触点 index；没有捕获时返回 -1。

<a id="member-gftouchcontrol2d-methods-get_active_touch_device"></a>

### `get_active_touch_device`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func get_active_touch_device() -> int:
```

获取捕获的输入设备。模拟触摸可使用负编号，是否捕获请查询 is_touch_active()。

返回：已捕获的设备编号，空闲时返回 -1。

<a id="member-gftouchcontrol2d-methods-_accepts_mouse_input"></a>

### `_accepts_mouse_input`

- API：`protected`
- 首次版本：`unreleased`

```gdscript
func _accepts_mouse_input() -> bool:
```

是否直接接纳新的鼠标输入。已捕获的移动与释放继续由原设备完成。默认仅接纳触摸。

<a id="member-gftouchcontrol2d-methods-_handle_pointer_input"></a>

### `_handle_pointer_input`

- API：`protected`
- 首次版本：`unreleased`

```gdscript
func _handle_pointer_input(_event: InputEvent) -> void:
```

处理接纳的触摸或鼠标事件。捕获后只接收匹配的后续事件。子类按视口坐标判断命中和消费。 键盘、动作和手柄事件请在独立的输入回调中处理。

参数：

| 名称 | 说明 |
|---|---|
| `_event` | 原始指针或已按本控件策略转换的触摸事件。 |

<a id="member-gftouchcontrol2d-methods-_try_capture_mouse"></a>

### `_try_capture_mouse`

- API：`protected`
- 首次版本：`unreleased`

```gdscript
func _try_capture_mouse(event: InputEventMouseButton) -> bool:
```

在 _handle_pointer_input 中命中鼠标按下后捕获该设备与按键，结束时调用 release()。

参数：

| 名称 | 说明 |
|---|---|
| `event` | 本次接纳的鼠标按下事件。 |

返回：新建捕获时返回 true。

<a id="member-gftouchcontrol2d-methods-_try_capture_touch"></a>

### `_try_capture_touch`

- API：`protected`
- 首次版本：`unreleased`

```gdscript
func _try_capture_touch(event: InputEventScreenTouch) -> bool:
```

只接受新的触摸按下。长按通知、取消和已持有捕获时的按下都不会重新捕获。

参数：

| 名称 | 说明 |
|---|---|
| `event` | 触摸按下事件，设备编号和触点编号共同标识本次捕获。 |

返回：新建捕获时返回 true。

<a id="member-gftouchcontrol2d-methods-_release_touch_capture"></a>

### `_release_touch_capture`

- API：`protected`
- 首次版本：`unreleased`

```gdscript
func _release_touch_capture(event: InputEvent = null) -> bool:
```

释放匹配的设备触点。仅主动结束交互或生命周期清理时省略事件。

参数：

| 名称 | 说明 |
|---|---|
| `event` | 当前触摸或拖动事件。 |

返回：实际解除捕获时返回 true。

<a id="member-gftouchcontrol2d-methods-_touch_matches"></a>

### `_touch_matches`

- API：`protected`
- 首次版本：`unreleased`

```gdscript
func _touch_matches(event: InputEvent) -> bool:
```

触摸事件和拖动事件必须来自捕获的设备和触点。

参数：

| 名称 | 说明 |
|---|---|
| `event` | 当前触摸或拖动事件。 |

返回：同一设备的同一触点持有捕获时返回 true。

<a id="member-gftouchcontrol2d-methods-_screen_to_global_position"></a>

### `_screen_to_global_position`

- API：`protected`
- 首次版本：`12.0.0`

```gdscript
func _screen_to_global_position(screen_position: Vector2) -> Vector2:
```

将屏幕位置经当前 Viewport 的 canvas 逆变换换算到画布坐标；无 Viewport 时原样返回。

参数：

| 名称 | 说明 |
|---|---|
| `screen_position` | 输入事件在 Viewport 中的屏幕坐标。 |

返回：当前画布坐标；尚未取得 Viewport 时返回原坐标。

<a id="member-gftouchcontrol2d-methods-_mark_input_as_handled"></a>

### `_mark_input_as_handled`

- API：`protected`
- 首次版本：`12.0.0`

```gdscript
func _mark_input_as_handled() -> void:
```

若存在当前 Viewport，将本次输入标记为已处理。
