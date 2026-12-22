# Tasks

适用于每一组的约定，不逐条重复：

- 每个 PR 由所有者合并，不得自动合并（`AGENTS.md` 的 What agents may not do）。每个 issue 的正文带一行 `**Merge gate:** 所有者合并；PR 就绪后停下并报告，这是硬性阻塞`。触及 `scripts/oracle/`、`constraints.yaml` 的 `refactor_contract.oracle` 段的每一行都需要所有者评审。
- 集群上只通过 `make` 目标运行。本机不构建也不运行模型。
- 改动 `AGENTS.md` 后它仍不超过 320 行：新增的行靠压缩或把冷内容迁到 `CONTEXT.md` 并留链接来换，不删除规则。
- “夹具用例”指 `scripts/test-guardrails.sh` 里的双向断言：违规的夹具被拒绝，干净的夹具被接受。
- “集群证据”指一次真实的 `make compare` 或 `make sweep`，把命令、退出码和结论行写进 PR 的运行证据。
- 对拍不通过时修产品或修规则的实现，不放宽比对。出现两个忽略类之外的差异，停下并报给所有者。

## 1. 判定器：对拍项身份与存储布局

- [ ] 1.1 在 `scripts/test-guardrails.sh` 里加入能在本机驱动 `scripts/oracle/job.sh` 的夹具：夹具仓库加桩工具（假的 genmake2、make、可执行文件和系统查询命令），先覆盖现有行为（构建参考、复用缓存、给出结论）。验证：`make test-guardrails` 的新用例通过；把 `job.sh` 里“指纹一致才复用缓存”的判断改坏后，对应用例失败
- [ ] 1.2 `job.sh`：每个作业自建参考与候选的检出，退出时删除；参考输出（运行目录里的普通文件）复制到按锁定版本、指纹、对拍项组织的缓存；结论文件的路径包含输入集和运行方式。验证：夹具用例“两个作业同时运行，结论与单独运行相同”“作业结束后检出不存在、缓存与结论仍在”“指纹不同时重建参考”通过
- [ ] 1.3 `Makefile`、`hpc.sh`、`job.sh` 贯通 `INPUT=` 与 `RUNMODE=`；本组只实现主输入集与 `single`，其它取值结论为 `ERROR`；结论行写明实验、输入集、运行方式、候选、锁定版本和文件数。验证：夹具用例“未知运行方式得 `ERROR`、退出码 2”通过
- [ ] 1.4 集群证据：`make compare`（不带参数）结论为 `PASS`，结论行含输入集与运行方式；紧接着再运行一次，日志显示参考取自缓存
- [ ] 1.5 同步 `AGENTS.md` 的 Daily commands 与 Verification Matrix 中 `make compare` 的写法，以及 `constraints.yaml` 的 `verification` 镜像。验证：`make check` 通过，`wc -l AGENTS.md` 不超过 320

Suggested fixture level: expanded - 改动判定器的命令行、共享的缓存状态和并发行为
Minimal mergeable slice: 任务 1.1 的夹具与桩工具先合并。它只动守卫自测，不改判定器行为，能独立保绿，并且是后面所有判定器任务的测试基础

## 2. 比对器：递归遍历与默认逐字节

- [ ] 2.1 `scripts/oracle/compare-runs.py`：递归遍历两份输出，按相对路径配对普通文件，跳过符号链接；文件集合不同判为不同；默认逐字节；判定器自己写的日志不比对，名单写在比对器里；非普通文件以退出码 2 停下。本组的标准输出仍按 `%MON` 行规则。验证：夹具用例“子目录里的文件不同被拒”“没有专门规则的文件不同被拒”“只在一侧的文件被拒”“判定器日志不同仍通过”“管道文件得退出码 2”“参考的标准输出没有 `%MON` 行得退出码 2”“参考没有任何逐字节比对的文件得退出码 2”通过
- [ ] 2.2 集群证据：`make compare`（冒烟实验）结论为 `PASS`，结论行的文件数覆盖运行目录里的全部普通文件
- [ ] 2.3 `AGENTS.md` 的 Source of Truth 表与已知盲区、`constraints.yaml` 的 `compare_depth` 改为新规则。验证：`make check` 通过，`wc -l AGENTS.md` 不超过 320

Suggested fixture level: expanded - 改变比对器接受和拒绝的输出集合，是对拍的判定语义
Minimal mergeable slice: atomic - 遍历方式和默认规则是同一处判断；只改一半会让子目录里的文件既不报错也不被比对

## 3. 比对器：标准输出与标准错误全文比对

- [ ] 3.1 `compare-runs.py`：`output.txt`、`STDOUT.*`、`STDERR.*`、`stderr.txt` 逐行比对；计时统计与构建身份两个忽略类的模式写死；一侧是忽略类的行，另一侧同一位置必须是同一类。验证：夹具用例“只有计时不同通过”“只有构建身份不同通过”“一条消息文字不同被拒”“一个 `%MON` 数字不同被拒”“行数不同被拒”“忽略类的行只在一侧被拒”“标准错误多一条警告被拒”通过
- [ ] 3.2 集群证据：`make compare REV=<锁定版本>`（锁定版本重新构建后与参考输出比对）与 `make compare`（当前提交）结论都是 `PASS`。出现两个忽略类之外的差异时停下，把差异类别报给所有者，不扩充模式
- [ ] 3.3 `AGENTS.md` 已知盲区里“只比对 `%MON` 行”一条改为事实。验证：`make check` 通过，`wc -l AGENTS.md` 不超过 320

Suggested fixture level: expanded - 改变比对器对标准输出和标准错误的判定语义
Minimal mergeable slice: atomic - 两个忽略类缺任何一个，冒烟对拍都会因为计时或构建日期而不通过

## 4. 比对器：NetCDF 内容比对

- [ ] 4.1 `constraints.yaml` 固定 Python netCDF4 模块的版本；守卫自测通过这个固定版本生成合成的 NetCDF 夹具并运行比对器。验证：`make test-guardrails` 在没有系统级 netCDF4 的机器上也能运行这些用例
- [ ] 4.2 `compare-runs.py`：`.nc` 文件按内容比对（维度，变量的名字、类型、形状、属性、数据，全局属性），只放过 `build_user`、`build_host`、`build_date` 的值；模块只在遇到 `.nc` 文件时加载。验证：夹具用例“只有三个属性的值不同通过”“变量数据不同被拒”“其它全局属性不同被拒”“维度或变量集合不同被拒”“参考侧读不出来得退出码 2、候选侧读不出来被拒”通过
- [ ] 4.3 `AGENTS.md` 的 Stack 表与 `constraints.yaml` 的工具清单记录 netCDF4。验证：`make check` 通过，`wc -l AGENTS.md` 不超过 320

Suggested fixture level: expanded - 新增一种文件格式的读取和判定规则
Minimal mergeable slice: atomic - 内容比对的规则要靠固定版本的模块生成夹具才能自测，二者分开合并，要么规则没有测试，要么固定的版本没有使用者

## 5. 判定器：构建完整性

- [ ] 5.1 `job.sh`：genmake2 之后检查其输出里的关包警告并取出包名；参考侧结论 `ERROR`，候选侧结论 `FAIL`。验证：夹具用例（桩 genmake2 打印关包警告）“参考侧得 `ERROR` 并指出包名”“候选侧得 `FAIL`”“没有警告时照常进行”通过
- [ ] 5.2 集群证据：对一个开启 NetCDF 输出的主输入集运行 `make compare EXP=<实验>`，结论为 `ERROR` 并指出 `mnc`。这是第 6 组之前的预期结果

Suggested fixture level: compact - 单独一条检查，不改变既有的成功路径
Minimal mergeable slice: atomic - 只有一条检查和它的夹具用例

## 6. 判定器：NetCDF Fortran 依赖

- [ ] 6.1 `constraints.yaml` 记录 `libnetcdff-dev` 与 `libnetcdff7` 的版本和校验和；`hpc.sh` 在提交作业前准备依赖（登录节点下载、校验、解包到工作目录、整理出只含头文件和静态库的前缀目录）；`job.sh` 通过 `NETCDF_ROOT` 使用它。验证：夹具用例“校验和不符得 `ERROR` 且不构建”“依赖缺失时先准备”通过
- [ ] 6.2 集群证据（本组的可行性关口）：对任务 5.2 的同一个实验运行 `make compare`，结论为 `PASS`，日志显示 `mnc` 被编译。如果在计算节点上链接失败：停止本组，把链接错误报给所有者，不尝试别的安装方式
- [ ] 6.3 指纹加入 NetCDF Fortran 软件包的版本。验证：夹具用例“软件包版本变化后重建参考”通过
- [ ] 6.4 集群证据：对同一个实验运行 `make compare REV=<锁定版本>`（锁定版本重新构建后与参考输出比对），结论为 `PASS`，结论行的文件数包含子目录里的 `.nc` 文件。这证明两次构建的 NetCDF 文件除三个构建身份属性外没有别的差异
- [ ] 6.5 `AGENTS.md` 的依赖政策与 `constraints.yaml` 的 `dependencies` 记录这项依赖及所有者的批准日期。验证：`make check` 通过，`wc -l AGENTS.md` 不超过 320

Suggested fixture level: expanded - 引入外部依赖的下载、校验和路径处理
Minimal mergeable slice: atomic - 依赖准备、`NETCDF_ROOT` 和指纹三者缺一，要么构建不出带 `mnc` 的可执行文件，要么缓存会跨版本误用

## 7. 判定器：备用输入集

- [ ] 7.1 `job.sh`：备用输入集在自己的运行目录运行；先链接备用输入集的文件，再用主输入集补齐；执行两者的 `prepare_run`；输入集不存在时结论 `ERROR`。验证：夹具用例“同名文件取备用输入集的”“缺的文件取主输入集的”“输入集不存在得 `ERROR`”通过
- [ ] 7.2 集群证据：`make compare EXP=<有备用输入集的实验> INPUT=<名字>` 结论为 `PASS`；另对一个开启 NetCDF 输出、`data.mnc` 取自主输入集的备用输入集结论为 `PASS`
- [ ] 7.3 `AGENTS.md` 已知盲区里“只跑主输入集”的表述改为事实。验证：`make check` 通过，`wc -l AGENTS.md` 不超过 320

Suggested fixture level: expanded - 改变运行目录的组织和输入文件的链接方式
Minimal mergeable slice: atomic - 运行目录与链接顺序分开合并，会得到一个用错输入文件的运行

## 8. 判定器：MPI 运行方式

- [ ] 8.1 `job.sh`：`RUNMODE=mpi` 时以 `-mpi` 构建，`SIZE.h_mpi` 充当 `SIZE.h`，以 `nPx*nPy` 个进程启动并允许超额占用核；实验没有 `SIZE.h_mpi` 时结论 `ERROR`；指纹加入运行方式和 MPI 版本。验证：夹具用例（桩 mpirun）“进程数取自 `SIZE.h_mpi`”“没有 `SIZE.h_mpi` 得 `ERROR`”“运行方式不同不共用缓存”通过
- [ ] 8.2 集群证据：一个实验的 `make compare RUNMODE=mpi` 与 `make compare RUNMODE=mpi REV=<锁定版本>` 结论都是 `PASS`；进程数为 12 的实验一次结论为 `PASS`。MPI 下出现两个忽略类之外的差异时停下报给所有者
- [ ] 8.3 `AGENTS.md` 已知盲区里“单进程，没有 MPI”的表述改为事实。验证：`make check` 通过，`wc -l AGENTS.md` 不超过 320

Suggested fixture level: expanded - 新增一条构建与启动路径，涉及多进程和每个进程各自的输出文件
Minimal mergeable slice: atomic - 构建选项、`SIZE.h` 和启动命令同时到位，才有一次可比的 MPI 运行

## 9. 判定器：多线程运行方式

- [ ] 9.1 `job.sh`：`RUNMODE=mth` 时以 `-omp` 构建，`eedata.mth` 充当 `eedata`，线程数取其 `nTx*nTy`；找不到 `eedata.mth` 时结论 `ERROR`。验证：夹具用例“线程数取自 `eedata.mth`”“备用输入集没有 `eedata.mth` 时取主输入集的”“都没有得 `ERROR`”通过
- [ ] 9.2 集群证据：一个实验的 `make compare RUNMODE=mth` 与 `make compare RUNMODE=mth REV=<锁定版本>` 结论都是 `PASS`。多线程下出现两个忽略类之外的差异时停下报给所有者
- [ ] 9.3 `AGENTS.md` 已知盲区里“没有多线程”的表述改为事实。验证：`make check` 通过，`wc -l AGENTS.md` 不超过 320

Suggested fixture level: expanded - 新增一条构建与启动路径，涉及多线程运行
Minimal mergeable slice: atomic - 构建选项、`eedata` 和线程数同时到位，才有一次可比的多线程运行

## 10. 判定器：耦合实验

- [ ] 10.1 `job.sh`：`EXP=cpl_aim+ocn` 时按三个构建目录各自的 `genmake_local` 构建耦合器、海洋、大气；运行目录的布局沿用 `tools/run_cpl_test`；一条 `mpirun` 各启动一个进程；备用输入集 `icedyn`；指定其它运行方式时结论 `ERROR`。验证：夹具用例“三个可执行文件在同一次启动里”“三个组件的输出都参与比对”“`RUNMODE=single` 得 `ERROR`”通过
- [ ] 10.2 集群证据：`make compare EXP=cpl_aim+ocn`、`make compare EXP=cpl_aim+ocn INPUT=icedyn` 与 `make compare EXP=cpl_aim+ocn REV=<锁定版本>` 结论都是 `PASS`
- [ ] 10.3 `CONTEXT.md` 的范围不变量注明耦合器可执行文件保持纯 Fortran。验证：`make check` 通过

Suggested fixture level: expanded - 新增多可执行文件的构建与启动路径
Minimal mergeable slice: atomic - 三个可执行文件在同一次启动里才构成一次耦合运行

## 11. 判定器：输出脱敏与私有名称守卫

- [ ] 11.1 `hpc.sh`：打印到本机的全部远端输出先脱敏，主机名、用户名、节点名、工作目录前缀换成占位符，站点的提交横幅整行去掉。验证：夹具用例（桩远端输出含夹具的主机名和用户名）“输出里没有这些名称”通过；去掉脱敏后该用例失败
- [ ] 11.2 新守卫 `scripts/guards/check-private-names.sh`，接入提交钩子和 `make check`：`.hpc.env` 存在时阻止含其中主机名、工作目录或用户名的暂存文件；报错给出文件和行号但不回显值；没有 `.hpc.env` 时报告 0 个名称并通过。验证：夹具用例“含主机名的文件被拒且报错不含该名称”“干净的文件通过”“没有 `.hpc.env` 时通过”通过
- [ ] 11.3 新建 `migration/evidence/` 及其说明：证据文件的命名，以及必须包含命令、退出码、候选提交、对拍项、结论行。验证：`make check` 通过
- [ ] 11.4 `AGENTS.md` 的 Enforcement Index 增加私有名称守卫一行，已知盲区注明它只在本机生效；`constraints.yaml` 记录该守卫。验证：`make check` 通过，`wc -l AGENTS.md` 不超过 320

Suggested fixture level: expanded - 处理私有名称，是信息泄露面
Minimal mergeable slice: 任务 11.1 的脱敏先合并。它只改 `hpc.sh` 的输出路径，能独立保绿；守卫与证据目录随后

## 12. 全量对拍

- [ ] 12.1 `scripts/oracle/` 下的枚举脚本与 `make sweep-list`：按规则列出范围内的实验和对拍项，不提交作业。验证：夹具用例“备用构建目录不产生对拍项”“伴随输入不产生对拍项”“新增一个有 `code/` 和 `input/` 的实验后它自动出现”通过；在本仓库上运行给出 56 个实验、123 个单进程对拍项、2 个耦合对拍项
- [ ] 12.2 `constraints.yaml` 记录并发数 8 和核时上限 300；`hpc.sh` 以作业数组提交，每个任务一个实验，时限由上限、任务数和每任务核数算出；算出的时限不足一分钟时拒绝提交。验证：夹具用例（桩 sbatch）“300 核时、56 个任务、8 核得 40 分钟”“并发数为 8”“上限过小时以退出码 2 拒绝提交”通过
- [ ] 12.3 每个任务依次处理该实验的全部适用对拍项；汇总列出每个对拍项的结论和计数；有 `ERROR` 退出码 2，否则有 `FAIL` 退出码 1，否则 0；缺结论按 `ERROR` 计；超时的任务写明原因是时限；`make sweep-result` 不提交作业给出同一份汇总；`EXPS=` 把范围限定到给定实验，汇总写明这是部分范围。验证：夹具用例“全部通过得 0”“一个 `FAIL` 得 1”“缺一个结论得 2”“重读一致”“限定范围的汇总写明是部分范围”通过
- [ ] 12.4 集群证据：`make sweep EXPS="offline_exf_seaice <另一个实验>"` 给出汇总，其中的对拍项数与 `make sweep-list` 对这两个实验的枚举一致。`offline_exf_seaice` 的输入集最多（9 个），把它这个任务的实际用时与 40 分钟时限对照后写进 PR，再决定能否进行全量对拍
- [ ] 12.5 `AGENTS.md` 的 Daily commands、Verification Matrix 与 Concurrency 一条（并发从“一次一个作业”改为记录的并发数），`constraints.yaml` 的 `verification` 镜像。验证：`make check` 通过，`wc -l AGENTS.md` 不超过 320

Suggested fixture level: expanded - 新的命令入口，涉及并发作业和核时预算
Minimal mergeable slice: 任务 12.1 的枚举脚本与 `make sweep-list` 先合并。它只读目录、不提交任何作业，能独立保绿

## 13. 参考构建重跑：稳定性证据与不可判定清单

- [ ] 13.1 运行 `make sweep REV=<锁定版本>`，把脱敏后的汇总存入 `migration/evidence/`。验证：证据文件含命令、退出码、对拍项总数和各结论的计数
- [ ] 13.2 把没有通过的对拍项整理成不可判定清单（对拍项、不同的文件、差异类别），存入 `migration/`，交所有者逐项决定；本任务不修改比对器。验证：清单为空，或每一项都记有所有者的书面决定
- [ ] 13.3 从作业记账里取出各实验任务的实际用时，列出最长的五个；有任务被时限终止时，把数据报给所有者决定是否提高上限。验证：证据文件里有这份用时列表
- [ ] 13.4 `migration/cost-log.tsv` 追加本次全量对拍的核时。验证：`make check` 通过

Suggested fixture level: none - 只运行既有命令并把证据入库，不改代码
Minimal mergeable slice: atomic - 一次全量运行和它产生的清单是同一份证据

## 14. C++ 质量门槛：单元测试入口与测试配对

- [ ] 14.1 `cxx/test/check.hpp`（断言、用例注册、失败计数，只用标准库）与 `make test`：用所在机器的 C++17 编译器构建并运行 `cxx/test` 下的测试；`cxx/src` 没有源文件时报告 0 个文件。验证：夹具用例“一个断言失败得非零并指出测试名与位置”“有源文件但没有测试运行得非零”“全部通过得 0”通过
- [ ] 14.2 新守卫 `scripts/guards/check-test-pairing.sh`，接入提交钩子和 `make check`。验证：夹具用例“源文件没有测试被拒”“测试没有源文件被拒”“成对时通过”通过
- [ ] 14.3 `.github/workflows/ci.yml` 运行 `make test` 并接入 `All checks passed`；`constraints.yaml` 删除 `tdd_enforcement` 延期项；`AGENTS.md` 的 Stack 表、Daily commands 与 Enforcement Index 同步，并注明单元测试不算构建模型。验证：`make check` 通过，该 PR 的 CI 全绿，`wc -l AGENTS.md` 不超过 320

Suggested fixture level: compact - 新增独立的测试入口和守卫，不改变既有命令的行为
Minimal mergeable slice: 任务 14.1 的测试入口先合并。它不依赖守卫和 CI 接入，能独立保绿

## 15. C++ 质量门槛：覆盖率

- [ ] 15.1 `constraints.yaml` 固定 gcovr 的版本和 80% 的门槛；`make coverage` 带覆盖率编译单元测试，用 gcovr 按 `cxx/src` 的每个文件判定；没有被编译到的源文件按 0% 计。验证：夹具用例“某文件 79% 被拒并指出文件和数值”“全部达标通过”“没被任何测试编译的源文件被拒”通过
- [ ] 15.2 CI 运行 `make coverage`（Linux、开启 OpenMP）并接入 `All checks passed`；`constraints.yaml` 删除 `coverage_gate` 延期项；`AGENTS.md` 的 Enforcement Index 同步。验证：`make check` 通过，该 PR 的 CI 全绿，`wc -l AGENTS.md` 不超过 320

Suggested fixture level: compact - 新增独立的检查，不改变既有命令的行为
Minimal mergeable slice: atomic - 检查脚本、夹具用例和 CI 接入合起来是一个小 PR；分开合并会留下一个不阻塞的门槛

## 16. C++ 质量门槛：clang-tidy 与命名

- [ ] 16.1 命名守卫扩展：fork 自有的 C++ 源文件必须在 `cxx/src` 或 `cxx/test`，文件名 snake_case，扩展名 `.cpp` 或 `.hpp`；`constraints.yaml` 记录布局和扩展名。验证：夹具用例“`cxx/src/PrintMessage.cpp` 被拒”“`cxx/src/print.cc` 被拒”“`scripts/helper.cpp` 被拒”“`cxx/src/print.cpp` 通过”通过
- [ ] 16.2 `.clang-tidy`（每条非默认配置带说明其防范对象的注释）、固定版本的 clang-tidy 与 `make tidy`；启用标识符命名检查，`extern "C"` 的小写加结尾下划线形式不告警。验证：夹具用例“类型名不是 PascalCase 被拒”“函数名不是 snake_case 被拒”“导出给 Fortran 的符号通过”“干净的源文件通过”通过
- [ ] 16.3 CI 运行 `make tidy` 并接入 `All checks passed`；`AGENTS.md` 的 Code conventions 中“命名未定”一条改为定稿的约定，已知盲区注明 `cxx/fortran` 下的 `.F` 文件只有行数守卫能看到，Enforcement Index 同步。验证：`make check` 通过，该 PR 的 CI 全绿，`wc -l AGENTS.md` 不超过 320

Suggested fixture level: compact - 扩展既有守卫并新增一个独立检查
Minimal mergeable slice: 任务 16.1 的文件命名与布局守卫先合并。它只扩展既有的命名守卫，能独立保绿；clang-tidy 随后

## 17. C++ 质量门槛：CodeQL

- [ ] 17.1 CI 里新增 CodeQL 作业：只分析 `cxx/`，构建步骤用单元测试的编译，有任何结果即失败，接入 `All checks passed`。验证：在一个永不合并的分支上放入 CodeQL 能识别的缺陷，该分支的 CI 作业失败，运行链接写进 PR；干净的分支上作业通过
- [ ] 17.2 确认 fork 上运行 CodeQL 是否需要改仓库设置，需要时请所有者操作并在 PR 里记录；`constraints.yaml` 删除 `sast` 延期项；`AGENTS.md` 的 Enforcement Index 同步。验证：`make check` 通过，`wc -l AGENTS.md` 不超过 320

Suggested fixture level: compact - CI 配置，不改产品代码
Minimal mergeable slice: atomic - 作业和它的失败判据分开合并，就没有阻塞效果

## 18. 判定器：混合构建的认定

- [ ] 18.1 `constraints.yaml` 记录 C++ 驱动的入口符号名；`job.sh`：候选的 `cxx/src` 下有 C++ 源文件时调用候选自己的构建配方，否则按纯 Fortran 构建；混合构建后检查可执行文件里的入口符号，缺少则结论 `FAIL` 且不进入比对；结论行写明构建方式；参考始终按纯 Fortran 构建；耦合实验里只有大气和海洋适用。验证：夹具用例（桩构建配方）“有 C++ 源文件时走配方且构建方式为 `hybrid`”“没有时为 `pure`”“产物缺少入口符号得 `FAIL`”“参考侧不调用配方”“耦合器不检查符号”通过
- [ ] 18.2 集群证据：当前提交（`cxx/src` 下还没有源文件）的 `make compare` 结论为 `PASS`，结论行的构建方式为 `pure`

Suggested fixture level: expanded - 改变判定器选择构建路径的方式
Minimal mergeable slice: atomic - 选择构建方式和符号检查分开合并，会出现“走了配方却不校验”的窗口

## 19. 守卫：Fortran 胶水的覆盖范围

- [ ] 19.1 `migration/census.py` 增加只打印移植清单（每行一个路径）的方式。验证：两次运行的输出相同；行数等于 `make census` 报告的待移植文件数（82）
- [ ] 19.2 新守卫 `scripts/guards/check-glue-shadow.sh`，接入提交钩子和 `make check`：`cxx/fortran` 下的文件如果与冻结路径里的某个源文件同名，那个源文件必须在移植清单里。验证：夹具用例“覆盖内核源文件被拒并指出两个文件”“覆盖移植清单里的文件通过”“新名字的文件通过”通过
- [ ] 19.3 `AGENTS.md` 的 Enforcement Index 增加这条守卫，已知盲区里“冻结路径守卫只证明 Fortran 文件没变”一条随之更新；`constraints.yaml` 记录该守卫。验证：`make check` 通过，`wc -l AGENTS.md` 不超过 320

Suggested fixture level: compact - 新增一条独立守卫，不改变既有命令的行为
Minimal mergeable slice: atomic - 守卫是移植清单输出的唯一使用者；先合并输出会留下一个没有调用者的选项

## 20. 骨架：C++ 驱动与单元测试

- [ ] 20.1 `cxx/src/main.cpp`：按 `eesupp/src/main.F` 的顺序启动执行环境、检查启动错误、分发线程（只实现 OpenMP，没开时单线程）、每个线程先检查线程数再调用驱动层、收尾；通过 `extern "C"` 入口调用 Fortran。`cxx/test/main_test.cpp` 在链接期替换这些入口并记录调用。验证：`make test` 覆盖“正常单线程”“启动出错时不调用驱动层但仍收尾并置致命错误”“OpenMP 两线程各调用一次、编号为 1 和 2”“线程数检查先于驱动层”；`make coverage` 与 `make tidy` 通过
- [ ] 20.2 不支持的配置编译失败：`ALLOW_ADMTLM`、`ALLOW_HESSIAN_CODE`、`HAVE_PTHREADS` 及厂商线程宏，错误消息指出是哪个配置。验证：`make test` 里有“带该宏编译必须失败且消息含配置名”的检查，每个宏一条
- [ ] 20.3 `AGENTS.md` 的 Directory Map 中 `cxx/` 一行由“尚未创建”改为事实；`CONTEXT.md` 的边界一节列出 C++ 驱动调用的 Fortran 入口。验证：`make check` 通过，`wc -l AGENTS.md` 不超过 320

Suggested fixture level: expanded - 程序入口的控制流，是共享入口点
Minimal mergeable slice: atomic - 驱动只有一个源文件，覆盖率和配对门槛要求它与测试一起合并

## 21. 骨架：Fortran 胶水与构建配方

- [ ] 21.1 `cxx/fortran/main.F`：`PROGRAM`、`USE_GSL_IEEE` 的初始化调用、调用 C++ 驱动、按原样打印收尾消息并 `STOP`；同目录下的访问例程读写 COMMON（启动错误标志、线程数、线程完成标志与屏障、栈上限与信号注册）。验证：`make check` 通过（行数守卫、冻结路径一致）；行为由任务 21.3 的对拍证明
- [ ] 21.2 `cxx/` 下的构建配方脚本：追加 `cxx/fortran` 为 mods 目录后调用 genmake2，`make depend`，把预处理宏写成 C++ 头文件，以 C++17 编译 `cxx/src` 并打成静态库（Fortran 开了 OpenMP 时 C++ 也开），用生成的 Makefile 链接；任一步失败以非零退出且不留下可执行文件。验证：行为由任务 21.3 的对拍证明；`make check` 通过
- [ ] 21.3 集群证据：`make compare`（冒烟实验、主输入集、单进程）结论为 `PASS`，结论行的构建方式为 `hybrid`
- [ ] 21.4 `AGENTS.md` 的 Source of Truth 表、`constraints.yaml` 的 `source_of_truth` 与 `CONTEXT.md`：混合构建一行由“就绪缺口”改为“单个对拍项可由 `make compare` 判定，全量尚未证明”。验证：`make check` 通过，`wc -l AGENTS.md` 不超过 320。PR 写明“直接用 genmake2 仍得到纯 Fortran 构建”没有专门的命令，属于评审项

Suggested fixture level: expanded - 程序入口和构建脚本，是共享入口点和文件处理
Minimal mergeable slice: atomic - 胶水没有配方就无法被构建，配方没有胶水会链接出两个程序入口；任何一半单独合并都得不到可对拍的可执行文件

## 22. 骨架：各运行方式上的对拍与资格证据

- [ ] 22.1 集群证据（已知良好）：骨架候选的 `make compare` 在 MPI、多线程、耦合三种运行方式以及一个备用输入集、一个开启 NetCDF 输出的输入集上结论都是 `PASS`、构建方式都是 `hybrid`。不通过时另开 issue 修 `cxx/` 下的代码，不改判定器
- [ ] 22.2 集群证据（已知错误）：在一个永不合并、只推到集群裸仓库的分支上，往 `cxx/fortran` 放入覆盖 `global_sum_tile.F`（在移植清单里、对数值有影响）且只改一个常数的文件；单进程、MPI、多线程、耦合各对拍一次，结论都是 `FAIL` 并指出不同的输出文件
- [ ] 22.3 集群证据（恢复）：回到骨架候选，四种运行方式各再对拍一次，结论都是 `PASS`
- [ ] 22.4 上述证据存入 `migration/evidence/`。验证：每份证据含命令、退出码、候选提交、对拍项和结论行；`make check` 通过

Suggested fixture level: none - 只运行既有命令并把证据入库，不改代码
Minimal mergeable slice: atomic - 四类证据针对同一个骨架提交才构成资格证明

## 23. 骨架候选的全量对拍与就绪记录

- [ ] 23.1 前置检查：`migration/` 下的不可判定清单为空。非空时停下：豁免机制要先由后续 change 规定并修订完成标准，本组在那之后才开始。验证：清单的状态写进 PR
- [ ] 23.2 集群证据：骨架候选的 `make sweep` 每个对拍项结论都是 `PASS`、构建方式都是 `hybrid`，汇总退出码为 0；证据存入 `migration/evidence/`
- [ ] 23.3 `AGENTS.md` 的 Source of Truth 表、“对拍今天证明了什么”一段与已知盲区，`constraints.yaml` 的 `source_of_truth`：混合构建由 `make sweep` 判定，不再是就绪缺口。验证：`make check` 通过，`wc -l AGENTS.md` 不超过 320
- [ ] 23.4 `migration/FEASIBILITY.md` 追加判定器资格的记录（四种运行方式的四类证据各指向哪份证据文件、不可判定清单的最终状态），`migration/cost-log.tsv` 追加核时。验证：`make check` 通过

Suggested fixture level: none - 只运行既有命令、入库证据并把文档改为事实
Minimal mergeable slice: atomic - 全量结论和据此修改的就绪表述必须同时成立
