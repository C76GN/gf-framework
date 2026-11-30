# GFProjectileBodyAdapter

[API Reference](../index.md) / [Combat](../extensions-combat.md) / [类索引](index.md)

- 路径：`addons/gf/extensions/combat/projectiles/gf_projectile_body_adapter.gd`
- 模块：`Combat`
- 继承：`Resource`
- API：`public`
- 类别：资源定义 (`resource_definition`)
- 首次版本：`unreleased`

投射物运动体的抽象基类。GFProjectileBodyAdapter2D 和 GFProjectileBodyAdapter3D 提供对应维度的运动结果。

## 成员概览

| 类型 | 名称 | 签名 |
|---|---|---|
| 方法 | [`validate_root`](#member-gfprojectilebodyadapter-methods-validate_root) | `func validate_root(root: Node) -> Error:` |
| 方法 | [`stop`](#member-gfprojectilebodyadapter-methods-stop) | `func stop(root: Node) -> RefCounted` |
| 方法 | [`_validate_root`](#member-gfprojectilebodyadapter-methods-_validate_root) | `func _validate_root(_root: Node) -> Variant:` |

## 方法

<a id="member-gfprojectilebodyadapter-methods-validate_root"></a>

### `validate_root`

- API：`public`
- 首次版本：`11.0.0`

```gdscript
func validate_root(root: Node) -> Error:
```

校验完整实例 root 是否由本 adapter 支持。

参数：

| 名称 | 说明 |
|---|---|
| `root` | 待驱动的完整 projectile root。 |

返回：`OK` 表示支持，否则返回确定错误码。

<a id="member-gfprojectilebodyadapter-methods-stop"></a>

### `stop`

- API：`public`
- 首次版本：`unreleased`

```gdscript
@abstract
func stop(root: Node) -> RefCounted
```

停止根节点的运动并返回本维度的结果。

参数：

| 名称 | 说明 |
|---|---|
| `root` | 要停止的实例根节点。 |

返回：运动体停止后的结果。

<a id="member-gfprojectilebodyadapter-methods-_validate_root"></a>

### `_validate_root`

- API：`protected`
- 首次版本：`11.0.0`

```gdscript
func _validate_root(_root: Node) -> Variant:
```

实现具体 root 准入规则。

参数：

| 名称 | 说明 |
|---|---|
| `_root` | 待校验 root。 |

返回：`OK` 或确定错误码。

结构：

- `return`: Variant，必须为 `Error` 整数值；其他值由公开入口收窄为 `ERR_INVALID_DATA`。
