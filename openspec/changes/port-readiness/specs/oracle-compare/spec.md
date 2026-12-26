# Spec Delta

## Purpose

规定判定器对单个对拍项的行为：怎样构建和运行参考构建与候选，比对哪些输出、用什么规则，以及在什么情况下结论是 `PASS`、`FAIL` 或 `ERROR`。

## ADDED Requirements

### Requirement: 对拍项的身份与结论

判定器 MUST 以一个对拍项（实验、输入集、运行方式、候选）为单位给出结论。结论行 MUST 写明这四个要素、锁定版本、构建方式和参与比对的文件数。退出码 MUST 为 0（`PASS`）、1（`FAIL`）或 2（`ERROR`）。

结论的归属 MUST 只按一条规则：问题出在候选侧（候选的构建或运行失败、输出不同）时结论为 `FAIL`；问题出在参考侧，或判定器没能把这次对拍做完（运行方式不适用、输入集不存在、依赖校验失败、超时、参考输出里没有可比内容、比对器没有给出结论）时结论为 `ERROR`。

`make compare`、`make compare-result`、`make oracle-ref` 三个目标 MUST 接受同一组可选参数 `EXP=`、`INPUT=`、`RUNMODE=`，前两个另接受 `REV=` 指明候选。`EXP` 缺省时 MUST 取冒烟实验，`INPUT` 缺省时 MUST 取主输入集，`RUNMODE` 缺省时 MUST 取单进程（耦合实验 `cpl_aim+ocn` 只有 `coupled` 一种运行方式，缺省取它），`REV` 缺省时 MUST 取当前提交；三个目标的缺省值 MUST 相同。结论 MUST 按对拍项的四个要素存放。`make compare-result` MUST NOT 提交作业，MUST 只返回所指明的那个对拍项的结论。

结论 MUST 只由 `make compare` 和 `make sweep` 写入。`make oracle-ref` 没有候选，它准备的参考由实验、输入集、运行方式三项指明；它 MUST 只写参考输出缓存和它自己的准备记录，MUST NOT 写入、覆盖或删除任何对拍项的结论，候选为锁定版本的对拍项也不例外。准备记录 MUST 与结论分开存放，`make compare-result` 与 `make sweep-result` MUST NOT 读取它。`make oracle-ref` 报告的是参考是否就绪：退出码 MUST 为 0（已就绪）或 2（没能准备好，并说明原因），输出 MUST 写明实验、输入集、运行方式和锁定版本，MUST NOT 以 `PASS`、`FAIL` 或 `ERROR` 报告。它 MUST NOT 把以前某次运行留下的准备记录当作这一次的结果：这一次的作业没有写下准备记录时退出码 MUST 为 2。本规格其它要求里结论为 `ERROR` 的情形（参考的构建或运行失败、包被关闭、运行方式不适用、输入集不存在、依赖校验失败），在 `make oracle-ref` 下 MUST 以退出码 2 和同样的原因报告。

等待作业时与集群的连接断开，判定器的提示 MUST 按目标区分：`make compare` 指向参数相同的 `make compare-result`，`make oracle-ref` 指向重新运行参数相同的 `make oracle-ref`。

#### Scenario: 不带参数的对拍
- **WHEN** 运行 `make compare`，不指定 `EXP`、`INPUT`、`RUNMODE`
- **THEN** 判定的是冒烟实验的主输入集、单进程运行方式，结论行写明这三项

#### Scenario: 候选复现参考输出
- **WHEN** 候选的每个输出文件按比对规则都与参考输出一致
- **THEN** 结论为 `PASS`，退出码为 0

#### Scenario: 候选与参考输出不同
- **WHEN** 至少一个输出文件按比对规则与参考输出不一致
- **THEN** 结论为 `FAIL`，退出码为 1，报告列出不一致的文件以及期望值和实际值，至多 20 条并注明其余条数

#### Scenario: 候选构建或运行失败
- **WHEN** 候选的构建失败，或运行没有正常结束
- **THEN** 结论为 `FAIL`，退出码为 1，并给出日志的末尾若干行

#### Scenario: 参考构建或运行失败
- **WHEN** 参考构建失败，或参考运行没有正常结束
- **THEN** 结论为 `ERROR`，退出码为 2，不对候选做任何判定

#### Scenario: 比对器没有给出结论
- **WHEN** 比对器没有明确说出一致或不一致：它的退出码与它输出的结论对不上，例如它的文件是空的、只有一半，或者它在说出结论之前就异常退出
- **THEN** 结论为 `ERROR`，退出码为 2；判定器不单凭比对器的退出码写下 `PASS` 或 `FAIL`

#### Scenario: 重读指定输入集与运行方式的结论
- **WHEN** 某个候选已经做过 `make compare EXP=<实验> INPUT=<名字> RUNMODE=mpi`，之后运行参数相同的 `make compare-result`
- **THEN** 不提交任何作业，打印的结论行与当时相同，写明实验、输入集、运行方式和候选，退出码也相同

#### Scenario: 该对拍项没有结论
- **WHEN** 对一个没有做过对拍的（实验、输入集、运行方式、候选）运行 `make compare-result`，而同一候选的其它对拍项已有结论
- **THEN** 退出码为 2，说明这个对拍项没有结论，不返回其它对拍项的结论

#### Scenario: 为指定的实验、输入集与运行方式准备参考输出
- **WHEN** 运行 `make oracle-ref EXP=<实验> INPUT=<名字> RUNMODE=mth`
- **THEN** 只构建并运行这三项指明的参考，结果写入参考输出缓存；成功时退出码为 0，输出写明实验、输入集、运行方式和锁定版本并说明参考已就绪，其中没有 `PASS`

#### Scenario: 参考没能准备好
- **WHEN** `make oracle-ref` 的参考构建失败，或参考运行没有正常结束
- **THEN** 退出码为 2，输出说明原因；不写任何结论，也不以 `ERROR` 报告

#### Scenario: 这一次的作业没有写下准备记录
- **WHEN** 上一次 `make oracle-ref` 留下的准备记录是已就绪，这一次参数相同的作业没有写下准备记录就结束了
- **THEN** 这一次的退出码为 2，不沿用上一次的已就绪

#### Scenario: 准备参考不改动锁定版本的结论
- **WHEN** `make compare REV=<锁定版本>` 对某个实验、输入集、运行方式的结论是 `FAIL`，之后对同样的实验、输入集、运行方式运行 `make oracle-ref` 并成功
- **THEN** 参数相同的 `make compare-result REV=<锁定版本>` 仍给出当时那条 `FAIL` 结论行，退出码为 1

#### Scenario: 只准备过参考的对拍项没有结论
- **WHEN** 某个实验、输入集、运行方式从未做过对拍，只运行过成功的 `make oracle-ref`
- **THEN** 参数相同的 `make compare-result REV=<锁定版本>` 退出码为 2，说明这个对拍项没有结论

#### Scenario: 重新确认参考是否就绪
- **WHEN** 一次 `make oracle-ref` 等待作业时连接断开，作业结束后以同样的参数再运行 `make oracle-ref`，指纹没有变化
- **THEN** 断开时的提示指向重新运行 `make oracle-ref`，没有提 `make compare-result`；再运行的这一次不重新构建参考，报告参考已就绪，退出码为 0

### Requirement: 运行是否正常结束按运行方式判定

判定器 MUST 把启动命令的标准输出重定向到 `output.txt`、标准错误重定向到 `stderr.txt`，四种运行方式相同。一次运行是否正常结束 MUST 按运行方式判定，正常结束消息是 `PROGRAM MAIN: Execution ended Normally`：

- 单进程、多线程：可执行文件的退出状态为 0，且 `output.txt` 里有正常结束消息。
- MPI：`mpirun` 的退出状态为 0，且进程数为 N 时 `STDOUT.0000` 到 `STDOUT.<N-1>` 每个文件都存在并有正常结束消息。
- 耦合：`mpirun` 的退出状态为 0，且海洋、大气两个组件各自满足 MPI 的判据。耦合器没有正常结束消息，判定器 MUST NOT 要求它有；这两条同时成立即视为耦合器正常结束。

#### Scenario: 单进程正常结束
- **WHEN** 单进程或多线程运行的可执行文件退出状态为 0，`output.txt` 里有正常结束消息
- **THEN** 这次运行算正常结束

#### Scenario: 单进程的可执行文件返回非零
- **WHEN** 单进程或多线程运行的可执行文件退出状态不为 0
- **THEN** 这次运行不算正常结束，即使 `output.txt` 里有正常结束消息；发生在候选侧结论为 `FAIL`，发生在参考侧结论为 `ERROR`

#### Scenario: MPI 下某一进程异常结束
- **WHEN** MPI 运行有 4 个进程，`STDOUT.0000` 有正常结束消息，而 `STDOUT.0002` 没有或不存在
- **THEN** 这次运行不算正常结束；发生在候选侧结论为 `FAIL`，发生在参考侧结论为 `ERROR`

#### Scenario: MPI 启动命令返回非零
- **WHEN** `mpirun` 的退出状态不为 0
- **THEN** 这次运行不算正常结束，即使每个 `STDOUT.NNNN` 都有正常结束消息

#### Scenario: 耦合运行中一个组件异常结束
- **WHEN** 耦合运行里海洋的 `STDOUT.0000` 有正常结束消息，大气的没有
- **THEN** 这次运行不算正常结束

#### Scenario: 耦合器的结束判据
- **WHEN** 耦合运行里海洋和大气都正常结束，`mpirun` 的退出状态为 0
- **THEN** 这次运行算正常结束，不要求耦合器的输出里有正常结束消息

### Requirement: 运行方式沿用 testreport 的构建与启动规则

判定器 MUST 支持单进程、MPI、多线程三种运行方式，除下述大气输入的分块数外，构建选项、构建期文件和启动命令 MUST 与 `verification/testreport` 对同一实验的做法一致。对不适用的组合，结论 MUST 为 `ERROR`，MUST NOT 跳过后报告 `PASS`。

MPI 运行方式下，`code/` 下每个 `<名字>_mpi` MUST 在构建时取代 `<名字>`；该对拍项第一输入目录（主输入集为 `input`，备用输入集为它自己的目录）里每个 `<名字>.mpi` MUST 在运行目录里充当 `<名字>`，优先于两个输入集里的同名文件。只有第一输入目录里的 `.mpi` 文件参与。这两条替换 MUST NOT 在其它运行方式下发生。多线程运行方式下，充当 `eedata` 的 `eedata.mth` MUST 取自该对拍项的第一输入目录；实验的 `input/eedata.mth` 不存在，或第一输入目录里没有 `eedata.mth` 时，这个组合不适用，主输入集的 `eedata.mth` MUST NOT 用来补备用输入集。纯 Fortran 构建与构建配方 MUST 通过同一组 genmake2 选项得到编译期的替换。

#### Scenario: MPI 运行方式
- **WHEN** 指定 `RUNMODE=mpi`，且实验有 `code/SIZE.h_mpi`
- **THEN** 以 genmake2 的 `-mpi` 选项构建，`SIZE.h_mpi` 充当 `SIZE.h`（大气输入的特例见下），以该文件中 `nPx*nPy` 个进程启动，每个进程的标准输出和标准错误文件都参与比对

#### Scenario: 立方球大气输入的 MPI 分解
- **WHEN** 对 `adjustment.cs-32x32x1` 的 `nlfs` 输入指定 `RUNMODE=mpi`
- **THEN** 仅在该项的私有构建目录中按 `SIZE.h_mpi` 生成 `SIZE.h`，只将 `nSx` 从 11 调整为 12。四个进程覆盖全部 48 个活动块，不使用主输入的空块表。参考指纹区分此布局。主输入仍按四进程各 11 块运行

#### Scenario: MPI 专用的编译期文件
- **WHEN** 指定 `RUNMODE=mpi`，且实验的 `code/` 下除 `SIZE.h_mpi` 外还有 `CPP_EEOPTIONS.h_mpi`
- **THEN** 构建使用 `CPP_EEOPTIONS.h_mpi` 的内容作为 `CPP_EEOPTIONS.h`，而不是 `code/CPP_EEOPTIONS.h`

#### Scenario: MPI 专用的输入文件
- **WHEN** 指定 `RUNMODE=mpi`，且该对拍项的第一输入目录里有 `data.exch2.mpi`
- **THEN** 运行目录里的 `data.exch2` 是这个文件，而不是任何输入集里的 `data.exch2`

#### Scenario: 备用输入集自己没有 `.mpi` 文件
- **WHEN** 对一个备用输入集指定 `RUNMODE=mpi`，而 `data.exch2.mpi` 只在主输入集里有
- **THEN** 主输入集的 `data.exch2.mpi` 不充当 `data.exch2`；运行目录里的 `data.exch2` 按备用输入集的普通规则取得

#### Scenario: 非 MPI 运行方式不做替换
- **WHEN** 指定 `RUNMODE=single` 或 `RUNMODE=mth`，实验有 `CPP_EEOPTIONS.h_mpi` 或 `data.exch2.mpi`
- **THEN** 构建使用 `code/CPP_EEOPTIONS.h`，运行使用输入集里的 `data.exch2`

#### Scenario: 多线程运行方式
- **WHEN** 指定 `RUNMODE=mth`，实验的 `input/eedata.mth` 存在，且该对拍项的第一输入目录里有 `eedata.mth`
- **THEN** 以 genmake2 的 `-omp` 选项构建，这个 `eedata.mth` 充当 `eedata`，线程数取其中的 `nTx*nTy`

#### Scenario: 备用输入集自己没有 `eedata.mth`
- **WHEN** 对一个备用输入集指定 `RUNMODE=mth`，而 `eedata.mth` 只在主输入集里有
- **THEN** 结论为 `ERROR`，退出码为 2，说明缺少哪个文件，不构建也不运行

#### Scenario: 实验不适用所指定的运行方式
- **WHEN** 指定 `RUNMODE=mpi` 而实验没有 `code/SIZE.h_mpi`，或指定 `RUNMODE=mth` 而 `input/eedata.mth` 不存在或第一输入目录里没有 `eedata.mth`
- **THEN** 结论为 `ERROR`，退出码为 2，说明缺少哪个文件，不构建也不运行

#### Scenario: 进程数超过作业的核数
- **WHEN** 实验的 MPI 进程数大于作业分配的核数
- **THEN** 运行照常进行并得到结论

### Requirement: 备用输入集

判定器 MUST 能对实验的任一备用输入集做对拍。备用输入集 MUST 在自己的运行目录里运行；同名文件 MUST 取备用输入集的，备用输入集没有的文件 MUST 取自主输入集；判定器 MUST 只在运行目录里链接到的 `prepare_run` 可执行时调用它一次，MUST NOT 额外调用主脚本。

#### Scenario: 备用脚本优先
- **WHEN** 两个输入集都有 `prepare_run`
- **THEN** 判定器只执行链接到运行目录的可执行备用脚本。空脚本可以阻止主脚本执行，备用脚本主动调用主脚本时也不会重复调用

#### Scenario: 备用输入集没有准备脚本
- **WHEN** 备用输入集没有 `prepare_run`
- **THEN** 主输入集的可执行脚本在备用运行目录中执行一次。没有可执行脚本时直接继续

#### Scenario: 备用输入集覆盖主输入集的文件
- **WHEN** 指定 `INPUT=<名字>`，且两个输入集里有同名文件
- **THEN** 运行使用备用输入集里的那个文件

#### Scenario: 备用输入集缺少的文件
- **WHEN** 主输入集里的某个文件在备用输入集里不存在
- **THEN** 运行使用主输入集里的那个文件

#### Scenario: 输入集不存在
- **WHEN** 指定的输入集在实验目录下不存在
- **THEN** 结论为 `ERROR`，退出码为 2

### Requirement: 耦合实验

判定器 MUST 能对耦合实验 `cpl_aim+ocn` 做对拍：按该实验三个构建目录各自的配置构建耦合器、海洋、大气三个可执行文件，在同一次 MPI 启动中各运行一个进程，三个组件各自输出目录里的文件 MUST 全部参与比对。

#### Scenario: 耦合实验的主输入集
- **WHEN** 指定 `EXP=cpl_aim+ocn`
- **THEN** 构建三个可执行文件，一次 MPI 启动运行三个进程，三个组件的输出都参与比对，结论行的运行方式为 `coupled`

#### Scenario: 耦合实验的备用输入集
- **WHEN** 指定 `EXP=cpl_aim+ocn INPUT=icedyn`
- **THEN** 三个组件分别使用各自名为 `icedyn` 的备用输入集

#### Scenario: 对耦合实验指定其它运行方式
- **WHEN** 指定 `EXP=cpl_aim+ocn RUNMODE=single`
- **THEN** 结论为 `ERROR`，退出码为 2

### Requirement: 项目提供 MPI 工具链

MPI 对拍与参考准备 MUST 使用经校验的同一项目工具链进行编译、链接和启动。参考缓存的指纹 MUST 区分工具链来源。安装失败 MUST NOT 回退到系统 MPI。单进程和只读重读 MUST NOT 触发安装。

#### Scenario: 节点没有系统 MPI
- **WHEN** 在没有可用系统 MPI 的计算节点运行 MPI 对拍
- **THEN** 作业用项目提供的编译包装器、头文件、库和启动器完成参考与候选的运行

#### Scenario: 多个作业请求同一安装
- **WHEN** 两个作业并发准备相同工具链，或后续作业再次请求它
- **THEN** 只有完整的安装可被复用，后续作业无需重复构建

#### Scenario: 项目工具链不可用
- **WHEN** 校验、构建、安装或激活失败且无法恢复
- **THEN** 退出码为 2，不报告成功，不转用系统 MPI，不把未完成的安装供其它作业使用

### Requirement: 参考构建与缓存

参考 MUST 始终是锁定版本的纯 Fortran 构建。缓存的参考输出 MUST 只在指纹完全一致时复用；指纹 MUST 包含编译器版本、机器架构、CPU 型号、optfile 的校验和、genmake2 选项、运行方式、MPI 版本和 NetCDF Fortran 软件包版本。

每个作业 MUST 重新检出并构建候选，MUST NOT 复用以前作业的候选构建或候选输出。一个作业里有多个对拍项时，实验、运行方式与编译布局均相同的对拍项 MAY 共用一次构建（参考与候选各一次）；每个对拍项 MUST 各自重新运行。

#### Scenario: 指纹一致
- **WHEN** 某对拍项已有缓存的参考输出，且当前指纹与缓存记录的一致
- **THEN** 不重新构建参考，直接用缓存比对

#### Scenario: 指纹不同
- **WHEN** 当前指纹与缓存记录的不同
- **THEN** 重新构建并运行参考，结果存进这个指纹自己的缓存条目；别的指纹的条目不动，也不被复用

#### Scenario: 候选不使用缓存
- **WHEN** 对同一个候选提交再次对拍
- **THEN** 新的作业重新检出、构建和运行候选

#### Scenario: 同一作业内的多个输入集
- **WHEN** 一个作业依次处理同一实验、同一运行方式及编译布局的主输入集和两个备用输入集
- **THEN** 候选在这个作业里只构建一次，三个输入集各运行一次并各有自己的结论

### Requirement: 并发对拍互不干扰

同时运行的对拍 MUST NOT 共用源码检出、构建目录或运行目录。作业结束时它建立的检出 MUST 被删除，参考输出缓存和结论 MUST 保留。

#### Scenario: 两个实验同时对拍
- **WHEN** 两个不同实验的对拍作业同时运行
- **THEN** 各自的结论与单独运行时相同

#### Scenario: 作业结束后的清理
- **WHEN** 一个对拍作业结束，无论结论如何
- **THEN** 它建立的检出不再存在，参考输出缓存和结论文件仍然存在

### Requirement: 构建完整性

genmake2 关闭了实验启用的包时，判定器 MUST 把该构建判为失败，并说明是哪个包。发生在参考侧时结论 MUST 为 `ERROR`，发生在候选侧时结论 MUST 为 `FAIL`；任何一侧的包被关闭，结论 MUST NOT 为 `PASS`。

这条检查 MUST 对纯 Fortran 构建和经构建配方的混合构建同样生效。它的输入 MUST 是 genmake2 的标准输出，两种构建方式都取自构建目录下的 `genmake.out`：纯 Fortran 构建由判定器在调用 genmake2 时写出，混合构建由构建配方写出（见 `hybrid-build` 规格）。这个文件不存在时，该构建 MUST 同样判为失败。判定器 MUST NOT 把 genmake2 的标准输出存成 `genmake.log`：genmake2 启动时删掉并重写这个名字，警告只打印到标准输出，重定向进去的内容留不下来。

#### Scenario: 参考侧的包被关闭
- **WHEN** 参考构建的 genmake2 输出报告某个包被关闭
- **THEN** 结论为 `ERROR`，退出码为 2，说明被关闭的包

#### Scenario: 候选侧的包被关闭
- **WHEN** 候选构建的 genmake2 输出报告某个包被关闭
- **THEN** 结论为 `FAIL`，退出码为 1，说明被关闭的包

#### Scenario: 混合候选的包被关闭
- **WHEN** 候选经构建配方构建，配方以 0 退出，它留在构建目录里的 `genmake.out` 报告某个包被关闭
- **THEN** 结论为 `FAIL`，退出码为 1，说明被关闭的包，不进入比对

#### Scenario: 关包警告只在标准输出里
- **WHEN** genmake2 把关包警告打印到标准输出，并照常删掉、重写它自己的 `genmake.log`，其中没有这段警告
- **THEN** 判定器仍然发现这次关包，结论按所在的一侧为 `ERROR` 或 `FAIL`，并说明被关闭的包

### Requirement: NetCDF Fortran 依赖

判定器 MUST 使用 `constraints.yaml` 记录了版本与校验和的 NetCDF Fortran 软件包来构建。校验和不符时结论 MUST 为 `ERROR`。启用 `mnc` 包的实验 MUST 以编译了该包的可执行文件运行。

#### Scenario: 开启 NetCDF 输出的输入集
- **WHEN** 对拍一个 `useMNC` 为真的输入集
- **THEN** 参考和候选的可执行文件都编译了 `mnc` 包，运行写出的 NetCDF 文件参与比对

#### Scenario: 软件包校验和不符
- **WHEN** 工作目录里的软件包校验和与 `constraints.yaml` 记录的不同
- **THEN** 结论为 `ERROR`，退出码为 2，不构建

#### Scenario: 依赖尚未准备
- **WHEN** 工作目录里还没有该依赖
- **THEN** 判定器在提交作业之前准备好它，准备失败则以退出码 2 停下

### Requirement: 默认逐字节比对

比对器 MUST 递归遍历两份输出，按相对路径配对普通文件，跳过符号链接。两侧的文件集合不同 MUST 判为不同。除本规格其它要求列出的例外，每个文件 MUST 逐字节比对。遇到非普通文件 MUST 以退出码 2 停下。

名为 `.gitignore` 或 `prepare_run.log` 的文件 MUST NOT 参与比对，也 MUST NOT 计入文件集合：前者是随检出带来的受版本控制文件，后者是判定器重定向的 `prepare_run` 输出。不比对的文件 MUST 只有这两个，名单 MUST 写死在比对器里。

#### Scenario: 状态文件一个字节不同
- **WHEN** 某个状态文件在两侧只有一个字节不同
- **THEN** 判为不同，报告该文件

#### Scenario: 只在一侧存在的文件
- **WHEN** 某个文件只出现在参考输出或只出现在候选输出里
- **THEN** 判为不同，报告文件名和缺在哪一侧

#### Scenario: 子目录里的文件
- **WHEN** 输出写在运行目录的子目录里
- **THEN** 其中的文件按相同的规则比对

#### Scenario: 没有专门规则的文件
- **WHEN** 出现比对器没有专门规则的文件，例如诊断统计的文本文件
- **THEN** 该文件逐字节比对

#### Scenario: 判定器自己写的日志
- **WHEN** 两侧的 `prepare_run.log` 内容不同，或只有一侧有
- **THEN** 它不参与比对，也不计入文件集合，结论不受影响

#### Scenario: 随检出带来的 `.gitignore`
- **WHEN** 运行目录里有受版本控制的 `.gitignore`
- **THEN** 它不参与比对，也不计入文件集合

#### Scenario: 名单之外的日志文件
- **WHEN** 运行目录里出现名单之外的文件，例如某个 `.log` 文件，且两侧内容不同
- **THEN** 该文件逐字节比对，判为不同

#### Scenario: 非普通文件
- **WHEN** 输出里有管道、设备等非普通文件
- **THEN** 比对器以退出码 2 停下

### Requirement: 标准输出与标准错误全文比对

`output.txt`、`STDOUT.*`、`STDERR.*`、`stderr.txt` MUST 逐行比对。比对器 MUST 只放过计时统计和构建身份两个忽略类；忽略类的匹配模式 MUST 写死在比对器里；一侧属于忽略类的行，另一侧同一位置 MUST 也是同一忽略类的行。

#### Scenario: 只有计时统计不同
- **WHEN** 两份标准输出只在用户时间、系统时间、墙钟时间的数值上不同
- **THEN** 判为一致

#### Scenario: 只有构建身份不同
- **WHEN** 两份标准输出只在构建用户、构建主机、构建日期行上不同
- **THEN** 判为一致

#### Scenario: 一条消息的文字不同
- **WHEN** 某一行不属于任何忽略类，且两侧文字不同
- **THEN** 判为不同，报告文件名、行号、期望值和实际值

#### Scenario: 监视统计量的一个数字不同
- **WHEN** 某一 `%MON` 行的数值在两侧不同
- **THEN** 判为不同

#### Scenario: 行数不同
- **WHEN** 候选的标准输出比参考多一行或少一行
- **THEN** 判为不同

#### Scenario: 忽略类的行只出现在一侧
- **WHEN** 参考某位置是计时统计行，候选同一位置不是
- **THEN** 判为不同

#### Scenario: 标准错误里的警告不同
- **WHEN** 候选的 `STDERR` 文件比参考多一条警告
- **THEN** 判为不同

### Requirement: 区域统计的 NetCDF 输出

参考和候选在写出 NetCDF 区域统计时，MUST 按本次写出的统计列表区分已选与未选区域。已选区域的原始字节 MUST 保留。未选区域 MUST 写入模型统计使用的未定义值，MUST NOT 读取该区域未初始化的统计值。所有区域、层和时次 MUST 继续参与完整内容比对。

#### Scenario: 不同统计列表的区域选择不同
- **WHEN** 本次写出的列表选择区域 0 和 2，另一列表只选择区域 1
- **THEN** 本次写出的区域 0 和 2 保持原始字节，区域 1 的整层和各层统计使用未定义值。写出另一列表时仅保留区域 1 的原始字节

#### Scenario: 未选区域的值也参与比对
- **WHEN** 候选的未选区域有一个输出值与参考不同
- **THEN** 判为不同，报告文件名和变量名

### Requirement: NetCDF 文件按内容比对

`*.nc` 文件 MUST 按内容比对：维度、变量的名字、类型、形状、属性和数据，以及全局属性都 MUST 相同。比对器 MUST 只放过 `build_user`、`build_host`、`build_date` 三个全局属性的值；这三个属性本身 MUST 在两侧都存在。

#### Scenario: 只有构建身份属性的值不同
- **WHEN** 两个 NetCDF 文件只在这三个全局属性的值上不同
- **THEN** 判为一致

#### Scenario: 变量数据不同
- **WHEN** 某个变量的一个数值在两侧不同
- **THEN** 判为不同，报告文件名和变量名

#### Scenario: 其它全局属性不同
- **WHEN** 这三个之外的某个全局属性在两侧不同
- **THEN** 判为不同，报告文件名和属性名

#### Scenario: 维度或变量集合不同
- **WHEN** 一侧多出或缺少某个维度或变量
- **THEN** 判为不同

#### Scenario: 文件读不出来
- **WHEN** 某个 `.nc` 文件不是可读的 NetCDF 文件
- **THEN** 在参考侧时比对器以退出码 2 停下，在候选侧时判为不同

### Requirement: 没有可比内容即错

参考输出里没有监视统计量时，比对器 MUST 以退出码 2 停下。监视统计量看哪个文件 MUST 按判定器传入的运行方式确定：单进程和多线程是 `output.txt`；MPI 是 0 号进程的 `STDOUT.0000`；耦合是海洋和大气各自组件目录里的 `STDOUT.0000`，两者都 MUST 有 `%MON` 行，耦合器不作要求。

参考输出里（含子目录）没有任何状态文件时，比对器 MUST 以退出码 2 停下。状态文件指 `.data`、`.meta` 和 `.nc` 文件；其它逐字节比对的文件 MUST NOT 计入。

#### Scenario: 标准输出里没有监视统计量
- **WHEN** 单进程运行的参考 `output.txt` 里没有任何 `%MON` 行
- **THEN** 比对器以退出码 2 停下，说明没有可比的监视统计量

#### Scenario: MPI 下监视统计量看 0 号进程
- **WHEN** MPI 运行的参考输出里 `STDOUT.0000` 有 `%MON` 行，其它进程的 `STDOUT.NNNN` 没有
- **THEN** 这一项检查通过；其它进程的文件照常全文比对

#### Scenario: MPI 下 0 号进程没有监视统计量
- **WHEN** MPI 运行的参考输出里 `STDOUT.0000` 没有任何 `%MON` 行
- **THEN** 比对器以退出码 2 停下，即使 `output.txt` 存在

#### Scenario: 耦合运行中一个组件没有监视统计量
- **WHEN** 耦合运行的参考输出里海洋的 `STDOUT.0000` 有 `%MON` 行，大气的没有
- **THEN** 比对器以退出码 2 停下，说明是哪个组件

#### Scenario: 监视统计量只写入 NetCDF 的配置
- **WHEN** 某个输入集把监视统计量只写进 NetCDF 文件，标准输出里没有 `%MON` 行
- **THEN** 比对器同样以退出码 2 停下，不因为存在 NetCDF 文件而放行

#### Scenario: 没有任何状态文件
- **WHEN** 参考输出里没有任何 `.data`、`.meta` 或 `.nc` 文件
- **THEN** 比对器以退出码 2 停下

#### Scenario: 只有 `.gitignore` 和日志
- **WHEN** 参考输出里除了标准输出和标准错误文件，只有 `.gitignore`、`prepare_run.log` 和一个诊断文本文件
- **THEN** 比对器以退出码 2 停下，这些文件不算状态文件

### Requirement: 判定器的输出不含私有名称

判定器打印到本机的内容 MUST NOT 含集群的主机名、用户名、节点名、工作目录路径或站点的作业提交横幅；它们 MUST 被替换为占位符或整行去掉。被替换的 MUST 是判定器连接集群时取得的真实名称（登录用户名、登录节点主机名、展开后的工作目录、运行过作业的计算节点名），MUST NOT 只是 `.hpc.env` 里写的字面值。判定器 MUST 把这些真实名称连同 `.hpc.env` 里写的主机名写进不入库的本机文件 `.hpc.names`，供私有名称守卫使用。

#### Scenario: 对拍的输出
- **WHEN** `make compare` 打印集群作业的日志
- **THEN** 其中的主机名、用户名、节点名和工作目录路径都已替换为占位符

#### Scenario: `.hpc.env` 里是别名和未展开的路径
- **WHEN** `.hpc.env` 的主机是 SSH 别名，工作目录写作带 `$USER` 的路径，而集群日志里出现真实的主机名、用户名和展开后的路径
- **THEN** 这些真实名称都被替换为占位符，并被记入 `.hpc.names`

#### Scenario: 站点的提交横幅
- **WHEN** 作业提交命令打印含账户名和配额的横幅
- **THEN** 这些行不出现在判定器的输出里
