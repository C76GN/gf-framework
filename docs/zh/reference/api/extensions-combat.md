# Combat API

模块：`extensions/combat`

## 类别概览

| 类别 | 类 | 成员 | 方法 |
|---|---:|---:|---:|
| [运行时服务](#category-runtime_service) | 2 | 17 | 16 |
| [协议与扩展点](#category-protocol) | 12 | 114 | 68 |
| [资源定义](#category-resource_definition) | 26 | 186 | 73 |
| [运行时句柄](#category-runtime_handle) | 19 | 256 | 115 |
| [值对象](#category-value_object) | 14 | 133 | 96 |
| [事件契约](#category-event_contract) | 4 | 8 | 0 |

## 类

<a id="category-runtime_service"></a>

### 运行时服务

| 类 | 继承 | 源文件 |
|---|---|---|
| [`GFCombatSystem`](classes/GFCombatSystem.md#gfcombatsystem) | `GFSystem` | `addons/gf/extensions/combat/core/gf_combat_system.gd` |
| [`GFSkillTargetingUtility2D`](classes/GFSkillTargetingUtility2D.md#gfskilltargetingutility2d) | `GFUtility` | `addons/gf/extensions/combat/skills/gf_skill_targeting_utility_2d.gd` |

<a id="category-protocol"></a>

### 协议与扩展点

| 类 | 继承 | 源文件 |
|---|---|---|
| [`GFBuff`](classes/GFBuff.md#gfbuff) | `RefCounted` | `addons/gf/extensions/combat/attributes/gf_buff.gd` |
| [`GFBuffCheck`](classes/GFBuffCheck.md#gfbuffcheck) | `Resource` | `addons/gf/extensions/combat/attributes/gf_buff_check.gd` |
| [`GFBuffEffect`](classes/GFBuffEffect.md#gfbuffeffect) | `Resource` | `addons/gf/extensions/combat/attributes/gf_buff_effect.gd` |
| [`GFProjectileBodyAdapter2D`](classes/GFProjectileBodyAdapter2D.md#gfprojectilebodyadapter2d) | `GFProjectileBodyAdapter` | `addons/gf/extensions/combat/projectiles/gf_projectile_body_adapter_2d.gd` |
| [`GFProjectileBodyAdapter3D`](classes/GFProjectileBodyAdapter3D.md#gfprojectilebodyadapter3d) | `GFProjectileBodyAdapter` | `addons/gf/extensions/combat/projectiles/gf_projectile_body_adapter_3d.gd` |
| [`GFProjectileLifetimePolicy`](classes/GFProjectileLifetimePolicy.md#gfprojectilelifetimepolicy) | `Resource` | `addons/gf/extensions/combat/projectiles/gf_projectile_lifetime_policy.gd` |
| [`GFProjectileMotion2D`](classes/GFProjectileMotion2D.md#gfprojectilemotion2d) | `GFProjectileMotion` | `addons/gf/extensions/combat/projectiles/gf_projectile_motion_2d.gd` |
| [`GFProjectileMotion3D`](classes/GFProjectileMotion3D.md#gfprojectilemotion3d) | `GFProjectileMotion` | `addons/gf/extensions/combat/projectiles/gf_projectile_motion_3d.gd` |
| [`GFProjectileSpawnPattern2D`](classes/GFProjectileSpawnPattern2D.md#gfprojectilespawnpattern2d) | `Resource` | `addons/gf/extensions/combat/projectiles/gf_projectile_spawn_pattern_2d.gd` |
| [`GFProjectileSpawnPattern3D`](classes/GFProjectileSpawnPattern3D.md#gfprojectilespawnpattern3d) | `Resource` | `addons/gf/extensions/combat/projectiles/gf_projectile_spawn_pattern_3d.gd` |
| [`GFSkill`](classes/GFSkill.md#gfskill) | `RefCounted` | `addons/gf/extensions/combat/skills/gf_skill.gd` |
| [`GFSkillActivationStep`](classes/GFSkillActivationStep.md#gfskillactivationstep) | `RefCounted` | `addons/gf/extensions/combat/skills/gf_skill_activation_step.gd` |

<a id="category-resource_definition"></a>

### 资源定义

| 类 | 继承 | 源文件 |
|---|---|---|
| [`GFBuffRecipe`](classes/GFBuffRecipe.md#gfbuffrecipe) | `Resource` | `addons/gf/extensions/combat/attributes/gf_buff_recipe.gd` |
| [`GFCombatAction`](classes/GFCombatAction.md#gfcombataction) | `Resource` | `addons/gf/extensions/combat/actions/gf_combat_action.gd` |
| [`GFCombatActionModifier`](classes/GFCombatActionModifier.md#gfcombatactionmodifier) | `Resource` | `addons/gf/extensions/combat/actions/gf_combat_action_modifier.gd` |
| [`GFHitCollisionShapeConfig2D`](classes/GFHitCollisionShapeConfig2D.md#gfhitcollisionshapeconfig2d) | `Resource` | `addons/gf/extensions/combat/hit_detection/gf_hit_collision_shape_config_2d.gd` |
| [`GFHitCollisionShapeConfig3D`](classes/GFHitCollisionShapeConfig3D.md#gfhitcollisionshapeconfig3d) | `Resource` | `addons/gf/extensions/combat/hit_detection/gf_hit_collision_shape_config_3d.gd` |
| [`GFHomingProjectileMotion2D`](classes/GFHomingProjectileMotion2D.md#gfhomingprojectilemotion2d) | `GFProjectileMotion2D` | `addons/gf/extensions/combat/projectiles/gf_homing_projectile_motion_2d.gd` |
| [`GFHomingProjectileMotion3D`](classes/GFHomingProjectileMotion3D.md#gfhomingprojectilemotion3d) | `GFProjectileMotion3D` | `addons/gf/extensions/combat/projectiles/gf_homing_projectile_motion_3d.gd` |
| [`GFLinearProjectileMotion2D`](classes/GFLinearProjectileMotion2D.md#gflinearprojectilemotion2d) | `GFProjectileMotion2D` | `addons/gf/extensions/combat/projectiles/gf_linear_projectile_motion_2d.gd` |
| [`GFLinearProjectileMotion3D`](classes/GFLinearProjectileMotion3D.md#gflinearprojectilemotion3d) | `GFProjectileMotion3D` | `addons/gf/extensions/combat/projectiles/gf_linear_projectile_motion_3d.gd` |
| [`GFProjectileBodyAdapter`](classes/GFProjectileBodyAdapter.md#gfprojectilebodyadapter) | `Resource` | `addons/gf/extensions/combat/projectiles/gf_projectile_body_adapter.gd` |
| [`GFProjectileBurstPattern2D`](classes/GFProjectileBurstPattern2D.md#gfprojectileburstpattern2d) | `GFProjectileSpawnPattern2D` | `addons/gf/extensions/combat/projectiles/gf_projectile_burst_pattern_2d.gd` |
| [`GFProjectileCatalog`](classes/GFProjectileCatalog.md#gfprojectilecatalog) | `Resource` | `addons/gf/extensions/combat/projectiles/gf_projectile_catalog.gd` |
| [`GFProjectileCatalogEntry`](classes/GFProjectileCatalogEntry.md#gfprojectilecatalogentry) | `Resource` | `addons/gf/extensions/combat/projectiles/gf_projectile_catalog_entry.gd` |
| [`GFProjectileCharacterBodyAdapter2D`](classes/GFProjectileCharacterBodyAdapter2D.md#gfprojectilecharacterbodyadapter2d) | `GFProjectileBodyAdapter2D` | `addons/gf/extensions/combat/projectiles/gf_projectile_character_body_adapter_2d.gd` |
| [`GFProjectileCharacterBodyAdapter3D`](classes/GFProjectileCharacterBodyAdapter3D.md#gfprojectilecharacterbodyadapter3d) | `GFProjectileBodyAdapter3D` | `addons/gf/extensions/combat/projectiles/gf_projectile_character_body_adapter_3d.gd` |
| [`GFProjectileConePattern3D`](classes/GFProjectileConePattern3D.md#gfprojectileconepattern3d) | `GFProjectileSpawnPattern3D` | `addons/gf/extensions/combat/projectiles/gf_projectile_cone_pattern_3d.gd` |
| [`GFProjectileDefinition`](classes/GFProjectileDefinition.md#gfprojectiledefinition) | `Resource` | `addons/gf/extensions/combat/projectiles/gf_projectile_definition.gd` |
| [`GFProjectileDefinition2D`](classes/GFProjectileDefinition2D.md#gfprojectiledefinition2d) | `GFProjectileDefinition` | `addons/gf/extensions/combat/projectiles/gf_projectile_definition_2d.gd` |
| [`GFProjectileDefinition3D`](classes/GFProjectileDefinition3D.md#gfprojectiledefinition3d) | `GFProjectileDefinition` | `addons/gf/extensions/combat/projectiles/gf_projectile_definition_3d.gd` |
| [`GFProjectileEmissionPolicy`](classes/GFProjectileEmissionPolicy.md#gfprojectileemissionpolicy) | `Resource` | `addons/gf/extensions/combat/projectiles/gf_projectile_emission_policy.gd` |
| [`GFProjectileLineSpawnPattern2D`](classes/GFProjectileLineSpawnPattern2D.md#gfprojectilelinespawnpattern2d) | `GFProjectileSpawnPattern2D` | `addons/gf/extensions/combat/projectiles/gf_projectile_line_spawn_pattern_2d.gd` |
| [`GFProjectileLineSpawnPattern3D`](classes/GFProjectileLineSpawnPattern3D.md#gfprojectilelinespawnpattern3d) | `GFProjectileSpawnPattern3D` | `addons/gf/extensions/combat/projectiles/gf_projectile_line_spawn_pattern_3d.gd` |
| [`GFProjectileMotion`](classes/GFProjectileMotion.md#gfprojectilemotion) | `Resource` | `addons/gf/extensions/combat/projectiles/gf_projectile_motion.gd` |
| [`GFProjectileTransformBodyAdapter2D`](classes/GFProjectileTransformBodyAdapter2D.md#gfprojectiletransformbodyadapter2d) | `GFProjectileBodyAdapter2D` | `addons/gf/extensions/combat/projectiles/gf_projectile_transform_body_adapter_2d.gd` |
| [`GFProjectileTransformBodyAdapter3D`](classes/GFProjectileTransformBodyAdapter3D.md#gfprojectiletransformbodyadapter3d) | `GFProjectileBodyAdapter3D` | `addons/gf/extensions/combat/projectiles/gf_projectile_transform_body_adapter_3d.gd` |
| [`GFSkillTargetingRule2D`](classes/GFSkillTargetingRule2D.md#gfskilltargetingrule2d) | `Resource` | `addons/gf/extensions/combat/skills/gf_skill_targeting_rule_2d.gd` |

<a id="category-runtime_handle"></a>

### 运行时句柄

| 类 | 继承 | 源文件 |
|---|---|---|
| [`GFCombatGauge`](classes/GFCombatGauge.md#gfcombatgauge) | `Node` | `addons/gf/extensions/combat/attributes/gf_combat_gauge.gd` |
| [`GFHitBox2D`](classes/GFHitBox2D.md#gfhitbox2d) | `Area2D` | `addons/gf/extensions/combat/hit_detection/gf_hit_box_2d.gd` |
| [`GFHitBox3D`](classes/GFHitBox3D.md#gfhitbox3d) | `Area3D` | `addons/gf/extensions/combat/hit_detection/gf_hit_box_3d.gd` |
| [`GFHitBoxState2D`](classes/GFHitBoxState2D.md#gfhitboxstate2d) | `Node2D` | `addons/gf/extensions/combat/hit_detection/gf_hit_box_state_2d.gd` |
| [`GFHitBoxState3D`](classes/GFHitBoxState3D.md#gfhitboxstate3d) | `Node3D` | `addons/gf/extensions/combat/hit_detection/gf_hit_box_state_3d.gd` |
| [`GFHitScan2D`](classes/GFHitScan2D.md#gfhitscan2d) | `RayCast2D` | `addons/gf/extensions/combat/hit_detection/gf_hit_scan_2d.gd` |
| [`GFHitScan3D`](classes/GFHitScan3D.md#gfhitscan3d) | `RayCast3D` | `addons/gf/extensions/combat/hit_detection/gf_hit_scan_3d.gd` |
| [`GFHurtBox2D`](classes/GFHurtBox2D.md#gfhurtbox2d) | `Area2D` | `addons/gf/extensions/combat/hit_detection/gf_hurt_box_2d.gd` |
| [`GFHurtBox3D`](classes/GFHurtBox3D.md#gfhurtbox3d) | `Area3D` | `addons/gf/extensions/combat/hit_detection/gf_hurt_box_3d.gd` |
| [`GFModifiedAttribute`](classes/GFModifiedAttribute.md#gfmodifiedattribute) | `RefCounted` | `addons/gf/extensions/combat/attributes/gf_modified_attribute.gd` |
| [`GFModifiedAttributeSet`](classes/GFModifiedAttributeSet.md#gfmodifiedattributeset) | `RefCounted` | `addons/gf/extensions/combat/attributes/gf_modified_attribute_set.gd` |
| [`GFProjectile2D`](classes/GFProjectile2D.md#gfprojectile2d) | `GFProjectileRuntime` | `addons/gf/extensions/combat/projectiles/gf_projectile_2d.gd` |
| [`GFProjectile3D`](classes/GFProjectile3D.md#gfprojectile3d) | `GFProjectileRuntime` | `addons/gf/extensions/combat/projectiles/gf_projectile_3d.gd` |
| [`GFProjectileEmitter2D`](classes/GFProjectileEmitter2D.md#gfprojectileemitter2d) | `Node2D` | `addons/gf/extensions/combat/projectiles/gf_projectile_emitter_2d.gd` |
| [`GFProjectileEmitter3D`](classes/GFProjectileEmitter3D.md#gfprojectileemitter3d) | `Node3D` | `addons/gf/extensions/combat/projectiles/gf_projectile_emitter_3d.gd` |
| [`GFProjectileMotionState`](classes/GFProjectileMotionState.md#gfprojectilemotionstate) | `RefCounted` | `addons/gf/extensions/combat/projectiles/gf_projectile_motion_state.gd` |
| [`GFProjectileRuntime`](classes/GFProjectileRuntime.md#gfprojectileruntime) | `Node` | `addons/gf/extensions/combat/projectiles/gf_projectile_runtime.gd` |
| [`GFProjectileSession`](classes/GFProjectileSession.md#gfprojectilesession) | `RefCounted` | `addons/gf/extensions/combat/projectiles/gf_projectile_session.gd` |
| [`GFTagComponent`](classes/GFTagComponent.md#gftagcomponent) | `RefCounted` | `addons/gf/extensions/combat/tags/gf_tag_component.gd` |

<a id="category-value_object"></a>

### 值对象

| 类 | 继承 | 源文件 |
|---|---|---|
| [`GFCombatActionResult`](classes/GFCombatActionResult.md#gfcombatactionresult) | `RefCounted` | `addons/gf/extensions/combat/actions/gf_combat_action_result.gd` |
| [`GFCombatHitContext`](classes/GFCombatHitContext.md#gfcombathitcontext) | `RefCounted` | `addons/gf/extensions/combat/hit_detection/gf_combat_hit_context.gd` |
| [`GFModifier`](classes/GFModifier.md#gfmodifier) | `RefCounted` | `addons/gf/extensions/combat/attributes/gf_modifier.gd` |
| [`GFProjectileBinding`](classes/GFProjectileBinding.md#gfprojectilebinding) | `RefCounted` | `addons/gf/extensions/combat/projectiles/gf_projectile_binding.gd` |
| [`GFProjectileBinding2D`](classes/GFProjectileBinding2D.md#gfprojectilebinding2d) | `GFProjectileBinding` | `addons/gf/extensions/combat/projectiles/gf_projectile_binding_2d.gd` |
| [`GFProjectileBinding3D`](classes/GFProjectileBinding3D.md#gfprojectilebinding3d) | `GFProjectileBinding` | `addons/gf/extensions/combat/projectiles/gf_projectile_binding_3d.gd` |
| [`GFProjectileBodyResult2D`](classes/GFProjectileBodyResult2D.md#gfprojectilebodyresult2d) | `RefCounted` | `addons/gf/extensions/combat/projectiles/gf_projectile_body_result_2d.gd` |
| [`GFProjectileBodyResult3D`](classes/GFProjectileBodyResult3D.md#gfprojectilebodyresult3d) | `RefCounted` | `addons/gf/extensions/combat/projectiles/gf_projectile_body_result_3d.gd` |
| [`GFProjectileEmissionResult`](classes/GFProjectileEmissionResult.md#gfprojectileemissionresult) | `RefCounted` | `addons/gf/extensions/combat/projectiles/gf_projectile_emission_result.gd` |
| [`GFProjectileLaunchInput2D`](classes/GFProjectileLaunchInput2D.md#gfprojectilelaunchinput2d) | `Resource` | `addons/gf/extensions/combat/projectiles/gf_projectile_launch_input_2d.gd` |
| [`GFProjectileLaunchInput3D`](classes/GFProjectileLaunchInput3D.md#gfprojectilelaunchinput3d) | `Resource` | `addons/gf/extensions/combat/projectiles/gf_projectile_launch_input_3d.gd` |
| [`GFProjectileMotionIntent2D`](classes/GFProjectileMotionIntent2D.md#gfprojectilemotionintent2d) | `RefCounted` | `addons/gf/extensions/combat/projectiles/gf_projectile_motion_intent_2d.gd` |
| [`GFProjectileMotionIntent3D`](classes/GFProjectileMotionIntent3D.md#gfprojectilemotionintent3d) | `RefCounted` | `addons/gf/extensions/combat/projectiles/gf_projectile_motion_intent_3d.gd` |
| [`GFSkillActivationContext`](classes/GFSkillActivationContext.md#gfskillactivationcontext) | `RefCounted` | `addons/gf/extensions/combat/skills/gf_skill_activation_context.gd` |

<a id="category-event_contract"></a>

### 事件契约

| 类 | 继承 | 源文件 |
|---|---|---|
| [`GFCombatPayloads`](classes/GFCombatPayloads.md#gfcombatpayloads) | `Node` | `addons/gf/extensions/combat/core/gf_combat_payloads.gd` |
| [`GFCombatPayloads.GFBuffAppliedPayload`](classes/GFCombatPayloads.md#gfcombatpayloadsgfbuffappliedpayload) | `GFPayload` | `addons/gf/extensions/combat/core/gf_combat_payloads.gd` |
| [`GFCombatPayloads.GFBuffRefreshedPayload`](classes/GFCombatPayloads.md#gfcombatpayloadsgfbuffrefreshedpayload) | `GFPayload` | `addons/gf/extensions/combat/core/gf_combat_payloads.gd` |
| [`GFCombatPayloads.GFBuffRemovedPayload`](classes/GFCombatPayloads.md#gfcombatpayloadsgfbuffremovedpayload) | `GFPayload` | `addons/gf/extensions/combat/core/gf_combat_payloads.gd` |
