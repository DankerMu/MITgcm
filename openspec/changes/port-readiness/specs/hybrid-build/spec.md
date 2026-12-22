# Spec Delta

## Purpose

规定把一个实验构建成混合构建的构建配方、只移植程序入口的骨架应有的行为，以及判定器认定一个候选是混合构建的规则。

## ADDED Requirements

### Requirement: 构建配方是唯一实现

仓库里 MUST 只有一个把实验构建成混合构建的脚本，位于 `cxx/`。它 MUST 使用未修改的 genmake2，MUST NOT 需要 CMake。C++ 源码 MUST 以与该实验 Fortran 源码相同的预处理宏编译。判定器 MUST 通过它构建混合候选。

#### Scenario: 构建一个实验
- **WHEN** 在实验的构建目录里，给构建配方传入与纯 Fortran 构建相同的 genmake2 选项
- **THEN** 得到的可执行文件链接了 C++ 驱动和该实验的全部 Fortran 源码

#### Scenario: 实验的编译期配置
- **WHEN** 实验的包配置或 `CPP_OPTIONS.h` 定义了某个预处理宏
- **THEN** C++ 源码在编译时看到同一个宏定义

#### Scenario: MPI 与多线程选项
- **WHEN** 传入的 genmake2 选项含 `-mpi` 或 `-omp`
- **THEN** 得到对应运行方式的混合可执行文件；含 `-omp` 时 C++ 也以 OpenMP 编译

#### Scenario: C++ 编译失败
- **WHEN** 某个 C++ 源文件编译失败
- **THEN** 构建配方以非零退出码结束，不产出可执行文件

### Requirement: 程序入口是 Fortran PROGRAM

混合可执行文件的程序入口 MUST 是 Fortran 的 `PROGRAM`。C++ 源码 MUST NOT 定义 `main`。

#### Scenario: 读取二进制输入
- **WHEN** 混合构建读取实验的大端二进制输入文件
- **THEN** 读到的数值与参考构建相同

### Requirement: 骨架复现参考构建的启动与收尾

骨架 MUST 按与 `eesupp/src/main.F` 相同的顺序启动执行环境、分发线程、调用驱动层并收尾。收尾消息和进程的结束状态 MUST 与参考构建相同。

#### Scenario: 正常结束
- **WHEN** 混合构建运行一个实验到结束
- **THEN** 标准输出以与参考构建相同的正常结束消息收尾，进程的结束状态相同

#### Scenario: 执行环境启动出错
- **WHEN** 执行环境的启动报告错误
- **THEN** 驱动层不被调用，执行环境的收尾仍被执行，程序以致命错误消息和异常状态结束

#### Scenario: 多线程分发
- **WHEN** 以 OpenMP 构建，且 `eedata` 指定 2 个线程
- **THEN** 每个线程先做线程数检查，再各调用一次驱动层，线程编号分别为 1 和 2

#### Scenario: 单线程
- **WHEN** 不以 OpenMP 构建
- **THEN** 驱动层以线程编号 1 被调用一次

### Requirement: 不支持的配置在编译期失败

遇到伴随相关的配置（`ALLOW_ADMTLM`、`ALLOW_HESSIAN_CODE`）或 OpenMP 以外的线程实现（`HAVE_PTHREADS` 及厂商线程宏）时，C++ 驱动 MUST 编译失败并说明是哪个配置。混合构建 MUST NOT 在这些配置下退回 Fortran 的程序入口或单线程。

#### Scenario: pthreads 配置
- **WHEN** 构建定义了 `HAVE_PTHREADS`
- **THEN** C++ 驱动编译失败，错误消息指出不支持 pthreads

#### Scenario: 伴随相关配置
- **WHEN** 构建定义了 `ALLOW_ADMTLM` 或 `ALLOW_HESSIAN_CODE`
- **THEN** C++ 驱动编译失败，错误消息指出这类构建使用纯 Fortran 驱动

### Requirement: 判定器认定混合构建

候选提交的 `cxx/src` 下有 C++ 源文件时，判定器 MUST 用构建配方构建它；没有时 MUST 按纯 Fortran 构建。混合构建完成后，可执行文件里 MUST 有 `constraints.yaml` 记录的 C++ 驱动入口符号，否则该构建 MUST 判为失败。结论行 MUST 写明构建方式。参考 MUST 始终按纯 Fortran 构建。

#### Scenario: 含 C++ 源码的候选
- **WHEN** 候选提交的 `cxx/src` 下有 C++ 源文件
- **THEN** 候选用构建配方构建，结论行的构建方式为 `hybrid`

#### Scenario: 不含 C++ 源码的候选
- **WHEN** 候选提交的 `cxx/src` 下没有 C++ 源文件
- **THEN** 候选按纯 Fortran 构建，结论行的构建方式为 `pure`

#### Scenario: 混合构建的产物里没有入口符号
- **WHEN** 候选用构建配方构建，但可执行文件里没有记录的入口符号
- **THEN** 结论为 `FAIL`，原因写明缺少入口符号，不进入比对

#### Scenario: 耦合实验的三个可执行文件
- **WHEN** 对含 C++ 源码的候选做耦合实验的对拍
- **THEN** 大气和海洋的可执行文件用构建配方构建并检查入口符号，耦合器按纯 Fortran 构建且不检查

### Requirement: 纯 Fortran 构建不受影响

不经过构建配方、直接用 genmake2 的构建 MUST 仍然得到纯 Fortran 的可执行文件。冻结路径 MUST 与锁定版本保持一致。伴随构建 MUST NOT 使用构建配方。

#### Scenario: 直接用 genmake2 构建
- **WHEN** 在含有骨架的提交上，不经过构建配方直接运行 genmake2 和 make
- **THEN** 得到纯 Fortran 的可执行文件，其中没有 C++ 驱动的入口符号

#### Scenario: 冻结路径
- **WHEN** 在含有骨架和构建配方的提交上运行 `make check`
- **THEN** 冻结路径守卫报告四棵树与锁定版本一致

### Requirement: Fortran 胶水不得覆盖内核源文件

`cxx/fortran` 下的文件如果与冻结路径里的某个源文件同名，该源文件 MUST 属于移植清单（`make census` 给出的待移植文件）。覆盖内核源文件的提交 MUST 被阻止。

#### Scenario: 覆盖内核源文件
- **WHEN** 暂存 `cxx/fortran` 下一个与内核源文件同名的文件，例如时间步进主干里的某个文件
- **THEN** 提交被阻止，报错指出该文件和它会覆盖的内核源文件

#### Scenario: 覆盖移植清单里的文件
- **WHEN** 暂存 `cxx/fortran/main.F`
- **THEN** 检查通过

#### Scenario: 新名字的胶水文件
- **WHEN** 暂存 `cxx/fortran` 下一个不与任何冻结路径源文件同名的文件
- **THEN** 检查通过

### Requirement: 骨架候选通过全量对拍

含有骨架的候选 MUST 在全量对拍的每个适用对拍项上结论为 `PASS`，且构建方式为 `hybrid`。这是本 change 的完成标准。参考构建重跑留下了所有者决定接受的不可判定项时，本要求 MUST 先由规定豁免形式的后续 change 修订，之后才能据此宣告完成。

#### Scenario: 不可判定清单非空
- **WHEN** 参考构建重跑留下了所有者决定接受的不可判定项
- **THEN** 本 change 不宣告完成；豁免机制重新进入范围，由后续 change 规定其形式并修订本要求

#### Scenario: 骨架候选的全量对拍
- **WHEN** 对含有骨架的候选运行 `make sweep`
- **THEN** 每个对拍项的结论都是 `PASS`，构建方式都是 `hybrid`，汇总的退出码为 0
