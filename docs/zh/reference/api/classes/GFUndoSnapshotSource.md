# GFUndoSnapshotSource

[API Reference](../index.md) / [Standard](../standard.md) / [类索引](index.md)

- 路径：`addons/gf/standard/command/gf_undo_snapshot_source.gd`
- 模块：`Standard`
- 继承：`RefCounted`
- API：`public`
- 类别：运行时句柄 (`runtime_handle`)
- 首次版本：`13.0.0`

跨帧捕获的独占输入。交出整个无环图及其嵌套引用的写权限，收回前调用方不得再通过任何别名写入。

## 成员概览

| 类型 | 名称 | 签名 |
|---|---|---|
| 方法 | [`take_exclusive`](#member-gfundosnapshotsource-methods-take_exclusive) | `static func take_exclusive(data: Variant) -> GFUndoSnapshotSource:` |
| 方法 | [`reclaim`](#member-gfundosnapshotsource-methods-reclaim) | `func reclaim() -> Variant:` |
| 方法 | [`is_released`](#member-gfundosnapshotsource-methods-is_released) | `func is_released() -> bool:` |

## 方法

<a id="member-gfundosnapshotsource-methods-take_exclusive"></a>

### `take_exclusive`

- API：`public`
- 首次版本：`13.0.0`

```gdscript
static func take_exclusive(data: Variant) -> GFUndoSnapshotSource:
```

交出整张图的独占写权限，直到 reclaim() 前禁止通过保留的根或嵌套别名编辑。

参数：

| 名称 | 说明 |
|---|---|
| `data` | 由调用方保证独占的输入。不会在接管时遍历、冻结或深拷贝。 |

返回：可供一次捕获使用的独占来源。

结构：

- `data`: Exclusive pure graph including all keys, values and packed arrays.

<a id="member-gfundosnapshotsource-methods-reclaim"></a>

### `reclaim`

- API：`public`
- 首次版本：`13.0.0`

```gdscript
func reclaim() -> Variant:
```

先撤销读取资格，再把整张图交还调用方。重复收回返回 null。

返回：最初移交的数据。

结构：

- `return`: Original graph or null after release.

<a id="member-gfundosnapshotsource-methods-is_released"></a>

### `is_released`

- API：`public`
- 首次版本：`13.0.0`

```gdscript
func is_released() -> bool:
```

查询独占输入是否已收回。

返回：收回后为 true。
