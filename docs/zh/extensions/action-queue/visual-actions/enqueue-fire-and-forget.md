# 等待完成与启动后继续

`enqueue(action)` 默认等这一步成功后再继续。同步成功直接放行，失败或取消会停止本轮正常编排。`step_settled` 提供具体动作和本次结论，`get_last_step_result()` 可在完成后查询。

```gdscript
# 切页控制器持有 owner，页面销毁时调用 owner.close()。
var owner := GFActionExecutionOwner.new()
queue.enqueue(GFActionStep.after_start(GFAudioAction.new("res://audio/click.ogg"), owner))
queue.enqueue(GFAction.fade_to(old_page, 0.0, 0.2))
queue.enqueue(GFAction.hide(old_page))
```

`CONTINUE_AFTER_START` 只接受已启动或已成功的执行。内置音效在音频服务受理请求时成功，包含等待资源加载的情况。当场拒绝播放时，步骤报告该次请求的原因。项目定义的异步动作交给显式所有者持有，项目可监听所有者的 `execution_settled` 查询后续失败，已经发布的队列结论保持稳定。

GF 在首次注入动作依赖前读取本次步骤的配置。拦截器提供替换动作时，新步骤使用自己的配置。如果所有者已经关闭，这一步返回 `owner_closed`，动作的 `execute()` 调用次数为零。如果所有者在动作启动期间关闭，GF 会请求取消刚返回的执行，并保管它直到生产者确认停写。清空、跳过、销毁或重新初始化队列时也采用同一规则。自定义动作的取消钩子若只发出了停止请求，应在写入真正停止后才确认。此前再次启动同一个动作会得到 `previous_execution_active`。

## 超时与接管

动作轮到执行时，若 `can_execute()` 返回 `false`，队列会记录跳过并处理后续步骤。竞速只在实际启动的分支间选取赢家。动作启动后报告的失败会按其真实结果处理。

每个 `GFActionStep` 描述一个动作的编排策略。默认按游戏时间等待 30 秒，超时停止。每步可设置有限正数 `timeout_seconds`，用 `use_real_time` 选择实际时间。`STOP` 保留超时原因。`SKIP_AND_CONTINUE` 等待旧动作交还写入权，再记录超时跳过并启动下一步。`FALLBACK` 确认旧动作停写后执行一次兜底，只有兜底成功才能继续。

```gdscript
var step := GFActionStep.new(GFAction.fade_to(old_page, 0.0, 0.2))
step.timeout_seconds = 1.0
step.use_real_time = true
step.timeout_policy = GFActionStep.TimeoutPolicy.FALLBACK
step.fallback_action = GFAction.set_property(old_page, ^"modulate:a", 0.0)
step.recovery_timeout_seconds = 0.5
queue.enqueue(step)
```

普通等待步骤在启动动作前校验 `recovery_timeout_seconds` 是有限正数，包括使用 `STOP` 的步骤。省略配置时为 30 秒。非法值返回 `invalid_recovery_timeout`。竞速锁定结果后的安全交接也使用这项预算。

从原动作超时开始，跳过与兜底策略都有有限的交接预算。生产者在已无法继续修改目标时可调用 `confirm_writes_stopped()`，让后继步骤接手。剩余资源清理仍可继续。选择兜底时，等待旧动作停写和执行兜底共用 `recovery_timeout_seconds`。上例中，若旧动作耗时 0.3 秒才停写，兜底只剩 0.2 秒。预算耗尽时，仍在等旧动作停写会记录 `writer_still_active`，跳过策略收到逾期停写确认时记录 `writer_stop_timeout`。兜底策略恢复预算耗尽且旧动作已停写时记录 `fallback_timeout`，包括兜底来不及启动的情况。步骤元数据同时保留原动作的超时结果。

## 步骤失败后的恢复

`step_settled` 发出时可以查询该步的最终结果，当前动作已释放。在监听器里调用 `skip_current_action()` 对已结算步骤无效。普通失败会停止队列并清空原有尾部。如果项目要走恢复流程，可在失败监听器中订阅一次 `queue_drained`，然后把选定的恢复动作入队。`SKIP_AND_CONTINUE` 专门处理步骤超时。如果失败原因为 `writer_still_active`，写回同一目标前还须等待原执行确认停写。
