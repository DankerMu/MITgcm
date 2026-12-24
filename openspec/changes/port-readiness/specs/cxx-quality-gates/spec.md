# Spec Delta

## Purpose

规定 C++ 源码进入仓库前必须通过的机器检查：单元测试、覆盖率、测试配对、静态分析、命名与目录布局，以及这些检查自身怎样被证明有效。

## ADDED Requirements

### Requirement: 单元测试不依赖模型

`make test` MUST 用所在机器的 C++17 编译器构建并运行 `cxx/test` 下的全部单元测试，MUST NOT 需要 Fortran 编译器、genmake2 或验证集群。任一断言失败时退出码 MUST 非零。测试 MUST NOT 依赖任何第三方库。

#### Scenario: 全部通过
- **WHEN** 每个测试的断言都成立
- **THEN** 退出码为 0，摘要给出运行的测试数

#### Scenario: 一个断言失败
- **WHEN** 某个测试的一个断言不成立
- **THEN** 退出码非零，输出指出测试名、断言所在的文件和行号

#### Scenario: 还没有 C++ 源码
- **WHEN** `cxx/src` 下没有 C++ 源文件（头文件也算），`cxx/test` 下也没有测试
- **THEN** `make test` 报告检查了 0 个文件并通过

#### Scenario: 有源码但没有测试运行
- **WHEN** `cxx/src` 下有 C++ 源文件，但没有任何测试被运行
- **THEN** 退出码非零

#### Scenario: 替换 Fortran 入口
- **WHEN** 被测的 C++ 代码调用 Fortran 入口
- **THEN** 测试在链接期提供同名函数来记录调用，不需要 Fortran 源码

### Requirement: 覆盖率门槛

`cxx/src` 下每个 C++ 源文件的行覆盖率 MUST 不低于 80%，低于时检查 MUST 失败并指出文件和数值。行覆盖率按整数百分比比较，向下取整。覆盖率工具在这一次构建里报告的每一个可执行行都计入：源码里的排除标记和仓库里的 gcovr 配置文件都不起作用；哪些行不会被报告，见 `design.md` 的 D18。没有被任何测试的构建读到的源文件 MUST 按 0% 计。被某个测试的构建读到、但没有可执行行的源文件（例如只有声明的头文件）没有可以漏测的行，不算低于门槛。单元测试没有全部通过时，检查 MUST 失败，并且不给出覆盖率。覆盖率工具运行失败、或者对一个运行过的测试没有给出任何行时，检查 MUST 以“无法运行”结束，不得通过。`cxx/src` 下没有 C++ 源文件时，检查 MUST 报告 0 个文件并以成功结束。

#### Scenario: 还没有 C++ 源码时的覆盖率检查
- **WHEN** `cxx/src` 下没有 C++ 源文件
- **THEN** `make coverage` 报告检查了 0 个文件并通过，CI 里这一步照常运行而不是被跳过

#### Scenario: 某个文件低于门槛
- **WHEN** 某个源文件的行覆盖率是 79%
- **THEN** 检查失败，指出该文件和 79%

#### Scenario: 全部达到门槛
- **WHEN** 每个源文件的行覆盖率都不低于 80%
- **THEN** 检查通过

#### Scenario: 没有被任何测试编译到的源文件
- **WHEN** 某个源文件不在任何测试的构建里
- **THEN** 它按 0% 计，检查失败

#### Scenario: 只有声明的头文件
- **WHEN** 某个头文件被测试的构建读到，但没有可执行行
- **THEN** 检查不因它失败

#### Scenario: 单元测试没有通过
- **WHEN** 某个单元测试失败
- **THEN** 检查失败，说明没有测量，不给出覆盖率

#### Scenario: 覆盖率工具没有给出数据
- **WHEN** 覆盖率工具对一个运行过的测试没有给出任何行
- **THEN** 检查以“无法运行”结束，而不是通过

### Requirement: 测试配对

配对按相对路径：`cxx/src/<路径>/<名字>.cpp` 对应 `cxx/test/<路径>/<名字>_test.cpp`。`cxx/src` 下的每个 `.cpp` MUST 有对应的测试。`cxx/test` 下的每个 `<名字>_test.cpp` MUST 有对应的源文件，源文件可以是 `<名字>.cpp`，也可以是 `<名字>.hpp`。`cxx/test` 下的 `.cpp` 文件名 MUST 以 `_test.cpp` 结尾。两个目录下都没有 `.cpp` 时，检查 MUST 报告 0 个文件并以成功结束。

#### Scenario: 源文件没有测试
- **WHEN** 新增 `cxx/src/print.cpp` 而没有 `cxx/test/print_test.cpp`
- **THEN** 检查失败，指出缺少的测试文件

#### Scenario: 测试没有源文件
- **WHEN** 存在 `cxx/test/print_test.cpp`，而 `cxx/src/print.cpp` 和 `cxx/src/print.hpp` 都没有
- **THEN** 检查失败，指出孤立的测试文件

#### Scenario: 测试只和头文件配对
- **WHEN** 存在 `cxx/src/print.hpp` 和 `cxx/test/print_test.cpp`，没有 `cxx/src/print.cpp`
- **THEN** 检查通过

#### Scenario: `cxx/test` 下不是测试的 `.cpp`
- **WHEN** 存在 `cxx/test/helper.cpp`
- **THEN** 检查失败，指出这个文件的名字必须以 `_test.cpp` 结尾

### Requirement: clang-tidy 零告警

固定版本的 clang-tidy 对 `cxx/` 下的 C++ 源码 MUST 零告警。启用的检查 MUST 包含标识符命名：类型为 PascalCase，函数和变量为 snake_case；导出给 Fortran 的符号 MUST 允许以下划线结尾的小写形式。`cxx/` 下没有任何 `.cpp` 编译单元时，检查 MUST 报告 0 个文件并以成功结束。

#### Scenario: 还没有 C++ 编译单元时的 clang-tidy
- **WHEN** `cxx/` 下没有任何 `.cpp` 文件，只有 `cxx/test/check.hpp` 这样的头文件
- **THEN** `make tidy` 报告检查了 0 个文件并通过，CI 里这一步照常运行而不是被跳过

#### Scenario: 类型名不合约定
- **WHEN** 某个类型名不是 PascalCase
- **THEN** 检查失败，指出该标识符

#### Scenario: 函数名不合约定
- **WHEN** 某个函数名不是 snake_case
- **THEN** 检查失败，指出该标识符

#### Scenario: 导出给 Fortran 的符号
- **WHEN** 某个 `extern "C"` 函数名是小写加结尾下划线
- **THEN** 命名检查不对它告警

#### Scenario: 其它检查告警
- **WHEN** 任一启用的检查对某个源文件告警
- **THEN** 检查失败

### Requirement: CodeQL 分析

CI MUST 对 `cxx/` 下的 C++ 源码运行 CodeQL 分析，有任何结果时该 CI 作业 MUST 失败。上游的 C 源文件 MUST NOT 被纳入分析。`cxx/` 下没有任何 `.cpp` 编译单元时，该作业 MUST 照常运行，报告 0 个文件并以成功结束，MUST NOT 被跳过，也 MUST NOT 因为构建里没有源码而失败。

#### Scenario: 还没有 C++ 编译单元时的 CodeQL 作业
- **WHEN** 一个 PR 的 `cxx/` 下没有任何 `.cpp` 文件
- **THEN** CodeQL 作业运行并报告 0 个文件，结论为成功，`All checks passed` 不受影响

#### Scenario: 干净的 C++ 源码
- **WHEN** 一个 PR 的 `cxx/src` 下有 C++ 源文件及其单元测试，CodeQL 没有任何结果
- **THEN** CodeQL 作业实际执行了分析，报告的文件数大于 0，结论为成功

#### Scenario: 引入有缺陷的代码
- **WHEN** 一个 PR 往 `cxx/src` 里引入 CodeQL 能识别的缺陷
- **THEN** 该 PR 的 CodeQL 作业失败

#### Scenario: 上游的 C 源文件
- **WHEN** CodeQL 作业运行
- **THEN** `eesupp/src` 等上游目录里的 C 源文件不在分析范围内

### Requirement: 文件命名与目录布局

fork 自有的 C++ 源文件 MUST 位于 `cxx/src` 或 `cxx/test`，文件名 MUST 为 snake_case，扩展名 MUST 为 `.cpp` 或 `.hpp`。

fork 自有的 Fortran 源文件（扩展名 `.F`、`.F90`，不分大小写）和头文件（`.h`）MUST 位于 Fortran 胶水目录 `cxx/fortran`。`.h` MUST 一律按 Fortran 头文件对待：C++ 头文件只用 `.hpp`。snake_case 的要求不适用于 `cxx/fortran` 下的文件。格式、复杂度、重复代码、死代码、静态分析这五条 C++ 守卫 MUST NOT 把 `cxx/fortran` 下的 `.h` 文件当作 C++ 处理。本要求只管位置：`cxx/fortran` 里允许哪些文件由 `hybrid-build` 规格的“Fortran 胶水不得覆盖内核源文件”决定，那里只允许 `.F` 与 `.h`，所以 `.F90` 文件在 fork 自有的目录里没有可放的位置。

上游目录（`constraints.yaml` 的 `code_canonicality.upstream_owned_roots`）下的文件不受本要求约束。违反时提交 MUST 被阻止，报错 MUST 指出该文件和约定的位置。

#### Scenario: 文件名不是 snake_case
- **WHEN** 暂存 `cxx/src/PrintMessage.cpp`
- **THEN** 提交被阻止，指出该文件和约定

#### Scenario: 扩展名不合约定
- **WHEN** 暂存 `cxx/src/print.cc`
- **THEN** 提交被阻止

#### Scenario: C++ 源文件放在 cxx 之外
- **WHEN** 暂存 `scripts/helper.cpp`
- **THEN** 提交被阻止

#### Scenario: Fortran 源文件放在 C++ 目录里
- **WHEN** 暂存 `cxx/src/foo.F` 或 `cxx/test/foo.F`
- **THEN** 提交被阻止，报错指出该文件和约定的位置 `cxx/fortran`

#### Scenario: Fortran 源文件放在 cxx 之外
- **WHEN** 暂存 `scripts/foo.F`
- **THEN** 提交被阻止，报错指出约定的位置 `cxx/fortran`

#### Scenario: 其它 Fortran 扩展名与大小写
- **WHEN** 暂存 `scripts/foo.f90`
- **THEN** 提交被阻止，报错指出约定的位置 `cxx/fortran`

#### Scenario: 头文件放在 cxx/fortran 之外
- **WHEN** 暂存 `cxx/src/foo.h`
- **THEN** 提交被阻止，报错指出 `.h` 头文件只能在 `cxx/fortran`

#### Scenario: Fortran 胶水在约定的位置
- **WHEN** 暂存 `cxx/fortran/foo.F` 或 `cxx/fortran/foo.h`
- **THEN** 本检查通过

#### Scenario: Fortran 头文件不被 C++ 守卫处理
- **WHEN** `cxx/fortran/foo.h` 是固定格式的 Fortran 头文件
- **THEN** 格式守卫与静态分析守卫通过，`make fmt` 不改动这个文件

#### Scenario: 上游目录下的 Fortran 文件
- **WHEN** 一次上游同步在 `pkg/` 下带来新的 Fortran 源文件
- **THEN** 本检查不拦它

### Requirement: 门槛进入 CI 汇总并自证

本规格的每条门槛 MUST 是 CI 汇总作业 `All checks passed` 的前置条件。每条守卫 MUST 在守卫自测里有双向断言：带违规的夹具被拒绝，干净的夹具被接受。

#### Scenario: 任一门槛失败
- **WHEN** 某个 PR 上任一门槛失败
- **THEN** `All checks passed` 失败，分支保护阻止合并

#### Scenario: 守卫自测
- **WHEN** 运行 `make test-guardrails`
- **THEN** 每条新增守卫各有一个被拒绝的违规夹具和一个被接受的干净夹具

### Requirement: 约定与事实一致

一条门槛装好后，`constraints.yaml` 降级清单里对应的延期项 MUST 被删除，`AGENTS.md` 的 Enforcement Index MUST 有它的一行。`AGENTS.md` MUST 不超过 320 行。

#### Scenario: 覆盖率门槛装好之后
- **WHEN** 覆盖率检查已经是 CI 阻塞项
- **THEN** `constraints.yaml` 里不再有覆盖率的延期项，Enforcement Index 有覆盖率一行，`AGENTS.md` 不超过 320 行
