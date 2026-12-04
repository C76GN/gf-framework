# GFVisualActionGroup

[API Reference](../index.md) / [Action Queue](../extensions-action-queue.md) / [类索引](index.md)

- 路径：`addons/gf/extensions/action_queue/actions/gf_visual_action_group.gd`
- 模块：`Action Queue`
- 继承：`GFVisualAction`
- API：`public`
- 类别：运行时句柄 (`runtime_handle`)
- 首次版本：`3.17.0`

动作组复合节点 (Composite Pattern) 继承自 GFVisualAction。允许将一组子动作打包，按并行（全部一起发出并按策略等待） 或顺序（逐个执行并等待各自完成）两种模式执行。 子动作可以继承 GFVisualAction，也可以直接实现动作协议方法。

## 成员概览

| 类型 | 名称 | 签名 |
|---|---|---|
| 枚举 | [`ParallelCompletionPolicy`](#member-gfvisualactiongroup-enums-parallelcompletionpolicy) | `enum ParallelCompletionPolicy` |
| 枚举 | [`NoEligibleBranchPolicy`](#member-gfvisualactiongroup-enums-noeligiblebranchpolicy) | `enum NoEligibleBranchPolicy` |
| 属性 | [`actions`](#member-gfvisualactiongroup-properties-actions) | `var actions: Array[Object] = []` |
| 属性 | [`is_parallel`](#member-gfvisualactiongroup-properties-is_parallel) | `var is_parallel: bool = true` |
| 属性 | [`parallel_completion_policy`](#member-gfvisualactiongroup-properties-parallel_completion_policy) | `var parallel_completion_policy: ParallelCompletionPolicy = ParallelCompletionPolicy.WAIT_FOR_ALL` |
| 属性 | [`no_eligible_branch_policy`](#member-gfvisualactiongroup-properties-no_eligible_branch_policy) | `var no_eligible_branch_policy: NoEligibleBranchPolicy = NoEligibleBranchPolicy.SKIP` |
| 属性 | [`remaining_owner`](#member-gfvisualactiongroup-properties-remaining_owner) | `var remaining_owner: GFActionExecutionOwner` |
| 方法 | [`add`](#member-gfvisualactiongroup-methods-add) | `func add(action: Object) -> void:` |
| 方法 | [`execute`](#member-gfvisualactiongroup-methods-execute) | `func execute() -> GFActionExecution:` |
| 方法 | [`cancel`](#member-gfvisualactiongroup-methods-cancel) | `func cancel() -> void:` |
| 方法 | [`pause`](#member-gfvisualactiongroup-methods-pause) | `func pause() -> void:` |
| 方法 | [`resume`](#member-gfvisualactiongroup-methods-resume) | `func resume() -> void:` |
| 方法 | [`finish`](#member-gfvisualactiongroup-methods-finish) | `func finish() -> void:` |

## 枚举

<a id="member-gfvisualactiongroup-enums-parallelcompletionpolicy"></a>

### `ParallelCompletionPolicy`

- API：`public`
- 首次版本：`3.24.0`

```gdscript
enum ParallelCompletionPolicy {
	## 等待所有需要等待的子动作完成。
	WAIT_FOR_ALL,
	## 任一子动作完成后就结束动作组。
	FIRST_COMPLETED,
	## 任一分支成功即结束，全部结束仍无成功才失败。
	FIRST_SUCCESS,
}
```

并行动作组何时视为完成。

<a id="member-gfvisualactiongroup-enums-noeligiblebranchpolicy"></a>

### `NoEligibleBranchPolicy`

- API：`public`
- 首次版本：`unreleased`

```gdscript
enum NoEligibleBranchPolicy {
	## 以未参与执行的跳过结算，普通队列继续。
	SKIP,
	## 报告 no_eligible_branch 失败，交给外层编排处理。
	FAIL,
}
```

竞速没有可执行分支时的结果，适用于 FIRST_COMPLETED 和 FIRST_SUCCESS。

## 属性

<a id="member-gfvisualactiongroup-properties-actions"></a>

### `actions`

- API：`public`
- 首次版本：`11.0.0`

```gdscript
var actions: Array[Object] = []
```

包含的子动作列表。execute() 会冻结当前列表供本轮使用，运行期修改只影响下一轮； 并行计划不接受重复的同一动作实例。

结构：

- `actions`: Array，元素为 GFVisualAction 或实现 execute() 协议的动作对象。

<a id="member-gfvisualactiongroup-properties-is_parallel"></a>

### `is_parallel`

- API：`public`

```gdscript
var is_parallel: bool = true
```

是否并行执行。为 true 时，并行触发所有子动作并按 parallel_completion_policy 完成； 为 false 时，按数组顺序依次执行并等待各自完成。

<a id="member-gfvisualactiongroup-properties-parallel_completion_policy"></a>

### `parallel_completion_policy`

- API：`public`
- 首次版本：`3.24.0`

```gdscript
var parallel_completion_policy: ParallelCompletionPolicy = ParallelCompletionPolicy.WAIT_FOR_ALL
```

并行动作组完成策略。

<a id="member-gfvisualactiongroup-properties-no_eligible_branch_policy"></a>

### `no_eligible_branch_policy`

- API：`public`
- 首次版本：`unreleased`

```gdscript
var no_eligible_branch_policy: NoEligibleBranchPolicy = NoEligibleBranchPolicy.SKIP
```

竞速输入为空或所有候选都不适用时的处理方式。本轮启动时捕获该设置。

<a id="member-gfvisualactiongroup-properties-remaining_owner"></a>

### `remaining_owner`

- API：`public`
- 首次版本：`unreleased`

```gdscript
var remaining_owner: GFActionExecutionOwner
```

显式接管竞速剩余分支的所有者。串行后继可与已接管的分支独立运行；其余落败分支收到取消请求并须交还写入权。

## 方法

<a id="member-gfvisualactiongroup-methods-add"></a>

### `add`

- API：`public`
- 首次版本：`1.3.0`

```gdscript
func add(action: Object) -> void:
```

添加一个子动作。缺失的动作保留为无效分支，本轮执行时报告 invalid_action。

参数：

| 名称 | 说明 |
|---|---|
| `action` | 动作对象。 |

<a id="member-gfvisualactiongroup-methods-execute"></a>

### `execute`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func execute() -> GFActionExecution:
```

启动本轮组合并返回其独立执行句柄。

返回：可查询的组合执行结果。

<a id="member-gfvisualactiongroup-methods-cancel"></a>

### `cancel`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func cancel() -> void:
```

请求取消当前组合。

<a id="member-gfvisualactiongroup-methods-pause"></a>

### `pause`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func pause() -> void:
```

暂停当前组合。

<a id="member-gfvisualactiongroup-methods-resume"></a>

### `resume`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func resume() -> void:
```

恢复当前组合。

<a id="member-gfvisualactiongroup-methods-finish"></a>

### `finish`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func finish() -> void:
```

请求落实有限终点当前组合。
