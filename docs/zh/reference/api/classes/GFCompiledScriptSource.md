# GFCompiledScriptSource

[API Reference](../index.md) / [Kernel](../kernel.md) / [类索引](index.md)

- 路径：`addons/gf/kernel/core/gf_compiled_script_source.gd`
- 模块：`Kernel`
- 继承：`RefCounted`
- API：`public`
- 类别：工具 API (`tool_api`)
- 首次版本：`unreleased`

保留 GDScript 编译时的源文本，供制作工具核对实际执行的代码。

## 成员概览

| 类型 | 名称 | 签名 |
|---|---|---|
| 方法 | [`capture`](#member-gfcompiledscriptsource-methods-capture) | `static func capture(initializer: Callable, unit_constant: StringName) -> void:` |

## 方法

<a id="member-gfcompiledscriptsource-methods-capture"></a>

### `capture`

- API：`public`
- 首次版本：`unreleased`

```gdscript
static func capture(initializer: Callable, unit_constant: StringName) -> void:
```

在 GDScript 的 _static_init 中记录编译单元，供制作工具按需核验。保留写时复制的字符串，不在启动时计算哈希。

参数：

| 名称 | 说明 |
|---|---|
| `initializer` | 本单元的 _static_init 可调用对象。 |
| `unit_constant` | 本文件声明的只读数组常量名。数组可列出本文件的内部类名。 |
