# 存储进程交接与物理 I/O 诊断

## 游戏与独立编辑器交接同一个目录

宿主按同一物理存储根的规范身份取得独占凭据后，才创建并激活 `GFStorageUtility`。即使只想查看一个槽位，首次访问、`list_files()` 和 `query_catalog()` 也可能恢复磁盘事务。持有期间复用同一个实例完成一批读写；结束时关闭新操作准入，等已接纳 I/O 实际排空并释放实例，再交还凭据。

宿主或平台适配器可以选进程退出后由系统释放的独占锁。两个独立启动的进程必须锁定同一个对象；锁文件仍存在、记录的 PID 当前存在、父进程无法查询另一个进程，都不足以证明根仍被谁持有。持续主持房间的资格由应用按房间单独管理。

下面是 Windows 上的 Godot .NET 宿主示例。游戏和工具将 `user://s` 配置到同一物理目录，双方以相同的规范路径打开旁边的锁文件，并在整个持有期保留独占句柄。将下列脚本保存为项目内的 `StorageRootLease.cs`。

```csharp
using Godot;
using System.IO;

public partial class StorageRootLease : RefCounted
{
    private FileStream? handle;

    public bool TryAcquire(string physicalRoot)
    {
        if (handle != null) return false;
        string root = Path.TrimEndingDirectorySeparator(Path.GetFullPath(physicalRoot));
        try
        {
            handle = new FileStream(root + ".gf-writer.lock", FileMode.OpenOrCreate,
                System.IO.FileAccess.ReadWrite, FileShare.None);
            return true;
        }
        catch (IOException ex) when ((ex.HResult & 0xffff) is 32 or 33)
        {
            return false;
        }
    }

    public void Release()
    {
        handle?.Dispose();
        handle = null;
    }
}
```

下面的函数在宿主主线程、存储完成回调之外执行。游戏和编辑器都从此入口开始一个持有期。同一持有期可以执行多条读写，只有成功取得凭据后才能首次列举或访问槽位。

```gdscript
func save_slot(payload: Dictionary) -> Error:
	var lease := preload("res://StorageRootLease.cs").new()
	if not lease.TryAcquire(ProjectSettings.globalize_path("user://s")):
		return ERR_BUSY
	var storage := GFStorageUtility.new()
	storage.save_dir_name = "s"
	var result := storage.save_data("slot.json", payload)
	storage.begin_quiesce(null)
	storage.wait_for_async_tasks()
	storage.dispose()
	lease.Release()
	return result
```

应用保留锁文件本身。Windows 会在最后一个持有句柄的进程退出时释放独占权。两个独立安装的应用需要在启动配置中约定相同的用户数据根，普通权限或磁盘错误由宿主记录。

| 场景 | 可以观察的结果 |
| --- | --- |
| A 持锁，B 打开 | B 得到占用状态，等待或退出；A 仍能保存。 |
| A 正常退出，B 打开 | B 在 A 排空并释放后接管，能读到已提交值并继续保存。 |
| A 被系统终止，C 重启 | C 取得系统已释放的锁，首次访问在锁内恢复，然后读到最后一次成功提交的值。 |

交接成本请分别测新实例的首读、同实例的后续读取和列目录。首读包含整根恢复，频繁交接的工具可在一次持有期内处理多条相关记录。

## Windows 下的物理根长度

`portable-ascii-v1` 校验逻辑名字。物理根还要容纳带摘要的 catalog 路径、family 目录及事务成员，能直接写一个短文件并不能证明这些路径都可打开。根长的可用余量取决于宿主、操作系统和实际生成的成员。

```gdscript
var storage := GFStorageUtility.new()
storage.save_dir_name = "s"
var revision := "rev-a".sha256_text()
var file := "versions/%s/slot.json" % revision
if storage.save_data(file, {"count": 1}) == OK:
	assert(storage.load_data(file).payload.count == 1)
storage.dispose()
```


同步保存可用 `save_data_result()` 取得本次返回码和 `io_diagnostic`。读取结果的同名字段及异步完成结果的 `get_io_diagnostic()` 提供相同的位置说明。在存储操作的诊断作用域内，GF 跟踪文件打开（`open_read`、`open_write`）、目录打开与创建（`open_directory`、`create_directory`）、重命名替换（`replace`），以及成功打开后的写入（`write`）和显式刷新（`flush`）。这些步骤失败时记录 `operation`、`member`、`error_code`、`root_utf16_units` 和 `path_utf16_units`。Godot 只返回通用文件错误时，结合路径长度和同位置的权限进行排查。报告中没有绝对路径。

写入与刷新分别检查 Godot 的文件错误。写入返回 false 却没有更具体的错误码时，返回通用的 `ERR_FILE_CANT_WRITE`。空诊断只表示未取得与本次返回码匹配的位置说明。读取正文、关闭、删除、编码或校验等步骤未承诺提供该诊断。以操作的返回码判断成败，仅凭错误码或路径长度无法判定磁盘配额、权限或平台限制。
