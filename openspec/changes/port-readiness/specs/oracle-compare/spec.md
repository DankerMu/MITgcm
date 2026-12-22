# Spec Delta

## Purpose

规定判定器对单个对拍项的行为：怎样构建和运行参考构建与候选，比对哪些输出、用什么规则，以及在什么情况下结论是 `PASS`、`FAIL` 或 `ERROR`。

## ADDED Requirements

### Requirement: 对拍项的身份与结论

判定器 MUST 以一个对拍项（实验、输入集、运行方式、候选）为单位给出结论。结论行 MUST 写明这四个要素、锁定版本、构建方式和参与比对的文件数。退出码 MUST 为 0（`PASS`）、1（`FAIL`）或 2（`ERROR`）。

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

### Requirement: 运行方式沿用 testreport 的构建与启动规则

判定器 MUST 支持单进程、MPI、多线程三种运行方式，构建选项、构建期文件和启动命令 MUST 与 `verification/testreport` 对同一实验的做法一致。对不适用的组合，结论 MUST 为 `ERROR`，MUST NOT 跳过后报告 `PASS`。

#### Scenario: MPI 运行方式
- **WHEN** 指定 `RUNMODE=mpi`，且实验有 `code/SIZE.h_mpi`
- **THEN** 以 genmake2 的 `-mpi` 选项构建，`SIZE.h_mpi` 充当 `SIZE.h`，以该文件中 `nPx*nPy` 个进程启动，每个进程的标准输出和标准错误文件都参与比对

#### Scenario: 多线程运行方式
- **WHEN** 指定 `RUNMODE=mth`，且输入集或主输入集有 `eedata.mth`
- **THEN** 以 genmake2 的 `-omp` 选项构建，`eedata.mth` 充当 `eedata`，线程数取其中的 `nTx*nTy`

#### Scenario: 实验不适用所指定的运行方式
- **WHEN** 指定 `RUNMODE=mpi` 而实验没有 `code/SIZE.h_mpi`，或指定 `RUNMODE=mth` 而找不到 `eedata.mth`
- **THEN** 结论为 `ERROR`，退出码为 2，说明缺少哪个文件，不构建也不运行

#### Scenario: 进程数超过作业的核数
- **WHEN** 实验的 MPI 进程数大于作业分配的核数
- **THEN** 运行照常进行并得到结论

### Requirement: 备用输入集

判定器 MUST 能对实验的任一备用输入集做对拍。备用输入集 MUST 在自己的运行目录里运行；同名文件 MUST 取备用输入集的，备用输入集没有的文件 MUST 取自主输入集；两个输入集的 `prepare_run` MUST 都被执行。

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

### Requirement: 参考构建与缓存

参考 MUST 始终是锁定版本的纯 Fortran 构建。缓存的参考输出 MUST 只在指纹完全一致时复用；指纹 MUST 包含编译器版本、机器架构、CPU 型号、optfile 的校验和、genmake2 选项、运行方式、MPI 版本和 NetCDF Fortran 软件包版本。候选 MUST 每次都重新检出、构建和运行。

#### Scenario: 指纹一致
- **WHEN** 某对拍项已有缓存的参考输出，且当前指纹与缓存记录的一致
- **THEN** 不重新构建参考，直接用缓存比对

#### Scenario: 指纹不同
- **WHEN** 当前指纹与缓存记录的不同
- **THEN** 重新构建并运行参考，用新的输出替换缓存

#### Scenario: 候选不使用缓存
- **WHEN** 对同一个候选提交再次对拍
- **THEN** 候选被重新检出、构建和运行

### Requirement: 并发对拍互不干扰

同时运行的对拍 MUST NOT 共用源码检出、构建目录或运行目录。作业结束时它建立的检出 MUST 被删除，参考输出缓存和结论 MUST 保留。

#### Scenario: 两个实验同时对拍
- **WHEN** 两个不同实验的对拍作业同时运行
- **THEN** 各自的结论与单独运行时相同

#### Scenario: 作业结束后的清理
- **WHEN** 一个对拍作业结束，无论结论如何
- **THEN** 它建立的检出不再存在，参考输出缓存和结论文件仍然存在

### Requirement: 构建完整性

genmake2 关闭了实验启用的包时，判定器 MUST 把该构建判为失败，并说明是哪个包。

#### Scenario: 参考侧的包被关闭
- **WHEN** 参考构建的 genmake2 输出报告某个包被关闭
- **THEN** 结论为 `ERROR`，退出码为 2，说明被关闭的包

#### Scenario: 候选侧的包被关闭
- **WHEN** 候选构建的 genmake2 输出报告某个包被关闭
- **THEN** 结论为 `FAIL`，退出码为 1，说明被关闭的包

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
- **WHEN** 运行目录里有判定器自己写的日志文件
- **THEN** 这些文件不参与比对，也不计入文件集合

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

参考的标准输出里没有 `%MON` 行时，比对器 MUST 以退出码 2 停下。参考输出里没有任何逐字节比对的文件时，比对器 MUST 以退出码 2 停下。

#### Scenario: 标准输出里没有监视统计量
- **WHEN** 参考的标准输出里没有任何 `%MON` 行
- **THEN** 比对器以退出码 2 停下，说明没有可比的监视统计量

#### Scenario: 监视统计量只写入 NetCDF 的配置
- **WHEN** 某个输入集把监视统计量只写进 NetCDF 文件，标准输出里没有 `%MON` 行
- **THEN** 比对器同样以退出码 2 停下，不因为存在 NetCDF 文件而放行

#### Scenario: 没有任何状态文件
- **WHEN** 参考输出里没有任何逐字节比对的文件
- **THEN** 比对器以退出码 2 停下

### Requirement: 判定器的输出不含私有名称

判定器打印到本机的内容 MUST NOT 含集群的主机名、用户名、节点名、工作目录路径或站点的作业提交横幅；它们 MUST 被替换为占位符或整行去掉。

#### Scenario: 对拍的输出
- **WHEN** `make compare` 打印集群作业的日志
- **THEN** 其中的主机名、用户名、节点名和工作目录路径都已替换为占位符

#### Scenario: 站点的提交横幅
- **WHEN** 作业提交命令打印含账户名和配额的横幅
- **THEN** 这些行不出现在判定器的输出里
