# 按业务模块限制公开 GF 符号

项目依赖图只识别声明过的项目类型与资源。包是否安装由 `framework.package_presence` 判断，能否使用由 `framework.package_usage` 判断。需要限制某个模块调用全局服务时，在该模块的 `architecture.modules[]` 记录中加入下面的 `gf_api` 字段。未配置的模块仍遵循项目级包策略。生成目录只用作依赖目标，不能配置来源规则。

```json
{
  "gf_api": {
    "default": "deny",
    "allow": [
      "GFJsonDocumentReader.parse_bytes",
      "GFJsonDocumentReader.Root.OBJECT",
      "GFVariantData.has_exact_fields"
    ]
  }
}
```

这个模块可以直接调用列出的成员，前提是项目允许相应的包。同一类的其他函数、类本身与其他枚举值需要分别声明。要允许通常的引用并禁用全局入口，可改用 `{"default":"allow","deny":["Gf"]}`。禁止一个所有者也会禁止其成员。禁止规则与允许项冲突、成员不存在或使用不支持的实例方法时，契约校验失败。公开静态方法是否符合项目的纯函数要求，由项目审核。

在项目检查中运行 `validate`。通过 `snapshot` 查看 `project.module_api_analysis`，其中 `enabled` 表示至少一个模块开启了规则。每个模块单独报告扫描脚本数、忽略目录数、覆盖问题及三类引用的总数和样本。每类保留前 8 条，`evidence_truncated` 只影响展示。模块按声明的根目录归属文件。比较路径时按目录段匹配，统一 Unicode 规范形式并忽略大小写。项目级扫描不完整时，已完整扫描的其他模块仍保留自己的覆盖结论。显式受审模块中的 `build`、`site` 和 `node_modules` 等目录仍会扫描。使用 `.gdignore` 可排除子目录，受审根本身不可用时检查会报告覆盖不完整。

- `violation` 表示有明确证据的越界引用，包含文件、行号、公开符号、包和命中的规则。即使 `complete` 为真，有违规也会使检查失败。
- `unresolved` 表示受审引用无法判定，包括动态成员、条件分支重赋值后来源不确定的别名与未收录的 GF 名称。缺少或错配的项目 API 索引、文件漏扫或扫描途中发生变化也会使检查未完成。任一情形都阻止放行，同时保留已经确认的违规。
- 检查针对 GDScript 直接引用。会识别类名与脚本路径继承、静态成员、枚举、已配置 AutoLoad 的直接路径和明确的 GF 脚本加载。`ResourceLoader.load` 可以附带类型提示和缓存选项。脚本相对路径按来源文件所在目录解析，路径中的 `.` 和 `..` 会先规范化。使用 UID 引用 GF 脚本时，检查器用已安装的索引脚本及相邻的 `.gd.uid` 确认目标。加载的 UID 缺少唯一可核实的目标时，会报告未决。检查器跟踪简单的本地赋值，按单行和多行语句块、循环、`match` 分支识别局部变量和参数。普通注释与字符串不触发模块违规。运行时拼接的任意路径、复杂控制流、跨文件别名传播、间接调用链、其他语言和场景资源不在证明范围内。

引用继承的公开静态成员、常量或枚举时，使用实际书写的类名配置规则。例如，`GFActionExecution.Status.SUCCEEDED` 需要允许 `GFActionExecution` 所属的包，并按这个完整符号核对模块权限。

项目已配置 `Gf` 时，禁止 `Gf.get_architecture` 会同时拦下 `(Gf).get_architecture()`、`get_node("/root/Gf").get_architecture()` 和 `$"/root/Gf".get_architecture()`。将 `Gf` 赋给局部变量后通过它调用同一成员也会被检查。

[返回 AI Developer Kit](ai-developer.md)
