# GFReportDeliveryGrant

[API Reference](../index.md) / [Kernel](../kernel.md) / [类索引](index.md)

- 路径：`addons/gf/kernel/core/gf_report_delivery_grant.gd`
- 模块：`Kernel`
- 继承：`RefCounted`
- API：`public`
- 类别：运行时句柄 (`runtime_handle`)
- 首次版本：`unreleased`

项目授予一个具体接收方和用途的可撤回发送权限，可进一步限定单份报告。

## 成员概览

| 类型 | 名称 | 签名 |
|---|---|---|
| 方法 | [`allows`](#member-gfreportdeliverygrant-methods-allows) | `func allows( receiver: Callable, purpose: StringName, report_id: String = "" ) -> bool:` |
| 方法 | [`remains_valid_for`](#member-gfreportdeliverygrant-methods-remains_valid_for) | `func remains_valid_for(receiver: Callable) -> bool:` |
| 方法 | [`revoke`](#member-gfreportdeliverygrant-methods-revoke) | `func revoke() -> void:` |

## 方法

<a id="member-gfreportdeliverygrant-methods-allows"></a>

### `allows`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func allows( receiver: Callable, purpose: StringName, report_id: String = "" ) -> bool:
```

核对项目授权的实际接收方、用途及报告标识。

参数：

| 名称 | 说明 |
|---|---|
| `receiver` | 即将取得报告的回调。 |
| `purpose` | 本次发送的用途。 |
| `report_id` | 本次报告标识。 |

返回：当前精确的接收方和用途获准时返回 true。

<a id="member-gfreportdeliverygrant-methods-remains_valid_for"></a>

### `remains_valid_for`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func remains_valid_for(receiver: Callable) -> bool:
```

确认已按用途和报告标识验收的记录仍获准交给同一接收方。

参数：

| 名称 | 说明 |
|---|---|
| `receiver` | 入队时已通过 allows 检查的接收回调。 |

返回：原授权仍有效且绑定同一接收方时为 true。

<a id="member-gfreportdeliverygrant-methods-revoke"></a>

### `revoke`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func revoke() -> void:
```

撤回本次授权。再次发送需要由项目创建新的授权。
