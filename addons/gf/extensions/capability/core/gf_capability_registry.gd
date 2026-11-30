## 场景容器借助登记凭证管理子能力的抽象架构协议。
## [br]
## @api public
## [br]
## @category protocol
## [br]
## @since unreleased
@abstract
class_name GFCapabilityRegistry
extends GFUtility


# --- 公共方法 ---

## 登记场景子节点并返回本次登记的唯一凭证。同一实例再次显式登记会撤销旧凭证。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param receiver: 子能力所属的节点。
## [br]
## @param child: 场景容器持有的子能力。
## [br]
## @param capability_type: 子能力的登记键。
## [br]
## @param renew_existing: 默认为 true，再次登记时换发凭证。容器扫描传 false，已有持票人时须保留原凭证并返回 null。
## [br]
## @return: 调用方应归还的凭证。已有其他持票人且未请求换发，或子能力未由本服务登记时返回 null。
@abstract
func register_scene_child(
	receiver: Node,
	child: Node,
	capability_type: Script,
	renew_existing: bool = true
) -> RefCounted


## 只注销与凭证匹配的登记，同一实例以新凭证再次登记后旧凭证失效。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param receiver: 子能力所属的节点。
## [br]
## @param capability_type: 已登记的子能力键。
## [br]
## @param registration: register_scene_child() 发放的凭证。
@abstract
func unregister_scene_child(
	receiver: Node,
	capability_type: Script,
	registration: RefCounted
) -> void
