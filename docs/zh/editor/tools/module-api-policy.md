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

## 选择未决引用的处理方式

`default` 决定已识别的公开符号能否使用。`mode` 决定无法判定的引用是否阻止验证。省略 `mode` 等同于选择 `strict`。例如，资源装配模块需要动态加载资源，同时禁止直接使用全局服务，可以显式选择报告模式。

```json
{
  "gf_api": {
    "default": "allow",
    "deny": ["Gf"],
    "mode": "report"
  }
}
```

只要有模块配置了 `gf_api`，`validate` 就会返回 `module_api_analysis`，与快照的 `project.module_api_analysis` 一致。`enabled` 表示已开启审计。每个模块分别记录实际使用的 `mode` 和下表中的 `status`。

| 模块检查结果 | `complete` | `strict` | `report` |
| --- | --- | --- | --- |
| 引用全部可判定且符合规则 | `true` | `passed` | `passed` |
| 仅有未决引用 | `false` | `blocked` | `passed_with_unresolved` |
| 有确认违规 | 取决于覆盖情况 | `blocked` | `blocked` |
| 索引缺失或错配、根目录不可用、文件漏扫或扫描中发生变化 | `false` | `blocked` | `blocked` |

报告模式将未决引用列为警告，项目应逐条核实。即使 `validate` 返回 `ok=true`，`passed_with_unresolved` 仍表示尚未证明该模块满足隔离要求。每个模块独立选择模式，项目级包策略和其他验证照常执行。

## 阅读审计证据

每个模块报告扫描脚本数、忽略目录数、覆盖问题及三类引用的总数和样本。每类保留前 8 条，`evidence_truncated` 只影响展示。

- `allowed` 记录已确认符合规则的引用。
- `violation` 记录有明确证据的越界引用，包含文件、行号、公开符号、包和命中的规则。
- `unresolved` 记录无法判定的引用，例如动态成员、条件分支重赋值后来源不确定的别名和未收录的 GF 名称。两种模式均保留未决证据和已确认的违规。

同一行可以同时有违规和未决证据。例如，`Gf.call(method)` 的动态目标仍然未决。如果模块禁止整个 `Gf`，或者默认禁止且没有为 `Gf` 声明任何例外，接收者本身就足以确认违规。只禁止其中一个方法时，不能据此断言调用了该方法。

模块按声明的根目录归属文件。比较路径时按目录段匹配，统一 Unicode 规范形式并忽略大小写。项目级扫描不完整时，已完整扫描的其他模块仍保留自己的覆盖结论。显式受审模块中的 `build`、`site` 和 `node_modules` 等目录仍会扫描。使用 `.gdignore` 可排除子目录，受审根本身不可用时检查会报告覆盖不完整。Git 工作树和子模块中的普通 `.git` 指针文件不影响覆盖结论，扫描器不会跟随指针。受审模块中跳过的元数据目录仍会报告覆盖不完整。

## 直接引用的判断范围

检查器识别 GDScript 类名与脚本路径继承、静态成员、枚举、配置的 AutoLoad 路径和明确的 GF 资源加载。运行时 `load()` 和 `ResourceLoader` 的相对路径以项目根目录为基准，`preload()` 和路径继承以来源脚本目录为基准。资源路径先规范化 `.` 和 `..`。裸调用 `load(path)` 使用内建加载器，即使参数或方法同名也会检查。显式的 `self.load(path)`、`loader.call(path)` 和局部参数 `ResourceLoader` 遵循各自的绑定。原生 `ResourceLoader.load` 可以附带类型提示和缓存选项。

静态路径支持分组括号、原始字符串和可确定的字符串常量。运行时加载也识别 `&"res://..."` 等字面量。检查器按 GDScript 的转义和续行规则读取字符串。资源加载、UID 和源码扫描都按字面路径匹配已声明的根目录。例如，`value[0].gd` 和 `part[0]/value.gd` 中的方括号属于实际名称，两个脚本都要接受审计。模块根目录的声明仍禁止使用 `[]`。

例如，`load(path)` 收到运行时参数时，即使默认值指向普通项目资源，检查器也无法证明所有调用会加载哪个包。两种模式都记录 `dynamic_path`。可改用能核实的字面量或常量，或在报告模式下检查调用方能够传入的路径。

类成员在整个类中可见。检查器先收集声明类型，再按依赖顺序解析字段初始化和同文件的常量链。静态类型和实际来源分别保留。例如，给 `var service: Node = Gf` 增加类型注解后，`service.has_architecture()` 仍命中 `Gf.has_architecture`。检查器也能通过 `service.get_node()` 核对绝对节点路径。同一方法内，`self.reader`、`self["reader"]` 和未被局部声明遮蔽的 `reader` 共享赋值结果。通过 `var me = self` 建立的别名也共享该字段，重新绑定后再按新的来源判断。检查器不会根据方法的书写顺序推断调用顺序。

同文件类常量、可确认的类型转换和明确构造的实例都能提供来源证据。例如 `(Gf as Node).has_architecture()` 和 `GFJsonDocumentReader.new().parse_text(...)` 分别按对应的公开成员检查。裸名优先匹配局部变量和参数，再沿同文件继承链查找最近声明，最后查找词法外层的类。子类继承 `Base.Reader` 常量后，未被遮蔽的 `Reader.parse_text()` 和 `Base.Reader.parse_text()` 命中同一条规则。项目自己的覆盖不会记到 GF 基类上。显式使用 `super` 时从父类开始查找。不能确定转换后来源时保留 `unresolved_cast`。条件表达式可能选择不同接收者时保留 `conditional_receiver`。这些未决引用按模块的 `mode` 处理。

如果只知道参数、带类型的 `for` 循环变量、字段或 `as` 转型声明的 GF 基类或同文件中的派生基类，实例仍可能调用项目子类覆盖的静态方法。例如，`reader: GFJsonDocumentReader` 的 `reader.parse_text(...)` 会保留候选符号 `GFJsonDocumentReader.parse_text` 并报告 `uncertain_dispatch`。此时 `complete` 为假。严格模式阻断验证，报告模式给出警告。已知构造来源时仍检查实际实现。方法体中的 `super(...)` 按当前方法名查找最近的父类实现，同文件的中间类覆盖优先。

独立声明和直接写在实参中的多行 lambda 都按缩进划分块。离开条件块或循环后，块内的同名局部变量不再遮蔽外层声明。lambda 按值捕获局部变量。在回调内给捕获的 `reader` 重新赋值只会改变回调内的绑定。写入 `self.reader` 会作用于共享对象，因此之后读取该字段时，其来源可能未决。条件块和循环退出时，检查器把块内最后一次赋值与跳过该块时的来源逐层合并。重复赋值或嵌套分支仍会影响外层读取。只有部分路径选择了 GF 服务时，审计保留未决证据。

函数和 setter 参数、嵌套 lambda、循环和 `match` 捕获按作用域处理。匿名枚举项和 `{Gf = 42}` 中的键是本地声明或字面量，字典值仍按表达式检查。普通注释与字符串不触发模块违规。检查器不执行运行时路径拼接或任意函数。复杂控制流、跨文件别名传播、间接调用链、其他语言和场景内部的引用不在证明范围内。

枚举接收者可以使用分组括号、同文件常量别名和字面下标。例如，声明 `const Roots = GFJsonDocumentReader.Root` 后，`Roots.OBJECT`、`(GFJsonDocumentReader.Root).OBJECT` 和 `Roots["OBJECT"]` 都按 `GFJsonDocumentReader.Root.OBJECT` 判断。运行时下标和 `get()` 等动态调用会留下未决证据。如果规则禁止整个 `GFJsonDocumentReader.Root`，已经确认的枚举接收者足以构成违规，报告模式也会阻断。

引用继承的公开静态成员、常量或枚举时，使用实际书写的类名配置规则。例如，`GFActionExecution.Status.SUCCEEDED` 需要允许 `GFActionExecution` 所属的包，并按这个完整符号核对模块权限。

项目已配置 `Gf` 时，禁止 `Gf.get_architecture` 会同时拦下 `(Gf).get_architecture()`、`get_node("/root/Gf").get_architecture()` 和 `$"/root/Gf".get_architecture()`。将 `Gf` 赋给局部变量后通过它调用同一成员也会被检查。

字面量容器中选出的 `Callable` 保留接收者和绑定参数。比如 `var lookup = get_node.bind("/root/Gf")` 后，`[lookup][0].call().get_architecture()`、先把选出的函数存到局部变量再调用、以及通过可确定的数组回调取得同一节点，都会命中该规则。若动态索引可能选中受限调用且无法确定实际来源，严格模式阻断，报告模式标记检查不完整。仅调用项目同名方法不会因此触发规则。

字段初始化和局部赋值按相同顺序解析接收者、节点查找、分组和类型转换。例如 `@onready var service = get_tree().root.get_node("Gf") as Node` 的 `service.has_architecture()` 仍是对 `Gf.has_architecture` 的调用。

读取和写入实例字段时使用相同的接收者解析。`self`、原生 `get_node(".")`、`get_node_or_null(".:tag")`、`$"."` 以及可证明的向上转换都保留当前实例身份。setter 和普通赋值共享目标解析，包括 `self[&"active"]` 和 `get_node(".").active`。同类中能定位的单条赋值 setter 按写入表达式和参数追踪存储值。通过动态下标把 GF 引用写入当前实例时，检查器记录 `dynamic_member`。多语句 setter 中可见但无法确定的写入、其他实例上可能已经改变的 GF 来源字段都会保留未决证据。

内联和同文件命名 getter 都按返回表达式判断来源。返回数字、空数组或普通项目数据的 getter 不会仅因使用了访问器而产生未决。返回 `Gf` 会保留该来源，返回已知的本地实例则按本地实例判断。直接返回属性自身时读取底层存储。返回其他字段时，按读取位置已经发生的实例赋值判断，调用方的同名局部变量不会改变 getter 的含义。条件写入或循环依赖无法确定来源时保留未决。多条语句或直接调用的项目辅助函数中存在可能返回 GF 的证据，但无法确定返回对象时，读取该属性会产生 `ambiguous_alias` 未决证据。初始化和 getter 内对 GF 的直接引用仍分别受规则约束。

类级与函数内的字符串常量链都能提供路径证据。例如，`const PATH = "/root/Gf"` 和 `const NEXT = PATH` 使 `get_node(NEXT)` 命中已配置的 AutoLoad。构造式 `const P = NodePath("/root/Gf")` 与字面量路径等价。调用尾逗号不改变判定。无法证明路径的 `get_node(path)` 和 `get_node_or_null(path)` 会产生 `dynamic_path`，包括路径来自可变变量时。严格模式阻断，报告模式告警，两者都保留 `complete=false`。通过 `get_tree().root` 或 `get_tree().get_root()` 查找相对子节点时，分组、已确认的别名和向 `Window` 或 `Viewport` 的有效转换都保留场景树根身份。`$r"/root/Gf"` 与普通引号路径等价。原生 `get_node()` 和 `get_node_or_null()` 按 `NodePath` 的节点部分判断接收者。子名称不参与节点遍历，因此 `Gf.get_node(".:prop").has_architecture()` 与直接调用 `Gf.has_architecture()` 命中同一成员规则。仅涉及空值、原生节点和项目自有类的条件赋值允许合并不同接收者。若随后读取可能保存 GF 对象的字段，仍需核对字段来源。若任一分支可能保留 GF 绑定，仍报告未决。

`await Gf` 保留原接收者。内置 `Array` 和 `Dictionary` 的拷贝构造保留字面量元素来源，显式指定类型参数时也适用。`[Gf].pick_random()` 可确定为 `Gf`，而 `[self, Gf].pick_random()` 只提供未决证据。遍历数组元素、字典键或用一层数组和字典模式匹配字面量时，检查器跟踪可确定的来源。条件表达式、分组、`await` 和立即取值沿用相同规则。例如 `for svc in ([Gf] if flag else [Gf])` 中的 `svc` 确定为 `Gf`。若另一端为 `[self]`，则保留未决证据。`match Gf` 的直接 `var service` 捕获在当前分支和 `when` 守卫内保留 GF 来源。参数默认值则允许调用方显式覆盖。例如 `func test(service: Node = Gf)` 中的 `service.has_architecture()` 会记录 `Gf.has_architecture` 和未决原因 `overridable_default`。严格模式阻断，报告模式告警并标记审计不完整。

识别 `project.godot` 的 AutoLoad 时，节名和赋值后的分号注释、键名前的缩进不会改变判定。引号内的分号属于路径。裸键和双引号键按解码后的名称合并，同名同值记录可确定绑定。同名异值或无法解析的赋值在引用处留下 `autoload_path` 未决证据。全局标识符和 `/root` 路径使用同一份配置。

AutoLoad 的项目名称可以与目录中的所有者不同。若 `Service` 绑定到 `*res://addons/gf/kernel/core/gf.gd` 或同一脚本的已验证 UID，`Service.has_architecture()` 和 `get_node("/root/Service").has_architecture()` 都按 `Gf.has_architecture` 检查。如果项目同时把 `Gf` 绑定到自己的脚本，裸名和 `/root/Gf` 都指向项目对象。绑定冲突或 UID 无法核实时保留未决。没有星号的条目只提供节点路径。

在当前实例或其明确别名上，`set()` 和 `set_indexed()` 对单个已知字段的写入沿用赋值与 setter 规则。`get()` 和 `get_indexed()` 读取相应字段或 getter，局部同名变量不改变它们的目标。动态名称和多层索引无法证明来源时保留未决证据。对容器字面量进行同类型转换仍能追踪元素，例如 `([Gf] as Array)[0]` 和 `({"x": Gf} as Dictionary).x`。

条件表达式合并两个分支的结果。`Gf if flag else self` 与 `self if not flag else Gf` 都可能选择不同对象，会保留 `conditional_receiver`。若两个分支都能确定为同一服务，继续按该服务检查成员。

数组或字典字面量创建后立即取值时，检查器按能证明的下标或键跟踪接收者。方括号和原生 `get()` 都能取值。数组的负下标只在支持倒序索引的入口生效。例如 `[self, Gf][-1]`、`{"key": Gf}["key"]` 与 `[{"service": Gf}][0].service` 都可以确定为 `Gf`。字符串键与同名的 `StringName` 对应，整数、布尔值和 `NodePath` 保持各自的类型。`NodePath` 键按节点名和子名称比较。节点部分的重复斜杠与末尾斜杠没有影响，绝对路径标志、`.`、`..` 和子名称内的斜杠仍参与比较。动态键可能取到受限来源时记录 `dynamic_index`。严格模式阻断，报告模式告警并标记审计不完整。此规则不执行脚本，也不推断跨语句可变容器的内容。

`get_node_and_resource(path)` 返回的三个位置分别是节点、资源和剩余路径。只有第一个位置沿用节点查找规则。例如 `get_tree().root.get_node_and_resource(^"Gf").front()` 可以定位到已配置的 AutoLoad。数组的 `map` 按单个返回表达式判断新元素的来源，`[self].map(func(x): return Gf)` 产生 `Gf`，`[Gf].map(func(x): return x)` 保留输入。

立即调用从调用点向内依次处理每层参数变换。`bind` 和 `bindv` 追加参数，`unbind(n)` 从当时的参数末尾移除 n 项，`callv` 只展开一层确定的参数数组。因此 `f.bind(A).unbind(1).call(X)` 转发 A，`f.unbind(1).bind(A).call(X)` 转发 X。被移除的参数本身仍会求值，其中的 API 调用照常检查。局部变量保存节点查询方法时，审计保留接收者和绑定参数。`Callable(f)` 复制、`as Callable` 转换及 `Callable.create(receiver, method)` 使用相同规则。例如 `var lookup = get_tree().root.get_node.bind("Gf")` 后调用 `lookup.call()`，仍从场景根查找 `Gf`。参数无法确认时，涉及受限 API 的引用进入未决报告。

循环体回写的外层别名和实例字段会影响下一轮入口、`while` 条件和循环后的读取。`continue` 保留跳转前的来源，`break` 的来源只参与退出判断。字面数组和整数可限定迭代次数。检查器按被回写的变量数限制传播轮数，来源稳定时提前停止，不按大整数或数组长度展开。若迭代次数或赋值路径不确定，合并来源后仍有风险的引用标为未决。`strict` 阻断，`report` 告警并返回 `complete=false`。

立即调用先确定接收者，再区分对象按名称调用方法和 Callable 转发实参。例如 `(get_node)("/root/Gf")`、`(get_node).callv(["/root/Gf"])` 和直接调用按同一条规则查找节点。`([Gf].front)()` 保留元素的来源，`Callable(Gf, &"has_architecture").call()` 与直接调用对应同一个成员。用 `Callable.create()` 构造、显式转为 `Callable`，或先绑定参数再立即调用时，也按接收者和转发的实参判断。`call(&"get_node", "/root/Gf")` 和显式写出 `self.call` 的结果相同。字段保存了 GF 对象时，`service.call("has_architecture")` 和 `self.service.callv("has_architecture", [])` 指向同一成员。项目自身的同名方法不会因名称相同被拒绝。已知是 GF 对象但方法名动态时，报告未决并设置 `complete=false`，`strict` 阻断，`report` 告警。此规则只解析同一表达式里的立即调用，不执行项目工厂或任意业务反射。

| 原生数组方法 | 回调读取的对象 | 结果如何传递 |
| --- | --- | --- |
| `map`、`filter` | 逐项传入元素 | 前者跟踪返回值，原样返回或向上转型时保留每个位置。后者只保留输入元素，筛选后下标可能改变。 |
| `any`、`all`、`find_custom`、`rfind_custom` | 按起点、方向及短路规则传入元素 | 结果是布尔值或下标，后续调用不会继承元素身份。 |
| `reduce` | 第一个参数接收初值或上次结果，第二个接收当前元素。省略初值或传 `null` 时首项作为初值。无法确认初值是否为 `null` 时，检查两种来源。 | 跟踪最后一次返回值。若没有执行回调则保留初值。 |
| `sort_custom`、`bsearch_custom` | 排序比较两个元素。二分查找比较元素与查找值，`before=false` 时两者交换。 | 比较器中的调用单独审计。 |

局部 `Callable` 捕获构造时的接收者。`Callable(Gf, "call")` 先赋给局部变量再调用，和直接调用都按实际目标检查。传入原生数组方法的单个返回表达式可以经过 `Callable(...)`、`as Callable`、局部别名和 `bind`、`bindv`、`unbind`。例如 `[self].map((func(x,y): return y).bind(Gf))[0]` 返回 `Gf`，把返回值改成 `x` 则得到本地对象。调用参数仍按绑定次序计算。相关来源无法确定时保留未决证据。

跨模块依赖应在项目契约中显式声明，业务通过公开接口获取服务。运行时可以在已声明的候选中选择实现。普通本地对象的动态调用不受这条 GF 规则限制。

例如 `[self, Gf].map(func(x): return x as Node)[1]` 仍指向 `Gf`。通过字面量取回同一个参数或在两个条件分支中都返回它时，仍按原位置判断。只有可能抵达的元素来自 GF 时，命名回调、复杂函数体或无法确认的分派才产生相关的未决证据。严格模式阻断，报告模式保留警告和 `complete=false`。纯本地输入本身不会触发未决。

对只返回一个表达式的本地回调，直接调用、先赋值再调用、从字面量选出后立即调用都按同一套规则解析接收者和绑定参数。例如 `var run = func(service): return service.has_architecture()` 后，`[run][0].call(Gf)` 与 `[run].front().bind(Gf).call()` 都会命中 `Gf.has_architecture`。确定禁止时，两种模式都阻断。传入 `self` 并命中本地同名实现时不会算作 GF 调用。

检查器可以跟踪简单本地容器的直接读取，出现写入或移交给无法分析的调用后会放弃原来的精确位置。如果未能解析的调用仍接收已知的 GF 对象或方法引用，`strict` 阻断，`report` 告警，两者都标记 `complete=false`。仅有动态语法不会触发这一规则。

同一表达式内，原生容器的 `duplicate()`、`duplicate_deep()`、已知边界的 `slice()`、数组相加、字典 `merged()`、`keys()` 和 `values()` 按元素位置传播来源。数组方法通过 `call()` 或字面量参数列表的 `callv()` 立即调用时沿用相同规则。立即取值、循环和模式匹配共用这份信息。`[Gf].duplicate()[0]` 和 `{Gf: 1}.keys().front()` 都指向 `Gf`，`{Gf: self}.values()[0]` 指向当前对象。动态切片、过滤或其他无法证明结果的变换仍可能选中 GF 时，保留 `dynamic_index` 并标记 `complete=false`。仅返回数量或状态的操作不会继承元素的身份。

在条件表达式的分支、`match` 条件和 `when` 守卫中，给接收者加括号不改变成员或脚本加载的判定。函数调用的参数括号保留调用边界，检查器不会把参数当作函数的返回值。

相对路径沿 `..` 走到接收者上方后，静态检查器无法确定父节点是不是场景树根。因此 `get_node("../Gf")`、`get_node_or_null("../Gf")` 和 `$"../Gf"` 都会留下 `autoload_path` 未决项。`strict` 默认阻断，`report` 告警，两者都返回 `complete=false`。已证明从场景树根访问 `Gf` 时仍执行明确的禁止规则。

普通节点上的相对路径 `$Gf`、场景唯一节点 `%Gf` 和 `get_node("Gf")` 中的节点名不会作为裸全局标识符重复检查。属性的初始化表达式在访问器前结束，行尾注释中的反斜线不会触发续行。

对于 `get_node` 和 `get_node_or_null`，检查器核对接收者。通过 Godot 的原生类继承表识别 `Node` 及其派生类型，包括 `Node2D`、`Control` 及其子类。接收者和路径参数可使用多层括号。绝对节点路径忽略空段和 `.`，因此 `/root//Gf` 和 `/root/./Gf` 都会匹配 `/root/Gf`。经过 `..` 时中间节点是否存在取决于场景树，保留未决。同文件中自定义的同名方法按本地调用处理。接收者来源不明且路径指向 GF AutoLoad 时，报告 `unknown_receiver`，模块检查保持未决。

## 用 Godot 核实资源 UID

当受审脚本通过 `uid://` 加载资源或继承脚本，或通过 UID 配置 GF AutoLoad 时，先在可信项目根目录用匹配的 Godot 导入资源并导出映射。使用随项目安装的工具时运行以下命令。

```sh
godot --headless --import
godot --headless --editor --script res://addons/gf/tools/ai_developer/gf_ai/export_uid_map.gd
```

独立工具包可把脚本参数换成包内 `runtime/gf_ai/export_uid_map.gd` 的绝对路径。导入和导出可能运行项目代码。`validate` 和 `snapshot` 只读取本地映射 `.godot/gf_uid_map.json`，无需将它提交到仓库。

编辑器模式会逐个读取资源 UID，检查重复并双向核对路径。检查器从 `project.godot` 的 `[application]` 节读取 `config/features`，支持跨行数组和分号注释。引擎主次版本要与项目一致，项目指定补丁版本时也要相同。它核对项目配置与导入缓存的 SHA-256，并按需校验目标资源、`.uid` 和 `.import`。项目脚本、场景和导入资源使用与 `res://` 相同的归属规则。项目配置、资源或导入结果变化后，重新运行上述两条命令。检查期间保持项目文件稳定。

缺失、重复、越界或过期的加载 UID 会报告 `unresolved_resource_uid`。通过 UID 配置的 AutoLoad 无法确认时，对应节点路径报告 `autoload_path`。导出最多遍历 100,000 个目录项，映射上限为 16 MiB。一次审计最多读取 128 MiB 的配置、缓存及目标文件用于校验，超出时保留未决。

[返回 AI Developer Kit](ai-developer.md)
