//! 在主线程解析 Godot 的 C ABI，工作线程通过静态方法同步借用只读 Variant。
//! 每次调用独占其输出，读锁让已进入的工作线程在场景卸载前完成。
use super::{GfPngPreviewBackend, decode_file};
use crate::scene_binding::SceneBinding;
use godot::builtin::{PackedByteArray, StringName, Variant};
use godot::global::Error;
use godot::meta::GodotConvert;
use godot::prelude::*;
use godot::sys::{self, GodotFfi};
use std::ffi::c_void;
use std::ptr;
use std::sync::RwLock;

const INT: sys::GDExtensionVariantType = sys::GDEXTENSION_VARIANT_TYPE_INT;
const BYTES: sys::GDExtensionVariantType = sys::GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY;

type Internal = unsafe extern "C" fn(sys::GDExtensionVariantPtr) -> *mut c_void;
type Builtin = unsafe extern "C" fn(
    sys::GDExtensionTypePtr,
    *const sys::GDExtensionConstTypePtr,
    sys::GDExtensionTypePtr,
    i32,
);
type FromInt =
    unsafe extern "C" fn(sys::GDExtensionUninitializedVariantPtr, sys::GDExtensionTypePtr);

struct Abi {
    tag: sys::GDExtensionInterfaceVariantGetType,
    int: Internal,
    from_int: FromInt,
    bytes: Internal,
    size: Builtin,
    resize: Builtin,
    read: sys::GDExtensionInterfacePackedByteArrayOperatorIndexConst,
    write: sys::GDExtensionInterfacePackedByteArrayOperatorIndex,
    construct: sys::GDExtensionInterfaceVariantConstruct,
    destroy: sys::GDExtensionInterfaceVariantDestroy,
}

// 在线程间共享的只有函数指针，场景卸载须取得写锁，因而会等待正在执行的调用。
static ABI: SceneBinding<Abi> = SceneBinding(RwLock::new(None));

/// 在场景初始化时注册静态方法。缺少所需的内建方法时保留脚本回退路径。
pub(crate) fn register() {
    // SAFETY: 此入口由主线程上的场景初始化回调调用，此时内部类已注册。
    let engine = unsafe { sys::on_main() };
    let size = StringName::from("size");
    let resize = StringName::from("resize");
    // SAFETY: 两个 StringName 在查询期间存活，方法签名哈希来自 Godot 对应的 size() 和 resize(int)。
    let resolve = || unsafe {
        Some(Abi {
            tag: engine.variant_get_type,
            int: (engine.variant_get_ptr_internal_getter)(INT)?,
            from_int: (engine.get_variant_from_type_constructor)(INT)?,
            bytes: (engine.variant_get_ptr_internal_getter)(BYTES)?,
            size: (engine.variant_get_ptr_builtin_method)(BYTES, size.sys().cast(), 3173160232)?,
            resize: (engine.variant_get_ptr_builtin_method)(BYTES, resize.sys().cast(), 848867239)?,
            read: engine.packed_byte_array_operator_index_const,
            write: engine.packed_byte_array_operator_index,
            construct: engine.variant_construct,
            destroy: engine.variant_destroy,
        })
    };
    let Some(abi) = resolve() else { return };
    ABI.replace(Some(abi));

    let name = StringName::from("decode_rgba8_rows_v1");
    let properties = [
        PackedByteArray::godot_shape().to_method_signature_property("utf8_path"),
        i64::godot_shape().to_method_signature_property("edge"),
        i64::godot_shape().to_method_signature_property("file_limit"),
        i64::godot_shape().to_method_signature_property("pixel_limit"),
        i64::godot_shape().to_method_signature_property("width"),
        i64::godot_shape().to_method_signature_property("height"),
    ];
    let mut args = properties
        .each_ref()
        .map(|property| property.property_sys());
    let mut metadata = [sys::GDEXTENSION_METHOD_ARGUMENT_METADATA_NONE; 6];
    let result = Variant::godot_shape().to_method_signature_property("");
    let info = sys::GDExtensionClassMethodInfo {
        name: name.sys().cast_mut().cast(),
        method_userdata: ptr::null_mut(),
        call_func: Some(call),
        ptrcall_func: None,
        method_flags: (sys::GDEXTENSION_METHOD_FLAG_STATIC | sys::GDEXTENSION_METHOD_FLAG_VARARG)
            as u32,
        has_return_value: 1,
        return_value_info: &mut result.property_sys(),
        return_value_metadata: sys::GDEXTENSION_METHOD_ARGUMENT_METADATA_NONE,
        argument_count: args.len() as u32,
        arguments_info: args.as_mut_ptr(),
        arguments_metadata: metadata.as_mut_ptr(),
        default_argument_count: 0,
        default_arguments: ptr::null_mut(),
    };
    // SAFETY: ClassDB 在返回前复制方法描述，局部参数表此时有效。VARARG 只走已注册的 varcall。
    unsafe {
        (engine.classdb_register_extension_class_method)(
            sys::get_library(),
            GfPngPreviewBackend::class_id().string_sys(),
            &info,
        );
    }
}

/// 等待所有已进入的调用离开后撤回 ABI，后续调用只能观察到未注册状态。
pub(crate) fn unregister() {
    ABI.replace(None);
}

/// Godot 的静态 varcall 入口，成功时返回 RGBA8 字节，计算失败时返回整数错误码。
///
/// # Safety
///
/// Godot 必须提供本次调用有效的参数数组、已初始化且独立的结果 Variant 和可写错误槽。
/// 输入在回调返回前必须保持存活且只读。
unsafe extern "C" fn call(
    _: *mut c_void,
    _: sys::GDExtensionClassInstancePtr,
    args: *const sys::GDExtensionConstVariantPtr,
    argc: i64,
    result: sys::GDExtensionVariantPtr,
    error: *mut sys::GDExtensionCallError,
) {
    // SAFETY: 入口契约保证错误槽和参数有效，读锁使 ABI 在整个计算期间有效。
    let completed = ABI.call(|abi| unsafe {
        (*error).error = sys::GDEXTENSION_CALL_OK;
        // 可能发生 unwind 的 Rust 计算期间，结果槽必须始终持有可销毁的 Variant。
        let compute = || {
            if argc != 6 {
                return Err(Error::ERR_INVALID_PARAMETER);
            }
            let args = &*args.cast::<[sys::GDExtensionConstVariantPtr; 6]>();
            abi.compute(args, result)
        };
        if let Err(failure) = std::panic::catch_unwind(compute).unwrap_or(Err(Error::FAILED)) {
            (abi.destroy)(result);
            let mut code = i64::from(failure.ord());
            (abi.from_int)(result.cast(), (&raw mut code).cast());
        }
    });
    if completed.is_none() {
        // SAFETY: 即使绑定已经撤回，Godot 提供的错误槽仍在本次回调内有效。
        // A caller may have resolved the method immediately before deinitialization.
        // Godot supplies an initialized nil result; leave it untouched. No withdrawn
        // function pointer or instance binding is needed to acknowledge shutdown.
        unsafe { (*error).error = sys::GDEXTENSION_CALL_OK };
    }
}

impl Abi {
    // SAFETY: Godot owns the six live variants and the initialized, separate return
    // slot for this invocation. No godot-rust global or object binding is accessed.
    unsafe fn compute(
        &self,
        args: &[sys::GDExtensionConstVariantPtr; 6],
        result: sys::GDExtensionVariantPtr,
    ) -> Result<(), Error> {
        unsafe {
            if (self.tag)(args[0]) != BYTES || args[1..].iter().any(|&a| (self.tag)(a) != INT) {
                return Err(Error::ERR_INVALID_PARAMETER);
            }
            let base = (self.bytes)(args[0].cast_mut()).cast();
            let mut size = 0i64;
            (self.size)(base, ptr::null(), (&raw mut size).cast(), 0);
            if !(1..=131072).contains(&size) {
                return Err(Error::ERR_INVALID_PARAMETER);
            }
            let first = (self.read)(base, 0);
            if first.is_null() {
                return Err(Error::ERR_INVALID_PARAMETER);
            }
            let path = std::str::from_utf8(std::slice::from_raw_parts(first, size as usize))
                .map_err(|_| Error::ERR_INVALID_PARAMETER)?;
            let int = |i: usize| *(self.int)(args[i].cast_mut()).cast::<i64>();
            let bytes =
                decode_file(path, int(1), int(2), int(3), int(4), int(5)).map_err(|e| match e {
                    "budget" => Error::ERR_OUT_OF_MEMORY,
                    "unsupported" => Error::ERR_UNAVAILABLE,
                    "io" => Error::ERR_FILE_CANT_READ,
                    _ => Error::ERR_INVALID_DATA,
                })?;
            let mut error = sys::GDExtensionCallError {
                error: 0,
                argument: 0,
                expected: 0,
            };
            (self.destroy)(result);
            (self.construct)(BYTES, result.cast(), ptr::null(), 0, &mut error);
            if error.error != sys::GDEXTENSION_CALL_OK {
                return Err(Error::FAILED);
            }
            let output = (self.bytes)(result).cast();
            let len = bytes.len() as i64;
            let mut status = 0i64;
            (self.resize)(
                output,
                &(&raw const len).cast(),
                (&raw mut status).cast(),
                1,
            );
            if status != 0 {
                return Err(Error::ERR_OUT_OF_MEMORY);
            }
            let dst = (self.write)(output, 0);
            if dst.is_null() {
                return Err(Error::ERR_OUT_OF_MEMORY);
            }
            ptr::copy_nonoverlapping(bytes.as_ptr(), dst, bytes.len());
            Ok(())
        }
    }
}
