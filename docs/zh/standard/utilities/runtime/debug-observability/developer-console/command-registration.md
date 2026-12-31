# 命令注册与参数解析

## 可选的模糊命令名提示

要在控制台按 Tab 时查找缩写，可设置 `console.fuzzy_completion_enabled = true`。例如，注册 `teleport` 后输入 `tlprt` 再按 Tab，控制台只展示候选，输入内容保持原样。默认关闭。只有命令名前缀没有匹配项时才会查询，最多展示八条。参数补全、前缀补全、`suggest_commands()` 和实际执行仍各自遵循原有规则。候选排序使用 Godot 4.8 的实验性 FuzzySearch，业务不要依赖具体分数或顺序。

项目可以注册自定义指令。命令回调签名固定为 `func(args: PackedStringArray) -> void`。

## 直接注册

```gdscript
var console := Gf.get_utility(GFConsoleUtility) as GFConsoleUtility

var _tp_command: GFLifetimeSubscription = console.register_command(
	self,
	"tp",
	Callable(self, "_console_tp"),
	"传送玩家到指定坐标。用法: tp <x> <y>"
)
```

## 资源化注册

也可以用 `GFConsoleCommandDefinition` 资源化命令名、别名、描述和元数据，再通过 `register_command_definition()` 绑定执行回调。

```gdscript
var definition := GFConsoleCommandDefinition.new()
definition.command_name = "reload"
definition.aliases = PackedStringArray(["rl"])
definition.description = "重新加载当前调试数据。"
var _reload_command: GFLifetimeSubscription = console.register_command_definition(self, definition, func(_args: PackedStringArray) -> void:
	reload_debug_data()
)
```

## 生命周期与执行

注册句柄绑定命令与 owner 的生命周期。Node owner 退出场景树时会自动取消；需要提前注销时保留句柄并调用 `cancel()`。

常用操作：

```gdscript
_tp_command.cancel()
console.execute_command("help")
console.execute_command("scene.tree 3 80")
console.execute_command("scene.node Player")
```

参数解析支持引号和反斜杠转义。例如 `give_item "red potion" 3` 会把 `"red potion"` 作为一个参数。

`execute_command()` 返回 `true` 表示已调用有效命令回调，不保证回调业务成功，也不读取回调返回值。项目命令负责自己的参数校验；内置命令的参数限制和错误反馈见[控制台窗口与内置命令](window-builtins.md)。

命令风险等级通过 metadata 的 `tier` 声明，只接受 `GFConsoleUtility.CommandTier.OBSERVE` 到 `DANGER` 的四个精确整数值。字段缺失时默认 `OBSERVE`；字段存在但为负数、越界值、字符串或 `null` 时，整个注册失败并返回 inactive subscription，未知风险不会降级为观察级。
