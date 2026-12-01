# GFSaveProfileStore

[API Reference](../index.md) / [Save](../extensions-save.md) / [类索引](index.md)

- 路径：`addons/gf/extensions/save/profile/gf_save_profile_store.gd`
- 模块：`Save`
- 继承：`GFUtility`
- API：`public`
- 类别：协议与扩展点 (`protocol`)
- 首次版本：`unreleased`

Profile 持久化端口，由 Save 安装器或项目注册具体实现。请求标识在同一后端会话内唯一。

## 成员概览

| 类型 | 名称 | 签名 |
|---|---|---|
| 方法 | [`resolve_key`](#member-gfsaveprofilestore-methods-resolve_key) | `func resolve_key(key: String) -> String:` |
| 方法 | [`prepare_write`](#member-gfsaveprofilestore-methods-prepare_write) | `func prepare_write(_key: String, _document: Dictionary) -> GFSaveProfileWrite:` |
| 方法 | [`read_profile`](#member-gfsaveprofilestore-methods-read_profile) | `func read_profile(_key: String) -> GFSavePersistenceOperation:` |
| 方法 | [`authorize_recovery`](#member-gfsaveprofilestore-methods-authorize_recovery) | `func authorize_recovery(_key: String, _observed: GFSaveStoreRead) -> RefCounted:` |
| 方法 | [`can_recover`](#member-gfsaveprofilestore-methods-can_recover) | `func can_recover(_key: String, _authorization: RefCounted) -> bool:` |
| 方法 | [`recover`](#member-gfsaveprofilestore-methods-recover) | `func recover(_key: String, _authorization: RefCounted) -> GFSavePersistenceOperation:` |

## 方法

<a id="member-gfsaveprofilestore-methods-resolve_key"></a>

### `resolve_key`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func resolve_key(key: String) -> String:
```

规范化持久化标识，用于注册时检测同一目标的冲突。

参数：

| 名称 | 说明 |
|---|---|
| `key` | Profile 配置的非空存储标识。 |

返回：规范标识，无效时为空。

<a id="member-gfsaveprofilestore-methods-prepare_write"></a>

### `prepare_write`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func prepare_write(_key: String, _document: Dictionary) -> GFSaveProfileWrite:
```

接收一份写入材料的独占所有权，重试时保持同一正文。

参数：

| 名称 | 说明 |
|---|---|
| `_key` | 已规范化的存储标识。 |
| `_document` | 已完成准备、交给后端的文档。 |

返回：可重试的写入材料。

结构：

- `_document`: GFSaveDocument.to_dict() 的序列化数据。

<a id="member-gfsaveprofilestore-methods-read_profile"></a>

### `read_profile`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func read_profile(_key: String) -> GFSavePersistenceOperation:
```

请求读取指定 Profile 的当前内容。

参数：

| 名称 | 说明 |
|---|---|
| `_key` | 已规范化的存储标识。 |

返回：后端读取操作。

<a id="member-gfsaveprofilestore-methods-authorize_recovery"></a>

### `authorize_recovery`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func authorize_recovery(_key: String, _observed: GFSaveStoreRead) -> RefCounted:
```

根据特定读取观察签发一次恢复凭据。

参数：

| 名称 | 说明 |
|---|---|
| `_key` | 存储标识。 |
| `_observed` | 调用方实际收到的损坏观察。 |

返回：与后端、目标和观察版本绑定的凭据，不支持恢复时为空。

<a id="member-gfsaveprofilestore-methods-can_recover"></a>

### `can_recover`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func can_recover(_key: String, _authorization: RefCounted) -> bool:
```

在执行恢复前重新核对凭据与当前持久化状态。

参数：

| 名称 | 说明 |
|---|---|
| `_key` | 存储标识。 |
| `_authorization` | 先前签发的凭据。 |

返回：观察仍有效且凭据未消费时为 true。

<a id="member-gfsaveprofilestore-methods-recover"></a>

### `recover`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func recover(_key: String, _authorization: RefCounted) -> GFSavePersistenceOperation:
```

仅在原观察仍匹配时消费凭据并请求重置。

参数：

| 名称 | 说明 |
|---|---|
| `_key` | 存储标识。 |
| `_authorization` | 单次恢复凭据。 |

返回：恢复操作，was_admitted() 表示是否真正消费凭据。
