# Save API

模块：`extensions/save`

## 类别概览

| 类别 | 类 | 成员 | 方法 |
|---|---:|---:|---:|
| [运行时服务](#category-runtime_service) | 9 | 141 | 111 |
| [协议与扩展点](#category-protocol) | 13 | 141 | 95 |
| [资源定义](#category-resource_definition) | 14 | 106 | 69 |
| [运行时句柄](#category-runtime_handle) | 12 | 134 | 93 |
| [值对象](#category-value_object) | 11 | 210 | 127 |
| [领域模型](#category-domain_model) | 1 | 6 | 3 |
| [事件契约](#category-event_contract) | 1 | 11 | 3 |

## 类

<a id="category-runtime_service"></a>

### 运行时服务

| 类 | 继承 | 源文件 |
|---|---|---|
| [`GFFileSaveProfileStore`](classes/GFFileSaveProfileStore.md#gffilesaveprofilestore) | `GFSaveProfileStore` | `addons/gf/extensions/save/profile/gf_file_save_profile_store.gd` |
| [`GFMemorySaveSlotStore`](classes/GFMemorySaveSlotStore.md#gfmemorysaveslotstore) | `GFSaveSlotStore` | `addons/gf/extensions/save/slots/gf_memory_save_slot_store.gd` |
| [`GFNodeSerializerRegistry`](classes/GFNodeSerializerRegistry.md#gfnodeserializerregistry) | `RefCounted` | `addons/gf/extensions/save/serializers/gf_node_serializer_registry.gd` |
| [`GFSaveGraphUtility`](classes/GFSaveGraphUtility.md#gfsavegraphutility) | `GFUtility` | `addons/gf/extensions/save/graph/gf_save_graph_utility.gd` |
| [`GFSaveMigrationRegistry`](classes/GFSaveMigrationRegistry.md#gfsavemigrationregistry) | `RefCounted` | `addons/gf/extensions/save/document/gf_save_migration_registry.gd` |
| [`GFSaveProfileTransactionCoordinator`](classes/GFSaveProfileTransactionCoordinator.md#gfsaveprofiletransactioncoordinator) | `GFUtility` | `addons/gf/extensions/save/profile/gf_save_profile_transaction_coordinator.gd` |
| [`GFSaveProfileUtility`](classes/GFSaveProfileUtility.md#gfsaveprofileutility) | `GFUtility` | `addons/gf/extensions/save/profile/gf_save_profile_utility.gd` |
| [`GFSaveSlotStorageAdapter`](classes/GFSaveSlotStorageAdapter.md#gfsaveslotstorageadapter) | `GFSaveSlotStore` | `addons/gf/extensions/save/slots/gf_save_slot_storage_adapter.gd` |
| [`GFSaveSyncUtility`](classes/GFSaveSyncUtility.md#gfsavesyncutility) | `GFUtility` | `addons/gf/extensions/save/sync/gf_save_sync_utility.gd` |

<a id="category-protocol"></a>

### 协议与扩展点

| 类 | 继承 | 源文件 |
|---|---|---|
| [`GFNodeSerializer`](classes/GFNodeSerializer.md#gfnodeserializer) | `Resource` | `addons/gf/extensions/save/serializers/gf_node_serializer.gd` |
| [`GFPersistPropertiesSource`](classes/GFPersistPropertiesSource.md#gfpersistpropertiessource) | `GFSaveSource` | `addons/gf/extensions/save/core/gf_persist_properties_source.gd` |
| [`GFSaveDataSource`](classes/GFSaveDataSource.md#gfsavedatasource) | `GFSaveSource` | `addons/gf/extensions/save/core/gf_save_data_source.gd` |
| [`GFSaveEntityFactory`](classes/GFSaveEntityFactory.md#gfsaveentityfactory) | `Resource` | `addons/gf/extensions/save/core/gf_save_entity_factory.gd` |
| [`GFSaveMigrationStep`](classes/GFSaveMigrationStep.md#gfsavemigrationstep) | `Resource` | `addons/gf/extensions/save/document/gf_save_migration_step.gd` |
| [`GFSavePipelineStep`](classes/GFSavePipelineStep.md#gfsavepipelinestep) | `Resource` | `addons/gf/extensions/save/pipeline/gf_save_pipeline_step.gd` |
| [`GFSaveProfileStore`](classes/GFSaveProfileStore.md#gfsaveprofilestore) | `GFUtility` | `addons/gf/extensions/save/profile/gf_save_profile_store.gd` |
| [`GFSaveScope`](classes/GFSaveScope.md#gfsavescope) | `Node` | `addons/gf/extensions/save/core/gf_save_scope.gd` |
| [`GFSaveSectionProvider`](classes/GFSaveSectionProvider.md#gfsavesectionprovider) | `Resource` | `addons/gf/extensions/save/profile/gf_save_section_provider.gd` |
| [`GFSaveSlotStore`](classes/GFSaveSlotStore.md#gfsaveslotstore) | `Resource` | `addons/gf/extensions/save/slots/gf_save_slot_store.gd` |
| [`GFSaveSource`](classes/GFSaveSource.md#gfsavesource) | `Node` | `addons/gf/extensions/save/core/gf_save_source.gd` |
| [`GFSaveSyncProjection`](classes/GFSaveSyncProjection.md#gfsavesyncprojection) | `RefCounted` | `addons/gf/extensions/save/sync/gf_save_sync_projection.gd` |
| [`GFSaveTransactionParticipant`](classes/GFSaveTransactionParticipant.md#gfsavetransactionparticipant) | `Resource` | `addons/gf/extensions/save/pipeline/gf_save_transaction_participant.gd` |

<a id="category-resource_definition"></a>

### 资源定义

| 类 | 继承 | 源文件 |
|---|---|---|
| [`GFNodeAnimationPlayerSerializer`](classes/GFNodeAnimationPlayerSerializer.md#gfnodeanimationplayerserializer) | `GFNodeSerializer` | `addons/gf/extensions/save/serializers/gf_node_animation_player_serializer.gd` |
| [`GFNodeAudioStreamPlayerSerializer`](classes/GFNodeAudioStreamPlayerSerializer.md#gfnodeaudiostreamplayerserializer) | `GFNodeSerializer` | `addons/gf/extensions/save/serializers/gf_node_audio_stream_player_serializer.gd` |
| [`GFNodeCanvasItemSerializer`](classes/GFNodeCanvasItemSerializer.md#gfnodecanvasitemserializer) | `GFNodeSerializer` | `addons/gf/extensions/save/serializers/gf_node_canvas_item_serializer.gd` |
| [`GFNodeControlSerializer`](classes/GFNodeControlSerializer.md#gfnodecontrolserializer) | `GFNodeSerializer` | `addons/gf/extensions/save/serializers/gf_node_control_serializer.gd` |
| [`GFNodePropertySerializer`](classes/GFNodePropertySerializer.md#gfnodepropertyserializer) | `GFNodeSerializer` | `addons/gf/extensions/save/serializers/gf_node_property_serializer.gd` |
| [`GFNodeRangeSerializer`](classes/GFNodeRangeSerializer.md#gfnoderangeserializer) | `GFNodeSerializer` | `addons/gf/extensions/save/serializers/gf_node_range_serializer.gd` |
| [`GFNodeTimerSerializer`](classes/GFNodeTimerSerializer.md#gfnodetimerserializer) | `GFNodeSerializer` | `addons/gf/extensions/save/serializers/gf_node_timer_serializer.gd` |
| [`GFNodeTransform2DSerializer`](classes/GFNodeTransform2DSerializer.md#gfnodetransform2dserializer) | `GFNodeSerializer` | `addons/gf/extensions/save/serializers/gf_node_transform_2d_serializer.gd` |
| [`GFNodeTransform3DSerializer`](classes/GFNodeTransform3DSerializer.md#gfnodetransform3dserializer) | `GFNodeSerializer` | `addons/gf/extensions/save/serializers/gf_node_transform_3d_serializer.gd` |
| [`GFSaveDocumentSchema`](classes/GFSaveDocumentSchema.md#gfsavedocumentschema) | `Resource` | `addons/gf/extensions/save/document/gf_save_document_schema.gd` |
| [`GFSavePayloadPolicy`](classes/GFSavePayloadPolicy.md#gfsavepayloadpolicy) | `Resource` | `addons/gf/extensions/save/document/gf_save_payload_policy.gd` |
| [`GFSaveProfile`](classes/GFSaveProfile.md#gfsaveprofile) | `Resource` | `addons/gf/extensions/save/profile/gf_save_profile.gd` |
| [`GFSaveRecoveryPolicy`](classes/GFSaveRecoveryPolicy.md#gfsaverecoverypolicy) | `Resource` | `addons/gf/extensions/save/profile/gf_save_recovery_policy.gd` |
| [`GFSaveSlotWorkflow`](classes/GFSaveSlotWorkflow.md#gfsaveslotworkflow) | `Resource` | `addons/gf/extensions/save/slots/gf_save_slot_workflow.gd` |

<a id="category-runtime_handle"></a>

### 运行时句柄

| 类 | 继承 | 源文件 |
|---|---|---|
| [`GFSavePersistenceOperation`](classes/GFSavePersistenceOperation.md#gfsavepersistenceoperation) | `RefCounted` | `addons/gf/extensions/save/profile/gf_save_persistence_operation.gd` |
| [`GFSaveProfileMutationRequest`](classes/GFSaveProfileMutationRequest.md#gfsaveprofilemutationrequest) | `RefCounted` | `addons/gf/extensions/save/profile/gf_save_profile_mutation_request.gd` |
| [`GFSaveProfileOperation`](classes/GFSaveProfileOperation.md#gfsaveprofileoperation) | `RefCounted` | `addons/gf/extensions/save/profile/gf_save_profile_operation.gd` |
| [`GFSaveProfileReconcileLease`](classes/GFSaveProfileReconcileLease.md#gfsaveprofilereconcilelease) | `RefCounted` | `addons/gf/extensions/save/profile/gf_save_profile_reconcile_lease.gd` |
| [`GFSaveProfileReconcileRequest`](classes/GFSaveProfileReconcileRequest.md#gfsaveprofilereconcilerequest) | `RefCounted` | `addons/gf/extensions/save/profile/gf_save_profile_reconcile_request.gd` |
| [`GFSaveProfileRecoveryLease`](classes/GFSaveProfileRecoveryLease.md#gfsaveprofilerecoverylease) | `RefCounted` | `addons/gf/extensions/save/profile/gf_save_profile_recovery_lease.gd` |
| [`GFSaveProfileRequest`](classes/GFSaveProfileRequest.md#gfsaveprofilerequest) | `RefCounted` | `addons/gf/extensions/save/profile/gf_save_profile_request.gd` |
| [`GFSaveProfileTransactionOperation`](classes/GFSaveProfileTransactionOperation.md#gfsaveprofiletransactionoperation) | `RefCounted` | `addons/gf/extensions/save/profile/gf_save_profile_transaction_operation.gd` |
| [`GFSaveProfileWrite`](classes/GFSaveProfileWrite.md#gfsaveprofilewrite) | `RefCounted` | `addons/gf/extensions/save/profile/gf_save_profile_write.gd` |
| [`GFSaveSectionMutation`](classes/GFSaveSectionMutation.md#gfsavesectionmutation) | `RefCounted` | `addons/gf/extensions/save/profile/gf_save_section_mutation.gd` |
| [`GFSaveSectionSnapshot`](classes/GFSaveSectionSnapshot.md#gfsavesectionsnapshot) | `RefCounted` | `addons/gf/extensions/save/profile/gf_save_section_snapshot.gd` |
| [`GFSaveSectionSnapshotOperation`](classes/GFSaveSectionSnapshotOperation.md#gfsavesectionsnapshotoperation) | `RefCounted` | `addons/gf/extensions/save/profile/gf_save_section_snapshot_operation.gd` |

<a id="category-value_object"></a>

### 值对象

| 类 | 继承 | 源文件 |
|---|---|---|
| [`GFSaveDocument`](classes/GFSaveDocument.md#gfsavedocument) | `RefCounted` | `addons/gf/extensions/save/document/gf_save_document.gd` |
| [`GFSaveDocumentReadResult`](classes/GFSaveDocumentReadResult.md#gfsavedocumentreadresult) | `RefCounted` | `addons/gf/extensions/save/document/gf_save_document_read_result.gd` |
| [`GFSaveMigrationResult`](classes/GFSaveMigrationResult.md#gfsavemigrationresult) | `RefCounted` | `addons/gf/extensions/save/document/gf_save_migration_result.gd` |
| [`GFSavePipelineContext`](classes/GFSavePipelineContext.md#gfsavepipelinecontext) | `RefCounted` | `addons/gf/extensions/save/pipeline/gf_save_pipeline_context.gd` |
| [`GFSaveProfileResult`](classes/GFSaveProfileResult.md#gfsaveprofileresult) | `RefCounted` | `addons/gf/extensions/save/profile/gf_save_profile_result.gd` |
| [`GFSaveProfileTransactionResult`](classes/GFSaveProfileTransactionResult.md#gfsaveprofiletransactionresult) | `RefCounted` | `addons/gf/extensions/save/profile/gf_save_profile_transaction_result.gd` |
| [`GFSaveRollbackFailure`](classes/GFSaveRollbackFailure.md#gfsaverollbackfailure) | `RefCounted` | `addons/gf/extensions/save/profile/gf_save_rollback_failure.gd` |
| [`GFSaveSection`](classes/GFSaveSection.md#gfsavesection) | `RefCounted` | `addons/gf/extensions/save/document/gf_save_section.gd` |
| [`GFSaveSlotCard`](classes/GFSaveSlotCard.md#gfsaveslotcard) | `Resource` | `addons/gf/extensions/save/slots/gf_save_slot_card.gd` |
| [`GFSaveSlotMetadata`](classes/GFSaveSlotMetadata.md#gfsaveslotmetadata) | `Resource` | `addons/gf/extensions/save/slots/gf_save_slot_metadata.gd` |
| [`GFSaveStoreRead`](classes/GFSaveStoreRead.md#gfsavestoreread) | `RefCounted` | `addons/gf/extensions/save/document/gf_save_store_read.gd` |

<a id="category-domain_model"></a>

### 领域模型

| 类 | 继承 | 源文件 |
|---|---|---|
| [`GFSaveIdentity`](classes/GFSaveIdentity.md#gfsaveidentity) | `Node` | `addons/gf/extensions/save/core/gf_save_identity.gd` |

<a id="category-event_contract"></a>

### 事件契约

| 类 | 继承 | 源文件 |
|---|---|---|
| [`GFSavePipelineEvent`](classes/GFSavePipelineEvent.md#gfsavepipelineevent) | `RefCounted` | `addons/gf/extensions/save/pipeline/gf_save_pipeline_event.gd` |
