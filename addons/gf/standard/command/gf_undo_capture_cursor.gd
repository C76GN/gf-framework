# GFUndoCaptureCursor: 捕获和历史传输共用的计费单位。只有驱动器能授予发布资格。
# @api framework_internal
# @layer standard/command
@abstract
extends RefCounted


# --- 公共变量 ---

## 下一个可调度的阶段。
## [br]
## @api framework_internal
var stage: StringName = &"preflight"

## 准入状态与访问计量。
## [br]
## @api framework_internal
## [br]
## @schema report: Admission report for the current operation.
var report: Dictionary


# --- 框架内部方法 ---

## 返回当前诊断路径。
## [br]
## @api framework_internal
## [br]
## @return 当前工作项路径。
@abstract
func location() -> String


## 推进一个已预付的工作项或有界批次。
## [br]
## @api framework_internal
## [br]
## @param available: 含预付项的可用工作量。
## [br]
## @return 本次需补扣的工作量。
@abstract
func advance(available: int) -> int
