# GFNetworkPacketSimulator

[API Reference](../index.md) / [Network](../extensions-network.md) / [类索引](index.md)

- 路径：`addons/gf/extensions/network/simulation/gf_network_packet_simulator.gd`
- 模块：`Network`
- 继承：`RefCounted`
- API：`public`
- 类别：运行时服务 (`runtime_service`)
- 首次版本：`unreleased`

根据虚拟发送时刻生成可重放的单向弱网投递计划。 不接触实际套接字或消息内容。测试宿主按原始下标投递，自行推进虚拟时钟。

## 成员概览

| 类型 | 名称 | 签名 |
|---|---|---|
| 方法 | [`schedule`](#member-gfnetworkpacketsimulator-methods-schedule) | `static func schedule( sent_msec: PackedInt64Array, seed_value: int, delay_msec: int, jitter_msec: int = 0, loss_per_mille: int = 0, duplicate_per_mille: int = 0 ) -> Dictionary:` |

## 方法

<a id="member-gfnetworkpacketsimulator-methods-schedule"></a>

### `schedule`

- API：`public`
- 首次版本：`unreleased`

```gdscript
static func schedule( sent_msec: PackedInt64Array, seed_value: int, delay_msec: int, jitter_msec: int = 0, loss_per_mille: int = 0, duplicate_per_mille: int = 0 ) -> Dictionary:
```

按发送顺序独立抽取丢包、重复和每个副本的随机延迟。抖动可导致乱序，同一到达时刻保持发送顺序。

参数：

| 名称 | 说明 |
|---|---|
| `sent_msec` | 非负非递减发送时刻，最多 32768 项。 |
| `seed_value` | 确定性种子，不修改全局随机数。 |
| `delay_msec` | 固定延迟，0 至 600000 毫秒。 |
| `jitter_msec` | 在固定延迟上加减的最大抖动，0 至 600000 毫秒。实际延迟最小为零。 |
| `loss_per_mille` | 每千份消息的丢包概率，0 至 1000。 |
| `duplicate_per_mille` | 未丢弃消息额外投递一次的千分概率，0 至 1000。 |

返回：参数无效则拒绝整个计划。

结构：

- `return`: Dictionary，成功含 ok、dropped（原始下标）、deliveries（按到达时间排列的 index、copy、at_msec）。
