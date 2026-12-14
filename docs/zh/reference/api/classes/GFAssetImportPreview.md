# GFAssetImportPreview

[API Reference](../index.md) / [Tools](../tools.md) / [类索引](index.md)

- 路径：`addons/gf/tools/asset_browser/gf_asset_import_preview.gd`
- 模块：`Tools`
- 继承：`RefCounted`
- API：`public`
- 类别：工具 API (`tool_api`)
- 首次版本：`unreleased`

隔离图片预览和单次确认状态，可独立于资产浏览器使用。 只预检可信本地文件和项目属性。项目负责解码、资源落盘、文档版本与外部副作用。

## 成员概览

| 类型 | 名称 | 签名 |
|---|---|---|
| 方法 | [`prepare`](#member-gfassetimportpreview-methods-prepare) | `func prepare( paths: PackedStringArray, changes: Array[Dictionary], revision: int ) -> Dictionary:` |
| 方法 | [`commit`](#member-gfassetimportpreview-methods-commit) | `func commit( ticket: String, revision: int, session: GFEditorCommandSession, context: GFEditorToolContext = null ) -> Dictionary:` |
| 方法 | [`discard`](#member-gfassetimportpreview-methods-discard) | `func discard() -> void:` |

## 方法

<a id="member-gfassetimportpreview-methods-prepare"></a>

### `prepare`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func prepare( paths: PackedStringArray, changes: Array[Dictionary], revision: int ) -> Dictionary:
```

预检本地 PNG、JPEG 素材及拟写入的项目属性。只读文件头与摘要，不解码、不写磁盘。

参数：

| 名称 | 说明 |
|---|---|
| `paths` | 项目明确选择的 1 至 64 个可信本地路径。 |
| `changes` | 将作为一次编辑器操作提交的属性变更。 |
| `revision` | 项目文档当前版本。 |

返回：成功后持有一份待确认预览。调用方对目标资源内部变化也应更新版本。

结构：

- `changes`: Array[Dictionary]，格式与 GFEditorPropertyBatchCommand.configure 一致。
- `return`: Dictionary，含 ok，成功含 ticket、images、entries，失败含 status。

<a id="member-gfassetimportpreview-methods-commit"></a>

### `commit`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func commit( ticket: String, revision: int, session: GFEditorCommandSession, context: GFEditorToolContext = null ) -> Dictionary:
```

重新检查版本、源文件摘要和属性快照，匹配时将整批变更交给同一撤销会话。

参数：

| 名称 | 说明 |
|---|---|
| `ticket` | 当前预览的单次凭证。 |
| `revision` | 提交时重新读取的项目文档版本。 |
| `session` | 保存批量命令的会话。 |
| `context` | 可选的编辑器撤销管理上下文。 |

返回：过期返回失败，匹配后返回会话提交结果。

结构：

- `return`: Dictionary，含 ok 和 status。

<a id="member-gfassetimportpreview-methods-discard"></a>

### `discard`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func discard() -> void:
```

作废旧票据并释放待提交命令。可在取消、切换目录或关闭文档时调用。
