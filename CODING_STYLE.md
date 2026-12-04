# Godot GDScript 编码风格指南

本指南旨在为项目提供一套统一、清晰的GDScript编码规范。遵循这些规范有助于提升代码的可读性、可维护性，并促进团队成员间的协作效率。

本文档中的规则主要基于项目现有代码的优秀实践和Godot官方文档的通用约定。

## 目录
1.  [命名规范](#1-命名规范)
2.  [代码布局与顺序](#2-代码布局与顺序)
3.  [注释风格](#3-注释风格)
4.  [类型提示](#4-类型提示)
5.  [格式与最佳实践](#5-格式与最佳实践)
6.  [文件格式与编码](#6-文件格式与编码)

---

## 编辑器工具入口

为工具选择入口时，先明确它作用于项目、当前编辑场景还是被点击的资源。工具作者在自己的贡献清单中声明可用位置，窗口和动作只登记一次。给常驻工作区增加页签时，应能说明用户为什么需要长期保留它。场景标签和文件系统菜单须传递被点击的目标。编辑器工具的固定文案沿用可覆盖词表。[GF 工具地图](docs/zh/editor/tool-map.md)

## 1. 命名规范

清晰的命名是代码自解释能力的基础。

### 1.1 文件命名
*   **GDScript脚本**: 使用蛇形命名法 (`snake_case`)。这与Godot引擎源码风格一致，并能避免在跨平台（特别是大小写敏感的系统）时出现问题。
	*   示例: `game_board.gd`, `main_menu.gd`, `classic_interaction_rule.gd`
*   **场景文件**: 使用蛇形命名法 (`snake_case`)。
	*   示例: `game_play.tscn`, `mode_selection.tscn`

### 1.2 类与节点命名
*   **`class_name`**: 使用大驼峰命名法 (`PascalCase`)。
	*   示例: `class_name GameBoard`, `class_name StateMachine`
*   **场景树中的节点**: 使用大驼峰命名法 (`PascalCase`)。如果一个节点在脚本中会被频繁引用（通过 `%` 唯一名称获取），其名称应清晰表达其用途。
	*   示例: `GameBoard`, `ModeListContainer`, `StartGameButton`

### 1.3 函数与方法命名
*   **公共方法**: 使用蛇形命名法 (`snake_case`)。名称应为动词或动宾短语，清晰描述其功能。
	*   示例: `initialize_board()`, `get_state_snapshot()`, `update_display()`
*   **私有/内部方法**: 遵循蛇形命名法，并以一个下划线 `_` 开头。
	*   示例: `_update_board_layout()`, `_process_line()`
*   **Godot内置虚方法**: 遵循Godot的命名，例如 `_ready()`, `_process()`。
*   **信号回调函数**: 推荐使用 `_on_NodeName_signal_name` 的格式，这是Godot编辑器自动连接信号时生成的默认格式，非常直观。
	*   示例: `_on_start_game_button_pressed()`, `_on_hud_message_timer_timeout()`

### 1.4 变量与属性命名
*   **公共变量/属性**: 使用蛇形命名法 (`snake_case`)。
	*   示例: `var grid_size: int = 4`, `var move_count: int = 0`
*   **私有/内部变量**: 遵循蛇形命名法，并以一个下划线 `_` 开头。
	*   示例: `var _current_replay_data`, `var _game_state_history`
*   **常量 (`const`)**: 使用全大写蛇形命名法 (`CONSTANT_CASE`)。
	*   示例: `const CELL_SIZE: int = 100`, `const MAIN_MENU_SCENE_PATH = "..."`
*   **枚举 (`enum`)**: 枚举名使用大驼峰 (`PascalCase`)，其成员使用全大写 (`CONSTANT_CASE`)，每个成员占一行。
	*   示例:
		```gdscript
		enum State {
			READY,
			PLAYING,
			GAME_OVER,
		}
		```

### 1.5 信号命名
*   信号名称使用过去时态，描述已经发生的事件。
	*   示例: `signal score_changed`, `signal door_opened`

---

## 2. 代码布局与顺序

一个结构清晰的脚本文件能让人快速定位信息。脚本内的内容应遵循以下顺序组织：

1.  **脚本元注解**: `@tool`, `@icon` 等。
2.  **文件级文档注释**: 带 `class_name` 的 API 脚本使用 `##` 说明该类的核心职责；classless helper、插件入口或 Autoload 单例脚本使用普通 `#` 说明维护语义，除非下一行就是可绑定的声明。
3.  **`class_name`**
4.  **`extends`**
5.  **`signal` 声明**
6.  **`enum` 定义**
7.  **`const` 定义**
8.  **`@export` 变量** (按 `@export_group` 分组)
9.  **公共变量**
10.  **私有变量** (以下划线 `_` 开头)
11.  **`@onready var` 变量** (节点引用，仅限 Node 兼容脚本)
12.  **Godot 生命周期 / 回调方法 (Lifecycle & Callbacks)**: 按逻辑执行顺序排列。包括 `_ready()`、`_process()` 等节点生命周期方法，以及 Editor 插件、Inspector 插件等 Godot 类型约定的 `_can_handle()`、`_parse_begin()` 等回调。
	 *   `_init()`
	 *   `_enter_tree()`
	 *   `_ready()`
	 *   `_unhandled_input()` / `_input()`
	 *   `_process()`
	 *   `_physics_process()`
	 *   `_exit_tree()`
	 *   ...等等
13.  **GF 生命周期方法**: `init()`、`async_init()`、`ready()`、`dispose()` 等 GF 约定入口。
14.  **公共方法**
15.  **可重写钩子 / 虚方法**：供子类重写、但不作为普通调用入口的方法。若这类方法使用 `_` 前缀，必须集中放在明确的钩子区，而不要混在公共方法区。
16.  **框架内部方法**
17.  **层内方法**
18.  **私有/辅助方法** (以下划线 `_` 开头)
19.  **信号回调函数** (例如 `_on_*`)
20.  **内部类 (Subclasses)**

下划线前缀代表非普通公共 API。即使某个 `_` 方法会被框架通过反射、`has_method()`、`call()` 或约定名称调用，它仍应按其语义放入“私有/辅助方法”“可重写钩子/虚方法”“Godot 生命周期方法”“Godot 回调方法”或“信号回调函数”区，不能仅因为调用点相邻就放在公共方法区。

`@onready` 是 Node 生命周期语义，只能用于继承 `Node` 或已知 Node 派生类型的脚本。`RefCounted`、`Resource`、`Object` 等数据型脚本不允许使用 `@onready` section 或变量。

允许按模块职责细化 section 名称，但必须保留 canonical section 基名。例如 `# --- 公共方法（注册） ---`、`# --- 公共方法 (简单事件) ---`、`# --- @onready 变量（节点引用） ---` 可以被测试稳定归类；`# --- 获取方法 ---`、`# --- 事件系统 ---`、`# --- 私有方法 ---` 不允许。完整 section 列表以根目录 `API_SURFACE.md` 为准。

文件路径信息应以编辑器标签、仓库目录结构和 `res://` 资源路径为准，不再额外要求 `# path/to/file.gd` 形式的文件路径注释。

**空行使用规则**:

*   **节与节之间**: 在不同的代码节（例如 `signal` 节和 `enum` 节，或变量区和函数区）之间，使用**两个**空行。节注释前留两行，节注释到正文之间留一行。推荐使用[节注释](#35-节注释-section-comments)来标记节的开始。
*   **节内部成员的空行**:
	*   任何带有文档注释 (`##`) 的成员（信号、变量、常量等），其完整的声明块（注释 + 声明）之后**必须**跟一个空行。这确保了每个有文档的成员都是一个清晰的视觉单元。
	*   连续的、**没有**文档注释的单行成员之间**不应**有空行，以保持内部或简单变量的紧凑性。
*   **定义之间**: 在同一作用域内相邻的函数、枚举、内部类定义之间使用**两个**空行，内部类的方法也遵循此规则。文档注释和注解属于紧随其后的声明块；空行留在整个声明块之前。若两项之间有节注释，优先遵循节标题前两行、标题后到正文一行的规则。
*   **函数内部**: 在函数内部，使用**一个**空行来分隔不同的逻辑块。

---

## 3. 注释风格

GDScript 声明文档、Rust 的 rustdoc、Python 的 Google 风格 docstring 及中英文选择见 [GF 源码文档注释规范](docs/maintainers/source-comments.md)。

声明文档用于说明职责、使用约束和维护者需要知道的事实；函数体注释用于解释**“为什么”**。`##` 表示绑定到声明的文档，`@api` 决定可见性：公开、可重写和内部协作 API 必须用 `##` 明确标注，私有声明必须用 `## @api private` 编写维护文档。生成器只收录显式公开投影，文档化不会把私有实现变成公开 API。完整可见性、类型分类和迁移标记规则见仓库根目录的 `API_SURFACE.md`。

### 3.1 文件级注释
*   带 `class_name` 的脚本顶部应使用文档注释 (`##`) 绑定到该类型，并说明类的用途和核心职责。
*   没有 `class_name` 的 helper、插件入口、Autoload 单例或模板脚本不应使用悬空顶部 `##`。这类说明使用普通 `#`，避免被 API 文档生成器误收录。
*   classless 顶层不能新建 `public` / `protected` API，除非属于 `API_SURFACE.md` 精确指定的 `Gf` AutoLoad owner。真实继承链证明的已有 `protected` 重写保留其可见性并记录完整实现契约，不创建公开 owner；其他成员声明内部协作 API 或私有维护文档，顶部 `## @api private` 不能绑定 `extends`。
*   人读说明和 `@api`、`@param`、`@return`、`@schema` 等机器标签之间，以及连续机器标签之间，都应使用 `## [br]` 分隔。Godot 悬停文档支持 BBCode；显式 `[br]` 可以避免说明文字和标签在提示框中粘连。
*   不再要求使用单独的文件路径注释；脚本头部说明统一由类型文档或普通维护注释承担。

	```gdscript
	## StateMachine: 一个通用的有限状态机 (FSM) 节点。
	##
	## 该节点被设计为任何需要状态管理逻辑的父节点的子节点...
	## [br]
	## @api public
	## [br]
	## @category protocol
	## [br]
	## @since 3.17.0
	```

### 3.2 成员文档注释
*   所有公共的类成员（信号、枚举、常量、变量、函数等）都必须使用文档注释 (`##`) 来说明其用途，并通过 `@api public` 或其他明确可见性标签声明 API 边界。这有助于在Godot编辑器中获得悬停提示，并能自动生成文档。

*   **信号 (Signal)**
	```gdscript
	## 当状态成功切换后发出。
	## [br]
	## @api public
	## [br]
	## @param new_state_name: 进入的新状态的名称。
	signal state_changed(new_state_name)
	```

*   **枚举 (Enum) 与其成员**
	```gdscript
	## 定义了 GamePlay 的核心状态。
	enum State {
		## 游戏已初始化，等待开始
		READY,
		## 游戏正在进行中
		PLAYING,
		## 游戏已结束
		GAME_OVER,
	}
	```

*   **常量 (Constant)**
	```gdscript
	## 每个单元格的像素尺寸。
	const CELL_SIZE: int = 100
	```

*   **变量 (Variable)**
	```gdscript
	## 棋盘的尺寸（例如 4x4 中的 4）。
	@export var grid_size: int = 4

	## 存储棋盘上所有方块节点的二维数组引用。'null'代表空格。
	var grid: Array[Array] = []
	```

*   **函数 (Function)**
	公开和受保护函数必须说明功能、全部参数 (`@param`) 和非 `void` 返回值 (`@return`)；私有函数采用下述轻量维护文档规则。
	```gdscript
	## 切换到新状态。这是控制状态机的核心函数。
	## [br]
	## @api public
	## [br]
	## @param new_state_name: 要切换到的新状态的名称。
	## [br]
	## @param message: 一个可选的字典，用于在状态间传递数据。
	func set_state(new_state_name, message: Dictionary = {}) -> void:
		# ...
	```

### 3.3 私有声明与函数内部注释

私有状态、方法、常量、枚举、信号和内部类必须使用 `##`，文档必须有非空正文和唯一的 `@api private`，保持既有命名与 canonical section。相同要求覆盖 classless、多层嵌套、`static var` 和 `.gd.txt` 模板。Godot 回调仍位于生命周期/回调区，不因添加文档移动到其他区；原生与继承契约的判定依据见 `API_SURFACE.md`，不能只按下划线把重写点改为 private。全局 `class_name` 的内部类型使用 `framework_internal` / `layer_internal`，不能写成 `private`。

生命周期、所有权、释放/取消、并发与重入、缓存失效、特殊失败约定等重要约束必须结合实现和调用点审阅。简单 getter、类型收窄和纯转发也要简短记录具体用途、返回约定或委托边界；不能只把声明名翻译一遍来提高覆盖率。自动门禁不能代替对这些说明的语义审查。

最小格式是“职责或约束正文 + `## [br]` + `## @api private`”。私有文档不强制 `@since` / `@category`；`@param`、`@return`、`@schema` 按需补充，写出的标签必须准确、非空且与声明一致。私有参数允许只说明一部分，但必须按签名相对顺序排列；完整校验规则以 `API_SURFACE.md` 为准。示范与分批维护流程见 [私有维护文档编写指南](docs/maintainers/private-doc-comments.md)。

函数内部继续遵守以下规则：
*   **非必要不添加**: 函数内部应追求**代码即文档**。如果一段代码的逻辑可以通过良好的变量命名和结构清晰表达，则严禁添加注释。
*   **简洁至上**: 如果必须添加注释，注释内容越简洁越好，直击要害。
*   **解释目的、阶段和约束**: 注释应补充代码不直观表达的目的、算法阶段、不变量、反直觉的判断、数值来源或外部限制。长方法可以用简短说明标明高层阶段，不能逐语句复述实现。
*   **禁止翻译代码**: 严禁出现“这行代码是用来赋值的”、“这里开始循环”等解释代码本身行为的废话注释。

### 3.4 注释间距
*   **说明性注释**: 井号 `#` 或 `##` 后应跟一个空格，以区分代码。
	*   `# 这是一个说明。`
	*   `## 这是一个文档注释。`
*   **被注释掉的代码**: 井号 `#` 与代码之间不留空格。这可以快速识别出哪些是临时禁用的代码。
	*   `#print("debug message")`

### 3.5 节注释 (Section Comments)

* **用途**: 为了严格遵循[代码布局与顺序](#2-代码布局与顺序)中定义的结构，我们使用节注释来创建视觉分隔，这极大地提高了代码的可扫描性和导航速度。

*   **规范**:
	*   节注释是**强制性**的，用于分隔代码布局顺序中的不同部分。
	*   统一使用格式：`# --- Section Name ---`
	*   `Section Name` 必须能映射到 `API_SURFACE.md` 中的 canonical section；可追加括号说明，但不能替换 canonical 基名。
	*   节注释前留两个空行，节注释到正文之间留一个空行；两个空节标题直接相邻时，标题之间留两个空行。
	*   即使某个节为空，也建议保留其注释（或省略），以维持结构的统一性。
	*   遇到新的语言结构、声明形态或框架约定时，不允许临时塞进相近 section。必须先更新 `API_SURFACE.md`、正例夹具和维护测试，再在源码中使用它作为 API。

*   **示例 (标准模板)**:

	```gdscript
	@tool

	## 简要说明该类的作用及其核心职责。
	##
	## 如果需要，可以有更详细的说明。
	class_name GamePlay
	extends Control


	# --- 信号 ---

	signal game_started
	signal score_updated(new_score)


	# --- 枚举 ---

	enum State {
		## 准备阶段
		READY,
		## 游戏进行中
		PLAYING,
		## 游戏结束
		GAME_OVER,
	}


	# --- 常量 ---

	const MAX_PLAYERS: int = 4


	# --- 导出变量 ---

	@export_group("游戏设置")
	@export var speed: float = 100.0
	@export var gravity: float = 9.8


	# --- 公共变量 ---

	var current_level: int = 1


	# --- 私有变量 ---

	var _score: int = 0
	var _time_elapsed: float = 0.0


	# --- @onready 变量 (节点引用) ---

	@onready var _game_board: Control = %GameBoard
	@onready var _hud: VBoxContainer = %HUD


	# --- Godot 生命周期方法 ---

	func _ready() -> void:
		# ...


	func _process(delta: float) -> void:
		# ...


	# --- 公共方法 ---

	func start_game() -> void:
		# ...


	# --- 可重写钩子 ---

	func _on_started() -> void:
		# ...


	# --- 私有/辅助方法 ---

	func _update_score(amount: int) -> void:
		# ...


	# --- 信号处理函数 ---

	func _on_player_died() -> void:
		# ...

	```

### 3.6 严禁修改记录 (No Changelogs)
*   **相信版本控制**: 代码文件中**严禁**出现任何形式的手动修改记录、变更日志或作者署名。
*   **禁止项示例**:
	*   `# [核心修复] `
	*   `# Modified: Fixed the crash bug`
	*   `# EDIT: Changed logic below`
*   **正确做法**: 文件的变更历史、具体修改内容和责任人应完全依赖版本控制系统（Git）的 `Commit Message` 和 `Blame` 功能进行追溯。代码库应只反映当前的最新状态。

---

### 3.7 文档中的代码示例

手写文档中的示例按用途保留必要注释，不按代码行数或注释比例判断质量：

- **完整脚本**：说明职责、运行前提和项目需要自行提供的类型或节点。带 `class_name` 时使用类型文档 `##`；无 `class_name` 时使用顶部普通 `#`，不能让悬空类型文档绑定到 `extends`。
- **成员声明与重写示例**：使用简洁的 `##` 说明具体职责、使用约束或失败结果；对身份代次、借用引用、终止状态等重要成员补充有效期和归属。项目业务类型不因此成为 GF 的公开 API，不机械添加 `@api`、`@since` 或完整标签模板。示范 GF 源码声明或 API 标签写法时，仍遵循对应源码契约。
- **函数体与流程片段**：仅对非显然的设计补普通 `#` 原因注释，尤其是 `await` 后的有效性检查、取消、释放顺序、回调重入和失败后的可恢复性。说明必须与示例实际实现一致，不能靠注释承诺代码没有实现的保护。
- **短调用、参数和数据片段**：含义已由名称、类型及紧邻正文表达时，保持简洁，不为消除“零注释”而添加套话，也不逐行翻译代码。

关键约束应保留在相应代码块内，让读者复制示例后仍能知道它的适用边界；正文负责展开原理和关联用法，避免两处大段重复。仅优化注释时，应核对修改前后的非注释内容，保留字符串、缩进、声明与执行顺序。文档构建和格式检查不能替代对注释准确性及示例边界的人工审查。

## 4. 类型提示

本项目强制要求使用静态类型提示，以提高代码的健壮性和可读性，并利用Godot 4的类型检查功能。

### 4.1 基本用法
*   **变量**: `var my_variable: Type = value`
*   **函数参数**: `func my_function(param: Type):`
*   **函数返回值**: `func my_function() -> ReturnType:` (无返回值时用 `-> void:`)

### 4.2 类型推断 (`:=`)
GF 框架源码以长期维护和 Godot strict warning clean 为优先级。`addons/gf/**` 中的局部变量、成员变量和 `@onready` 变量默认使用显式类型声明，不依赖 `:=` 承担 API 边界或框架语义。

*   **推荐做法**: 直接写出维护者期望的类型，让读者和编译器看到同一份契约。
	```gdscript
	var direction: Vector3 = Vector3.UP
	var state_machine: GFStateMachine = GFStateMachine.new()
	@onready var health_bar: ProgressBar = %HealthBar
	```
*   **受限例外**: 仅在非常局部、不会跨 API 边界、不会接触 `Variant` 的算法临时量中，才可以使用 `:=`。这类右值必须是编译器稳定知道类型的字面量、构造函数或强类型函数返回值。
	```gdscript
	var next_index := index + 1
	var bounds := Rect2(Vector2.ZERO, size)
	```
*   **禁止场景**: 只要右值来自动态边界，就必须显式声明类型并做必要的类型检查。动态边界包括但不限于 `Dictionary.get()`、`Array`/`Dictionary` 下标、`Object.get()`、`call()`、`load()`、`get_script()`、`WeakRef.get_ref()`、`JSON.parse_string()`、`FileAccess.get_var()`、`ResourceLoader.load()`、信号参数、反射调用和 `await` 结果。
	```gdscript
	var value: Variant = payload.get("enabled", false)
	var enabled: bool = bool(value) if value is bool else false
	```

### 4.3 Variant 边界与类型收窄
从 `Variant` 边界进入框架强类型代码时，应把类型收窄集中、显式、可复用地表达出来，避免让不安全 cast 分散在业务逻辑中。

*   **对象类型**: 先用 `is` 判断，再赋给显式类型变量。不要把 `Variant as Object`、`Variant as Script`、`Variant as Dictionary`、`Variant as Array` 直接和 `:=` 组合。
	```gdscript
	var raw_script: Variant = instance.get_script()
	if raw_script is Script:
		var script: Script = raw_script
	```
*   **字典与数组**: 读取 `Dictionary` / `Array` 时先接收为 `Variant`，再按目标类型校验或通过私有 helper 收口。通用 helper 应返回强类型结果，例如 `Dictionary`、`Array`、`Script` 或 `Object`，调用方不要重复写裸 cast。
	```gdscript
	var raw_entry: Variant = entries.get(id)
	if raw_entry is Dictionary:
		var entry: Dictionary = raw_entry
	```
*   **布尔、数字和字符串**: 对来自 `Variant` 的标量值先确认可转换类型，再调用 `bool()`、`int()`、`float()`、`String()` 或 `StringName()`，避免 Godot 的 unsafe call argument 警告。
*   **命名防御**: 局部变量和参数不得使用容易遮蔽基类 API 或 Godot 属性的名字，例如 `name`、`reference`。使用语义名，如 `property_name`、`object_ref`、`weak_ref`。

### 4.4 GDScript warning-clean 规则
GF 源码和测试必须保持 Godot reload warning clean。新增或修改 GDScript 时，不允许用 `@warning_ignore` 掩盖本可修复的问题，优先改成静态类型明确的写法。

*   **禁止遮蔽**: 局部变量、参数和测试常量不得与当前类成员或全局 `class_name` 同名。测试需要 preload 脚本时使用 `_SCRIPT` 后缀；如果已有全局类名，优先直接使用全局类。
	```gdscript
	const GF_CONFIG_PIPELINE_SCRIPT = preload("res://addons/gf/tools/config_pipeline/gf_config_pipeline.gd")
	```
*   **禁止裸动态 cast**: 不要从 `Variant` 直接写 `value as GFType`。先用 `is` 判断，再赋给显式类型变量；重复逻辑收进私有 helper。
	```gdscript
	func _variant_to_database(value: Variant) -> GFConfigDatabaseResource:
		if value is GFConfigDatabaseResource:
			var database: GFConfigDatabaseResource = value
			return database
		return null
	```
*   **构造函数参数先收窄**: `String()`、`StringName()`、`NodePath()` 等构造函数只接收已收窄的 `String`、`StringName` 或 `NodePath`，不要直接传 `Variant`。
*   **动态脚本实例化先收窄**: `get_script()` 返回值先接收为 `Variant`，确认 `is GDScript` 后再调用 `new()`；不要把它声明成 `Script` 后直接 `.new()`。
*   **返回值必须处理**: Godot API 或 GF API 有返回值时必须接收、检查或明确命名为 `_xxx_result`。例如 `store_string()`、`merge_dictionary()`、`connect()`、`append()` 等不要直接丢弃返回值。
*   **改完必须验证**: 涉及 `.gd` 的修改至少运行相关 focused GUT；提交前或收敛前运行 `python tools\gf_maintenance.py check --check gdscript_warnings --json`，截图中出现的 `UNSAFE_*`、`SHADOWED_*`、`RETURN_VALUE_DISCARDED` 等 warning 必须清零。维护测试 `test_gdscript_parse_validation.gd` 会静态拦截遮蔽全局 `class_name` 的脚本常量、未收窄的 GF 类强转，以及对 `Script` 类型变量直接 `.new()` 的写法。

---

## 5. 格式与最佳实践

保持一致的格式可以减少阅读时的认知负荷。

### 5.1 空格
*   在二元操作符 (`=`, `+`, `==`, `>`) 两侧加空格。
*   在逗号 `,` 后面加空格。
*   在类型提示的冒号 `:` 后面加空格。
*   不要在函数名和左括号 `(` 之间加空格。
*   在单行字典的 `{}` 内部两侧添加空格，以和数组的 `[]` 区分。
	*   `var dict = { "key": "value" }`
	*   `var array = [1, 2, 3]`

### 5.2 行尾逗号
*   在多行书写的数组、字典的最后一个元素后面，总是加上一个逗号。这会让版本控制的差异对比（diff）更清晰，且添加新元素更方便。枚举末项的逗号可选，见第 5.9 节的 `enum_layout`。
	```gdscript
	var my_array = [
		"one",
		"two",
		"three", # <-- 这个逗号很重要
	]
	```

### 5.3 多行语句
*   对于需要换行的表达式（如复杂的 `if` 条件），推荐使用圆括号 `()` 保持表达式连续，避免反斜杠 `\` 续行。必须按层次展开的情形见 [可读性硬规则](#59-可读性硬规则)；简单合法的显式续行不因这项建议自动成为违规。
*   换行时，逻辑运算符 `and` 或 `or` 应放在下一行的开头，并增加一级缩进。
	```gdscript
	if (
		long_variable_name_a > 10
		and long_variable_name_b < 20
		and is_ready
	):
		print("Condition met")
	```

### 5.4 布尔运算符
*   优先使用单词形式的运算符，它们更易读：`and`, `or`, `not`，而不是 `&&`, `||`, `!`。

### 5.5 数字格式
*   **浮点数**: 不要省略前导或后缀的零。使用 `1.0` 和 `0.5`，而不是 `1.` 或 `.5`。
*   **十六进制**: 使用小写字母，例如 `#ffffff`。
*   **大数字**: 使用下划线 `_` 作为千位分隔符来提高可读性。
	*   示例: `var large_number = 1_000_000`

### 5.6 代码简洁性
*   **一条语句一行**: 避免使用分号 `;` 在一行内写多条语句。
*   **避免冗余括号**: 除非为了改变运算优先级或多行书写，否则不要在 `if` 语句或表达式中滥用括号。

### 5.7 字符串
*   优先使用双引号 `"` 来定义字符串，保持一致性。

### 5.8 开发者诊断与显示语言

GF 自有的开发者错误与警告采用固定格式 `[GFOwner][owner_snake.reason] English explanation.`。`owner_snake` 对应 owner 去掉 `GF` 前缀后的 snake_case 名称，例如 `GFStorageUtility` 使用 `storage_utility`；`reason` 描述稳定的诊断语义。框架模板、标点和框架提供的动态详情使用 ASCII 英文，模板以英文句号结束，不随游戏语言切换。路径、资源名和其他运行时参数可以包含任意 Unicode，不得为了满足模板规则翻译、截断或替换这些数据。

```gdscript
push_error("[GFStorageUtility][storage_utility.resource_null] Cannot save_resource: resource is null.")
push_warning("[GFAudioUtility][audio_utility.bus_missing] Audio bus not found: %s." % bus_name)
```

同一诊断语义优先复用既有 ID；措辞修正保留 ID，语义变化才建立新 ID。同一次源码中，一个 ID 必须对应同一 owner、同一模板和同一严重级别。诊断 ID 用于检索和关联问题，与结果对象的 `error_kind` 等结构化字段分别维护；程序应读取结构化结果，不解析自然语言说明来决定控制流。测试应断言稳定 ID 和必要的运行时上下文，不能把原有精确断言统一改成仅检查输出次数。

诊断迁移保留原生 `push_error()` / `push_warning()`、严重级别、输出次数和调用栈，不通过新增日志转发层改变输出行为，也不向 kernel 引入 `GFLogUtility`。动态转发须审查所有框架消息生产者及其详情。项目通过 `GFLogUtility` 或公开消息参数提供的自由文本属于项目日志，保留调用方语言、现有过滤规则和内容边界。

GF 自有的编辑器按钮、菜单、页签、Inspector 展示、空状态、悬浮说明、搜索关键词以及面向作者的报告文字均须使用稳定的公开文案键。内置键同时提供 `en` 和 `zh_CN`，词表归所属包并登记到 `addons/gf/editor_text_catalogs.json`。控件通过 `GFEditorText.text()` 取词，贡献清单以 `@gf:键` 引用。项目通过 `gf/editor/text_catalog` 选择项目自己的 JSON，逐语言、逐键覆盖。此设置须支持通过 Godot 的恢复默认值操作解除覆盖并保留项目文件。个人通过编辑器设置 `gf/editor/language` 选择语言。文案迁移须测试内置中英文、英文回退和局部项目覆盖。

外部 GF 工具通过自己的 v4 工具贡献清单声明 `editor_text_catalog_paths`，随包词条使用 `扩展ID:本地键`。项目覆盖沿用同一键。恢复覆盖时须保留工具的默认译文，停用工具后须撤销该工具词条。重复声明应在扩展应用报告中给出所属工具与冲突文件。

显示模板在填入项目名称、路径和输入值之前取词。同一语义复用同一键。动作 ID、配置值、节点路径、代码模板、原始报告和项目提供的自由文本保留其数据语义。GF 工具面板的固定页签子节点使用稳定的英文标识，例如 `Findings`。显示标题通过 `TabContainer.set_tab_title()` 设置为词表译文，切换语言、覆盖标题或两个标题同名时，节点路径均须保持稳定。工作区页面及原生调试页签也遵守此规则。菜单分组与任务选择使用稳定 ID，已解析的标题只显示一次。选项将稳定值存入 metadata。预览有效性比较和后台结果使用原始值，界面显示时才翻译已知的框架消息。作者自定义的名称、设备标签和第三方诊断按来源识别，即使内容恰好与内置词条相同也保留原文。开发者诊断沿用本节的固定英文契约。[编辑器语言与文案覆盖](docs/zh/editor/editor-localization.md)

动态诊断在生产者处用 `GFDiagnosticMessage` 绑定稳定词条键、原始参数和日志原文。跨线程、进程或报告转换时一并传递绑定。编辑器按键格式化，项目文字与路径始终作为参数或自由文本传递。测试应覆盖参数中包含模板分隔词、两组参数生成同一原文以及切换语言后复用报告。原生编辑器验收用稳定控件或动作标识驱动操作，并在隔离设置中显式选择断言所用的语言。


### 5.9 可读性硬规则

以下规则适用于 `addons/gf` 与 `tests/gf_core` 下的 `.gd`、`.gd.txt` 和 `.gdtemplate` 自有源码及模板。检查识别真实 GDScript 结构，注释、字符串示例和模板字符串载荷不产生代码；第三方 vendored 插件遵循自身契约。

排版只按结构决定，**不设置行宽或列数上限**。名称、路径、字符串长度不触发换行。迁移保留注释原文、字面量内容、声明顺序、公开 API、类型、名称、求值顺序、运算优先级、短路行为、条件分支惰性求值和闭包捕获。只允许有证据的空白、分组括号、必要续行标记及容器尾逗号调整，不通过提取 helper、提前计算或改变控制流消除格式问题。

#### 统一判断顺序

先识别声明、调用、容器、索引、表达式分组和正文所属作用域，再从内向外确定布局。**两个简单项保持同行，三个及以上直接项逐项展开；单项按其内部结构决定。** 原文件已经换行，不构成继续换行的理由。简单项的具体边界按下表的语法 owner 判断，不以名称或文字长度代替。

“直接项”不包含后代结构的项：函数类型 `Dictionary[String, int]` 中的逗号不是参数分隔；调用参数内部的数组元素不计入外层参数；字典的键和值是独立表达式域；匿名函数正文中的语句重新开始自己的表达式域。

| 结构 | 必须采用的布局 |
|---|---|
| 普通调用、构造器、反射调用 | 无参数同行；一个参数且子结构可同行时同行；恰两个原子参数同行；三个及以上参数或两个中含非原子表达式时展开。单参数的子结构必须多行时，外围按层次展开。复杂接收者不能豁免参数区域 |
| 函数、信号、匿名函数参数头 | 至多两个普通参数同行；三个及以上直接参数逐项展开。参数名、类型和默认值合起来是一个参数；默认值必须多行时，即使参数不超过两个也展开 |
| 数组 | 空数组 `[]` 同行；至多两个完整元素的子结构均可同行时同行；三个及以上元素展开。包含非空嵌套数组/字典或需要展开的子结构时，所属容器展开 |
| 字典 | 空字典 `{}` 同行；至多两个字段且键值子结构均可同行、没有非空嵌套容器时同行；三个及以上字段或需要展开的子结构按层展开 |
| 枚举 | 非空枚举逐成员展开，末逗号可选；不套用普通单项清单合并规则 |
| 注解参数 | 注解是独立语法 owner，平坦元数据参数同行，不按普通调用参数计数；子表达式必须展开时保留该子层 |
| 布尔组合 | 三个及以上布尔项按原有逻辑层次展开，`and`/`or` 位于续行开头；至多两个且子结构可同行的判断同行。参与必须展开的父层组合的内层布尔组也按层展开 |
| 单层条件表达式 | 一个条件选择且各槽位子结构可同行时同行；子结构必须多行时，展开该子层 |
| 嵌套条件表达式 | 各嵌套层明确分组、逐层展开，不能把多个 `if ... else ...` 连成一行 |
| 普通算术、比较、位运算 | 子结构可同行时完整表达式同行，不按操作数数量或文字长度拆行；子层必须展开时利用该子层续行，保留必要优先级 |
| 简单字符串相加 | 完整平坦拼接同行，保留原字面量、运算符和优先级括号，不自动合并字面量内容 |
| 单值字符串格式化 | 一个格式化值及其子结构都可同行时，完整表达式同行；值来自调用、索引、转换或 `await` 不单独构成换行理由。子结构必须多行时，按该子层展开 |
| 数组实参字符串格式化 | 字符串模板自身同行，`%` 从下一续行开始，实参数组按自身项数及子层规则排版；不作为普通算术强制合并 |
| 索引 | 完整下标子结构可同行时 `values[index]` 同行；下标必须多行时按索引层展开，索引不增加数组尾逗号 |
| 调用/成员链 | 全部阶段可同行时整链同行；多行阶段之后的成员、索引和调用后缀续接所属闭合行，避免为外观另包分组；点号紧邻后面的成员名 |
| 保留的普通分组 | 子结构可同行时分组同行；真正多行时首代码在下一行、直接续行加一个 Tab、右括号独立回本层；必要分组不能因单项而删除 |

注解按用途绑定：单个可同行的字段型注解（如 `@export`、`@export_range`、`@export_enum`）与所属变量声明同行；多个字段型注解保持各自完整顺序，位于同一声明块中。`@tool`、`@icon`、`@export_group`、`@export_subgroup` 和 warning 指令按自身用途独立成行，不机械粘到下一声明上。

普通算术的同行规则不覆盖布尔组合、嵌套条件和数组实参字符串格式化。类型转换、`await`、匿名函数和复杂接收者的括号必要性必须按完整表达式证明；保留括号也必须满足自身布局，不能成为整段免检范围。

#### 清单、字典头与闭合层次

`list_layout`、`declaration_parameter_layout`、`multi_argument_call_layout`、`dictionary_layout`、`multiline_items`：展开清单时，开头分隔符后换行，每个直接项独立起行；项的开头比该层开头行增加一个 Tab。每个子调用、容器和条件按自身层次展开。

`dictionary_entry_layout`：单行键、直接分隔符（`:` 或 `=`）和值的第一个 token 同行；不能将值另放到与键同级的一行。值是多行调用、容器、分组或匿名函数时，值起点仍接在键后，然后展开内部结构。

`closing_delimiter`、`continuation_indentation`、`expression_group_layout`：每个展开层独立关闭，闭合分隔符回到该层开头行缩进；不能粘在最后一个值或匿名函数正文末尾，也不能把两个展开层的闭合挤在一行。逗号、返回类型、控制冒号和真实运算/成员/索引后缀附着所属层；`as Type` 附着被转换操作数的闭合行，不另造分组。

`trailing_comma`：多行数组和字典的最后一项保留尾逗号；枚举末逗号可选，调用和索引不套用数组尾逗号要求。原有合法单行尾逗号保留。

```gdscript
set_value("key", value)
consume(build_value(source))

func capture(snapshot: Dictionary, budget: Dictionary) -> Dictionary:
	return snapshot

var result: Dictionary = {
	"ok": true,
	"metadata": { "revision": revision, "source": source },
}
var flags: Array = [
	first,
	second,
	third,
]
participating_node_paths[read_path(node_entry)] = true
```

#### 表达式、分组与求值边界

`condition_layout`：完整布尔域独立计项。覆盖控制头、初始化、赋值/复合赋值、返回值、调用参数、索引、数组项、字典键与值、参数默认值及条件表达式各槽位。保留原分组、操作数顺序和短路；参与复杂布尔组合的内层布尔组也按层次展开。已有调用、容器或必要分组能提供续行载体时直接利用；完整独立表达式缺少载体时才增加必要外层分组。

`nested_ternary`：独立字典键和值、独立清单项中的条件表达式不互相算嵌套；真正嵌套仍逐层分组。子调用、容器与匿名函数正文不计入父层条件数量。

`argument_group_layout`、`call_group_layout`、`cast_layout`：普通调用参数已有续行载体，完整参数额外的多行分组可在已证明范围去掉；完整赋值/return 的普通调用或直接调用结果转换也不额外包裹。仅包裹运算式一部分、改变优先级/访问次序、涉及 `await`、条件选择、匿名函数解析或真实物理边界的分组，不能套用这些窄范围删除规则。原有单行原子分组不因此自动删除。

`atomic_group_layout`、`simple_call_layout`：简单原子包括名称/成员名称链、数字、单行字符串、空容器及一层一元运算，允许只包裹该原子的原有分组。一个参数不是原子时，继续使用上表的子结构判断，不能永久允许两套排版。

`simple_string_layout`：机械可确认的平坦 `+` 链至少含一个单行 String 字面量，其他项只为单行 String、名称/成员链或原子分组。raw 和物理上单行的三引号 String 可参与；真实跨行字符串、非 String 字面量和复杂子表达式不猜测为简单拼接。纯变量相加的类型不能按变量名猜测，仍使用普通表达式结构规则。

`simple_format_layout`：简单标量右侧为名称/成员链、String、数字、布尔值、`null` 或一层一元运算。调用、索引、转换、`await`、条件表达式等单值不属于这个专用规则的原子范围，继续由 `expression_layout` 根据完整子结构决定；不能仅因非原子而强制拆行。数组实参格式化有自己的续行规则，不能由普通算术 fallback 吞并。

不以变量名猜测 `%` 的模板类型；普通取模保留运算优先级和原有操作数。单值格式化同样不得为了换行把外围比较、算术或条件选择吸收到实参中。

```gdscript
if (
	generation != _generation
	or not is_active
	or not is_instance_valid(target)
):
	return false

var selected_registry: Registry = registry if registry != null else Registry.get_shared()

push_warning("Cannot play the timeline: %s." % captured_plan.error)
push_warning("Configuration loaded: %s" % str(records))
push_warning(
	("Request state=%s " + "issue_count=%d.")
	% [state, issue_count]
)

return await (reader.read(request, options))
```

#### 正文、成员与空白

`inline_body`、`statement_separator`、`suite_indentation`：函数、内部类、匿名函数、控制语句、match 分支和属性访问器正文从下一行开始，每个直接正文相对所属头部恰增加一个 Tab。一条语句一行，禁止分号多语句。多行签名/initializer 的末行不改变正文所属头部的基准。表达式续行缩进与正文缩进独立识别。

`lambda_argument_separator`：调用最后一个参数为多行匿名函数，且该调用在表达式上嵌入另一个调用、分组、数组或字典时，保留该参数必要尾逗号；逗号在匿名函数最后一个正文 token 后、行尾注释之前。匿名函数正文内独立调用按自身作用域重新判断，不能仅因外围存在匿名函数就追加逗号。顶层调用和变量赋值的匿名函数不因此增加逗号。

`match_pattern_layout`：多模式分支一旦跨物理行，每个直接模式独立一行，保留必要反斜杠续行，最后模式后保留所属冒号。模式内部数组/字典的逗号不计为分支直接模式；guard 是独立布尔域。不能为套用容器规则改写模式、绑定或 guard。

`section_spacing`：成员区独立章节标题前两空行、后一个空行；连续空章节标题之间两空行。文件开头/结尾不为不存在内容补空行。函数正文、调用内部和字符串中的类似标题不当成员章节。

`definition_spacing`：同 owner 相邻命名函数、枚举或内部类定义之间两空行，文档/注解归后一个声明块；中间有章节时按章节间隔，有其他数据成员时不算相邻定义。

`member_block_spacing`、`member_doc_binding`：有文档的数据成员完整声明块之后留一个空行；连续无文档单行成员不插空行；文档与所属注解/声明之间不插空行。多行 initializer/property suite 属于同一成员块，`@export_group` 等组指令不是数据成员。章节与相邻定义的两空行优先；不机械改写函数内部逻辑分段。

基础 token 间隔遵循第 5.1 节：二元运算符及返回类型箭头两侧一个空格，一元运算符与操作数按各自语法紧邻；逗号后同一行有下一项时一个空格；类型/键值冒号后同一行有值时一个空格；调用名称与左括号紧邻；单行调用/数组/索引/普通分组不加内侧空格，非空单行字典两侧各一个空格。类型参数、节点简写、模式和字面量中的符号不能冒充一般二元运算符。

#### 物理边界与校验

注释、显式续行和真实跨行字面量保留原文与绑定，不能移动或删改它们来达到单行。边界只保护其真实范围，独立后代调用和容器继续检查；已有多行形式仍满足能独立确定的逐项、缩进和闭合规则。替换或增加代码区必要续行标记时，必须证明原 token 顺序和字面量/注释不变，并通过原生解析；字符串中的反斜杠不作标记处理。

三引号字符串载荷是不透明文本，结束后的代码继续检查。模板占位内容保留原字节，并以受控展开实例检查真实结构。不得使用文件忽略、行内 suppression、永久违规基线或只检查 diff 行代替全量校验。

每类结构必须同时有规范正例、可触发校验的反例和跨上下文组合用例；检查名称/路径变长不改变布局，第二次格式化零变更。新增/删除括号、逗号和续行标记需要独立语法树等价与原生解析证据。静态零问题不代替业务设计审查、LSP/warning、GUT 和 Full 验收。

---

## 6. 文件格式与编码

*   **编码**: 所有 `.gd` 文件必须使用 **UTF-8** 编码（不带BOM）。
*   **换行符**: 使用 **Unix-style** 换行符 (**LF**)，而不是Windows-style (CRLF)。
*   **文件末尾**: 所有文件应以一个空行结束。
*   **缩进**: 使用制表符 (`Tab`) 进行缩进，而不是空格。

> 注意: 以上四条均为Godot编辑器的默认行为，保持默认设置即可。
