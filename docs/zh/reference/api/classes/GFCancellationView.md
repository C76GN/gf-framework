# GFCancellationView

[API Reference](../index.md) / [Kernel](../kernel.md) / [类索引](index.md)

- 路径：`addons/gf/kernel/core/gf_cancellation_view.gd`
- 模块：`Kernel`
- 继承：`RefCounted`
- API：`public`
- 类别：协议与扩展点 (`protocol`)
- 首次版本：`unreleased`

供预算和纯数据复制在工作检查点轮询的只读取消状态。 实现应保留首次取消原因和时间，不向读取者授予取消权。跨线程读取需要实现明确保证线程安全。 需要订阅取消信号或读取附加元数据时使用 [GFCancellationToken]。

## 成员概览

| 类型 | 名称 | 签名 |
|---|---|---|
| 方法 | [`is_cancel_requested`](#member-gfcancellationview-methods-is_cancel_requested) | `func is_cancel_requested() -> bool` |
| 方法 | [`get_cancel_reason`](#member-gfcancellationview-methods-get_cancel_reason) | `func get_cancel_reason() -> StringName` |
| 方法 | [`get_cancel_requested_msec`](#member-gfcancellationview-methods-get_cancel_requested_msec) | `func get_cancel_requested_msec() -> int` |

## 方法

<a id="member-gfcancellationview-methods-is_cancel_requested"></a>

### `is_cancel_requested`

- API：`public`
- 首次版本：`unreleased`

```gdscript
@abstract
func is_cancel_requested() -> bool
```

查询是否收到取消请求，已取消的视图不会恢复为未取消。

返回：已请求取消时返回 true。

<a id="member-gfcancellationview-methods-get_cancel_reason"></a>

### `get_cancel_reason`

- API：`public`
- 首次版本：`unreleased`

```gdscript
@abstract
func get_cancel_reason() -> StringName
```

读取首次取消的原因。

返回：提供者定义的稳定名称，未取消时为空。

<a id="member-gfcancellationview-methods-get_cancel_requested_msec"></a>

### `get_cancel_requested_msec`

- API：`public`
- 首次版本：`unreleased`

```gdscript
@abstract
func get_cancel_requested_msec() -> int
```

读取首次取消的单调时钟时间。

返回：请求时的 Time.get_ticks_msec()，未取消时为 0。请用 is_cancel_requested() 判断是否取消。
