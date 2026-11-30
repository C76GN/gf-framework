# GFDataBatchRowSelection

[API Reference](../index.md) / [Data Batch](../extensions-data-batch.md) / [类索引](index.md)

- 路径：`addons/gf/extensions/data_batch/runtime/gf_data_batch_row_selection.gd`
- 模块：`Data Batch`
- 继承：`RefCounted`
- API：`public`
- 类别：值对象 (`value_object`)
- 首次版本：`unreleased`

同步行查询的独立结果。行号沿用来源的物理布局，长期记录应映射为项目稳定身份。

## 成员概览

| 类型 | 名称 | 签名 |
|---|---|---|
| 属性 | [`error`](#member-gfdatabatchrowselection-properties-error) | `var error: Error = OK` |
| 属性 | [`rows`](#member-gfdatabatchrowselection-properties-rows) | `var rows: PackedInt32Array = PackedInt32Array()` |
| 属性 | [`offsets`](#member-gfdatabatchrowselection-properties-offsets) | `var offsets: PackedInt32Array = PackedInt32Array()` |

## 属性

<a id="member-gfdatabatchrowselection-properties-error"></a>

### `error`

- API：`public`
- 首次版本：`unreleased`

```gdscript
var error: Error = OK
```

成功（含空结果）为 OK。形状或上限错误为 ERR_INVALID_PARAMETER，行或键非法为 ERR_INVALID_DATA，工作预算或分配不足为 ERR_OUT_OF_MEMORY，原生协议失配为 FAILED。

<a id="member-gfdatabatchrowselection-properties-rows"></a>

### `rows`

- API：`public`
- 首次版本：`unreleased`

```gdscript
var rows: PackedInt32Array = PackedInt32Array()
```

成员与关系查询返回候选物理行，配额查询返回紧凑输入的行下标。调用方独立持有此列，失败时为空。

<a id="member-gfdatabatchrowselection-properties-offsets"></a>

### `offsets`

- API：`public`
- 首次版本：`unreleased`

```gdscript
var offsets: PackedInt32Array = PackedInt32Array()
```

仅分组查询成功时含组数加一项。第 g 组占 rows 中的半开区间 [offsets[g], offsets[g + 1])。
