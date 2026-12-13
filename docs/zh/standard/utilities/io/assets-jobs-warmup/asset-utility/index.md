# 异步资源加载与缓存

## 图片头与内存预览

`GFImageHeader.read_file(path, options)` 和 `GFImageHeader.probe(bytes, offset, length, options)` 可在分配像素前读取 PNG 或 JPEG 编码尺寸。内存区间的长度为 -1 时读到末尾。默认文件限额 64 MiB，扫描前缀 1 MiB，单边 65536，像素总数 67108864。`status` 分别返回 `ok`、`io`、`truncated`、`invalid`、`budget` 或 `unsupported`。成功仅说明尺寸可读，JPEG 方向和实际解码由调用方处理。

```gdscript
var header := GFImageHeader.probe(png)
if header.status == &"ok" and header.format == &"png":
	var preview := GFPngPreview.load_preview_bytes(
		png,
		256,
		{ "max_full_decode_bytes": 33554432 }
	)
	if preview.status == &"ok":
		display_rgba(preview.size, preview.rgba8)
```

内存 PNG 走预算内完整解码。`allow_full_decode = false` 返回 `unsupported`。文件路径可复用原生按行后端。取消、损坏、尺寸超限和内存超限均应直接结束。解码预算用于拒绝大图，不能作为 GPU 或进程峰值内存上限。


`GFAssetUtility` 通过每消费者独立的 `GFAssetLoadOperation` 和贯穿请求/句柄的 `GFAssetScope` 统一处理 `ResourceLoader` 请求、并发加载合并、缓存、取消、资源句柄和资源分组；底层 threaded request 由显式注入的 `GFResourceBroker` admission。需要把一组资源预热清单保存成项目资源时，可以用 `GFAssetPreloadPlan` 描述路径、分组、pin 策略和加载约束，再交给 `GFAssetUtility.preload_plan_async()` 执行。需要把加载状态传给 UI、日志或项目自定义资源流程时，可以用 `GFResourceLoadState` 表达资源键、路径、状态、进度、错误、资源身份和弱/强引用模式。

## 阅读入口

- [异步加载与 LRU 缓存](async-cache.md)：按需加载资源、缓存命中、并发请求合并、`type_hint` 和 LRU 上限。
- [共享 Resource Broker](../resource-broker.md)：显式注入、消费者 Lease、有界 admission、跨 Utility 复用和 drain。
- [取消与诊断](cancel-diagnostics.md)：取消语义、迟到结果处理和 `get_debug_snapshot()`。
- [资源句柄与分组预热](handles-groups.md)：`GFAssetScope`、`GFAssetHandle`、owner 释放、缓存 pin、`GFAssetPreloadPlan` 和资源分组预加载。
- [显式 Live Asset Slot](live-asset-slot.md)：`GFAssetSlot`、稳定资源身份、受控替换、generation 与终态释放。
- [通用资源注册表](resource-registry.md)：`GFResourceRegistry`、稳定资源 ID、字段索引、同步加载和与 `GFAssetUtility` 的显式衔接。
- [资产目录与素材库底座](asset-catalog.md)：`GFAssetCatalog`、资产条目、source provider 汇聚、标签/分类查询和素材库索引边界。
- [资源解析器](resource-resolver.md)：`GFResourceResolverUtility`、资源键解析、provider 覆盖链、直接路径回退和 AssetUtility 衔接。
- [资源图、脚本结构、变体、Feature 重映射、Patch、Artifact 与导入计划](resource-graph-variants-artifacts.md)：`GFResourceGraphScanner`、`GFScriptStructureTools`、`GFResourceVariantProvider`、`GFResourceFeatureRemapTools`、`GFResourcePropertyPatch`、`GFRawResourceArtifact` 和 `GFImportPlan`。

## 资源状态快照

`GFResourceLoadState` 不发起加载请求，也不替代 `GFAssetHandle`。它只是一个可复制的状态对象，适合把“请求中、加载中、已加载、失败、释放、过期”这些状态交给 UI、诊断面板或项目侧资源队列。`duplicate_state()` 保留状态、进度、错误与引用模式；即使仍持有旧资源，也不会把失败、过期或加载中的副本改成加载成功：

```gdscript
var state := GFResourceLoadState.new()
state.configure(&"ui.inventory.icon", "res://ui/icons/inventory.png")
state.mark_requested({ "group": "ui" })
state.mark_loading(0.4)

var resource := await load_icon_async()
state.mark_loaded(resource)

var snapshot := state.to_dictionary()
```

`to_dictionary()` 会包含 `resource_identity`，其中记录 raw path、canonical path、`uid://`、scheme、extension、cache key 和存在性。需要单独读取身份时调用 `get_resource_identity()`；`GFResourceIdentity` 不加载资源，也不替代注册表、resolver 或内容包 manifest，但 `GFAssetUtility` 缓存、`GFResourceResolverUtility` 解析报告、`GFResourceRegistry` 条目导出和场景预加载图谱都会用它的 `cache_key` 消除 `res://` / `uid://` / canonical path 混用导致的重复身份。

默认引用模式是弱引用，状态对象不会为了展示进度而延长资源生命周期。确实需要状态对象持有资源时，配置 `REFERENCE_STRONG`；释放或过期时调用 `mark_released()` / `mark_stale()`，不要让状态字典成为隐式缓存策略。

## 使用边界

`GFAssetUtility` 管理 `ResourceLoader` 请求、消费者终态、scope 句柄与内存缓存；不负责实例化节点或远程下载。请求终态和物理 drain 分离；scope 关闭撤销 GF 资格，但不销毁外部保存的原始 Resource 引用。


## 大图预览

`GFPngPreview.load_preview(path, 768, {"max_source_pixels": 16777216, "allow_full_decode": false})` 返回 `status`。成功时包含源尺寸、实际尺寸、独立的 RGBA8 字节及所用后端。可在工作线程生成预览，在展示线程检查请求仍然有效后创建纹理。可用 `cancellation_token` 撤销结果。

文件与内存预览都支持直接传入整数预算，也支持从 JSON 读取的等值数值。预览入口统一读取 `max_file_bytes`、`max_source_pixels` 和 `max_full_decode_bytes`，只将前两项转换后的整数交给图片头探测器。单独调用 `GFImageHeader` 时，预算仍须为正整数类型。

Windows x86-64 会先检查原生扩展是否提供经过工作线程验收的静态入口。缺少入口时直接按完整解码预算选择可移植后端。原生入口可以并发调用，对 8 位非交错 RGB/RGBA PNG 按行解码；透明色标记、调色板等格式由可移植后端处理。可移植完整解码受 `max_full_decode_bytes`、输入大小和源像素上限约束。缓存淘汰、细节升级和纹理上传由项目负责。
