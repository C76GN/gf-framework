# GFSaveProfileWrite

[API Reference](../index.md) / [Save](../extensions-save.md) / [类索引](index.md)

- 路径：`addons/gf/extensions/save/profile/gf_save_profile_write.gd`
- 模块：`Save`
- 继承：`RefCounted`
- API：`public`
- 类别：运行时句柄 (`runtime_handle`)
- 首次版本：`unreleased`

持有某一代存档的写入材料。各次重试提交同一份数据，释放后禁止发起新尝试。

## 成员概览

| 类型 | 名称 | 签名 |
|---|---|---|
| 方法 | [`_init`](#member-gfsaveprofilewrite-methods-_init) | `func _init(submit_attempt: Callable, release_payload: Callable = Callable()) -> void:` |
| 方法 | [`submit`](#member-gfsaveprofilewrite-methods-submit) | `func submit() -> GFSavePersistenceOperation:` |
| 方法 | [`release`](#member-gfsaveprofilewrite-methods-release) | `func release() -> void:` |

## 方法

<a id="member-gfsaveprofilewrite-methods-_init"></a>

### `_init`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func _init(submit_attempt: Callable, release_payload: Callable = Callable()) -> void:
```

绑定一次可重试的存档写入及其释放动作。

参数：

| 名称 | 说明 |
|---|---|
| `submit_attempt` | 无参回调，每次返回新的 GFSavePersistenceOperation。 |
| `release_payload` | 可选，无参回调，释放所有权时只调用一次。 |

<a id="member-gfsaveprofilewrite-methods-submit"></a>

### `submit`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func submit() -> GFSavePersistenceOperation:
```

对同一份材料发起一次后端写入。

返回：新请求，已释放或后端拒绝接纳时为空。

<a id="member-gfsaveprofilewrite-methods-release"></a>

### `release`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func release() -> void:
```

关闭新尝试并释放持有的数据，正在处理的请求由后端结算。
