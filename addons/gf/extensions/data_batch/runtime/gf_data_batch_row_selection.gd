## GFDataBatchRowSelection: 同步行查询的独立结果。行号沿用来源的物理布局，长期记录应映射为项目稳定身份。
## [br]
## @api public
## [br]
## @category value_object
## [br]
## @since unreleased
class_name GFDataBatchRowSelection
extends RefCounted


# --- 公共变量 ---

## 成功（含空结果）为 OK。形状或上限错误为 ERR_INVALID_PARAMETER，行或键非法为 ERR_INVALID_DATA，工作预算或分配不足为 ERR_OUT_OF_MEMORY，原生协议失配为 FAILED。
## [br]
## @api public
## [br]
## @since unreleased
var error: Error = OK

## 成员与关系查询返回候选物理行，配额查询返回紧凑输入的行下标。调用方独立持有此列，失败时为空。
## [br]
## @api public
## [br]
## @since unreleased
var rows: PackedInt32Array = PackedInt32Array()

## 仅分组查询成功时含组数加一项。第 g 组占 rows 中的半开区间 [offsets[g], offsets[g + 1])。
## [br]
## @api public
## [br]
## @since unreleased
var offsets: PackedInt32Array = PackedInt32Array()


# --- 私有变量 ---

## 由执行器标记本次成功查询的来源修订，仅供同一扩展检查结果有效性。
## [br]
## @api framework_internal
var _source_revision: RefCounted = null


# --- 框架内部方法 ---

## 由查询执行器按字段比较来源身份，校验过程无需向结果对象派发回调。
## [br]
## @api framework_internal
## [br]
## @param selection: 待检查的结果。
## [br]
## @param revision: 查询执行器当前的来源修订。
## [br]
## @return: 修订对象相同时为 true。
static func _has_source(selection: GFDataBatchRowSelection, revision: RefCounted) -> bool:
	return selection._source_revision == revision
