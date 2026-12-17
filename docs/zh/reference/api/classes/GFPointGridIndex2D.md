# GFPointGridIndex2D

[API Reference](../index.md) / [Standard](../standard.md) / [类索引](index.md)

- 路径：`addons/gf/standard/utilities/spatial/gf_point_grid_index_2d.gd`
- 模块：`Standard`
- 继承：`RefCounted`
- API：`public`
- 类别：运行时服务 (`runtime_service`)
- 首次版本：`13.0.0`

为两列有符号 32 位整数坐标同步建立规则网格，查询闭区间覆盖的原行号。 只生成候选。坐标、索引成员或原行号映射变化时应重建或清除。仅业务资格变化时可复用索引，调用方按最新资格精确过滤。单实例串行使用，不持有输入列。

## 成员概览

| 类型 | 名称 | 签名 |
|---|---|---|
| 常量 | [`DEFAULT_INDEX_BYTES`](#member-gfpointgridindex2d-constants-default_index_bytes) | `const DEFAULT_INDEX_BYTES: int = 32 * 1024 * 1024` |
| 常量 | [`SCAN_REQUIRED`](#member-gfpointgridindex2d-constants-scan_required) | `const SCAN_REQUIRED: int = -1` |
| 常量 | [`INVALID_QUERY`](#member-gfpointgridindex2d-constants-invalid_query) | `const INVALID_QUERY: int = -2` |
| 方法 | [`clear`](#member-gfpointgridindex2d-methods-clear) | `func clear() -> void:` |
| 方法 | [`rebuild`](#member-gfpointgridindex2d-methods-rebuild) | `func rebuild( xs: PackedInt32Array, ys: PackedInt32Array, cell_size: int, max_index_bytes: int = DEFAULT_INDEX_BYTES ) -> Error:` |
| 方法 | [`count_candidates`](#member-gfpointgridindex2d-methods-count_candidates) | `func count_candidates(center: Vector2i, radius: int) -> int:` |
| 方法 | [`query_into`](#member-gfpointgridindex2d-methods-query_into) | `func query_into( center: Vector2i, radius: int, output: PackedInt32Array ) -> int:` |
| 方法 | [`get_index_bytes`](#member-gfpointgridindex2d-methods-get_index_bytes) | `func get_index_bytes() -> int:` |

## 常量

<a id="member-gfpointgridindex2d-constants-default_index_bytes"></a>

### `DEFAULT_INDEX_BYTES`

- API：`public`
- 首次版本：`13.0.0`

```gdscript
const DEFAULT_INDEX_BYTES: int = 32 * 1024 * 1024
```

默认索引数值载荷上限，包含重建所需的行格号暂存列。

<a id="member-gfpointgridindex2d-constants-scan_required"></a>

### `SCAN_REQUIRED`

- API：`public`
- 首次版本：`13.0.0`

```gdscript
const SCAN_REQUIRED: int = -1
```

索引不可用或输出容量不足时建议直接扫描原列。

<a id="member-gfpointgridindex2d-constants-invalid_query"></a>

### `INVALID_QUERY`

- API：`public`
- 首次版本：`13.0.0`

```gdscript
const INVALID_QUERY: int = -2
```

查询半径无效。

## 方法

<a id="member-gfpointgridindex2d-methods-clear"></a>

### `clear`

- API：`public`
- 首次版本：`13.0.0`

```gdscript
func clear() -> void:
```

清除索引和暂存列。之后查询返回 SCAN_REQUIRED，直到下次重建成功。

<a id="member-gfpointgridindex2d-methods-rebuild"></a>

### `rebuild`

- API：`public`
- 首次版本：`13.0.0`

```gdscript
func rebuild( xs: PackedInt32Array, ys: PackedInt32Array, cell_size: int, max_index_bytes: int = DEFAULT_INDEX_BYTES ) -> Error:
```

批量重建。开始时旧索引立即失效，失败后不会返回旧行号。空列可成功建表。

参数：

| 名称 | 说明 |
|---|---|
| `xs` | 按原行号排列的 X 坐标。 |
| `ys` | 同长度同顺序的 Y 坐标。 |
| `cell_size` | 正整数格边长，格线以世界坐标零点为基准。 |
| `max_index_bytes` | 索引与暂存列的数值载荷上限，不含输入、调用方输出和分配器开销。 |

返回：OK 表示已建表，参数错误返回 ERR_INVALID_PARAMETER，跨度或载荷超限返回 ERR_OUT_OF_MEMORY，调用方可直接扫描。

<a id="member-gfpointgridindex2d-methods-count_candidates"></a>

### `count_candidates`

- API：`public`
- 首次版本：`13.0.0`

```gdscript
func count_candidates(center: Vector2i, radius: int) -> int:
```

查询覆盖格内的候选数，不枚举行号。项目可先按实际数量决定是否直接扫描。

参数：

| 名称 | 说明 |
|---|---|
| `center` | 整数查询中心。 |
| `radius` | 非负半径，两轴都包含两侧端点。 |

返回：候选数、SCAN_REQUIRED 或 INVALID_QUERY。

<a id="member-gfpointgridindex2d-methods-query_into"></a>

### `query_into`

- API：`public`
- 首次版本：`13.0.0`

```gdscript
func query_into( center: Vector2i, radius: int, output: PackedInt32Array ) -> int:
```

按格 Y、格 X、原行号升序写入候选。只写返回数量对应的前缀，尾部不变。

参数：

| 名称 | 说明 |
|---|---|
| `center` | 整数查询中心。 |
| `radius` | 非负半径。按闭区间外接方框覆盖的格取候选，精确距离由调用方复核。 |
| `output` | 调用方预分配的行号缓冲，不能与仍需使用的坐标列共用。长度也是本次可接受的候选上限。 |

返回：成功返回写入数。容量不足或无有效索引返回 SCAN_REQUIRED，负半径返回 INVALID_QUERY。负值时不写入。

<a id="member-gfpointgridindex2d-methods-get_index_bytes"></a>

### `get_index_bytes`

- API：`public`
- 首次版本：`13.0.0`

```gdscript
func get_index_bytes() -> int:
```

获取当前索引及重建暂存列的数值载荷字节数。

返回：三个 PackedInt32Array 的逻辑字节总数。
