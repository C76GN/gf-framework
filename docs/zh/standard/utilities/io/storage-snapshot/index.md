# 本地存储、编码、同步与快照

本组文档聚焦标准库的本地读写、编码、同步和快照历史；项目如何采集业务对象或场景状态不属于标准存储层职责。

## 阅读入口

- [本地存档管理器](storage-utility.md)：`GFStorageUtility` 的字典、事务组、Resource 和通用文件读写。
- [读取结果与副本隔离](read-results.md)：读取失败分类、大型结果复用和完成信号的共享参数。
- [已提交版本与摘要缓存](committed-revisions.md)：显式 layout schema 2、离线升级、opaque token 和实际读取配对。
- [Catalog 查询状态与完整性](catalog-query.md)：区分空集合、失败和数量截断，并按逻辑查询范围判断完整性。
- 跨进程交接同一存储根与 Windows 物理路径排查见[进程交接与物理 I/O 诊断](storage-process-handoff.md)。
- [显式重置损坏 Storage family](family-reset.md)：来源绑定授权、retirement/recreate 协议、崩溃恢复与 Settings 默认值持久化。
- [完整性校验与版本迁移](integrity-migrations/index.md)：codec 元信息、checksum、事务恢复、旧存档兼容和迁移链。
- [存储后端与同步](backends-sync.md)：`GFStorageBackend`、`GFStorageSyncUtility` 和冲突报告。
- [快照历史与查看器](snapshot-history-viewer.md)：`GFSnapshotHistoryUtility` 与 `GF Storage Viewer`。

## 使用边界

`GFStorageUtility` 基于 Godot `user://` 提供本地持久化能力。它不负责云同步、业务 schema 设计、玩家账号隔离或安全加密。多端同步、平台 SDK、账号体系和业务冲突策略应由项目层或独立插件接入。
