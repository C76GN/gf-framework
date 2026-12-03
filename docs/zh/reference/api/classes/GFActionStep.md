# GFActionStep

[API Reference](../index.md) / [Action Queue](../extensions-action-queue.md) / [类索引](index.md)

- 路径：`addons/gf/extensions/action_queue/core/gf_action_step.gd`
- 模块：`Action Queue`
- 继承：`RefCounted`
- API：`public`
- 类别：值对象 (`value_object`)
- 首次版本：`unreleased`

描述一次表现编排的等待条件、有限时限和恢复动作。

## 成员概览

| 类型 | 名称 | 签名 |
|---|---|---|
| 枚举 | [`AdvancePolicy`](#member-gfactionstep-enums-advancepolicy) | `enum AdvancePolicy` |
| 枚举 | [`TimeoutPolicy`](#member-gfactionstep-enums-timeoutpolicy) | `enum TimeoutPolicy` |
| 属性 | [`action`](#member-gfactionstep-properties-action) | `var action: Object` |
| 属性 | [`advance_policy`](#member-gfactionstep-properties-advance_policy) | `var advance_policy: AdvancePolicy = AdvancePolicy.WAIT_FOR_COMPLETION` |
| 属性 | [`timeout_seconds`](#member-gfactionstep-properties-timeout_seconds) | `var timeout_seconds: float = 30.0` |
| 属性 | [`use_real_time`](#member-gfactionstep-properties-use_real_time) | `var use_real_time: bool = false` |
| 属性 | [`timeout_policy`](#member-gfactionstep-properties-timeout_policy) | `var timeout_policy: TimeoutPolicy = TimeoutPolicy.STOP` |
| 属性 | [`fallback_action`](#member-gfactionstep-properties-fallback_action) | `var fallback_action: Object` |
| 属性 | [`recovery_timeout_seconds`](#member-gfactionstep-properties-recovery_timeout_seconds) | `var recovery_timeout_seconds: float = 30.0` |
| 属性 | [`owner`](#member-gfactionstep-properties-owner) | `var owner: GFActionExecutionOwner` |
| 方法 | [`after_start`](#member-gfactionstep-methods-after_start) | `static func after_start(p_action: Object, p_owner: GFActionExecutionOwner) -> GFActionStep:` |

## 枚举

<a id="member-gfactionstep-enums-advancepolicy"></a>

### `AdvancePolicy`

- API：`public`
- 首次版本：`unreleased`

```gdscript
enum AdvancePolicy {
	## 动作成功完成后继续。
	WAIT_FOR_COMPLETION,
	## 启动成功后把仍在运行的执行交给指定所有者。
	CONTINUE_AFTER_START,
}
```

允许编排进入下一步的条件。

<a id="member-gfactionstep-enums-timeoutpolicy"></a>

### `TimeoutPolicy`

- API：`public`
- 首次版本：`unreleased`

```gdscript
enum TimeoutPolicy {
	## 终止正常链路并报告超时。
	STOP,
	## 旧动作在恢复预算内交还写入权后，记录超时跳过并继续。
	SKIP_AND_CONTINUE,
	## 取得写入权后启动一次兜底动作。
	FALLBACK,
}
```

本步骤等待超时后的恢复方式。

## 属性

<a id="member-gfactionstep-properties-action"></a>

### `action`

- API：`public`
- 首次版本：`unreleased`

```gdscript
var action: Object
```

动作定义，每次启动必须返回 GFActionExecution。

<a id="member-gfactionstep-properties-advance_policy"></a>

### `advance_policy`

- API：`public`
- 首次版本：`unreleased`

```gdscript
var advance_policy: AdvancePolicy = AdvancePolicy.WAIT_FOR_COMPLETION
```

进入下一步的条件。

<a id="member-gfactionstep-properties-timeout_seconds"></a>

### `timeout_seconds`

- API：`public`
- 首次版本：`unreleased`

```gdscript
var timeout_seconds: float = 30.0
```

本次等待的有限超时秒数。

<a id="member-gfactionstep-properties-use_real_time"></a>

### `use_real_time`

- API：`public`
- 首次版本：`unreleased`

```gdscript
var use_real_time: bool = false
```

启用时按实际时间计时，关闭时按游戏时间计时。

<a id="member-gfactionstep-properties-timeout_policy"></a>

### `timeout_policy`

- API：`public`
- 首次版本：`unreleased`

```gdscript
var timeout_policy: TimeoutPolicy = TimeoutPolicy.STOP
```

超时后的恢复方式。

<a id="member-gfactionstep-properties-fallback_action"></a>

### `fallback_action`

- API：`public`
- 首次版本：`unreleased`

```gdscript
var fallback_action: Object
```

超时后用来落实项目终点的一次兜底动作。

<a id="member-gfactionstep-properties-recovery_timeout_seconds"></a>

### `recovery_timeout_seconds`

- API：`public`
- 首次版本：`unreleased`

```gdscript
var recovery_timeout_seconds: float = 30.0
```

普通等待步骤须使用有限正数，默认 30 秒。竞速锁定赢家后用于停写交接。主动作超时时，停写和执行兜底共用这份预算。

<a id="member-gfactionstep-properties-owner"></a>

### `owner`

- API：`public`
- 首次版本：`unreleased`

```gdscript
var owner: GFActionExecutionOwner
```

接管启动后仍在运行的执行的项目作用域。

## 方法

<a id="member-gfactionstep-methods-after_start"></a>

### `after_start`

- API：`public`
- 首次版本：`unreleased`

```gdscript
static func after_start(p_action: Object, p_owner: GFActionExecutionOwner) -> GFActionStep:
```

创建由指定作用域接管的启动后继续步骤。

参数：

| 名称 | 说明 |
|---|---|
| `p_action` | 要启动的表现动作。 |
| `p_owner` | 项目持有的执行作用域。 |

返回：已配置的步骤。
