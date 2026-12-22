# Spec Delta

## Purpose

规定把一个实验构建成混合构建的构建配方、只移植程序入口的骨架应有的行为，以及判定器认定一个候选是混合构建的规则。

## ADDED Requirements

### Requirement: 构建配方是唯一实现

仓库里 MUST 只有一个把实验构建成混合构建的脚本：`cxx/build-hybrid.sh`。它 MUST 使用未修改的 genmake2，MUST NOT 需要 CMake。判定器 MUST 通过它构建混合候选。

它的接口 MUST 是：以实验的构建目录为工作目录，调用 `<检出根>/cxx/build-hybrid.sh [genmake2 选项...]`，选项与纯 Fortran 构建传给 genmake2 的相同；成功时退出码为 0，工作目录里有可执行文件 `mitgcmuv`；任一步失败时退出码非零，工作目录里 MUST NOT 留下 `mitgcmuv`。

配方 MUST 把 genmake2 的标准输出和标准错误原样写进工作目录下的 `genmake.out`，不过滤、不改写。开始时 MUST 先删掉旧的 `genmake.out`；genmake2 运行过之后，后面的步骤即使失败，这个文件也 MUST 留在原处。配方 MUST NOT 解释其中的内容：genmake2 关闭某个包之后照常结束，配方也照常继续，不因此以非零退出；是否判错由判定器决定（见 `oracle-compare` 规格的构建完整性）。

Fortran 胶水目录 `cxx/fortran` MUST 作为排在最后的 mods 目录参与构建，无论实验的 mods 目录来自命令行还是来自构建目录里的 `genmake_local`。构建目录里的 `genmake_local` MUST 照常生效，配方 MUST NOT 修改它，也 MUST NOT 在冻结路径下留下未被忽略的文件。

C++ 源码 MUST 以与该实验 Fortran 源码相同的预处理宏编译：既包括 `PACKAGES_CONFIG.h` 与 `CPP_OPTIONS.h` 定义的宏，也包括只出现在生成的 Makefile 的 `DEFINES` 里的宏（genmake2 选项或 optfile 加进去的）。

#### Scenario: 构建一个实验
- **WHEN** 在实验的构建目录里，给构建配方传入与纯 Fortran 构建相同的 genmake2 选项
- **THEN** 退出码为 0，工作目录里的 `mitgcmuv` 链接了 C++ 驱动和该实验的全部 Fortran 源码

#### Scenario: 实验的编译期配置
- **WHEN** 实验的包配置或 `CPP_OPTIONS.h` 定义了某个预处理宏
- **THEN** C++ 源码在编译时看到同一个宏定义

#### Scenario: 宏由 genmake2 选项或 optfile 定义
- **WHEN** 某个宏只出现在生成的 Makefile 的 `DEFINES` 里，例如 `-mpi` 带来的 `ALLOW_USE_MPI`、genmake2 检测出的 `HAVE_SIGREG`，或 optfile 定义的 `HAVE_PTHREADS`
- **THEN** C++ 源码在编译时看到同一个宏定义

#### Scenario: MPI 与多线程选项
- **WHEN** 传入的 genmake2 选项含 `-mpi` 或 `-omp`
- **THEN** 得到对应运行方式的混合可执行文件；含 `-omp` 时 C++ 也以 OpenMP 编译

#### Scenario: 构建目录的 `genmake_local` 给 mods 目录赋值
- **WHEN** 构建目录里有一个给 `MODS` 赋值的 `genmake_local`，例如耦合实验的 `build_atm` 和 `build_ocn`
- **THEN** 构建使用它指定的 mods 目录，后面再加上 `cxx/fortran`；可执行文件里有 C++ 驱动的入口符号；那个 `genmake_local` 没有被改动

#### Scenario: 构建目录的 `genmake_local` 设置其它选项
- **WHEN** 构建目录里有一个只设置编译选项的 `genmake_local`
- **THEN** 这些选项对混合构建照常生效

#### Scenario: C++ 编译失败
- **WHEN** 某个 C++ 源文件编译失败
- **THEN** 构建配方以非零退出码结束，工作目录里没有 `mitgcmuv`

#### Scenario: 链接失败
- **WHEN** C++ 编译成功而最后的链接失败
- **THEN** 构建配方以非零退出码结束，工作目录里没有 `mitgcmuv`，包括上一次构建留下的那个

#### Scenario: genmake2 关闭了一个包
- **WHEN** 构建配方调用的 genmake2 把关包警告打印到标准输出，然后照常以 0 结束
- **THEN** 工作目录下的 `genmake.out` 含这段警告的原文；配方照常继续，其余步骤成功时以 0 退出

#### Scenario: 上一次构建留下的 genmake2 输出
- **WHEN** 工作目录里有上一次构建留下的 `genmake.out`，然后再运行构建配方
- **THEN** 配方结束后，`genmake.out` 里只有这一次 genmake2 的输出

#### Scenario: genmake2 之后的步骤失败
- **WHEN** genmake2 运行完成，随后 C++ 编译或链接失败
- **THEN** 构建配方以非零退出码结束，这一次的 `genmake.out` 仍在工作目录里

#### Scenario: 构建不弄脏冻结路径
- **WHEN** 在 `verification/` 下某个实验的构建目录里运行过构建配方
- **THEN** `make check` 的冻结路径守卫仍然报告四棵树与锁定版本一致

### Requirement: 程序入口是 Fortran PROGRAM

混合可执行文件的程序入口 MUST 是 Fortran 的 `PROGRAM`。C++ 源码 MUST NOT 定义 `main`。

#### Scenario: 读取二进制输入
- **WHEN** 混合构建读取实验的大端二进制输入文件
- **THEN** 读到的数值与参考构建相同

### Requirement: 骨架复现参考构建的启动与收尾

骨架 MUST 按与 `eesupp/src/main.F` 相同的顺序启动执行环境、分发线程、调用驱动层并收尾。收尾消息和进程的结束状态 MUST 与参考构建相同。每个线程里，线程数检查、驱动层调用和屏障 MUST 各自以启动错误标志未置位为条件，与 `main.F` 相同。

#### Scenario: 正常结束
- **WHEN** 混合构建运行一个实验到结束
- **THEN** 标准输出以与参考构建相同的正常结束消息收尾，进程的结束状态相同

#### Scenario: 执行环境启动出错
- **WHEN** 执行环境的启动报告错误
- **THEN** 驱动层不被调用，执行环境的收尾仍被执行，程序以致命错误消息 `PROGRAM MAIN: ends with fatal Error` 和异常状态结束，标准输出里没有正常结束消息

#### Scenario: 多线程分发
- **WHEN** 以 OpenMP 构建，`eedata` 指定 2 个线程，OpenMP 也给出 2 个线程
- **THEN** 每个线程先做线程数检查，再各调用一次驱动层，线程编号分别为 1 和 2

#### Scenario: 线程数检查失败
- **WHEN** 以 OpenMP 构建，OpenMP 给出的线程数与 `eedata` 的 `nThreads` 不同
- **THEN** 任何线程都不调用驱动层，也不进入屏障；执行环境的收尾仍被执行，程序与参考构建一样以致命错误消息结束

#### Scenario: 单线程
- **WHEN** 不以 OpenMP 构建，且 `eedata` 的 `nThreads` 为 1
- **THEN** 驱动层以线程编号 1 被调用一次

#### Scenario: 不以 OpenMP 构建而要求多个线程
- **WHEN** 不以 OpenMP 构建，而 `eedata` 的 `nThreads` 大于 1
- **THEN** 程序与参考构建一样由线程数检查终止，驱动层不被调用

### Requirement: 不支持的配置在编译期失败

构建定义了下列任何一个宏时，C++ 驱动 MUST 编译失败并说明是哪一个：伴随相关的 `ALLOW_ADMTLM`、`ALLOW_HESSIAN_CODE`；pthreads 的 `HAVE_PTHREADS`；旧厂商线程指令的 `USE_SOLARIS_THREADING`、`USE_IRIX_THREADING`、`USE_EXEMPLAR_THREADING`、`USE_C90_THREADING`。这份名单是封闭的。混合构建 MUST NOT 在这些配置下退回 Fortran 的程序入口或单线程。

`USE_KAP_THREADING` MUST NOT 导致编译失败：`eesupp/inc/MAIN_PDIRECTIVES1.h` 无条件定义它，它的指令对 KAP 以外的编译器只是注释，参考构建里它没有效果。

#### Scenario: pthreads 配置
- **WHEN** 构建定义了 `HAVE_PTHREADS`
- **THEN** C++ 驱动编译失败，错误消息指出不支持 pthreads

#### Scenario: pthreads 由 optfile 定义
- **WHEN** optfile 把 `HAVE_PTHREADS` 加进 Makefile 的 `DEFINES`，然后运行构建配方
- **THEN** 构建配方以非零退出码结束，错误消息含 `HAVE_PTHREADS`

#### Scenario: 伴随相关配置
- **WHEN** 构建定义了 `ALLOW_ADMTLM` 或 `ALLOW_HESSIAN_CODE`
- **THEN** C++ 驱动编译失败，错误消息指出这类构建使用纯 Fortran 驱动

#### Scenario: 旧厂商线程指令
- **WHEN** 构建定义了 `USE_SOLARIS_THREADING`、`USE_IRIX_THREADING`、`USE_EXEMPLAR_THREADING` 或 `USE_C90_THREADING` 中的任何一个
- **THEN** C++ 驱动编译失败，错误消息指出是哪个宏

#### Scenario: KAP 线程宏
- **WHEN** 构建配置里没有上述任何一个宏，而 `MAIN_PDIRECTIVES1.h` 照常定义 `USE_KAP_THREADING`
- **THEN** C++ 驱动正常编译

### Requirement: 判定器认定混合构建

候选提交的 `cxx/src` 或 `cxx/fortran` 下有任何源文件时，判定器 MUST 用候选自己的构建配方 `cxx/build-hybrid.sh` 构建它；两处都没有时 MUST 按纯 Fortran 构建。`cxx/test` 下的文件和配方脚本本身 MUST NOT 触发混合构建。

混合构建完成后，可执行文件里 MUST 有 C++ 驱动的入口符号 `mitgcm_cxx_driver_`（记录在 `constraints.yaml` 的 `refactor_contract.oracle.hybrid.entry_symbol`）。下列每一种都是候选侧的构建失败，结论 MUST 为 `FAIL`，原因 MUST 写明是哪一种，MUST NOT 进入比对，MUST NOT 退回纯 Fortran 构建：

- 候选里没有构建配方。
- 配方留下的 `genmake.out` 报告某个包被关闭；原因 MUST 写明被关闭的包，这一条不看配方的退出码（`oracle-compare` 规格的构建完整性）。
- 配方以非零退出。
- 配方以 0 退出，但工作目录里没有 `genmake.out`。
- 配方以 0 退出，但可执行文件里没有入口符号。

几种同时成立时，原因 MUST 取上面顺序里的第一种。

结论行 MUST 写明构建方式。参考 MUST 始终按纯 Fortran 构建。

#### Scenario: 含 C++ 源码的候选
- **WHEN** 候选提交的 `cxx/src` 下有 C++ 源文件
- **THEN** 候选用构建配方构建，结论行的构建方式为 `hybrid`

#### Scenario: 只有胶水的候选
- **WHEN** 候选提交的 `cxx/fortran` 下有 Fortran 源文件，而 `cxx/src` 下没有 C++ 源文件
- **THEN** 候选同样用构建配方构建；可执行文件里没有入口符号，结论为 `FAIL`，原因写明缺少入口符号

#### Scenario: 不含混合源文件的候选
- **WHEN** 候选提交的 `cxx/src` 和 `cxx/fortran` 下都没有源文件，即使 `cxx/test` 下有文件、`cxx/build-hybrid.sh` 也存在
- **THEN** 候选按纯 Fortran 构建，结论行的构建方式为 `pure`

#### Scenario: 有混合源文件但没有构建配方
- **WHEN** 候选提交的 `cxx/src` 或 `cxx/fortran` 下有源文件，而提交里没有 `cxx/build-hybrid.sh`
- **THEN** 结论为 `FAIL`，原因写明缺少构建配方，不进入比对，也不按纯 Fortran 构建

#### Scenario: 混合构建的产物里没有入口符号
- **WHEN** 候选用构建配方构建，但可执行文件里没有 `mitgcm_cxx_driver_`
- **THEN** 结论为 `FAIL`，原因写明缺少入口符号，不进入比对

#### Scenario: 配方没有留下 genmake2 的输出
- **WHEN** 候选的构建配方以 0 退出，工作目录里有 `mitgcmuv`，但没有 `genmake.out`
- **THEN** 结论为 `FAIL`，原因写明配方没有留下 genmake2 的输出，不进入比对

#### Scenario: 关包与配方失败同时出现
- **WHEN** 配方留下的 `genmake.out` 报告某个包被关闭，配方又以非零退出
- **THEN** 结论为 `FAIL`，原因写明被关闭的包

#### Scenario: 耦合实验的三个可执行文件
- **WHEN** 对含有骨架的候选做耦合实验的对拍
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

`cxx/fortran` 下 MUST 只有 Fortran 源文件（`.F`）和头文件（`.h`）；其它文件（例如 `packages.conf` 这样的构建配置文件）MUST 被阻止。

受保护的名字 MUST 包括两部分：`model/`、`eesupp/`、`pkg/` 三棵树下每个受版本控制的源文件和头文件的文件名；以及这三棵树里每个模板在构建时展开出的文件名（`eesupp/src`、`pkg/exch2`、`pkg/mnc`、`pkg/regrid`）。

`cxx/fortran` 下的文件如果与某个受保护的名字相同，这个名字的每一个来源（受版本控制的文件，或展开出它的模板）都 MUST 属于移植清单（`make census` 给出的待移植文件）；否则提交 MUST 被阻止，报错 MUST 指出该文件和它会覆盖的来源。头文件同样受约束。模板 MUST 按整体归类：只有模板本身在移植清单里，它展开出的名字才允许被覆盖。

#### Scenario: 覆盖内核源文件
- **WHEN** 暂存 `cxx/fortran` 下一个与内核源文件同名的文件，例如时间步进主干里的某个文件
- **THEN** 提交被阻止，报错指出该文件和它会覆盖的内核源文件

#### Scenario: 覆盖由内核模板生成的源文件
- **WHEN** 暂存 `cxx/fortran/exch_xy_rl.F`；仓库里没有同名的受版本控制文件，它由 `eesupp/src/exch_xy_rx.template` 在构建时展开得到，而这个模板不在移植清单里
- **THEN** 提交被阻止，报错指出该文件和 `eesupp/src/exch_xy_rx.template`

#### Scenario: 覆盖由功能包模板生成的源文件
- **WHEN** 暂存 `cxx/fortran/MNC_CW_READWRITE_RL.F`，它由 `pkg/mnc/mnc_cw_readwrite.template` 展开得到
- **THEN** 提交被阻止，报错指出该文件和那个模板

#### Scenario: 覆盖头文件
- **WHEN** 暂存 `cxx/fortran/EEPARAMS.h`
- **THEN** 提交被阻止，报错指出该文件和 `eesupp/inc/EEPARAMS.h`

#### Scenario: 胶水目录里的构建配置文件
- **WHEN** 暂存 `cxx/fortran/packages.conf`
- **THEN** 提交被阻止，报错指出该目录只允许 `.F` 和 `.h` 文件

#### Scenario: 覆盖移植清单里的文件
- **WHEN** 暂存 `cxx/fortran/main.F`
- **THEN** 检查通过

#### Scenario: 覆盖由移植清单内的模板生成的源文件
- **WHEN** 暂存 `cxx/fortran/exch_s3d_rl.F`，它由移植清单里的 `eesupp/src/exch_s3d_rx.template` 展开得到
- **THEN** 检查通过

#### Scenario: 新名字的胶水文件
- **WHEN** 暂存 `cxx/fortran` 下一个不与任何受保护的名字相同的文件
- **THEN** 检查通过

### Requirement: 骨架候选通过全量对拍

含有骨架的候选 MUST 在全量对拍的每个适用对拍项上结论为 `PASS`，且构建方式为 `hybrid`。这是本 change 的完成标准，也是它唯一的定义处；`oracle-sweep` 规格里不可判定清单的出口条件只管参考构建重跑那一步，不替代本要求。参考构建重跑留下了所有者决定接受的不可判定项时，本要求 MUST 先由规定豁免形式的后续 change 修订，之后才能据此宣告完成。

#### Scenario: 不可判定清单非空
- **WHEN** 参考构建重跑留下了不可判定项，每一项都已有所有者的书面决定，其中至少一项的决定是接受
- **THEN** 本 change 不宣告完成；豁免机制重新进入范围，由后续 change 规定其形式并修订本要求

#### Scenario: 不可判定项被消除
- **WHEN** 所有者对清单里每一项的决定都是消除不稳定，修复之后参考构建重跑使清单变空
- **THEN** 骨架候选的全量对拍可以开始，完成与否仍只看它的每个对拍项是否都是 `PASS`

#### Scenario: 骨架候选的全量对拍
- **WHEN** 对含有骨架的候选运行 `make sweep`
- **THEN** 每个对拍项的结论都是 `PASS`，构建方式都是 `hybrid`，汇总的退出码为 0
