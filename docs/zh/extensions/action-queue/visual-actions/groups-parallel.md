# 复合动作与并行执行

`GFVisualActionGroup` 可以将一组 `GFVisualAction` 打包为一个大动作。

## 基本组合

```gdscript
# 将两张卡牌的移动动作并行执行，全部完成后再进入后续动作。
var group: GFVisualActionGroup = GFVisualActionGroup.new([
	GFMoveTweenAction.new(card_a, target_pos_a),
	GFMoveTweenAction.new(card_b, target_pos_b),
], true)

action_queue_sys.enqueue(group)
```

也可以直接使用 `enqueue_parallel([action_a, action_b])`，队列会把它们封装成并行动作组。

## 完成策略

`WAIT_FOR_ALL` 等待全部分支结束。`FIRST_COMPLETED` 采用第一个终态，包括失败或取消。`FIRST_SUCCESS` 遇到早到的失败继续等，直到出现成功或所有分支都已结束。

竞速按分支提交有效终态的先后顺序裁决。即使 A 的成功监听器同步完成 B，A 也先于 B。若 A 已超时并进入兜底，使用兜底实际完成的顺序。两次提交落在同一微秒仍有确定的先后次序。每批同步启动返回后、让帧之前即可裁决。已有赢家时跳过尚未启动的批次，外层步骤按赢家提交的时刻判断超时。

```gdscript
var group := GFVisualActionGroup.new([first, second], true,
	GFVisualActionGroup.ParallelCompletionPolicy.FIRST_SUCCESS)
queue.enqueue(group)
```

`GFAction.race([a, b])` 默认等首个终态，并请求取消剩余分支。若项目需要让这些分支继续，传入页面或服务持有的 `GFActionExecutionOwner`，例如 `GFAction.race([a, b], owner)`，在该生命周期结束时调用 `owner.close()`。

## 赢家与下一步的写入权

竞速句柄立即发布赢家。同一个竞速放进普通等待队列、顺序组或重复动作时，下一步还要等未移交的落败分支交还写入权。例如 A 胜出，B 需要播放退出动画，下一步准备写同一页的位置。B 最后一次写入后调用 `confirm_writes_stopped()`，下一步即可接手。B 可以继续释放资源。内层竞速的赢家可以立即参与外层裁决，即使中间还有等待全部分支的并行组。未完成的停写交接传给下一个串行步骤。竞速得出失败或取消结论时同样等待交接，交接完成后普通队列停止并发出 `queue_drained`。

主动作时限按赢家的实际提交时间裁决。赢家按时确定后，停写等待从竞速锁定赢家时起使用 `recovery_timeout_seconds`，默认 30 秒，沿用本步骤的时钟和暂停设置。接收已经锁定赢家的执行时，从本步骤开始等待计时。如果竞速本身是超时兜底，停写占用该次恢复的剩余预算。仍有分支可写时，等待步骤以 `writer_still_active` 失败；停写确认迟于截止时报告 `writer_stop_timeout`。竞速保留原结论，队列停止后续步骤并发出 `queue_drained`。若错误为 `writer_still_active`，恢复动作仍须等待原执行确认停写，才能写入同一目标。

需要分支独立继续时，传入 `remaining_owner`，由项目为它分配独立的写入目标。只有实际接管的分支可以越过这次等待，所有者已关闭时仍会请求取消并等待停写。

## 无可执行分支

候选列表为空，或所有候选都因前置条件被跳过时，由 `NoEligibleBranchPolicy` 决定竞速结果。

| 策略 | 本次执行的结果 | 普通队列如何继续 |
| --- | --- | --- |
| `SKIP`（默认） | `was_inapplicable()` 为真，跳过原因为 `no_eligible_branch` | 执行后续步骤 |
| `FAIL` | `is_failed()` 为真，错误为 `no_eligible_branch` | 停止并清空后续步骤 |

例如页面至少需要播放一个入场动作时，可以要求竞速报告失败。

```gdscript
var entrance := GFAction.race([slide, fade])
entrance.no_eligible_branch_policy = GFVisualActionGroup.NoEligibleBranchPolicy.FAIL
queue.enqueue(entrance)
```

嵌套时，外层竞速忽略内层的 `SKIP`，继续等待有效分支。内层的 `FAIL` 是一个失败结果，外层 `FIRST_COMPLETED` 可以采用它，`FIRST_SUCCESS` 仍可等待其他分支成功。已启动动作发生的失败、取消或超时按各步骤的完成和恢复策略处理。顺序组和等待全部的并行组沿用原有完成规则。

动作组在 `execute()` 开始时冻结本轮动作列表与策略。执行期间修改候选或策略只影响下一轮。并行计划若包含同一个动作实例两次，会在任何子动作产生副作用前整体拒绝；需要两条并行分支时，应创建两个彼此独立的动作实例。

子动作的回调可以同步取消组或决定竞速结果。旧组结束后停止启动后续分支，也停止向剩余分支传播暂停、恢复和强制完成。已移交的分支由新所有者控制，已收到取消请求的分支可继续完成停写清理。

## 使用边界

这个策略只定义动作组的等待边界，不解释“胜利者”或后续业务含义。需要保留结果、选择分支或写入项目状态时，应由具体动作或调用方在自己的层级完成。
