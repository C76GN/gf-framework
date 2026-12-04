@tool

## GFUIMotionEffect: 可由项目资源实现的界面动效。配置资源共享，所有播放状态由 bind_target 返回的实例持有。
## [br]
## @api public
## [br]
## @category protocol
## [br]
## @since unreleased
class_name GFUIMotionEffect
extends Resource


# --- 公共方法 ---

## 声明从项目具名输入读取的类型，供播放器在替换旧会话前检查。
## [br]
## @api public
## [br]
## @return: 输入名到 Godot 类型的映射。
## [br]
## @schema return: Dictionary，StringName 输入名映射到 typeof 常量、原生类或项目 Script。
## [br]
## @since unreleased
func input_types() -> Dictionary:
	return {}


## 返回该效果在一个目标上写入的属性，用于定位冲突。空集合适合独占自绘子节点的效果。
## [br]
## @api public
## [br]
## @return: 相对目标的属性路径。
## [br]
## @since unreleased
func written_properties() -> Array[NodePath]:
	return []


## 覆写此方法检查目标和输入。绑定前调用，校验期间不得修改目标。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param _target: 待校验的目标。
## [br]
## @param _inputs: 本次播放的输入。
## [br]
## @schema _inputs: Dictionary of project input values.
## [br]
## @return 成功时返回空字典，失败时使用 GFDiagnosticMessage.create() 记录原因。空词条 ID 可保留项目原文。
## [br]
## @schema return: Empty Dictionary or GFDiagnosticMessage record.
func binding_diagnostic(_target: Object, _inputs: Dictionary) -> Dictionary:
	return {}


## 创建本次播放的操作。准备阶段只捕获基线，首次采样才向目标写入。
## [br]
## @api public
## [br]
## @param _target: 已验证的目标。
## [br]
## @param _inputs: 已验证的项目输入。
## [br]
## @schema _inputs: Dictionary，以 StringName 映射到运行时输入。
## [br]
## @return: 新建的绑定，null 表示无法准备。
## [br]
## @since unreleased
func bind_target(_target: Object, _inputs: Dictionary) -> GFUIMotionBinding:
	return null
