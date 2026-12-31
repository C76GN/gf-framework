# 设备席位、方向历史与触屏输入

这一组文档说明本地玩家席位、设备解析、活跃设备、方向仲裁、加入输入、手柄震动和触屏控件。

## 阅读入口

- [设备席位与玩家级输入](player-devices.md)：`GFInputDeviceUtility`、`GFInputDeviceAssignment`、设备分配和玩家级动作状态。
- [活跃设备与方向历史](active-device-direction.md)：活跃设备信号、设备名、提示展示边界和 `GFInputDirectionHistory`。
- [加入输入与震动](join-vibration.md)：本地多人加入事件、席位约束、手柄轴阈值和玩家级震动。

## 使用边界

本地多人项目应优先使用 `*_for_player()` 接口。图标包、平台品牌、按钮命名、角色选择、队伍、出生点和 UI 流程仍由项目层决定。

## 触屏控件

`GFTouchButton` 开启 `accept_mouse_input` 后，仍接受物理鼠标。触摸和鼠标互相模拟时，按钮只处理原始事件，避免模拟副本先取得捕获。关闭鼠标处理的按钮和只处理触摸的摇杆仍可通过鼠标模拟触摸进行测试。

按钮和摇杆默认接收完整输入流。模拟副本到达时不抢占捕获，接收原始按下后才按真实设备和控件命中结果处理。仅触摸控件可将带有模拟触摸副本的原始鼠标左键用于单指交互。命中并消费的按下即使在回调中同步 `release()` 或 `hide()`，也不会穿透到下层 GF 画布。关闭累积输入时，虚拟手柄或回调可以同步分派其他事件。每层分派结束后，触控底座会将本层的消费结果恢复到原视口。动作、键盘和手柄事件不会中断待配对的模拟按下。下一条指针事件仍须匹配窗口和原始按下。未命中的独立操作仍能继续传播。

`GFPointerGestureUtility` 和 `GFPointerActivityUtility` 默认使用完整流。单输入策略通过模拟副本接纳操作时，手势与活动信号仍使用原始事件和指针身份。按下回调更改追踪开关只影响新按下。只转发模拟指针的项目须整段调用 `handle_input_event(event, true)`。触屏控件手动入口为 `handle_pointer_input(event, true)`，请确保同一操作只有一个分派入口。仅模拟流按现有字段立即处理，不能恢复原始设备和修饰键。

开启虚拟手柄输出时，按钮先发布按下信号。若回调立即释放，未发出的手柄按下不会补发。摇杆输出 X 轴期间如果同步发生释放或方向更新，后续 Y 轴和方向信号由最新状态决定。关闭累积输入也遵循这一规则。

### 转发与暂停

常驻路由器可以先关闭控件的自动输入 `set_process_input(false)`，再通过 `handle_pointer_input(event)` 转发完整事件流。只转发模拟事件时传入第二个参数 `true`。两种入口都要求控件在场景树中可见且 `can_process()` 返回真。节点停止处理时立即释放捕获和输出，路由器继续转发也不会使控件重新按下。

按钮和摇杆重新挂载后可以接收新的操作。项目子类覆写 `_enter_tree()` 或 `_exit_tree()` 时，节点通知仍会完成捕获状态的切换。主动调用父类的退出方法可以在 `tree_exiting` 信号前释放动作，后续退出通知不会再次释放。

普通游戏控件使用 `PROCESS_MODE_PAUSABLE` 或从父节点继承处理模式。暂停菜单可配置 `PROCESS_MODE_WHEN_PAUSED`，需要持续响应的控件可配置 `PROCESS_MODE_ALWAYS`。恢复游戏时，只在暂停期间运行的控件会释放当前按压。

### 自定义控件

完整输入流中，控件将鼠标操作映射为模拟触摸时保留原窗口和视口坐标。拖动还会分别传递视口与屏幕的位移和速度，以及原事件的压感、倾斜和笔倒置状态。模拟触点仍使用引擎的模拟设备标识。

继承 `GFTouchControl2D` 后，由底座统一处理 `_input()`。在 `_handle_pointer_input(event)` 中根据视口坐标判断命中与消费。此钩子只接收触摸、拖动和已接纳的鼠标输入。原先依赖该钩子接收键盘、动作或手柄的复合控件，应将这些输入迁移到独立监听节点，或在需要处理未消费事件时使用 `_unhandled_input()`。

- 触摸按下命中后调用 `_try_capture_touch(event)`。移动、释放和取消按设备与触点共同匹配，子类也可用 `_touch_matches(event)` 核对。用 `get_active_touch_device()` 和 `get_active_touch_index()` 一起查询来源，先用 `is_touch_active()` 确认捕获有效。
- 需要直接接纳鼠标输入时，重写 `_accepts_mouse_input()`。按下命中后调用 `_try_capture_mouse(event)` 登记设备与按键。即使按住期间关闭鼠标输入，原设备的移动和对应按键的释放仍会送达。没有登记捕获的控件按当前开关接收输入。
- 结束操作时调用 `release()`。子类在重写时调用 `super.release()` 清除捕获，并清理自己的输出。只需结束特定触点时可用 `_release_touch_capture(event)`。

从旧版迁移时，将按编号调用的 `_try_capture_touch_index(index)` 改为传入按下事件，匹配和释放也传入完整触摸或拖动事件。不同设备可以复用相同触点编号。坐标转换继续使用 `_screen_to_global_position()`，消费事件后调用 `_mark_input_as_handled()`。

`GFInputBinding` 的触屏事件默认表示“任意触摸”，适合简单确认或由 `GFTouchButton` / `GFTouchJoystick` 承担区域判断的场景。需要区分多指触点时可启用 `match_touch_index`，让 `InputEventScreenTouch.index` 参与匹配。

`GFTouchJoystick` 是一个可直接放进场景树的 `Node2D`。它会发出 `direction_changed(direction)`，输出会应用死区并保留 0..1 的模拟强度，也可以把方向映射到项目自己的 InputMap 动作名。相对模式适合移动端虚拟摇杆；FOLLOW 模式会在拖动超过半径后让摇杆中心跟随触点，适合需要连续大幅拖动的虚拟摇杆。`emit_joypad_motion` 可把触屏输入桥接为虚拟手柄轴事件。`GFTouchButton` 提供通用触屏按钮，并同样支持 InputMap 动作或虚拟手柄按钮事件。

触屏控件默认只处理触摸事件，不会替项目创建 InputMap 动作，也不会发送虚拟手柄事件。`GFTouchButton.accept_mouse_input` 默认关闭；需要在桌面端用鼠标模拟触屏时，项目应按调试构建、平台或自己的输入设置显式开启。

`GFTouchButton` 与 `GFTouchJoystick` 共享 `GFTouchControl2D` 的触点捕获和生命周期释放逻辑：应用失焦或暂停、控件隐藏、离开场景树、`process_mode = PROCESS_MODE_DISABLED` 或手动 `release()` 时都会清空捕获并释放已桥接的 action。`-1` 是 inactive sentinel，不能成为有效触点。项目自定义触屏控件也可以继承 `GFTouchControl2D`，复用 `is_touch_active()`、`get_active_touch_index()`、屏幕坐标转换和 handled 标记，再自行定义形状与输出。

一次 press/gesture 会冻结开始时的 action、虚拟 joypad device/button/axis 以及摇杆定位模式；活动期间修改 export 只影响下一次手势，当前 release 始终归还原来的输出 lane。切换 `GFTouchButton.accept_mouse_input` 不会打断已接纳的按压，原设备的匹配释放仍然有效。需要立即停止时调用 `release()`。Godot 原生 `set_process_input(false)` 不等同于禁用 Node 的 process mode，调用它之前必须先显式 `release()`，否则节点收不到后续 release event。

需要在自定义触屏控件、虚拟光标或拖放控制器中单独记录 pointer/touch owner 时，可使用 `GFPointerCapture`。它只保存单个活动 pointer id，并提供 `try_capture()`、`matches()`、`release()` 和调试快照，不读取输入事件；`try_capture(NO_POINTER_ID)` 会失败，inactive 状态也不会匹配 sentinel。

需要从非触屏节点写入 InputMap action 或虚拟手柄事件时，可使用 `GFVirtualInputBridge`。它只负责 owner 级 action refcount 和 joypad event 发送，不创建 action、不分配玩家，也不替代 `GFInputMappingUtility` 的玩家级输入流。

## 中断正在进行的拖动

按下时调用 `GFPointerCapture.try_capture(pointer_id)`，移动时检查 `matches(pointer_id)`。正常抬起时传对应指针 ID。窗口失焦、暂停、隐藏和退树都调用同一个方法结束拖动。先释放捕获，再回滚或提交，从而允许业务回调同步开启下一次拖动。

```gdscript
func abort_drag() -> void:
	if capture.release():
		restore_drag_preview()
```

重复通知时第二次释放返回 false。撤销策略、鼠标模式和指针坐标恢复由持有捕获的控件负责。
