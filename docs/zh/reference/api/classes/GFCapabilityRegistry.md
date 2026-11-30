# GFCapabilityRegistry

[API Reference](../index.md) / [Capability](../extensions-capability.md) / [类索引](index.md)

- 路径：`addons/gf/extensions/capability/core/gf_capability_registry.gd`
- 模块：`Capability`
- 继承：`GFUtility`
- API：`public`
- 类别：协议与扩展点 (`protocol`)
- 首次版本：`unreleased`

场景容器借助登记凭证管理子能力的抽象架构协议。

## 成员概览

| 类型 | 名称 | 签名 |
|---|---|---|
| 方法 | [`register_scene_child`](#member-gfcapabilityregistry-methods-register_scene_child) | `func register_scene_child( receiver: Node, child: Node, capability_type: Script, renew_existing: bool = true ) -> RefCounted` |
| 方法 | [`unregister_scene_child`](#member-gfcapabilityregistry-methods-unregister_scene_child) | `func unregister_scene_child( receiver: Node, capability_type: Script, registration: RefCounted ) -> void` |

## 方法

<a id="member-gfcapabilityregistry-methods-register_scene_child"></a>

### `register_scene_child`

- API：`public`
- 首次版本：`unreleased`

```gdscript
@abstract
func register_scene_child( receiver: Node, child: Node, capability_type: Script, renew_existing: bool = true ) -> RefCounted
```

登记场景子节点并返回本次登记的唯一凭证。同一实例再次显式登记会撤销旧凭证。

参数：

| 名称 | 说明 |
|---|---|
| `receiver` | 子能力所属的节点。 |
| `child` | 场景容器持有的子能力。 |
| `capability_type` | 子能力的登记键。 |
| `renew_existing` | 默认为 true，再次登记时换发凭证。容器扫描传 false，已有持票人时须保留原凭证并返回 null。 |

返回：调用方应归还的凭证。已有其他持票人且未请求换发，或子能力未由本服务登记时返回 null。

<a id="member-gfcapabilityregistry-methods-unregister_scene_child"></a>

### `unregister_scene_child`

- API：`public`
- 首次版本：`unreleased`

```gdscript
@abstract
func unregister_scene_child( receiver: Node, capability_type: Script, registration: RefCounted ) -> void
```

只注销与凭证匹配的登记，同一实例以新凭证再次登记后旧凭证失效。

参数：

| 名称 | 说明 |
|---|---|
| `receiver` | 子能力所属的节点。 |
| `capability_type` | 已登记的子能力键。 |
| `registration` | register_scene_child() 发放的凭证。 |
