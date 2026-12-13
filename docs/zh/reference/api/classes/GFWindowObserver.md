# GFWindowObserver

[API Reference](../index.md) / [Standard](../standard.md) / [类索引](index.md)

- 路径：`addons/gf/standard/utilities/display/gf_window_observer.gd`
- 模块：`Standard`
- 继承：`RefCounted`
- API：`public`
- 类别：运行时服务 (`runtime_service`)
- 首次版本：`unreleased`

主线程按窗口共享采样和订阅，可早于 Gf 初始化使用。

## 成员概览

| 类型 | 名称 | 签名 |
|---|---|---|
| 方法 | [`subscribe`](#member-gfwindowobserver-methods-subscribe) | `static func subscribe( window: Window, owner: Node, callback: Callable ) -> GFLifetimeSubscription:` |
| 方法 | [`snapshot`](#member-gfwindowobserver-methods-snapshot) | `static func snapshot(window: Window) -> Dictionary:` |
| 方法 | [`invalidate`](#member-gfwindowobserver-methods-invalidate) | `static func invalidate(window: Window) -> void:` |

## 方法

<a id="member-gfwindowobserver-methods-subscribe"></a>

### `subscribe`

- API：`public`
- 首次版本：`unreleased`

```gdscript
static func subscribe( window: Window, owner: Node, callback: Callable ) -> GFLifetimeSubscription:
```

每窗只连接一次 size_changed。订阅后用 snapshot 读取初值，后续变化在下一帧合并通知。

参数：

| 名称 | 说明 |
|---|---|
| `window` | 已入树的目标窗口。 |
| `owner` | 已入树的使用者，退出时自动取消。 |
| `callback` | 接收一份独立快照的同步回调。 |

返回：重复订阅返回同一令牌。无效输入返回 null。隐藏而不退树时主动 cancel。

结构：

- `callback`: Callable(snapshot: Dictionary) -> void。字段同 snapshot()。

<a id="member-gfwindowobserver-methods-snapshot"></a>

### `snapshot`

- API：`public`
- 首次版本：`unreleased`

```gdscript
static func snapshot(window: Window) -> Dictionary:
```

返回当前已提交样本，不同步触发新的窗口读取。

参数：

| 名称 | 说明 |
|---|---|
| `window` | 当前有订阅的窗口。 |

返回：首次绑定时记录首次有效样本。未绑定时返回 ok 为 false。

结构：

- `return`: Dictionary，绑定后含 ok、revision、first、current、last_valid。三个样本均为 GFWindowLayout.measure 的结果或空字典。

<a id="member-gfwindowobserver-methods-invalidate"></a>

### `invalidate`

- API：`public`
- 首次版本：`unreleased`

```gdscript
static func invalidate(window: Window) -> void:
```

窗口几何以外的系统边距或项目策略变化时，请求一次合并通知。

参数：

| 名称 | 说明 |
|---|---|
| `window` | 已订阅的窗口。 |
