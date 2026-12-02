# 视觉动作与入队

`GFActionQueueSystem` 是 ActionQueue 扩展的队列入口。战斗、卡牌、战棋、剧情和教程可以把表现动作交给它按顺序、并行组或命名流执行。

## 阅读入口

- [复合动作与并行执行](groups-parallel.md)：`GFVisualActionGroup` 和 `enqueue_parallel()`。
- [多目标错峰动画](staggered-targets.md)：用等待和并行分支让有序目标依次开始，统一暂停与取消。
- [自定义 Action](custom-action.md)：`GFVisualAction.execute()`、查询执行结果、取消和超时。
- [等待完成与启动后继续](enqueue-fire-and-forget.md)：等待完成、启动后继续和独立的超时恢复。

## 使用边界

ActionQueue 只负责表现动作的执行顺序和等待边界。动作内部的 Tween、Timer、临时信号连接、资源释放和业务含义仍由项目动作实现负责。

内置 Tween 类动作采用严格生命周期：定时 Tween 必须能解析到已经进入场景树的 target 或 host，启动前 detached 的目标会被拒绝并发出 warning；零时长动作仍可直接写入目标值。调用 `finish()` 时，Move、configured tween 和 shader parameter 动作会显式写入最终值并释放等待者，不依赖无限时间步推进 Tween。
