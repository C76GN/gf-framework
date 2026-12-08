@tool
# 单值与多选属性字段共用的位标志菜单，选项保存完整整数掩码。
extends MenuButton


# --- 信号 ---

## 用户要求对全部目标设置或清除一个声明的掩码。
## [br]
## @api layer_internal
## [br]
## @layer kernel/editor
## [br]
## @param mask: 当前选项覆盖的位。
## [br]
## @param enabled: 勾选时为 true，清除时为 false。
signal flag_toggled(mask: int, enabled: bool)


# --- 私有变量 ---

## 声明中的原始标签，用于在状态变化时恢复菜单文字。
## [br]
## @api private
var _labels: PackedStringArray = []

## 与可见选项逐项对应的掩码，可以重叠或跨越空位。
## [br]
## @api private
var _masks: Array[int] = []

## 全部目标都已设置的位，决定下一次点击的方向。
## [br]
## @api private
var _common_bits: int = 0


# --- Godot 生命周期方法 ---

## 按声明位置推导隐式位，显式掩码优先。空项保留其在声明中的位置。
## [br]
## @api private
func _init(hint_string: String = "") -> void:
	auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	clip_text = true
	var popup: PopupMenu = get_popup()
	popup.hide_on_checkable_item_selection = false
	var options: PackedStringArray = hint_string.split(",")
	for index: int in range(options.size()):
		var label: String = options[index].strip_edges()
		var mask: int = 0
		var separator: int = label.rfind(":")
		if separator >= 0:
			var explicit_value: String = label.substr(separator + 1).strip_edges()
			if explicit_value.is_valid_int():
				mask = explicit_value.to_int()
			label = label.left(separator).strip_edges()
		elif index < 63:
			mask = 1 << index
		if label.is_empty() or mask <= 0:
			continue
		var _label_added: bool = _labels.append(label)
		_masks.append(mask)
		popup.add_check_item(label)
	var _connected: int = popup.index_pressed.connect(_on_index_pressed)


# --- 层内方法 ---

## 显示所有目标的交集和并集。组合掩码缺少任一位时显示部分选中。
## [br]
## @api layer_internal
## [br]
## @layer kernel/editor
## [br]
## @param common_bits: 全部目标均已设置的位。
## [br]
## @param any_bits: 至少一个目标已设置的位。
func set_masks(common_bits: int, any_bits: int) -> void:
	_common_bits = common_bits
	var popup: PopupMenu = get_popup()
	var selected_labels: PackedStringArray = []
	var declared_bits: int = 0
	for index: int in range(_masks.size()):
		var mask: int = _masks[index]
		declared_bits |= mask
		var checked: bool = (common_bits & mask) == mask
		var label: String = _labels[index]
		popup.set_item_checked(index, checked)
		if (any_bits & mask) != 0:
			if not checked:
				label = GFEditorText.text("editor.selection.partially_selected") % label
			var _label_added: bool = selected_labels.append(label)
		popup.set_item_text(index, label)
	if common_bits != any_bits:
		text = GFEditorText.text("editor.selection.mixed_values")
	else:
		var unknown_bits: int = common_bits & ~declared_bits
		if unknown_bits != 0:
			var _unknown_added: bool = selected_labels.append(GFEditorText.text("editor.selection.undeclared_bits") % unknown_bits)
		var separator: String = GFEditorText.text("editor.common.list_separator")
		text = separator.join(selected_labels) if not selected_labels.is_empty() else GFEditorText.text("editor.common.none")
	tooltip_text = text


# --- 信号处理函数 ---

## 首次点击部分选中的选项时统一勾选，所属字段随后同步实际状态。
## [br]
## @api private
func _on_index_pressed(index: int) -> void:
	if (
		disabled
		or index < 0
		or index >= _masks.size()
	):
		return
	var mask: int = _masks[index]
	flag_toggled.emit(
		mask,
		(_common_bits & mask) != mask
	)
