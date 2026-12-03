# 日志 Sink

`GFLogSink` 是日志输出 sink 基类。项目可以继承它，把 `log_entry_emitted` 同形态的结构化条目写到 JSONL、本地诊断面板、编辑器工具、远端服务、平台 SDK 或自定义运行时采集器。

通过 `add_sink()`、`remove_sink()` 和 `clear_sinks()` 管理 sink 生命周期。日志工具会在 `init()` 后调用 sink 的 `init()`，在架构每帧推进 `GFLogUtility.tick(delta)` 时转发 sink 的 `tick(delta)`，并在 `flush_sinks()` 或 `dispose()` 时转发刷新和关闭钩子。脱离 Architecture 单独使用 `GFLogUtility` 时，调用方必须自行持续调用 `tick(delta)`；无效、非有限或非正数 delta 不会推进时间状态。

## JSONL Sink

需要本地结构化日志文件时，可以直接注册 `GFJsonLineLogSink`。默认路径为空时，它会根据当前 `.log` 文件派生同名 `.jsonl` 文件；每一行都是独立 JSON 对象，适合诊断工具、测试或离线分析读取。

```gdscript
var jsonl_sink := GFJsonLineLogSink.new()
jsonl_sink.omit_formatted_text = true
jsonl_sink.max_jsonl_files = 10
log_util.add_sink(jsonl_sink)
```

`GFJsonLineLogSink` 会把 `StringName`、`NodePath` 和非 JSON 原生值转换成稳定字符串，避免上下文里混入 Godot 对象后破坏 JSONL 文件。默认派生路径使用 `gf_log_*_sink_<instance_id>.jsonl`，每个活动 sink 都拥有独立文件，避免多个默认实例截断或交错写入同一目标；实际路径应通过 `get_file_path()` 读取，不要从主日志路径自行拼接。默认文件由 `max_jsonl_files` 单独控制保留数量；显式设置 `file_path` 时，文件命名、唯一写入者和清理策略由项目层负责。需要在诊断面板或测试里检查文件打开、写入或清理失败时，可读取 `get_debug_snapshot()`；快照只暴露路径、打开状态、最近错误和错误计数，不抛出额外错误。

内置 `.log` 文件和 `GFJsonLineLogSink` 的非零 `flush_interval_msec` 都由 `GFLogUtility.tick(delta)` 推进，因此最后一次低流量写入即使没有后续日志也会在累计间隔后 flush。`flush_immediately = true` 或间隔为 `0` 时仍在每次写入后立即 flush。

自定义 `file_path` 可以通过 `file_open_mode` 选择重复初始化时的文件策略：`TRUNCATE` 覆盖旧内容，`APPEND` 追加到旧文件末尾，`FAIL_IF_EXISTS` 在目标已存在时拒绝打开。需要保留多轮运行日志或防止测试覆盖上一轮产物时，应显式设置该策略，而不是依赖外部先删文件。

## 批量 Sink

项目用 `set_sender(receiver, grant)` 绑定接收方和 `log_batch` 用途的授权。写入、刷新和关闭时都使用当前授权。撤权后丢弃尚未交付的日志，更换接收方从新批次开始。

```gdscript
var batch_sink := GFBatchedLogSink.new()
var receiver: Callable = project_log_sender.send_batch
var grant := GFReportDeliveryGrant.new(receiver, &"log_batch")
batch_sink.set_sender(receiver, grant)
log_util.add_sink(batch_sink)
```

接收方返回包含 `ok: bool` 的字典，可附 `accepted: int` 和 `error: String`。`accepted` 从本次实际收到的第一条记录开始计数。未确认的记录携带原来源授权按序放回队首。

接收方在发送回调里写入日志或调用 `flush()` 时，sink 会记住刷新请求。当前批次得到确认后继续逐批验证授权。持续产生新日志时，剩余刷新会让到后续帧，关闭定时刷新也能送出。确认数为零或发送失败时停止，未确认的记录仍排在新日志之前。后续重试继续检查原批次的授权。

非零 `flush_interval_msec` 由 `GFLogUtility.tick(delta)` 推进，低流量时最后一批也会刷新。`shutdown()` 在每批交付持续取得进展时排空队列，再释放发送回调和授权。发送回调追加的记录沿用同一排空请求，达到单帧预算后由场景树继续发送。使用自定义 MainLoop 时由项目持续调用 `tick(delta)` 直至排空。发送失败或确认数为零会结束排空，调用方仍可用 `get_pending_count()` 检查剩余数量。重复关闭和刷新会保留这项计数，显式丢弃或换绑才清除。项目需要在进程退出后重放时，应自行持久化队列并支持幂等接收。

自定义 sink 覆写 `write(entry, source_grant = null)`。来源先用 `allows(write, purpose, report_id)` 核准接收方、用途及报告。缓冲实现将原授权与条目一起保存，每次实际交付前用 `source_grant.remains_valid_for(write)` 复核。授权只在本地用于判断，发送载荷只包含日志和批次元数据。普通日志可直接调用 `write(entry)`。

实现 `discard_pending(source_grant = null)` 时，传入授权只清除该来源的记录，省略参数清空队列。项目传给 `flush_pending(can_deliver)` 的检查适用于整次排空。发送失败或接收方确认零条时，排空停止。仍在队列中的记录在重试时继续验证当时的检查。之后写入的日志使用自己的来源授权和本次刷新的检查。`release_resources()` 负责关闭文件、解除订阅和释放回调。

批量外发固定使用 privacy profile 清洗顶层 `trace_id`、`tag`、`message` 和 `context`，`text` 会从这些已清洗字段重新构建，避免格式化文本保留原始路径。框架提供这一通用报告边界；项目层仍负责用户同意、业务字段分类、采样率、速率限制、持久重试和服务端字段映射。
