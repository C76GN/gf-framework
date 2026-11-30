# GFProjectileRuntime

[API Reference](../index.md) / [Combat](../extensions-combat.md) / [类索引](index.md)

- 路径：`addons/gf/extensions/combat/projectiles/gf_projectile_runtime.gd`
- 模块：`Combat`
- 继承：`Node`
- API：`public`
- 类别：运行时句柄 (`runtime_handle`)
- 首次版本：`unreleased`

投射物运行节点的抽象基类。GFProjectile2D 和 GFProjectile3D 使用共用的会话与预留所有权管理。

## 成员概览

| 类型 | 名称 | 签名 |
|---|---|---|
| 方法 | [`is_active`](#member-gfprojectileruntime-methods-is_active) | `func is_active() -> bool:` |

## 方法

<a id="member-gfprojectileruntime-methods-is_active"></a>

### `is_active`

- API：`public`
- 首次版本：`11.0.0`

```gdscript
func is_active() -> bool:
```

判断 runtime 是否持有 ACTIVE session。

返回：当前 session ACTIVE 时为 true。
