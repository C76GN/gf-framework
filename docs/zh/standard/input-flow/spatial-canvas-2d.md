# 2D Spatial Canvas

`GFSpatialCanvas2D` 是面向游戏内建造界面、战术地图、关卡沙盘和其他 2D 空间交互的运行时 `Control`。它把世界坐标与画布坐标转换、平移缩放、网格吸附、候选查询、稳定选择和受控放置会话放在一个有硬预算的通用边界内；项目仍拥有节点、模型、占位规则、权限和最终业务命令。

该能力位于 standard 层，完整插件已包含其源码。它依赖 kernel、standard base、input 和 spatial 能力，但不会因源码存在而自动进入项目架构。

## 创建画布与挂载内容

画布内部提供一个 `Node2D` 内容根。项目把自己的可视节点挂到该根节点，GF 只随视图更新它的位置和缩放，不接管、释放或重挂项目内容。

```gdscript
var canvas := GFSpatialCanvas2D.new()
add_child(canvas)
canvas.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

var world_layer := canvas.get_content_root()
world_layer.add_child(project_world_visuals)

if not canvas.set_view(Vector2(512.0, 384.0), 1.0):
	push_error("Invalid spatial canvas view")
```

`world_to_canvas()` 和 `canvas_to_world()` 使用本 `Control` 的局部画布坐标；`world_to_screen()` 和 `screen_to_world()` 额外包含父级与 `CanvasLayer` 变换，适合 Viewport 屏幕坐标。`zoom_at()` 在不触发世界边界约束时保持焦点下的世界位置不变；设置世界边界后，边缘缩放优先保持可见范围合法，视口大于世界时则稳定居中。

所有视图、边界和网格配置都拒绝 `NaN`、无穷值、零尺寸等非法输入，并保持原配置不变。调用方必须检查布尔返回值，不应把失败当作隐式纠正。

## 网格与输入

`configure_grid()` 配置网格原点、单元尺寸和可选旋转步长。位置转换对负坐标使用 `floor` 语义，避免原点两侧格子身份不一致。

```gdscript
var configured := canvas.configure_grid(
	Vector2.ZERO,
	Vector2(32.0, 32.0),
	{ "rotation_step_radians": PI / 4.0 }
)
if configured:
	var cell := canvas.world_to_cell(pointer_world)
	var center := canvas.cell_to_world(cell, true)
	var snapped_position := canvas.snap_world_position(pointer_world)
	var snapped_rotation := canvas.snap_rotation(candidate_rotation)
```

`GFSpatialCanvasInputPolicy` 以纯数据声明平移、选择、滚轮、原始触摸、系统手势和放置取消输入。默认策略保持中键平移、左键选择、垂直滚轮缩放、单指平移，以及双指平移和捏合缩放；取消只使用 InputMap 的 `ui_cancel`，没有 raw Escape 特判。项目可以替换直接按钮或改用已经存在的 InputMap action：

```gdscript
var policy := GFSpatialCanvasInputPolicy.new()
policy.pan_mouse_button = MOUSE_BUTTON_NONE
policy.pan_action = &"tactical_canvas_pan"
policy.wheel_routing = GFSpatialCanvasInputPolicy.WheelRouting.MODIFIER_GATED
policy.wheel_modifier_mask = GFSpatialCanvasInputPolicy.ModifierMask.CTRL
policy.consume_wheel_events = true
policy.touch_primary_behavior = GFSpatialCanvasInputPolicy.TouchPrimaryBehavior.NONE
policy.touch_multi_pan_enabled = false
policy.touch_multi_zoom_enabled = true

policy.selection_modifier_bindings.clear()
var add_binding := GFSpatialCanvasSelectionModeBinding.new()
add_binding.modifier_mask = GFSpatialCanvasInputPolicy.ModifierMask.SHIFT
add_binding.selection_mode = GFSpatialCanvas2D.SelectionMode.ADD
policy.selection_modifier_bindings.append(add_binding)

if not canvas.set_input_policy(policy):
	push_error("Invalid spatial canvas input policy")
```

`set_input_policy()` 先把候选公开字段及嵌套 `GFSpatialCanvasSelectionModeBinding` 逐字段复制到纯 GF 基类实例，再完整校验和原子替换；它不会调用候选子类可覆写的校验或复制方法。失败时保留上一份策略，`get_input_policy()` 也只返回纯基类隔离副本。直接 pan 按钮精确匹配 `pan_modifier_mask`；pan action 的完整 chord 由 InputMap 精确匹配，此时 `pan_modifier_mask` 必须为零。选择绑定同样按完整修饰键掩码精确匹配，按下时冻结选择模式，捕获后由同一物理按钮释放，期间 modifier 变化不会改写本次操作。direct 与 action、两个 action 之间的物理 chord 重叠会使策略失败；如果 InputMap 在应用策略后被改成冲突映射，运行时也会忽略该冲突事件且不修改状态。选择修饰键绑定最多 15 个，单个 action 校验和运行期匹配最多扫描 64 个事件，超限直接失败关闭。

`placement_cancel_action` 必须是非指针动作：任何鼠标、触摸或位置手势事件都会让策略失败，避免取消优先级抢占 pan、selection 或 wheel。画布在每次匹配取消前都会重新执行同一 64-event 有界检查；如果项目在策略应用后修改 InputMap 使其包含指针事件或超过预算，本次取消匹配失败关闭，原指针事件仍可由正常画布行为解释。

`handle_input_event()` 接收画布局部坐标，`handle_screen_input_event()` 转换视口坐标。默认 GUI 和屏幕转发都检查视口到画布的变换。变换无法可靠求逆时不接纳新按下。非位置取消动作无需坐标，仍遵循焦点、输入开关、节点处理状态和动作映射。已捕获的真实移动仍会撤销长按重放资格，但不产生局部位移和新预览。恢复投影后，真实终点按正常规则处理。普通松手只移除对应触点，无法定位时不提交历史。其余触点以最后有效位置继续跟踪，是否允许单指平移取决于输入策略。显式取消仍按整组取消处理。只有确认的长按起点重放且之后没有真实移动时，才沿用最后有效预览。整次交互应使用同一入口和模拟策略。手动转发由调用方处理返回值，`IGNORED` 表示未处理，`HANDLED` 允许继续传播，`CONSUMED` 应在 GUI 边界停止传播。

默认 GUI 和手动转发都按**完整事件流**处理。Godot 4.8 可能先送达模拟触摸，再送达带 Shift 的原始左键。GF 对副本返回 `IGNORED`，等原始按下到达后才匹配按键、修饰键和接收者。仅绑定中键或 Shift 加左键的子画布不会拦截普通左键。接纳原始按下后，画布按 `consume_handled_events` 决定是否继续传播。此规则限于 GF 组件，项目全局模拟设置和其他 Godot 控件保持原有行为。

完整流按引擎顺序转发两个事件。对只启用一种输入的画布，紧邻的模拟按下允许按替代方式解释同窗口的对应原始按下。视口入口还检查两次按下的原始屏幕位置是否相同。此后只由原始设备与触点或按键决定移动、取消和终点。仅鼠标画布可据此把触摸当作左键操作，仍保留长按和设备隔离。仅触摸画布可按单指策略处理原始左键。GUI 的默认处理和子类在 `_gui_input()` 中调用 `handle_input_event(event)` 共用同一份坐标来源。在节点可处理视口输入时，画布用 GUI 变换前的原始视口样本识别长按重发。子控件缩放造成的局部坐标舍入、预览回调中的布局变化都不会被当成新终点。新的真实释放位置仍按当前视图更新预览。

**同步接管的边界**从画布首次观察事件并记录捕获代次开始。普通系统输入按原样交给 GUI。要在回调里向同一视口同步注入下一次操作，请对每次嵌套投递调用 `GFVirtualInputBridge.push_viewport_input(viewport, event, true)`。这里的 `true` 表示坐标已经位于目标视口。每次调用返回后都恢复外层投递，子控件消费内层松手也不会改变外层归属。非指针动作也不影响外层轨迹。GF 不向输入资源添加标记，其他监听器可直接保存按键绑定。

直接嵌套调用原生 `Viewport.push_input()` 时，同设备同按键的多次松手可能无法区分。遇到多个候选或没有观察记录时，画布忽略该 GUI 副本，保留当前操作等候可确认的终点或显式取消。若上游在画布首次观察前就接管旧松手，请延迟新按下，或在同步投递返回后调用 `viewport.set_input_as_handled()` 消费外层旧松手。物理拾取也会影响事件传播，切勿依赖节点顺序。

手动转发时保持同一条输入流，按 `handle_screen_input_event(event)` 或局部坐标入口 `handle_input_event(event)` 的结果决定传播。收到 `CONSUMED` 后不要再向下分发同一事件。仅转发模拟指针时，整段调用 `handle_screen_input_event(event, true)` 或 `handle_input_event(event, true)`。该模式立即按收到的事件处理，无法还原缺失的按键修饰、真实触点或长按信息。

不要在两种转发方式之间拼接手势。Godot 没有提供配对 ID，过滤掉原始按下再混入另一条同位置按下无法可靠区分。上游中断时请调用 `cancel_input_capture()`，再接纳新操作。完整流缺失原始释放时，副本不会代为提交。

`set_input_policy()` 设置下一次交互的策略，`get_input_policy()` 返回这份配置的副本。已捕获的交互继续沿用原策略，包括消费设置和选择阈值。需要即时结束时调用 `cancel_input_capture()`，此操作保留放置预览。要放弃预览则调用 `cancel_placement()`。画布在首次 `placement_preview_changed` 信号前记录当前捕获与放置会话。项目可以在预览回调中取消捕获、切换工具或开始新会话，旧事件不能恢复已取消的捕获，也不能替新会话提交历史。已捕获触点的长按重发按原策略返回 `CONSUMED` 或 `HANDLED`，无对应捕获时返回 `IGNORED`。

`set_input_enabled(false)` 释放捕获并停止接纳和消费输入。独立监听节点仍在本轮分派期间记录原始指针样本，允许项目在其他节点的 `_input()` 中启用画布，并在接下来的 GUI 阶段取得同一次按下的视口坐标。普通 GUI、手动转发和滚轮目标计算都要求画布在场景树中可见、启用输入且 `can_process()` 为真。节点暂停时会释放现有捕获。需要在暂停期间操作的菜单可明确设置 `PROCESS_MODE_WHEN_PAUSED` 或 `PROCESS_MODE_ALWAYS`。

画布在业务子类的构造器运行前连接 GUI 送达信号。项目可在构造器中初始化自己的绘制选项，反复挂载同一控件也只登记一次。视口采样时会记录捕获代次。画布在实际处理 GUI 事件前再次核对该代次。若 `gui_input` 信号回调取消当前交互并同步开始新捕获，即使设备和触点编号相同，旧移动和松手也不会更新或提交新预览。首按回调隐藏画布、禁用父节点或显式取消捕获时，即使在回调内立即恢复，已失效的按下也不会重新建立捕获。

滚轮缩放动画可调用 `resolve_wheel_zoom_target()`。查询和即时缩放都先核对当前事件的送达代次。只查询目标不会取走事件。若信号回调中途取消捕获，子画布会忽略已失效的滚轮，允许继续传播到父层。

画布在接纳按下时就确定捕获来源和代次。仅 GUI 发起的捕获允许补收。如果其他设备的同编号触点或模拟鼠标改变了 GUI 焦点，该节点会补收属于原设备、未送达本画布且未被其他控件消费的移动和释放。画布收到 `gui_input` 信号就算送达。子类重写 `_gui_input()` 后可以忽略事件、手动转发一次或交给父类。监听节点不会再次分派，事件仍按消费策略冒泡。业务子类可以独立实现 `_input()` 和 `_unhandled_input()`。回调中同步开始的手动捕获仍由调用方继续转发。即使复用同一设备、触点编号或已处理的按下对象，旧 GUI 操作也不会取得新一轮的补收权。

焦点移交只结束已开始的交互。子画布按下时可以先获得焦点，再把事件传给空闲的父画布。即使父画布上一轮拥有焦点，下一次按下仍可正常开始放置。已经持有捕获的画布失焦后，迟到的松手不会提交放置。画布自身使用 `MOUSE_FILTER_PASS`。`_gui_input()` 只对 `CONSUMED` 调用 `accept_event()`；`consume_handled_events` 控制一般输入，`consume_wheel_events` 单独控制滚轮。`PARENT_ONLY` 的滚轮、`MODIFIER_GATED` 下未精确匹配 modifier 的滚轮都返回 `IGNORED`，因此能自然冒泡给父 `ScrollContainer`；被画布消费的滚轮不会被强制穿透。垂直与水平轴可独立选择，平滑滚轮的有限正 `event.factor` 作为有硬上限的指数参与缩放，非法或过大 factor 被忽略。

一次被接受的鼠标平移/选择 press 或可能形成已启用行为的第一个原始触摸 press 会建立唯一的物理输入捕获所有权。原始触摸持有期间的鼠标输入（包括滚轮）和鼠标持有期间的触摸输入均返回 `IGNORED`。两者都会排除系统 `PanGesture` / `MagnifyGesture`。冲突事件不更新视图、选择几何或手势追踪，只有匹配的鼠标 release、最后一个已接管触点的 release 或显式 cancel 才释放所有权。Godot 标记为 `canceled` 的当前鼠标按钮或已跟踪 touch 只释放整份瞬态捕获，绝不把取消位置解释成正常 release，也不会提交 selection 或 placement；不属于当前 owner 的取消事件仍保持 `IGNORED`。系统手势在没有物理捕获时仍可正常工作；placement 会话本身不构成物理输入捕获。

原始触摸可整体关闭，单指主行为可独立设为 `NONE`、pan 或 select，多指 pan 与 pinch zoom 也各自显式开关；系统 `PanGesture` 与 `MagnifyGesture` 继续使用各自开关。单指为 `NONE` 且两个多指行为都关闭时，raw touch 全程 `IGNORED`，不会暗中建立捕获；只要任一多指行为启用，首触点必须先被捕获以确定性等待第二触点，但单指移动仍不修改视图或选择。第二触点进入允许的多指手势时会结束尚未提交的单指选择捕获，但不会取消活动 placement。禁用输入、禁用节点处理、Control 失焦、应用失焦或暂停、Canvas 变为不可见以及退出场景树都会释放鼠标和触摸的瞬态捕获，同时保留条目、当前选择和 placement 会话；清理后的迟到 release 不会复活旧 owner。

### 滚轮缩放动画

即时缩放与缓动目标查询共用滚轮接纳规则。默认完整流忽略 `DEVICE_ID_EMULATION` 副本。只转发模拟流时，将 `resolve_wheel_zoom_target()` 的第四个参数 `emulated_only` 与实际转发入口一起设为 `true`。查询只读，不消耗指针配对状态。当前事件在发送视图变更通知前已确定是否向父级传播，通知中结束放置或改变消费设置只影响后续事件。

即时滚轮缩放和 `resolve_wheel_zoom_target()` 按同一个物理捕获者判断。只启用鼠标的画布通过模拟左键接纳触摸时，捕获仍属于原始触点。此时即使真实鼠标与触摸设备的编号相同，滚轮也返回 `IGNORED`，不创建动画目标。触点释放或取消后恢复正常路由。

在画布子类中覆盖 `_gui_input()`，即可用 `resolve_wheel_zoom_target(event, source_world_center, source_zoom)` 为滚轮计算动画终点。其他类型的输入可以继续交给 `super._gui_input(event)`。目标计算是只读操作，沿用画布的滚轮轴、修饰键、输入捕获、缩放范围和世界边界。

`event` 使用画布局部坐标。`_gui_input()` 已提供局部事件，从 `_input()` 转发时先调用 `canvas.make_input_local(event)` 并取其中的 `InputEventMouseButton`。用 `get_world_center()` 和 `get_zoom()` 初始化目标，之后每次滚动都以上一次目标为起点。

```gdscript
var result: Dictionary = canvas.resolve_wheel_zoom_target(
	local_wheel_event,
	pending_center,
	pending_zoom
)
var disposition: int = GFVariantData.get_option_int(result, "disposition")
if disposition != GFSpatialCanvas2D.InputDisposition.IGNORED:
	var target: Dictionary = GFVariantData.get_option_dictionary(result, "target")
	pending_center = GFVariantData.get_option_vector2(target, "world_center")
	pending_zoom = GFVariantData.get_option_float(target, "zoom")
```

`IGNORED` 的 `target` 为空。`HANDLED` 和 `CONSUMED` 都带有目标，到达缩放上限或下限时，目标可能等于起始视图。在输入边界按 `disposition` 决定是否消费事件，动画每帧通过 `set_view()` 应用插值并发布视图变化。需要即时缩放时继续走 `handle_input_event()`。

## 候选、命中与选择

`upsert_item()` 只登记稳定 `StringName`、世界空间 `Rect2` 和少量通用选项。它不会跟踪项目节点；节点移动、销毁或模型变化后，由项目显式更新或移除记录。

```gdscript
canvas.upsert_item(
	&"building:42",
	building_bounds,
	{
		"selectable": true,
		"selection_priority": 10,
		"exact_hit": func(
			item_id: StringName,
			world_point: Vector2,
			bounds: Rect2
		) -> bool:
			return project_shapes.contains_point(item_id, world_point, bounds),
	}
)

var hit_ids := canvas.query_items_at(pointer_world)
var selected_ids := canvas.set_selection(
	hit_ids,
	GFSpatialCanvas2D.SelectionMode.REPLACE
)
```

点查询先按 AABB 取候选，再执行项目提供的可选精确命中回调。画布遍历底层空间索引返回的候选，并用有界 top-K 保留全局 `selection_priority` 最高、稳定 ID 最小的查询窗口；`max_query_candidates` 限制窗口、精确命中回调和返回结果，不替代底层索引自身受 `max_items` 约束的空间遍历。点选与框选在构造窗口前过滤不可选条目，因此不可选条目不会占用选择查询预算。`set_selection()` 支持替换、追加、切换和减去：候选先按稳定 ID 排序，容量只限制最终新增或替换结果，减去与切换仍会处理绝对输入上限内的全部候选。返回数组和 `selection_changed` 信号参数均为隔离副本，调用方修改它们不会改写画布内部状态。

`exact_hit` 是同步、受信的项目回调。回调只应做快速纯判断，不应重入画布、执行 IO 或承载任意项目载荷；已配置但目标失效的回调会失败关闭。

### 缩放画布上的点选容差 {#pick-radius}

小手柄可以始终登记真实的世界边界，每次点选时再给 `query_items_at()` 或 `select_point()` 传入世界单位的半径。下面用 6 个画布局部像素作为容差。随画布缩放重新计算半径，就能维持相同的局部点击范围。

```gdscript
var canvas_point := canvas.get_local_mouse_position()
var pointer_world := canvas.canvas_to_world(canvas_point)
var world_radius := 6.0 / canvas.get_zoom()
var hits := canvas.query_items_at(pointer_world, world_radius)
```

需要直接选中最高优先级的可选条目时，调用 `canvas.select_point(canvas_point, GFSpatialCanvas2D.SelectionMode.REPLACE, world_radius)`。内置鼠标和触摸点选使用默认半径 0。若容差按 Viewport 屏幕像素定义，还需用 `screen_to_world()` 换算父节点和 `CanvasLayer` 的变换。存在非均匀缩放时，可用覆盖屏幕容差区的世界半径取候选，再在屏幕坐标中判定距离。

半径为 0 时只匹配包含点击点的登记矩形，包含边界。正半径查询圆与登记矩形相交即产生候选，边、角相切也计入。未配置 `exact_hit` 的候选直接命中。有回调时，画布把**原始世界点击点和登记矩形**交给回调。圆形手柄可以在回调中按点到手柄中心的距离判断，同时读取项目当前的可见性和访问权限。项目隐藏节点时应同步这些条件，销毁节点时应移除登记。回调目标失效或返回非布尔值时，该项被排除。半径为负数、无穷或 `NaN` 时，查询返回空数组，点选保留当前选择。

查询按优先级从高到低、同优先级按稳定 ID 升序取候选。达到 `max_query_candidates` 上限时，窗口内的回调即使拒绝命中，也不会从窗口外递补。可通过 `get_debug_snapshot().last_query_truncated` 判断是否发生截断。`query_items_at()` 会返回通过命中判定的不可选条目，`select_point()` 在截断前先排除不可选条目。

项目若已维护自己的形状与权限判断，也可以沿用矩形查询加过滤。以下示例使用上面的正半径，`project_handles.can_pick()` 由项目实现。

```gdscript
var extent := Vector2.ONE * world_radius
var window := Rect2(pointer_world - extent, extent * 2.0)
var filtered := PackedStringArray()
for item_id in canvas.query_items_in_rect(window):
	if project_handles.can_pick(item_id, pointer_world, world_radius):
		filtered.append(item_id)
```

这种查询沿用矩形的候选上限和边缘相交规则，矩形外沿仅与条目相切时可能漏掉该项。`query_items_in_rect()` 和框选都使用真实登记边界，并且跳过 `exact_hit`。

### 已选条目的默认轮廓

画布默认根据已选条目的世界边界绘制矩形轮廓。项目采用圆形标记、动画或其他选中装饰时，可独立关闭这一默认视觉：

```gdscript
canvas.set_selected_item_outlines_visible(false)
```

`are_selected_item_outlines_visible()` 返回当前配置；开关默认 `true`，支持入树前设置。切换只请求重绘，不修改选择集合或发出 `selection_changed`，也不影响点选、框选、拖拽框、网格和放置预览。重新开启会显示当前选择的轮廓。

自定义选中装饰由项目通过 `selection_changed`、`get_selection()` 与 `get_content_root()` 维护，无需覆写画布的私有绘图方法。

## 受控放置会话

会话提交、取消或被替换时，画布只释放该会话持有的放置捕获。正在进行的中键平移和独立触摸导航可继续到松手，旧会话剩余的拖动和松手不能移动或提交新预览。需要中断所有输入时请显式取消整次交互。

放置会话保存稳定类型 ID、局部边界、世界位置、旋转和吸附选项。项目可以提供同步校验器与历史 Hook；只有校验和历史 Hook 都接受后，`commit_placement()` 才返回成功并结束会话。

```gdscript
# 校验与历史 Hook 均同步执行；项目负责最终模型提交和副作用补偿。
canvas.set_placement_validator(
	func(candidate: Dictionary) -> Dictionary:
		return project_occupancy.validate_candidate(candidate)
)
canvas.set_history_hook(
	func(operation: Dictionary) -> bool:
		return project_commands.record_spatial_operation(operation)
)

var session_id := canvas.begin_placement(
	&"tower",
	Rect2(Vector2(-16.0, -16.0), Vector2(32.0, 32.0)),
	{
		"initial_world_position": pointer_world,
		"snap_to_grid": true,
		"snap_rotation": true,
	}
)
if session_id > 0:
	var report := canvas.commit_placement()
	if not GFVariantData.get_option_bool(report, "ok"):
		push_warning(
			"Placement rejected: %s"
			% GFVariantData.get_option_string_name(report, "reason")
		)
```

校验拒绝、历史拒绝、失效回调、非法 `ok` 类型或回调重入都失败关闭，并保留活动预览供项目修正或取消。`cancel_placement()` 只结束 GF 会话并返回稳定报告，不释放项目内容。画布生成的操作记录是通用结构，不替代项目的撤销/重做系统、网络权限、资源消耗或最终模型提交。所有 options 字典只接受文档列出的字段与严格类型；未知或类型错误字段会原子拒绝，不会静默回退。

## Asset Catalog 到编辑器命令的组合配方

项目素材面板或关卡工具可以组合现有能力形成 `GFAssetCatalog` 稳定 ID → `GFThumbnailRenderer` 缩略图 → `GFDragDropUtility` 类型化拖放 → `GFSpatialCanvas2D` placement → `GFEditorCommandSession` 提交的制作流程，不需要新增业务化运行时类：

1. 素材列表只把 `asset_id` 当作持久身份；资源路径、列表下标、已加载 Object 和缩略图节点都不是权威引用。缩略图只为有界可见项或当前选择生成，缓存键同时包含稳定 ID 和当前内容身份，工具关闭时取消任务并释放预览节点。
2. 拖放使用项目命名空间下的单一 `drag_type`，payload 采用 closed schema，例如 `schema_version`、`asset_id`、`expected_type` 和 `catalog_revision`。落点必须从当前 Catalog 重新解析 ID，并拒绝缺失、过期、超预算或类型伪造的 payload，不能信任拖拽开始时携带的路径或对象。
3. 校验后的落点坐标通过 `screen_to_world()` 或 `canvas_to_world()` 转换；项目 Adapter 决定 footprint 与 placement type，再调用 `begin_placement()`、`update_placement()` 和 `commit_placement()`。画布只冻结操作记录，占位、权限、资源消耗和场景合法性继续由项目 validator 判断。
4. history hook 从稳定 `asset_id` 和冻结 placement operation 创建一次性的项目 `GFEditorCommand`。命令在 `execute()` 中重新验证权威状态、在 `revert()` 中对称恢复，并通过 `GFEditorCommandSession.preview_command()` / `commit_command()` 或 Godot UndoRedo 提交。只有命令提交成功后 hook 才返回成功；不要再让 `placement_committed` 的另一个监听器重复修改同一权威状态。

AI Developer Kit 中的 Recipe ID 为 `asset-catalog-spatial-placement`。它描述的是组件边界和验收组合，不规定项目素材分类、场景工厂、节点类型、碰撞规则或保存格式。至少应覆盖 stale ID、拖放类型伪造、坐标换算、非法 footprint、预算耗尽、命令拒绝、撤销/重做、取消和 owner 释放。

## 预算与诊断

`configure_budgets()` 可降低实例预算，但不能突破类定义的绝对上限。当前预算覆盖：

- 登记条目总数；
- 选择结果数量；
- 单次查询候选数量；
- 单次网格绘制线数。

容量耗尽时，新条目和非法预算配置会被拒绝；查询达到候选上限时只返回全局优先级 top-K，并在 `get_debug_snapshot()` 中记录 `last_query_truncated`。所有公开坐标、网格吸附、视图与放置入口除了检查输入有限性，还会检查变换、除法、旋转 AABB 等派生结果；派生出 `INF`/`NAN` 时保持原状态并返回失败或文档声明的稳定哨兵。诊断快照保持 JSON-safe，只包含数量、状态和截断等框架诊断，不包含项目回调、任意业务载荷或内容节点数据。

项目应根据可见区域和预期密度主动收紧预算，并把大规模实体查询继续交给 [逻辑空间查询](spatial-query.md) 的索引能力。画布的条目表服务于 UI 交互一致性，不是通用 ECS、物理世界或无限场景数据库。

## 边界

- GF 不创建或销毁项目可视节点，也不自动同步节点变换与条目边界。
- GF 不定义占位、地形、阵营、费用、科技、权限、保存或网络确认规则。
- 放置校验器和历史 Hook 是受信同步 Adapter，不是脚本沙箱、异步任务队列或远程协议。
- `GFSpatialCanvas2D` 是运行时 `Control`，不替代 Godot 编辑器插件或项目专用关卡编辑器。
- 框选、点选和放置只产生通用稳定 ID 与操作报告；最终业务模型必须由项目明确提交。

完整类、方法、枚举和信号列表见 [Standard API Reference](../../reference/api/standard.md)。


## 批量替换与分步可见集

`apply_item_edits(["old"], [{"id":"new", "bounds":bounds}], PackedStringArray(["new"]))` 一次发布条目、空间索引和最终选区。失败保留原状态，已经开始的游标也可以继续读取。即使原矩形的端点有限，负尺寸翻转后产生非有限端点也会导致整批被拒绝。省略最终选区时会保留仍可选的旧成员。选区变化信号的回调可立即查询最终状态。

拾取用 `query_rect_report()` 同时取得本次最高优先级 ID 和 `truncated`。需要完整可见集时调用 `begin_rect_query()` 获取独立的 `GFSpatialCanvasRectCursor`。游标固定起始矩形和条目修订，读到 `done` 时所有页合计恰好包含每个命中 ID 一次。**没有返回顺序保证。** 需要稳定顺序时在收齐后按业务键排序。

创建游标只探测已有的空间索引。树可用时能跳过无关子树，完全覆盖的子树按连续区间分批读取。没有有效树、整树被包含或唯一叶子与查询区域相交时使用线性扫描。唯一叶子在查询区域外时，只需访问根节点就能结束。游标不触发建树，途中发生的点查也不会切换该游标的遍历方式。

`read_page(max_work, max_results)` 分别限制检查总量和返回量。例如下列函数每次最多检查 256 个节点和条目，最多返回 64 个 ID。由项目调度下一次调用，传入同一游标和累积数组。

```gdscript
func advance_visibility(cursor: GFSpatialCanvasRectCursor, pending: PackedStringArray) -> void:
	var page := cursor.read_page(256, 64)
	match page.status:
		&"more", &"done":
			pending.append_array(page.ids)
			if page.status == &"done":
				publish_visibility(pending)
			else:
				schedule_next_page(cursor, pending)
		&"stale":
			pending.clear()
			restart_visibility_query()
		&"invalid_budget":
			push_error("Invalid visibility query budget.")
```

每页满足 `nodes_visited + items_examined <= max_work`，包括完全落在视口外的节点。检查量限制工作次数，具体耗时随数据分布变化。`more` 页允许为空。非法预算不消耗进度。条目变更或画布释放后，未完成的游标返回 `stale`，应丢弃已收集的结果。完成后再读得到空的 `done` 页。

平移和双指缩放每次只发布一次约束后的最终视图，屏幕像素级的可表示移动同样触发通知。视口改变后如需当前可见集，项目应放弃旧矩形的游标，按新视口重新开始。
