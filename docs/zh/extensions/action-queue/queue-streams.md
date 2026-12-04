# 命名队列与生命周期

默认队列适合单条表现流。如果战斗、对白、教程提示需要互不阻塞，可以使用命名队列。

## 命名队列

```gdscript
var q_sys := Gf.get_system(GFActionQueueSystem) as GFActionQueueSystem

q_sys.enqueue_to(&"battle", PlayHitAction.new(enemy))
q_sys.enqueue_to(&"dialogue", ShowLineAction.new("hello"))
q_sys.enqueue_parallel_to(&"tutorial", [
	HighlightAction.new(button),
	TooltipAction.new(button),
])
```

命名队列由创建它的 `GFActionQueueSystem` 拥有。父队列或所属架构销毁时，会递归取消命名子队列中的等待动作并释放依赖作用域。

项目层不应长期缓存已被父队列销毁后的命名队列引用。后续需要同名表现流时，重新通过 `get_named_queue()` 或 `get_linked_queue()` 获取。`clear_all_named_queues()` 会取消并释放当前父队列拥有的命名流；调用后旧子队列引用视为失效。

当前父队列会强持有每个已创建名称，绑定节点离树只清空对应子队列，不会从父队列的命名表移除；单个名称也没有独立 release 入口。因而当前契约下，名称应使用少量稳定通道，不应直接使用实体、请求或临时节点的无界动态 ID。

## 节点绑定队列

临时 UI 或实体可以创建绑定节点生命周期的队列。绑定节点释放后，队列会取消当前动作并清空待执行动作：

```gdscript
var popup_queue := q_sys.get_linked_queue(&"popup_intro", popup_node)
popup_queue.enqueue(FadeInAction.new(popup_node))
```

## 队列控制

当下一步要接管同一目标时，直接调用 `skip_current_action()`。例如玩家跳过页面淡出，队尾要立即隐藏旧页。队列先请求取消，旧 Tween 停写后才会启动队尾。自定义动作可以在永久放弃写入后调用 `confirm_writes_stopped()`，继续完成资源清理。已登记的子执行也须停写。

```gdscript
q_sys.skip_current_action()
```

如果旧动作仍在收起左侧面板，下一步只播放右侧提示音，项目可以在这一次调用中允许两者并存。

```gdscript
q_sys.skip_current_action(GFActionQueueSystem.SkipPolicy.ADVANCE_IMMEDIATELY)
```

两种策略都会请求取消。显式立即推进时，`step_settled` 可以先报告 `is_cancelled() == true`、原因为 `skipped`。只要原执行或其子执行仍可能写入，该回执的 `has_stopped_writing()` 就返回 `false`。框架会保管这些执行到实际停写，无需提供 owner。若动作应当正常运行至完成，可使用 [启动后继续](visual-actions/enqueue-fire-and-forget.md)。

默认策略从跳过请求开始计算本步的 `recovery_timeout_seconds`（默认 30 秒），沿用 `use_real_time` 选择的时钟。在预算内确认停写后，步骤报告跳过。预算耗尽且仍可能写入时报告 `writer_still_active`，确认停写的时刻达到或超过期限时报告 `writer_stop_timeout`。两种失败都会清空原队尾，项目可从 `step_settled` 读取结果。手动跳过只请求取消，步骤配置的超时兜底动作只在原步骤自身超时时执行。

运行时还可以调用 `pause_current_action()`、`resume_current_action()` 和 `finish_current_action()`。自定义动作通过 `pause()`、`resume()`、`finish()` 和 `cancel()` 响应控制。

队列控制只表达表现时序，不应承担回合结算、伤害结果或剧情状态修改。
