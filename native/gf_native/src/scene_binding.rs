use std::sync::RwLock;

pub(crate) struct SceneBinding<T>(pub(crate) RwLock<Option<T>>);

impl<T> SceneBinding<T> {
    pub(crate) fn replace(&self, binding: Option<T>) {
        *self.0.write().unwrap_or_else(|e| e.into_inner()) = binding;
    }

    /// 持有读锁直到回调返回。绑定已撤回或尚未发布时返回 `None`。
    pub(crate) fn call<R>(&self, operation: impl FnOnce(&T) -> R) -> Option<R> {
        let active = self.0.read().unwrap_or_else(|e| e.into_inner());
        active.as_ref().map(operation)
    }
}
