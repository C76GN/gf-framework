# GFFileSaveProfileStore

[API Reference](../index.md) / [Save](../extensions-save.md) / [类索引](index.md)

- 路径：`addons/gf/extensions/save/profile/gf_file_save_profile_store.gd`
- 模块：`Save`
- 继承：`GFSaveProfileStore`
- API：`public`
- 类别：运行时服务 (`runtime_service`)
- 首次版本：`unreleased`

将 Profile 的持久化标识映射到 GFStorageUtility 文件族，保留事务、恢复授权和异步写入结算。

## 成员概览

| 类型 | 名称 | 签名 |
|---|---|---|
| 方法 | [`_init`](#member-gffilesaveprofilestore-methods-_init) | `func _init(storage: GFStorageUtility = null) -> void:` |
| 方法 | [`ready`](#member-gffilesaveprofilestore-methods-ready) | `func ready() -> void:` |
| 方法 | [`get_required_utilities`](#member-gffilesaveprofilestore-methods-get_required_utilities) | `func get_required_utilities() -> Array[Script]:` |
| 方法 | [`resolve_key`](#member-gffilesaveprofilestore-methods-resolve_key) | `func resolve_key(key: String) -> String:` |
| 方法 | [`prepare_write`](#member-gffilesaveprofilestore-methods-prepare_write) | `func prepare_write(key: String, document: Dictionary) -> GFSaveProfileWrite:` |
| 方法 | [`read_profile`](#member-gffilesaveprofilestore-methods-read_profile) | `func read_profile(key: String) -> GFSavePersistenceOperation:` |
| 方法 | [`authorize_recovery`](#member-gffilesaveprofilestore-methods-authorize_recovery) | `func authorize_recovery(key: String, observed: GFSaveStoreRead) -> RefCounted:` |
| 方法 | [`can_recover`](#member-gffilesaveprofilestore-methods-can_recover) | `func can_recover(key: String, authorization: RefCounted) -> bool:` |
| 方法 | [`recover`](#member-gffilesaveprofilestore-methods-recover) | `func recover(key: String, authorization: RefCounted) -> GFSavePersistenceOperation:` |

## 方法

<a id="member-gffilesaveprofilestore-methods-_init"></a>

### `_init`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func _init(storage: GFStorageUtility = null) -> void:
```

为独立用法注入文件仓库。

参数：

| 名称 | 说明 |
|---|---|
| `storage` | 文件存储，留空时由架构装配。 |

<a id="member-gffilesaveprofilestore-methods-ready"></a>

### `ready`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func ready() -> void:
```

从当前作用域取得已注册的文件仓库。

<a id="member-gffilesaveprofilestore-methods-get_required_utilities"></a>

### `get_required_utilities`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func get_required_utilities() -> Array[Script]:
```

声明文件适配器的基础设施依赖。

返回：文件存储类型。

<a id="member-gffilesaveprofilestore-methods-resolve_key"></a>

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

<a id="member-gffilesaveprofilestore-methods-prepare_write"></a>

### `prepare_write`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func prepare_write(key: String, document: Dictionary) -> GFSaveProfileWrite:
```

接收一份写入材料的独占所有权，重试时保持同一正文。

参数：

| 名称 | 说明 |
|---|---|
| `key` | 已规范化的存储标识。 |
| `document` | 已完成准备、交给后端的文档。 |

返回：可重试的写入材料。

结构：

- `document`: GFSaveDocument.to_dict() 的序列化数据。

<a id="member-gffilesaveprofilestore-methods-read_profile"></a>

### `read_profile`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func read_profile(key: String) -> GFSavePersistenceOperation:
```

请求读取指定 Profile 的当前内容。

参数：

| 名称 | 说明 |
|---|---|
| `key` | 已规范化的存储标识。 |

返回：后端读取操作。

<a id="member-gffilesaveprofilestore-methods-authorize_recovery"></a>

### `authorize_recovery`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func authorize_recovery(key: String, observed: GFSaveStoreRead) -> RefCounted:
```

根据特定读取观察签发一次恢复凭据。

参数：

| 名称 | 说明 |
|---|---|
| `key` | 存储标识。 |
| `observed` | 调用方实际收到的损坏观察。 |

返回：与后端、目标和观察版本绑定的凭据，不支持恢复时为空。

<a id="member-gffilesaveprofilestore-methods-can_recover"></a>

### `can_recover`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func can_recover(key: String, authorization: RefCounted) -> bool:
```

在执行恢复前重新核对凭据与当前持久化状态。

参数：

| 名称 | 说明 |
|---|---|
| `key` | 存储标识。 |
| `authorization` | 先前签发的凭据。 |

返回：观察仍有效且凭据未消费时为 true。

<a id="member-gffilesaveprofilestore-methods-recover"></a>

### `recover`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func recover(key: String, authorization: RefCounted) -> GFSavePersistenceOperation:
```

仅在原观察仍匹配时消费凭据并请求重置。

参数：

| 名称 | 说明 |
|---|---|
| `key` | 存储标识。 |
| `authorization` | 单次恢复凭据。 |

返回：恢复操作，was_admitted() 表示是否真正消费凭据。
