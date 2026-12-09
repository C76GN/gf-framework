# GFConfigRelease

[API Reference](../index.md) / [Standard](../standard.md) / [类索引](index.md)

- 路径：`addons/gf/standard/utilities/config/gf_config_release.gd`
- 模块：`Standard`
- 继承：`RefCounted`
- API：`public`
- 类别：运行时句柄 (`runtime_handle`)
- 首次版本：`unreleased`

一次固定当前配置发布清单。后续读取使用同一批次的相对路径、摘要和预算。

## 成员概览

| 类型 | 名称 | 签名 |
|---|---|---|
| 方法 | [`pin`](#member-gfconfigrelease-methods-pin) | `static func pin(current_path: String, targets: PackedStringArray = []) -> GFConfigRelease:` |
| 方法 | [`get_identity`](#member-gfconfigrelease-methods-get_identity) | `func get_identity() -> Dictionary:` |
| 方法 | [`read_artifact`](#member-gfconfigrelease-methods-read_artifact) | `func read_artifact( target: StringName, role: StringName = &"database", max_bytes: int = 67108864 ) -> Dictionary:` |

## 方法

<a id="member-gfconfigrelease-methods-pin"></a>

### `pin`

- API：`public`
- 首次版本：`unreleased`

```gdscript
static func pin(current_path: String, targets: PackedStringArray = []) -> GFConfigRelease:
```

从一次原子读取的发布目录中固定一份已提交清单。

参数：

| 名称 | 说明 |
|---|---|
| `current_path` | 发布根中的 current.json。 |
| `targets` | 指定曾一起发布的目标集合；空数组选择最近一次完整发布。目标顺序无关。 |

返回：固定的不可变批次；所选集合尚未发布或凭据无效时返回 null。只发布过子集时，省略目标返回 null。

<a id="member-gfconfigrelease-methods-get_identity"></a>

### `get_identity`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func get_identity() -> Dictionary:
```

返回已固定的批次、输入摘要与生成时间。

返回：本次读取身份。

结构：

- `return`: batch_id、input_digest、timestamp。

<a id="member-gfconfigrelease-methods-read_artifact"></a>

### `read_artifact`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func read_artifact( target: StringName, role: StringName = &"database", max_bytes: int = 67108864 ) -> Dictionary:
```

按固定批次读取并校验一个产物。

参数：

| 名称 | 说明 |
|---|---|
| `target` | 消费方名称。 |
| `role` | database 或 accessor。 |
| `max_bytes` | 单产物最大字节数。 |

返回：读取结果。

结构：

- `return`: ok、error 或 bytes、destination、sha256。
