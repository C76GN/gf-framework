//! 对有限、非零范围中的浮点样本执行批量归一化。
use godot::prelude::*;

#[derive(GodotClass)]
#[class(init, internal, singleton)]
struct GfNoiseNormalizationBackend {}

#[godot_api]
impl GfNoiseNormalizationBackend {
    #[func]
    fn protocol_version(&self) -> i64 {
        1
    }

    /// 保持与脚本相同的 f64 运算顺序，最后才转回 f32。
    /// 返回空数组时由脚本重跑并给出原有的精确错误。
    #[func]
    fn normalize(
        &self,
        samples: PackedFloat32Array,
        minimum: f64,
        span: f64,
        should_clamp: bool,
    ) -> PackedFloat32Array {
        if !minimum.is_finite() || !span.is_finite() || span <= 0.0 {
            return PackedFloat32Array::new();
        }
        let mut output = PackedFloat32Array::new();
        output.resize(samples.len());
        for (target, &sample) in output.as_mut_slice().iter_mut().zip(samples.as_slice()) {
            let value = (f64::from(sample) - minimum) / span;
            *target = if should_clamp {
                value.clamp(0.0, 1.0)
            } else {
                value
            } as f32;
            if !target.is_finite() {
                return PackedFloat32Array::new();
            }
        }
        output
    }
}
