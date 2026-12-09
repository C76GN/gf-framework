# 文本适配与富文本

如果项目需要让按钮、计数器、局部标签或富文本在固定区域内自动选择字体大小，可以使用 `GFTextFitter`。它是纯静态辅助类，不需要注册到架构，也不会修改布局规则；默认只把计算出的字体尺寸写入目标控件的 theme override。

```gdscript
GFTextFitter.fit_label(%TitleLabel, {
	"min_font_size": 12,
	"max_font_size": 32,
	"available_size": Vector2(220, 48),
})

GFTextFitter.fit_rich_text_label(%CostText, {
	"fit_height": true,
})

GFTextFitter.fit_control(%ApplyButton, {
	"min_font_size": 10,
	"max_font_size": 28,
})

GFTextFitter.fit_label(%CounterLabel, {
	"font_size_candidates": [12, 16, 20, 24],
})
```

`fit_control()` 会按常见 Godot 控件推导文本、主题字体名和内容边距，支持 `Button`、`LineEdit`、`TextEdit`、`Label` 和 `RichTextLabel`；无法识别的自定义控件可以通过 `options.text`、`font_name`、`font_size_name` 和 `content_insets` 显式提供信息。

`Label`、`RichTextLabel`、`Button`、`LineEdit` 和 `TextEdit` 的测量会尽量读取控件自身的 `horizontal_alignment` / `alignment`、`autowrap_mode`、`justification_flags` 和 `text_direction`，让自动字号与 Godot 实际文本排版保持一致。自定义控件也可以在 options 中显式传入 `horizontal_alignment`、`autowrap_mode`、`line_break_flags`、`justification_flags` 或 `text_direction`。

`measurement_mode` 默认是 `GFTextFitter.MeasurementMode.AUTO`，会保留上述完整排版语义。棋盘数字、计分、短计数器等确定不会换行的文本，可以显式选择 `SINGLE_LINE`：它只在最大字号调用一次单行字体测量，再按可用宽高比例推导连续字号或候选字号，避免二分搜索反复创建临时 shaped-text 数据。调用 `fit_control(label, options)` 时，显式 `options.text` 也会作为测量文本保留，不会因 Label 分派而丢失。

```gdscript
GFTextFitter.fit_control(%TileValue, {
	"text": value_text,
	"min_font_size": 12,
	"max_font_size": 48,
	"available_size": Vector2(100, 100),
	"measurement_mode": GFTextFitter.MeasurementMode.SINGLE_LINE,
})
```

`SINGLE_LINE` 是一次测量的比例估算，适合无换行短文本；它不会模拟自动换行。正文、本地化长句和需要严格换行高度的 Label 保持默认 `AUTO`，自定义测量宿主需要强制完整排版时可选择 `MULTILINE`。

如果界面有固定字阶或品牌字体规范，可以传入 `font_size_candidates`。候选集会先按 `min_font_size` / `max_font_size` 过滤并去重，然后从大到小选择第一个适配值；没有合法候选时仍回到普通连续字号搜索。

需要随控件 resize 或语言变化自动刷新时，把 `GFTextAutoFit` 挂到目标控件下，或用 `target_path` 指向目标 Control。`GFTextFitter` / `GFTextAutoFit` 只处理通用文本尺寸适配；换行策略、截断、省略号、本地化长词拆分和具体 UI 视觉仍应由项目自己的控件或主题决定。

## 富文本格式化

如果项目需要把玩家输入、配置文本、调试日志或本地化片段安全写入 `RichTextLabel`，可以使用 `GFRichTextFormatter`。它是纯静态辅助类，不注册架构、不加载资源，也不规定文本来源或图标集。

```gdscript
var bbcode := GFRichTextFormatter.to_bbcode("Hello {{name}} :confirm:", {
	"markup": GFRichTextFormatter.MARKUP_PLAIN,
	"variables": {
		"name": player_name,
	},
	"token_resolver": func(token: String) -> Variant:
		return GFRichTextValue.image("res://ui/icons/confirm.png") if token == "confirm" else null,
})
%RichTextLabel.text = bbcode
```

`MARKUP_PLAIN` 会转义所有 BBCode 控制字符；`MARKUP_MARKDOWN` 只转换粗体、斜体、删除线、行内 code、链接和图片这组常见子集，其余文本仍会转义；`MARKUP_BBCODE` 则保留项目已经构造好的 BBCode。

变量、缺失值和解析器返回的普通字符串都作为文字显示，包括其中的反斜杠、Markdown 和 BBCode。需要插入标记时传入 `GFRichTextValue.token("confirm")`，需要插图时返回 `GFRichTextValue.image(path)`。需要插入可信的 Godot BBCode 时，使用 `GFRichTextValue.bbcode(source)`。项目负责从已知标记名选择资源。图像路径含方括号时会显示为文字。

例如，在 `token_prefix="["`、`token_suffix="]"` 时，`{{plain}} {{reward}} [{{key}}]` 可以同时显示字面字符串 `[confirm]`、显式标记 `GFRichTextValue.token("confirm")` 和由 `key="confirm"` 选中的图像。标记的边界在填值前已确定。动态名称作为一个完整参数传给回调。回调返回 `null` 时，动态标记按文字显示。

`replace_variables()` 只扫描原模板里的变量。若变量是显式 token，仍使用项目的 token 解析器。缺少解析器或解析结果为 `null` 时均用原来的双侧分隔符回显，例如 `:missing:` 或 `[missing]`。

变量和 token 在原模板上解析。普通文本和 Markdown 支持包含方括号的自定义分隔符，Markdown 的加粗或链接可以跨越替换值。模板默认原样保留反斜杠，Windows 路径中的变量仍然展开。项目选择 `GFTextPlaceholders.EscapePolicy.BACKSLASH` 时，在传给 `to_bbcode()`、`replace_variables()` 或 `replace_tokens()` 的选项中设置 `escape_policy`。一个反斜杠可转义完整占位符，两个反斜杠显示为一个。请为本地化校验配置同一策略和分隔符。[具名参数校验](../../../../io/config-remote-outbox/config-provider/validation-importer/json-csv-import.md)


### 按稀有度显示装备名

颜色从项目控制的稀有度表取得。装备名即使来自玩家输入也可显示方括号，先用 `escape_bbcode()` 转义，再放进标签的正文位置。

```gdscript
func show_item(label: RichTextLabel, rarity_color: Color, display_name: String) -> void:
	var item := GFRichTextValue.bbcode("[color=#%s][b]%s[/b][/color]" % [
		rarity_color.to_html(false),
		GFRichTextFormatter.escape_bbcode(display_name),
	])
	label.bbcode_enabled = true
	label.text = GFRichTextFormatter.to_bbcode("获得了：{{item}}，售价 100", {
		"variables": { "item": item },
	})
```

如果模板使用 `:item:`，也可以让 `token_resolver` 为 `item` 返回同一个值。直接返回字符串 `"[color=red]Sword[/color]"` 会连标签一起显示。显式片段只交给 Godot，内部的 `{{name}}`、`:item:` 和反斜杠保持原样。普通输入只能放进已转义的正文。资源路径、链接和自定义效果的参数仍由项目控制。

请用完整的标签对。未闭合、错配或试图关闭外层样式的片段会整段按文字显示。`get_kind() == GFRichTextValue.Kind.LITERAL` 可在配置检查中识别这种回退。GF 检查边界，标签效果由 Godot 和当前控件上已安装的 `RichTextEffect` 决定。自定义效果使用 `[effect option=value]…[/effect]` 形式。请把片段放在正文位置，Markdown 链接或图像的目标位置收到了富文本值时会显示为文字。

从旧模板迁移时，把 `[color={{rarity_color}}]{{name}}[/color]` 整体改为示例中的 `{{item}}`。静态样式 `[color=red]{{name}}[/color]` 可以继续使用。删除 `escape_variable_values` 和 `escape_token_values` 选项，只为需要原生样式的值显式声明 `bbcode()`。
