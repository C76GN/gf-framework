# GFAction 工厂

框架内置了几个常用动作，避免每个项目重复写样板类。

## 常用动作

`GFMoveTweenAction` 负责位置 Tween，`GFFlashAction` 负责短时颜色闪烁，`GFAudioAction` 负责一次音频播放；三者都遵循 ActionQueue 的统一取消和完成生命周期。

```gdscript
q_sys.enqueue(GFMoveTweenAction.new(card_node, Vector2(400, 300), 0.25))
q_sys.enqueue(GFFlashAction.new(card_node, Color.WHITE, 0.12))
q_sys.enqueue(GFShaderParameterAction.new(card_node, &"hit_strength", 1.0, 0.08))
q_sys.enqueue(GFAudioAction.new("res://audio/sfx/hit.wav"))
```

这些动作只封装通用表现操作，不解释项目对象含义。

需要更短的组合写法时，可以使用 `GFAction` 静态工厂创建常见动作。

它只负责生成 `GFVisualAction`，不隐含任何业务流程。

## 组合工厂

```gdscript
q_sys.enqueue(GFAction.sequence([
	GFAction.move_to(card_node, Vector2(400, 300), 0.2),
	GFAction.parallel([
		GFAction.fade_to(card_node, 0.4, 0.12),
		GFAction.wait(0.12, card_node),
	]),
	GFAction.callback(func() -> void:
		print("visual done")
	),
]))
```

`GFAction.parallel(actions)` 等待全部分支。`GFAction.race(actions)` 取第一个进入终态的分支，默认请求取消其余执行。需要让其余分支继续运行时，由页面或系统持有一个 `GFActionExecutionOwner`，传入 `GFAction.race(actions, owner)`，并在该页面或系统退出时调用 `owner.close()`。

`GFAction` 也提供 `tween_by()`、`move_by()`、`scale_to()`、`scale_by()`、`rotate_to()`、`rotate_by()`、`fade_by()`、`colorize()`、`shader_parameter()`、`set_property()`、`show()`、`hide()` 和 `remove_node()` 等便捷工厂。

## Tween 播放选项

`GFAction.tween()` 及复用其选项的属性工厂支持 `enable_playback_control: bool`、`ping_pong: bool` 和 `replacement_scope: GFTweenReplacementScope`。两个布尔值默认为 `false`，作用域默认为 `null`；设置往返或作用域会自动启用受控播放。`replacement_scope` 传入其他非空类型时，工厂会警告并返回 `null`，调用方应检查创建结果。

```gdscript
var action: GFConfiguredTweenAction = GFAction.tween(
	card_node, ^"position:x", 240.0, 0.5,
	{ "enable_playback_control": true, "ping_pong": true }
)
if action != null:
	q_sys.enqueue(action)
```

工厂只配置动作，定位和改变方向必须在动作实际执行后的有效会话内调用。完整的秒数、标记、循环、相对值和替换边界见 [配置化 Tween 动作](../tween-config.md#运行时时间定位与正反向播放)。

## Shader 参数

`GFShaderParameterAction` 只负责驱动 `ShaderMaterial` 的 uniform 参数，不提供任何具体 shader 或特效语义。目标可以直接是 `ShaderMaterial`，也可以是带 `material` 属性的节点；直接操作资源且需要 Tween 时，应通过 `host_node` 提供宿主节点。动作会在复制共享材质、捕获初值或创建 Tween 前，通过 `GFShaderInterfaceSnapshot` 检查参数是否存在并严格验证目标值类型；校验失败不会留下材质副本或部分写入。

```gdscript
q_sys.enqueue(GFAction.shader_parameter(sprite, &"dissolve_progress", 1.0, 0.25, {
	"duplicate_material_on_execute": true,
	"restore_initial_value_on_cancel": true,
}))
```

如果多个节点共享同一个材质资源，启用 `duplicate_material_on_execute` 可以在执行前复制材质并写回目标，避免把参数变化扩散到其他节点。

## 使用边界

这些工厂仅将常见属性写入、Tween、Shader 参数写入或节点释放转换为 `GFVisualAction`；调度方式、业务对象含义和流程语义仍由调用方决定。
