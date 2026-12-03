# 自定义动作

动作的 `execute()` 每次都返回新的 `GFActionExecution`。动作作者定义成功条件。同步操作可直接返回 `GFActionExecution.success()`，启动失败返回 `GFActionExecution.failure("原因")`。进行中的动作返回句柄，调用方可以随时读状态，也可以 `await result.wait()`。

## 继承 GFVisualAction

这个动作在卡牌移动到目标位置时报告成功。

```gdscript
class_name PlayCardVisualAction
extends GFVisualAction

var card: Node2D
var destination: Vector2

func execute() -> GFActionExecution:
	return GFAction.move_to(card, destination, 0.2).execute()
```

内置位移动作会在取消或节点离树时停止 Tween 并结算。项目自行驱动动画时，可用 `_begin_execution()` 取得独立句柄，把它捕获到本轮回调里。真正到达终点时调用 `execution.succeed()`，出错调用 `execution.fail(reason)`。终态只发布一次。

`request_cancel(reason)` 会委托动作清理。动作作者应先停止计时器、Tween 或外部写入，再确认取消。若外部任务仍在清理，但已被隔离且无法再写原目标，可调用 `confirm_writes_stopped()` 允许兜底接管。暂停保留进行中状态，强制完成需要实际写入终点。战斗结算、存档等业务状态由项目独立维护。

## 直接实现动作协议

直接实现协议的 `Object` 或 `RefCounted` 可以用可选的 `can_execute()` 声明前置条件。返回 `false` 时，队列跳过这一步并继续。省略前置条件表示动作可直接执行。例如，只有页面仍在场景树中时才隐藏它。

```gdscript
extends RefCounted

var page: Control

func can_execute() -> bool:
	return is_instance_valid(page) and page.is_inside_tree()

func execute() -> GFActionExecution:
	page.hide()
	return GFActionExecution.success()
```

迁移直接实现协议的动作时，把原有 `is_valid()` 改名为 `can_execute()`。只保留旧方法会得到 `missing_can_execute`，队列在调用 `execute()` 前停止。继承 `GFVisualAction` 的动作已有 `can_execute()`，基类会调用其 `is_valid()`。
