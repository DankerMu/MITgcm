# Tasks

适用于每一组的约定，不逐条重复：

- 每个 PR 由所有者合并，不得自动合并（`AGENTS.md` 的 What agents may not do）。每个 issue 的正文带一行 `**Merge gate:** 所有者合并；PR 就绪后停下并报告，这是硬性阻塞`。触及 `scripts/oracle/`、`constraints.yaml` 的 `refactor_contract.oracle` 段的每一行都需要所有者评审。
- 集群上只通过 `make` 目标运行。本机不构建也不运行模型。
- 改动 `AGENTS.md` 后它仍不超过 320 行：新增的行靠压缩或把冷内容迁到 `CONTEXT.md` 并留链接来换，不删除规则。
- “夹具用例”指 `scripts/test-guardrails.sh` 里的双向断言：违规的夹具被拒绝，干净的夹具被接受。
- “集群证据”指一次真实的 `make compare` 或 `make sweep`，把命令、退出码和结论行写进 PR 的运行证据。写进 PR 的只能是判定器脱敏后的输出，所以第 1 组排在所有集群证据任务之前。
- 对拍不通过时修产品或修规则的实现，不放宽比对。出现两个忽略类之外的差异，停下并报给所有者。
- 组号不是落地顺序。落地顺序是：第 1 到 4 组，第 9 组，第 5 到 8 组，然后从第 10 组起按组号（`design.md` 的 Migration Plan）。第 9 组提前，是可行性批准的条件 2：判定器缺口里 MPI 运行方式最先（`migration/FEASIBILITY.md` 的 Verdict and approval）。第 14 到 17 组不依赖判定器，可以与前面各组并行。
- `constraints.yaml` 的新键名以 `design.md` 为准：D6 的 `refactor_contract.oracle.netcdf_fortran.*`，D11 的 `refactor_contract.oracle.sweep.*`，D14 与 D15 的 `refactor_contract.oracle.hybrid.*`，D18 的 `stack.tools.*`。

## 1. 判定器：输出脱敏与私有名称守卫

- [x] 1.1 `hpc.sh`：连接集群时取得真实的登录用户名、登录节点主机名、展开后的工作目录和运行过作业的计算节点名，连同 `.hpc.env` 里写的主机名，写进不入库的本机文件 `.hpc.names`（`.gitignore` 增加一行）；打印到本机的全部远端输出先脱敏，这些名称换成占位符，站点的提交横幅整行去掉。验证：夹具用例（桩 ssh；`.hpc.env` 里是 SSH 别名和带 `$USER` 的路径，远端输出含夹具的真实主机名、用户名、节点名和展开后的路径）“输出里没有这些名称”“`.hpc.names` 记下了这四类名称”通过；去掉脱敏后第一个用例失败；集群证据：在本任务的分支上运行 `make compare`（不带参数），结论为 `PASS`，证明输出路径的改动没有破坏已有的对拍。这是第 1 组的首刀，本文件开头“第 1 组排在所有集群证据任务之前”的约定管不到它自己：输出经本分支新增的脱敏，私有名称守卫（任务 1.2）还没有，写进 PR 之前人工核对不含私有名称
- [x] 1.2 新守卫 `scripts/guards/check-private-names.sh`，接入提交钩子和 `make check`：阻止含 `.hpc.names` 里任何名称的暂存文件；报错给出文件和行号但不回显值；`.hpc.env` 存在而 `.hpc.names` 不存在、缺用户名或某个值含未展开的变量时报错；两个文件都不存在时报告 0 个名称并通过。验证：夹具用例“含真实主机名的文件被拒且报错不含该名称”“`.hpc.env` 里是别名和带 `$USER` 的路径时，含真实用户名或展开后路径的文件被拒”“`.hpc.env` 存在而 `.hpc.names` 不存在时报错”“`.hpc.names` 里有未展开的变量时报错”“干净的文件通过”“两个文件都不存在时通过”通过
- [x] 1.3 新建 `migration/evidence/` 及其说明：证据文件的命名，以及必须包含命令、退出码、候选提交、对拍项、结论行。验证：`make check` 通过
- [x] 1.4 `AGENTS.md` 的 Enforcement Index 增加私有名称守卫一行，已知盲区注明它只在本机生效；`constraints.yaml` 记录该守卫。验证：`make check` 通过，`wc -l AGENTS.md` 不超过 320

Suggested fixture level: expanded - 处理私有名称，是信息泄露面
Minimal mergeable slice: 任务 1.1 的脱敏先合并。它只改 `hpc.sh` 的输出路径和一个不入库的本机文件，能独立保绿；守卫与证据目录随后

## 2. 判定器：对拍项身份与存储布局

- [x] 2.1 在 `scripts/test-guardrails.sh` 里加入能在本机驱动 `scripts/oracle/job.sh` 的夹具：夹具仓库加桩工具（假的 genmake2、make、可执行文件和系统查询命令），先覆盖现有行为（构建参考、复用缓存、给出结论）。验证：`make test-guardrails` 的新用例通过；把 `job.sh` 里“指纹一致才复用缓存”的判断改坏后，对应用例失败
- [x] 2.2 `job.sh`：每个作业自建参考与候选的检出，退出时删除；参考输出（运行目录里的普通文件）复制到按锁定版本、指纹、实验、输入集、运行方式组织的缓存，缓存与候选无关；结论文件按（实验、输入集、运行方式、候选）存放。验证：夹具用例“两个作业同时运行，结论与单独运行相同”“作业结束后检出不存在、缓存与结论仍在”“指纹不同时重建参考”通过；集群证据：`make compare`（不带参数）结论为 `PASS`，证明存储布局的改动没有破坏已有的对拍
- [x] 2.3 `Makefile`、`hpc.sh`、`job.sh`：`make compare`、`make compare-result`、`make oracle-ref` 三个目标贯通 `EXP=`、`INPUT=`、`RUNMODE=`（前两个另有 `REV=`），缺省值相同：冒烟实验、主输入集、`single`、当前提交（耦合实验缺省取 `coupled`，在第 11 组加入）。写结论的只有 `compare`（`make sweep` 在第 12 组加入，写的是同一处）；`compare-result` 不提交作业，只返回所指明对拍项的结论；`oracle-ref` 只为所指明的实验、输入集、运行方式准备参考输出，只写参考输出缓存和自己的准备记录（按实验、输入集、运行方式、锁定版本存放，与结论分开），不写、不覆盖、不删除任何结论，以退出码 0 或 2 报告参考是否就绪，输出不用 `PASS`、`FAIL`、`ERROR`，提交作业前先删掉自己上一次的准备记录；等待作业时连接断开，`compare` 的提示指向 `make compare-result`，`oracle-ref` 的提示指向重新运行 `make oracle-ref`。本组只实现主输入集与 `single`，其它取值下 `compare` 的结论为 `ERROR`，`oracle-ref` 以退出码 2 结束并说明原因；结论行写明实验、输入集、运行方式、候选、锁定版本和文件数。验证：夹具用例（沿用任务 1.1 的桩 ssh，另加桩 sbatch，驱动真实的 `hpc.sh` 和 `job.sh`）“未知运行方式得 `ERROR`、退出码 2”“`compare-result` 重读指定输入集与运行方式的结论且不提交作业”（桩远端目录里预置两个对拍项的结论文件）“该对拍项没有结论而同一候选的其它对拍项有结论时，`compare-result` 得退出码 2”“`oracle-ref` 的输出写明实验、输入集、运行方式和锁定版本，其中没有 `PASS`”“参考构建失败时 `oracle-ref` 得退出码 2，没有写下任何结论文件”“预置 `REV=<锁定版本>` 的 `FAIL` 结论之后，同一实验、输入集、运行方式的 `oracle-ref` 成功，`compare-result REV=<锁定版本>` 仍给出原来那条 `FAIL` 结论行、退出码 1”“从未对拍过时，成功的 `oracle-ref` 之后 `compare-result REV=<锁定版本>` 仍得退出码 2”“`oracle-ref` 等待作业时连接断开，提示指向重新运行 `make oracle-ref`，没有 `compare-result`”“参考已在缓存里、指纹一致时，再运行 `oracle-ref` 不调用构建”“上一次的准备记录是已就绪、这一次的作业没写下记录就结束时，`oracle-ref` 得退出码 2”通过；把 `oracle-ref` 改回在结论的位置写 `PASS` 之后，这两条锁定版本的用例失败
- [x] 2.4 集群证据：`make compare`（不带参数）结论为 `PASS`，结论行含输入集与运行方式；紧接着再运行一次，日志显示参考取自缓存；随后 `make compare-result` 给出同一条结论行；再运行 `make oracle-ref`，退出码为 0，输出说明参考已就绪、不含结论，之后 `make compare-result` 仍给出同一条结论行
- [x] 2.5 同步 `AGENTS.md` 的 Daily commands 与 Verification Matrix 中 `make compare`、`make compare-result`、`make oracle-ref` 的写法，以及 `constraints.yaml` 的 `verification` 镜像。验证：`make check` 通过，`wc -l AGENTS.md` 不超过 320
- [x] 2.6 `job.sh`：只有比对器给出明确结论时才写下 `PASS` 或 `FAIL`（退出码与它自己的结论行都要对得上），否则是 `ERROR`。这条任务不在最初的清单里，由任务 2.2 的评审发现：比对器的文件为空时 `python3` 退出 0，判定器会写下 `PASS`。验证：夹具用例“比对器文件为空，结论为 `ERROR`”“比对器以退出码 1 异常结束而没有不一致结论，结论为 `ERROR`”通过，原有的 `PASS`、`FAIL` 用例不变；集群证据：`make compare`（不带参数）结论为 `PASS`

Suggested fixture level: expanded - 改动判定器的命令行、共享的缓存状态和并发行为
Minimal mergeable slice: 任务 2.1 的夹具与桩工具先合并。它只动守卫自测，不改判定器行为，能独立保绿，并且是后面所有判定器任务的测试基础

## 3. 比对器：递归遍历与默认逐字节

- [x] 3.1 `scripts/oracle/compare-runs.py`：命令行增加运行方式参数（本组只有 `single`）；递归遍历两份输出，按相对路径配对普通文件，跳过符号链接；文件集合不同判为不同；默认逐字节；`.gitignore` 与 `prepare_run.log` 不比对也不计入文件集合，名单写死且只有这两个；非普通文件以退出码 2 停下；参考没有任何 `.data`、`.meta` 或 `.nc` 状态文件时以退出码 2 停下。本组的标准输出仍按 `%MON` 行规则。验证：夹具用例“子目录里的文件不同被拒”“没有专门规则的文件不同被拒”“只在一侧的文件被拒”“`prepare_run.log` 不同仍通过”“`.gitignore` 只在一侧仍通过”“名单之外的 `.log` 文件不同被拒”“管道文件得退出码 2”“参考的标准输出没有 `%MON` 行得退出码 2”“参考只有 `.gitignore`、日志和诊断文本、没有状态文件得退出码 2”“参考的状态文件只有 `.nc` 时这一项检查通过”通过
- [x] 3.2 集群证据：`make compare`（冒烟实验）结论为 `PASS`，结论行的文件数覆盖运行目录里除 `.gitignore` 与 `prepare_run.log` 之外的全部普通文件
- [x] 3.3 `AGENTS.md` 的 Source of Truth 表与已知盲区、`constraints.yaml` 的 `compare_depth` 改为新规则；`CONTEXT.md` 的 Core Invariants 第一条与 Public Interfaces 表里“State and pickup files”一行改为“运行输出里的每个普通文件，默认逐字节”。验证：`make check` 通过，`wc -l AGENTS.md` 不超过 320；`CONTEXT.md` 里不再有“只比 `.data`/`.meta`”的表述

Suggested fixture level: expanded - 改变比对器接受和拒绝的输出集合，是对拍的判定语义
Minimal mergeable slice: atomic - 遍历方式和默认规则是同一处判断；只改一半会让子目录里的文件既不报错也不被比对

## 4. 比对器：标准输出与标准错误全文比对

- [x] 4.1 `compare-runs.py`：`output.txt`、`STDOUT.*`、`STDERR.*`、`stderr.txt` 逐行比对；计时统计与构建身份两个忽略类的模式写死；一侧是忽略类的行，另一侧同一位置必须是同一类。验证：夹具用例“只有计时不同通过”“只有构建身份不同通过”“一条消息文字不同被拒”“一个 `%MON` 数字不同被拒”“行数不同被拒”“忽略类的行只在一侧被拒”“标准错误多一条警告被拒”通过
- [x] 4.2 集群证据：`make compare REV=<锁定版本>`（锁定版本重新构建后与参考输出比对）与 `make compare`（当前提交）结论都是 `PASS`。出现两个忽略类之外的差异时停下，把差异类别报给所有者，不扩充模式
- [x] 4.3 `AGENTS.md` 已知盲区里“只比对 `%MON` 行”一条改为事实；`CONTEXT.md` 的 Core Invariants 第一条与 Public Interfaces 表里“STDOUT monitor statistics”一行改为“标准输出与标准错误全文，只放过计时统计和构建身份两个忽略类”。验证：`make check` 通过，`wc -l AGENTS.md` 不超过 320；`CONTEXT.md` 里不再有“只比 `%MON` 行”的表述

Suggested fixture level: expanded - 改变比对器对标准输出和标准错误的判定语义
Minimal mergeable slice: atomic - 两个忽略类缺任何一个，冒烟对拍都会因为计时或构建日期而不通过

## 5. 比对器：NetCDF 内容比对

落地顺序：本组在第 9 组（MPI 运行方式）之后落地，见本文件开头的约定。

- [x] 5.1 `constraints.yaml` 的 `stack.tools.netcdf4` 固定 Python netCDF4 模块的版本；守卫自测通过这个固定版本生成合成的 NetCDF 夹具并运行比对器。验证：`make test-guardrails` 在没有系统级 netCDF4 的机器上也能运行这些用例
- [x] 5.2 `compare-runs.py`：`.nc` 文件按内容比对（维度，变量的名字、类型、形状、属性、数据，全局属性），只放过 `build_user`、`build_host`、`build_date` 的值；模块只在遇到 `.nc` 文件时加载。验证：夹具用例“只有三个属性的值不同通过”“变量数据不同被拒”“其它全局属性不同被拒”“维度或变量集合不同被拒”“参考侧读不出来得退出码 2、候选侧读不出来被拒”通过
- [x] 5.3 `AGENTS.md` 的 Stack 表与 `constraints.yaml` 的工具清单记录 netCDF4；`CONTEXT.md` 的 Public Interfaces 表增加 NetCDF 文件一行（按内容比对，只放过三个构建身份属性），Core Invariants 第一条同步。验证：`make check` 通过，`wc -l AGENTS.md` 不超过 320；`CONTEXT.md` 的不变量与接口表同时写有标准输出全文、NetCDF 内容和其余文件逐字节三条规则
- [x] 5.4 集群证据：`make compare`（冒烟实验）结论为 `PASS`，证明新增的 `.nc` 规则没有破坏已有的对拍。冒烟实验不产生 `.nc` 文件；`.nc` 文件的真实对拍是任务 7.4

Suggested fixture level: expanded - 新增一种文件格式的读取和判定规则
Minimal mergeable slice: atomic - 内容比对的规则要靠固定版本的模块生成夹具才能自测，二者分开合并，要么规则没有测试，要么固定的版本没有使用者

## 6. 判定器：构建完整性

落地顺序：本组在第 9 组（MPI 运行方式）之后落地，见本文件开头的约定。本组落地之后，关包检查对 MPI 运行方式同样生效。

- [x] 6.1 `job.sh`：genmake2 的标准输出和标准错误改为重定向到构建目录的 `genmake.out`（不再用 `genmake.log`，那是 genmake2 自己先删后写的日志）；genmake2 之后检查 `genmake.out` 里的关包警告并取出包名，文件不存在同样算构建失败；参考侧结论 `ERROR`，候选侧结论 `FAIL`，哪一侧都不会是 `PASS`；`oracle-ref` 遇到关包以退出码 2 结束并指出包名。验证：夹具用例（桩 genmake2 像真的一样先删掉再重写当前目录的 `genmake.log`，把关包警告只打印到标准输出，然后以 0 退出）“参考侧得 `ERROR` 并指出包名”“候选侧得 `FAIL` 并指出包名”“`oracle-ref` 遇到关包得退出码 2 并指出包名，没有写下结论文件”“`RUNMODE=mpi` 的候选构建遇到关包同样得 `FAIL` 并指出包名”“没有警告时照常进行”通过；把重定向的文件名改回 `genmake.log` 之后，前四个用例失败
- [x] 6.2 集群证据：对一个开启 NetCDF 输出的主输入集运行 `make compare EXP=<实验>`，结论为 `ERROR` 并指出 `mnc`。这是第 7 组之前的预期结果

Suggested fixture level: compact - 单独一条检查，不改变既有的成功路径
Minimal mergeable slice: atomic - 只有一条检查和它的夹具用例

## 7. 判定器：NetCDF Fortran 依赖

落地顺序：本组在第 9 组（MPI 运行方式）之后落地，见本文件开头的约定。

- [x] 7.1 可行性关口，本组的第一个任务，只做到能在计算节点上得出链接结论的程度：`constraints.yaml` 记录 `refactor_contract.oracle.netcdf_fortran.version`、`refactor_contract.oracle.netcdf_fortran.libnetcdff_dev_sha256`、`refactor_contract.oracle.netcdf_fortran.libnetcdff7_sha256`；`hpc.sh` 在登录节点下载两个软件包、解包到工作目录、整理出只含头文件和静态库的前缀目录；`job.sh` 通过 `NETCDF_ROOT` 使用它。然后在本组的分支上做集群证据：对任务 6.2 的同一个实验运行 `make compare`，日志显示两侧的 `mnc` 都被编译并链接成功。链接失败：停止本组，把脱敏后的链接错误报给所有者，不尝试别的安装方式，也不做本组后面的任务
- [x] 7.2 依赖准备的出错路径：软件包的校验和与记录不符时结论 `ERROR` 且不构建；工作目录里没有依赖时在提交作业之前先准备，准备失败以退出码 2 停下。验证：夹具用例“校验和不符得 `ERROR` 且不构建”“依赖缺失时先准备”“准备失败得退出码 2”通过
- [x] 7.3 指纹加入 NetCDF Fortran 软件包的版本。验证：夹具用例“软件包版本变化后重建参考”通过
- [x] 7.4 集群证据：对同一个实验运行 `make compare` 与 `make compare REV=<锁定版本>`（锁定版本重新构建后与参考输出比对），结论都是 `PASS`，结论行的文件数包含子目录里的 `.nc` 文件。后者证明两次构建的 NetCDF 文件除三个构建身份属性外没有别的差异
- [x] 7.5 `AGENTS.md` 的依赖政策与 `constraints.yaml` 的 `dependencies` 记录这项依赖及所有者的批准日期。验证：`make check` 通过，`wc -l AGENTS.md` 不超过 320

Suggested fixture level: expanded - 引入外部依赖的下载、校验和路径处理
Minimal mergeable slice: atomic - 依赖准备、`NETCDF_ROOT` 和指纹三者缺一，要么构建不出带 `mnc` 的可执行文件，要么缓存会跨版本误用；任务 7.1 的关口在本组的分支上执行，早于 PR 合并

## 8. 判定器：备用输入集

落地顺序：本组在第 9 组（MPI 运行方式）之后落地，见本文件开头的约定。MPI 运行方式这时已经存在，`.mpi` 输入文件对备用输入集的规则在本组实现。

- [x] 8.1 `job.sh`：备用输入集在自己的运行目录运行；先链接备用输入集的文件，再用主输入集补齐；只执行运行目录中优先链接且可执行的 `prepare_run`，不额外调用主脚本；输入集不存在时结论 `ERROR`；`RUNMODE=mpi` 时第一输入目录是备用输入集自己的目录，只有那里的 `<名字>.mpi` 充当 `<名字>`，主输入集里的 `.mpi` 文件不参与替换。验证：夹具用例“同名文件取备用输入集的”“缺的文件取主输入集的”“输入集不存在得 `ERROR`”“`RUNMODE=mpi` 时备用输入集自己的 `data.exch2.mpi` 充当 `data.exch2`”“`RUNMODE=mpi` 时备用输入集自己没有 `.mpi` 文件就不取主输入集的”通过
- [x] 8.2 集群证据：`make compare EXP=<有备用输入集的实验> INPUT=<名字>` 结论为 `PASS`；另对一个开启 NetCDF 输出、`data.mnc` 取自主输入集的备用输入集结论为 `PASS`
- [x] 8.3 `AGENTS.md` 已知盲区里“只跑主输入集”的表述改为事实。验证：`make check` 通过，`wc -l AGENTS.md` 不超过 320

Suggested fixture level: expanded - 改变运行目录的组织和输入文件的链接方式
Minimal mergeable slice: atomic - 运行目录与链接顺序分开合并，会得到一个用错输入文件的运行

## 9. 判定器：MPI 运行方式

落地顺序：本组紧接第 4 组落地，先于第 5 到 8 组（可行性批准的条件 2：MPI 运行方式最先；`design.md` 的 Migration Plan）。本组落地时还没有备用输入集（第 8 组）、构建完整性检查（第 6 组）和 NetCDF 依赖（第 7 组）。

- [x] 9.1 `job.sh` 的构建与启动：`RUNMODE=mpi` 时以 `-mpi` 构建；`code/` 下每个 `<名字>_mpi` 以 `<名字>` 为名链接进一个生成的 mods 目录，在 `-mods` 里排在 `../code` 之前；第一输入目录里每个 `<名字>.mpi` 在运行目录里充当 `<名字>`，先于普通输入文件链接，只看第一输入目录（本组只有主输入集，第一输入目录就是 `input`；备用输入集的情形在任务 8.1）；以 `SIZE.h_mpi` 的 `nPx*nPy` 个进程启动并允许超额占用核，`mpirun` 的标准输出与标准错误照旧重定向到 `output.txt` 与 `stderr.txt`；实验没有 `SIZE.h_mpi` 时结论 `ERROR`；指纹加入运行方式和 MPI 版本。验证：夹具用例（桩 mpirun）“进程数取自 `SIZE.h_mpi`”“没有 `SIZE.h_mpi` 得 `ERROR`”“运行方式不同不共用缓存”“`CPP_EEOPTIONS.h_mpi` 所在的 mods 目录排在 `../code` 之前”“第一输入目录的 `data.exch2.mpi` 充当 `data.exch2`”“`RUNMODE=single` 时两种替换都不发生”通过
- [x] 9.2 正常结束与监视统计量判据按运行方式定：`job.sh` 在 MPI 下要求 `mpirun` 的退出状态为 0 且 `STDOUT.0000` 到 `STDOUT.<N-1>` 每个文件都存在并有正常结束消息，在单进程下要求可执行文件的退出状态为 0 且 `output.txt` 有正常结束消息（今天只看消息）；`compare-runs.py` 在运行方式为 `mpi` 时到 `STDOUT.0000` 里找 `%MON` 行。验证：夹具用例“某一进程的 `STDOUT.NNNN` 没有结束消息时，候选侧得 `FAIL`、参考侧得 `ERROR`”“`mpirun` 返回非零得 `FAIL`”“单进程的可执行文件返回非零时，候选侧得 `FAIL`、参考侧得 `ERROR`，即使 `output.txt` 有正常结束消息”“参考的 `STDOUT.0000` 没有 `%MON` 行得退出码 2”“只有 0 号进程有 `%MON` 行时通过”通过
- [x] 9.3 集群证据，只用不编译 `mnc`、`profiles`、`obsfit` 的实验（包列表里没有这三个包；genmake2 只在 NetCDF 检测失败时关它们，`tools/genmake2:2518-2548`）：本组落地时还没有关包检查，带着被关掉的包跑出来的 `PASS` 不能当证据。下面三个实验都符合。冒烟实验（没有 `code/packages.conf`，用缺省包列表）的 `make compare RUNMODE=mpi` 与 `make compare RUNMODE=mpi REV=<锁定版本>` 结论都是 `PASS`；`dome`（进程数 12，范围内唯一）的 `make compare EXP=dome RUNMODE=mpi` 结论为 `PASS`；`adjustment.cs-32x32x1`（有 `CPP_EEOPTIONS.h_mpi` 和 `data.exch2.mpi`）的 `make compare EXP=adjustment.cs-32x32x1 RUNMODE=mpi` 结论为 `PASS`。MPI 下出现两个忽略类之外的差异时停下报给所有者
- [x] 9.4 `AGENTS.md` 已知盲区里“单进程，没有 MPI”的表述改为事实。验证：`make check` 通过，`wc -l AGENTS.md` 不超过 320

Suggested fixture level: expanded - 新增一条构建与启动路径，涉及多进程和每个进程各自的输出文件
Minimal mergeable slice: atomic - 构建选项、MPI 专用文件的替换、启动命令和结束判据同时到位，才有一次可比的 MPI 运行；少了结束判据，一个中途退出的进程会被放过

- [x] 9.5 项目自带 MPI（#58，所有者在 #11 之后追加）。从校验过的固定版本源码在集群工作目录内准备共享的 Open MPI，参考与候选都使用它。验证首次安装、复用、并发、损坏或不完整、失败不回退，以及单进程与重读不触发部署。
- [x] 9.6 在原先有和没有可用系统 MPI 的两种计算节点分别通过 MPI 冒烟对拍。在后者再验证 12 进程的 `dome` 和 `adjustment.cs-32x32x1`。逐项重读，记录工具链身份与结论。单进程冒烟仍通过。

## 10. 判定器：多线程运行方式

- [ ] 10.1 `job.sh` 与 `compare-runs.py`：`RUNMODE=mth` 时以 `-omp` 构建，第一输入目录（主输入集是 `input`，备用输入集是它自己的目录）里的 `eedata.mth` 充当 `eedata`，线程数取其 `nTx*nTy`；实验的 `input/eedata.mth` 不存在，或第一输入目录里没有 `eedata.mth` 时结论 `ERROR`，备用输入集不取主输入集的（testreport 在多线程下先要求 `input/eedata.mth` 存在，再只运行自己有 `eedata.mth` 的备用输入集）；结束判据与单进程相同：可执行文件的退出状态为 0 且 `output.txt` 有正常结束消息；`compare-runs.py` 接受运行方式 `mth`，与单进程一样到 `output.txt` 里找 `%MON` 行。验证：夹具用例“线程数取自 `eedata.mth`”“备用输入集自己没有 `eedata.mth` 时不取主输入集的，得 `ERROR`”“主输入集没有 `eedata.mth` 时，它和自己有 `eedata.mth` 的备用输入集都得 `ERROR`”“可执行文件返回非零得 `FAIL`”“运行方式为 `mth` 时，参考的 `output.txt` 有 `%MON` 行，这一项检查通过”“运行方式为 `mth` 时，参考的 `output.txt` 没有 `%MON` 行得退出码 2”通过
- [ ] 10.2 集群证据：一个实验的 `make compare RUNMODE=mth` 与 `make compare RUNMODE=mth REV=<锁定版本>` 结论都是 `PASS`。多线程下出现两个忽略类之外的差异时停下报给所有者
- [ ] 10.3 `AGENTS.md` 已知盲区里“没有多线程”的表述改为事实。验证：`make check` 通过，`wc -l AGENTS.md` 不超过 320

Suggested fixture level: expanded - 新增一条构建与启动路径，涉及多线程运行
Minimal mergeable slice: atomic - 构建选项、`eedata` 和线程数同时到位，才有一次可比的多线程运行

## 11. 判定器：耦合实验

- [ ] 11.1 `job.sh` 的构建与启动：`EXP=cpl_aim+ocn` 时按三个构建目录各自的 `genmake_local` 构建耦合器、海洋、大气，三个构建目录的 `genmake.out` 各用任务 6.1 的同一段检查查一次，任一组件关包或文件不存在即该侧构建失败；运行目录的布局沿用 `tools/run_cpl_test`；一条 `mpirun` 各启动一个进程，它的标准输出与标准错误重定向到 `output.txt` 与 `stderr.txt`；备用输入集 `icedyn`；不指定 `RUNMODE` 时运行方式取 `coupled`，指定其它运行方式时结论 `ERROR`。验证：夹具用例“三个可执行文件在同一次启动里”“三个组件的输出都参与比对”“不指定 `RUNMODE` 时结论行的运行方式为 `coupled`”“`RUNMODE=single` 得 `ERROR`”“任一组件在参考侧关包得 `ERROR`、在候选侧关包得 `FAIL`，都指出包名”通过
- [ ] 11.2 耦合下的正常结束与监视统计量判据：`job.sh` 要求 `mpirun` 的退出状态为 0 且海洋、大气各自的 `STDOUT.0000` 有正常结束消息，不要求耦合器有；`compare-runs.py` 在运行方式为 `coupled` 时要求海洋、大气各自的 `STDOUT.0000` 都有 `%MON` 行。验证：夹具用例“大气的 `STDOUT.0000` 没有结束消息得 `FAIL`”“`mpirun` 返回非零得 `FAIL`”“耦合器的输出里没有结束消息仍算正常结束”“参考里大气没有 `%MON` 行得退出码 2 并指出组件”通过
- [ ] 11.3 集群证据：`make compare EXP=cpl_aim+ocn`、`make compare EXP=cpl_aim+ocn INPUT=icedyn` 与 `make compare EXP=cpl_aim+ocn REV=<锁定版本>` 结论都是 `PASS`
- [ ] 11.4 `CONTEXT.md` 的范围不变量注明耦合器可执行文件保持纯 Fortran。验证：`make check` 通过

Suggested fixture level: expanded - 新增多可执行文件的构建与启动路径
Minimal mergeable slice: atomic - 三个可执行文件在同一次启动里才构成一次耦合运行，结束判据必须同时到位，否则一个没跑完的组件会被放过

## 12. 全量对拍

- [ ] 12.1 `scripts/oracle/` 下的枚举脚本与 `make sweep-list`：按规则列出范围内的实验和对拍项，不提交作业。验证：夹具用例“备用构建目录不产生对拍项”“伴随输入不产生对拍项”“新增一个有 `code/` 和 `input/` 的实验后它自动出现”通过；在本仓库上运行给出 56 个实验、123 个单进程对拍项、2 个耦合对拍项；集群证据：`make compare`（不带参数）结论为 `PASS`，证明 `scripts/oracle/` 下的改动没有破坏已有的对拍
- [ ] 12.2 新目标 `make sweep` 的提交：`constraints.yaml` 记录 `refactor_contract.oracle.sweep.max_parallel_jobs`（8）和 `refactor_contract.oracle.sweep.max_core_hours`（300）；`hpc.sh` 以作业数组提交，每个任务一个实验；时限 = 上限 ÷（全量范围的任务数 × 每任务核数），`EXPS=` 只减少提交的任务、不改变时限；算出的时限不足一分钟时拒绝提交。验证：夹具用例（桩 sbatch）“300 核时、56 个任务、8 核得 40 分钟”“`EXPS=` 限定到两个实验时只提交两个任务、时限仍是 40 分钟”“并发数为 8”“上限过小时以退出码 2 拒绝提交”通过；集群证据：`make compare`（不带参数）结论为 `PASS`，证明提交路径的改动没有破坏已有的对拍
- [ ] 12.3 与任务 12.2 在同一个 PR 里放开集群规则，早于任何一次 `make sweep` 的集群运行：`AGENTS.md` Standing rules 的 Tiers 一条和 `constraints.yaml` 的 `environments.verification_cluster` 把 `make sweep`、`make sweep-result` 列入集群上允许的目标；Concurrency 一条的并发从“一次一个作业”改为记录的并发数。验证：`make check` 通过，`wc -l AGENTS.md` 不超过 320；两处列出的集群目标相同
- [ ] 12.4 `job.sh` 的任务内循环：一个任务依次处理该实验的全部适用对拍项，每个对拍项写下自己的结论；实验与运行方式相同的对拍项共用一次构建（参考与候选各一次）；一个对拍项的结论不妨碍后面的对拍项。验证：夹具用例“三个输入集、同一运行方式只调用一次候选构建”“三个对拍项各有结论文件”“第一个对拍项得 `FAIL` 后其余照常进行”通过；集群证据：`make compare`（不带参数）结论为 `PASS`，证明任务内循环的改动没有破坏只有一个对拍项的作业
- [ ] 12.5 汇总与新目标 `make sweep-result`：读取枚举出的每个对拍项的结论文件，列出结论和各结论的计数；有 `ERROR` 退出码 2，否则有 `FAIL` 退出码 1，否则 0；缺结论按 `ERROR` 计，`oracle-ref` 的准备记录不算结论；`make sweep-result` 不提交作业给出同一份汇总。验证：夹具用例“全部通过得 0”“一个 `FAIL` 得 1”“缺一个结论得 2”“某个对拍项只有 `oracle-ref` 的准备记录、没有结论文件时按 `ERROR` 计，不显示为 `PASS`”“重读一致且不调用 sbatch”通过；集群证据：`make compare`（不带参数）结论为 `PASS`，证明 `scripts/oracle/` 下的改动没有破坏已有的对拍
- [ ] 12.6 超时归因、用时与核时：汇总从调度器的作业记账读取每个实验任务的用时和终止状态（完成、时限、其它），给出总核时；被时限终止的任务里没有结论的对拍项记为 `ERROR` 并写明原因是时限，已有的结论保留。验证：夹具用例（桩记账查询）“超时任务里没有结论的对拍项得 `ERROR` 且注明时限，已有结论保留，其它任务不受影响”“汇总列出每个任务的用时并给出总核时”“`make sweep-result` 给出同样的用时与核时”通过；集群证据：`make compare`（不带参数）结论为 `PASS`，证明 `scripts/oracle/` 下的改动没有破坏已有的对拍
- [ ] 12.7 `EXPS=` 的汇总与重跑合并：带 `EXPS=` 的提交打印的汇总写明是部分范围及其覆盖的实验数；不带 `EXPS=` 的 `make sweep-result` 对全量范围重读，每个对拍项取最新的结论并写明来自哪一次提交的作业。验证：夹具用例“限定范围的汇总写明是部分范围”“重跑覆盖旧结论后，全量重读采用新结论并注明作业”通过；集群证据：`make compare`（不带参数）结论为 `PASS`，证明 `scripts/oracle/` 下的改动没有破坏已有的对拍
- [ ] 12.8 集群证据与时限关口：运行 `make sweep EXPS="offline_exf_seaice <另一个实验>"`，汇总里的对拍项数与 `make sweep-list` 对这两个实验的枚举一致（`offline_exf_seaice` 是 27 个），并列出两个任务的用时和总核时；PR 里注明运行前这两个实验有没有参考缓存（没有缓存是全量对拍首次运行的情形）。关口：`offline_exf_seaice` 的任务被时限终止，或用时超过时限的四分之三（30 分钟），或取不到作业记账的数据，就停下报给所有者，由所有者在提高 `max_core_hours` 与按（实验、运行方式）拆分数组任务之间决定；解决并重测通过之后才能开始第 13 组
- [ ] 12.9 `AGENTS.md` 的 Daily commands 与 Verification Matrix 加入 `make sweep`、`make sweep-list`、`make sweep-result`，`constraints.yaml` 的 `verification` 镜像同步。验证：`make check` 通过，`wc -l AGENTS.md` 不超过 320

Suggested fixture level: expanded - 新的命令入口，涉及并发作业和核时预算
Minimal mergeable slice: 任务 12.1 的枚举脚本与 `make sweep-list` 先合并。它只读目录、不提交任何作业，能独立保绿

## 13. 参考构建重跑：稳定性证据与不可判定清单

- [ ] 13.1 运行 `make sweep REV=<锁定版本>`，把脱敏后的汇总存入 `migration/evidence/`。验证：证据文件含命令、退出码、对拍项总数、各结论的计数、各任务的用时和总核时
- [ ] 13.2 `ERROR` 归零：把结论为 `ERROR` 的对拍项单独列出（对拍项、原因）；它们还没有稳定性证据，不进不可判定清单，因时限得到的 `ERROR` 也一样。原因解决后（判定器的缺陷另开 issue 修；时限由所有者决定是否提高 `max_core_hours`）用 `make sweep REV=<锁定版本> EXPS=<这些实验>` 重跑，再用不带 `EXPS=` 的 `make sweep-result REV=<锁定版本>` 重读全量汇总并存入 `migration/evidence/`。消除不了的 `ERROR` 停下报给所有者；把对拍项移出范围要改范围规则，不在本组做。验证：最终的全量汇总里 `ERROR` 计数为 0
- [ ] 13.3 把最终全量汇总里结论为 `FAIL` 的对拍项整理成不可判定清单（对拍项、不同的文件、差异类别），存入 `migration/`，交所有者逐项书面决定；本任务不修改比对器。验证：清单已入库；清单为空，或每一项都记有所有者的书面决定。这是本组的出口条件；本 change 的完成标准另由任务 23.1 检查
- [ ] 13.4 把汇总输出里用时最长的五个实验任务和被时限终止的任务（含重跑之前的）写进证据文件。验证：证据文件里有这份用时列表，数字与 `make sweep-result` 的输出一致
- [ ] 13.5 `migration/cost-log.tsv` 追加本组每一次提交的核时，数字取自汇总输出的总核时。验证：`make check` 通过

Suggested fixture level: none - 只运行既有命令并把证据入库，不改代码
Minimal mergeable slice: atomic - 一次全量运行、它的重跑和由此得到的清单是同一份证据

## 14. C++ 质量门槛：单元测试入口与测试配对

- [x] 14.1 `cxx/test/check.hpp`（断言、用例注册、失败计数，只用标准库）与 `make test`：用所在机器的 C++17 编译器构建并运行 `cxx/test` 下的测试；`cxx/src` 没有源文件、`cxx/test` 也没有测试时报告 0 个文件。验证：夹具用例“一个断言失败得非零并指出测试名与位置”“有源文件但没有测试运行得非零”“全部通过得 0”通过
- [x] 14.2 新守卫 `scripts/guards/check-test-pairing.sh`，接入提交钩子和 `make check`。验证：夹具用例“源文件没有测试被拒”“测试没有源文件被拒”“成对时通过”通过
- [x] 14.3 `.github/workflows/ci.yml` 运行 `make test` 并接入 `All checks passed`；`constraints.yaml` 删除 `tdd_enforcement` 延期项；`AGENTS.md` 的 Stack 表、Daily commands 与 Enforcement Index 同步，并注明单元测试不算构建模型。验证：`make check` 通过，该 PR 的 CI 全绿，`wc -l AGENTS.md` 不超过 320

Suggested fixture level: compact - 新增独立的测试入口和守卫，不改变既有命令的行为
Minimal mergeable slice: 任务 14.1 的测试入口先合并。它不依赖守卫和 CI 接入，能独立保绿

## 15. C++ 质量门槛：覆盖率

- [x] 15.1 `constraints.yaml` 的 `stack.tools.gcovr` 固定 gcovr 的版本，并记录 80% 的门槛；`make coverage` 带覆盖率编译单元测试，用 gcovr 按 `cxx/src` 的每个文件判定；没有被编译到的源文件按 0% 计；`cxx/src` 没有 C++ 源文件时报告 0 个文件并以成功结束。验证：夹具用例“某文件 79% 被拒并指出文件和数值”“全部达标通过”“没被任何测试编译的源文件被拒”“没有 C++ 源文件时报告 0 个文件并通过”通过
- [x] 15.2 CI 运行 `make coverage`（Linux、开启 OpenMP）并接入 `All checks passed`；`constraints.yaml` 删除 `coverage_gate` 延期项；`AGENTS.md` 的 Enforcement Index 同步。验证：`make check` 通过，`wc -l AGENTS.md` 不超过 320；该 PR 的 CI 全绿，日志显示这一步运行了并报告 0 个文件（这时 `cxx/src` 里还没有源文件）

Suggested fixture level: compact - 新增独立的检查，不改变既有命令的行为
Minimal mergeable slice: atomic - 检查脚本、夹具用例和 CI 接入合起来是一个小 PR；分开合并会留下一个不阻塞的门槛

## 16. C++ 质量门槛：clang-tidy 与命名

- [x] 16.1 命名守卫扩展，两条位置规则，都照旧跳过上游目录（`code_canonicality.upstream_owned_roots`）：fork 自有的 C++ 源文件必须在 `cxx/src` 或 `cxx/test`，文件名 snake_case，扩展名 `.cpp` 或 `.hpp`；fork 自有的 Fortran 源文件（`.F`、`.F90`，不分大小写）和头文件（`.h`）必须在 `cxx/fortran`，`.h` 一律归这一类、不按 C++ 头文件检查，`cxx/fortran` 下的文件不要求 snake_case，报错指出该文件和约定的位置；`constraints.yaml` 记录布局和两类扩展名，并从 `stack.cxx_source_extensions` 里去掉 `h`：格式、复杂度、重复代码、死代码、静态分析五条 C++ 守卫按这个清单选文件，去掉之后不再把 `cxx/fortran` 下的头文件当 C++ 处理，行数守卫照旧看 `cxx/` 下的每个文件。验证：夹具用例“`cxx/src/PrintMessage.cpp` 被拒”“`cxx/src/print.cc` 被拒”“`scripts/helper.cpp` 被拒”“`cxx/src/print.cpp` 通过”“`cxx/src/foo.F` 被拒并指出 `cxx/fortran`”“`cxx/test/foo.F` 被拒”“`scripts/foo.F` 被拒”“`scripts/foo.f90` 被拒”“`cxx/src/foo.h` 被拒”“`cxx/fortran/foo.F` 通过”“`cxx/fortran/foo.h` 通过”“上游目录下新增的 `pkg/demo/demo.F` 通过”“固定格式的 `cxx/fortran/foo.h` 通过格式守卫与静态分析守卫”“`make fmt` 不改动 `cxx/fortran/foo.h`”通过；把 `h` 加回清单之后，后两条失败
- [x] 16.2 `.clang-tidy`（每条非默认配置带说明其防范对象的注释）、`constraints.yaml` 的 `stack.tools.clang_tidy` 固定的 clang-tidy 与 `make tidy`；启用标识符命名检查，`extern "C"` 的小写加结尾下划线形式不告警；`cxx/` 下没有任何 `.cpp` 编译单元时报告 0 个文件并以成功结束。验证：夹具用例“类型名不是 PascalCase 被拒”“函数名不是 snake_case 被拒”“导出给 Fortran 的符号通过”“干净的源文件通过”“没有编译单元时报告 0 个文件并通过”通过
- [x] 16.3 CI 运行 `make tidy` 并接入 `All checks passed`；`AGENTS.md` 的 Code conventions 中“命名未定”一条改为定稿的约定，已知盲区注明 `cxx/fortran` 下的 `.F` 文件命名守卫只管名字和位置，内容由哪些守卫看到按落地时的事实写（行数守卫；胶水覆盖守卫已存在时一并写上，否则由任务 19.3 补上），“C++ 守卫按扩展名选文件”一条按任务 16.1 之后的事实改写，Enforcement Index 同步。验证：`make check` 通过，`wc -l AGENTS.md` 不超过 320；该 PR 的 CI 全绿，日志显示这一步运行了并报告 0 个文件

Suggested fixture level: compact - 扩展既有守卫并新增一个独立检查
Minimal mergeable slice: 任务 16.1 的文件命名与布局守卫先合并。它扩展既有的命名守卫，并从 C++ 守卫的选文件清单里去掉 `h`，能独立保绿；clang-tidy 随后

## 17. C++ 质量门槛：CodeQL

- [x] 17.1 前置关口：确认 fork 上运行 CodeQL 是否需要改仓库设置；需要时请所有者操作。设置到位之前不做本组后面的任务。验证：确认的结果和所有者的操作记录在 PR 里
- [x] 17.2 CI 里新增 CodeQL 作业：只分析 `cxx/`，构建步骤用单元测试的编译，有任何结果即失败，接入 `All checks passed`；`cxx/` 下没有任何 `.cpp` 编译单元时作业照常运行、不启动分析、报告 0 个文件并以成功结束，不是被跳过。验证：三次真实的 CI 运行，链接写进 PR：本 PR 的分支（没有编译单元）作业成功并报告 0 个文件；一个永不合并的分支放入干净的 `cxx/src/<名字>.cpp` 及其测试，作业成功且报告的文件数大于 0；另一个永不合并的分支放入 CodeQL 能识别的缺陷，作业失败
- [x] 17.3 `constraints.yaml` 删除 `sast` 延期项；`AGENTS.md` 的 Enforcement Index 同步。验证：`make check` 通过，`wc -l AGENTS.md` 不超过 320

Suggested fixture level: compact - CI 配置，不改产品代码
Minimal mergeable slice: atomic - 作业和它的失败判据分开合并，就没有阻塞效果；任务 17.1 只确认仓库设置，不产生可合并的改动

## 18. 判定器：混合构建的认定

- [ ] 18.1 `constraints.yaml` 记录 `refactor_contract.oracle.hybrid.recipe`（`cxx/build-hybrid.sh`）和 `refactor_contract.oracle.hybrid.entry_symbol`（`mitgcm_cxx_driver_`）；`job.sh`：候选的 `cxx/src` 或 `cxx/fortran` 下有源文件时，以构建目录为工作目录、用与纯 Fortran 构建相同的 genmake2 选项调用候选自己的构建配方，否则按纯 Fortran 构建；`cxx/test` 下的文件和配方脚本本身不触发；候选里没有配方时结论 `FAIL` 并写明缺少构建配方；配方返回之后按 `design.md` D15 的顺序检查，原因取第一条成立的：配方留在构建目录里的 `genmake.out` 报告关包（用任务 6.1 的同一段检查，写明包名，不看退出码）、配方以非零退出、配方以 0 退出却没有留下 `genmake.out`、`nm` 在可执行文件里找不到入口符号的定义；结论都是 `FAIL` 并写明是哪一种，不进入比对，不退回纯 Fortran 构建；结论行写明构建方式；参考始终按纯 Fortran 构建；耦合实验里只有大气和海洋适用。验证：夹具用例（桩构建配方）“`cxx/src` 有 C++ 源文件时走配方且构建方式为 `hybrid`”“只有 `cxx/fortran` 有源文件时同样走配方”“两处都没有源文件时为 `pure`，即使 `cxx/test` 有文件、配方脚本存在”“有源文件但候选里没有配方得 `FAIL` 并写明缺少构建配方”“配方以非零退出得 `FAIL`”“桩配方留下的 `genmake.out` 里有关包警告、以 0 退出并给出带入口符号的产物时，得 `FAIL` 并指出包名，不进入比对”“`genmake.out` 里有关包警告且配方以非零退出时，原因是被关的包”“桩配方以 0 退出但没有留下 `genmake.out` 得 `FAIL` 并写明没有 genmake2 的输出”“产物缺少入口符号得 `FAIL` 并写明缺少入口符号”“参考侧不调用配方”“耦合器不检查符号”通过
- [ ] 18.2 集群证据：当前提交（`cxx/src` 和 `cxx/fortran` 下还没有源文件）的 `make compare` 结论为 `PASS`，结论行的构建方式为 `pure`

Suggested fixture level: expanded - 改变判定器选择构建路径的方式
Minimal mergeable slice: atomic - 选择构建方式和符号检查分开合并，会出现“走了配方却不校验”的窗口

## 19. 守卫：Fortran 胶水的覆盖范围

- [x] 19.1 `migration/census.py` 增加一种输出方式：每行一个“文件名、来源路径、是否在移植清单里”，覆盖 `model/`、`eesupp/`、`pkg/` 下每个受版本控制的源文件和头文件，以及 `eesupp/src`、`pkg/exch2`、`pkg/mnc`、`pkg/regrid` 的每个模板展开出的每个名字；补上 `pkg/mnc` 与 `pkg/regrid` 的展开规则。验证：两次运行的输出相同；标为在移植清单里的来源路径去重后是 82 个，与 `make census` 报告的待移植文件数相同；`exch_xy_rl.F` 的来源是 `eesupp/src/exch_xy_rx.template` 且不在清单里；`exch_s3d_rl.F` 在清单里；`MNC_CW_READWRITE_RL.F` 与 `regrid_scalar_out_RL.F` 各有一行；四个目录的每个模板都至少展开出一个名字
- [x] 19.2 新守卫 `scripts/guards/check-glue-shadow.sh`，接入提交钩子和 `make check`：`cxx/fortran` 下只允许 `.F` 与 `.h` 文件；与受保护的名字相同的文件，这个名字的每个来源都必须在移植清单里；报错指出胶水文件和它会覆盖的来源。验证：夹具用例“覆盖内核源文件被拒并指出两个文件”“`cxx/fortran/exch_xy_rl.F` 被拒并指出 `exch_xy_rx.template`”“`cxx/fortran/MNC_CW_READWRITE_RL.F` 被拒”“同名头文件 `EEPARAMS.h` 被拒”“`cxx/fortran/packages.conf` 被拒”“覆盖移植清单里的 `main.F` 通过”“移植清单内模板生成的 `exch_s3d_rl.F` 通过”“新名字的文件通过”通过
- [x] 19.3 `AGENTS.md` 的 Enforcement Index 增加这条守卫，已知盲区里“冻结路径守卫只证明 Fortran 文件没变”一条随之更新，已有“`cxx/fortran` 下的 `.F` 文件”一条时（任务 16.3 写入）补上胶水覆盖守卫；`constraints.yaml` 记录该守卫。验证：`make check` 通过，`wc -l AGENTS.md` 不超过 320

Suggested fixture level: compact - 新增一条独立守卫，不改变既有命令的行为
Minimal mergeable slice: atomic - 守卫是这张名字表的唯一使用者；先合并输出会留下一个没有调用者的选项

## 20. 构建配方

- [ ] 20.1 `cxx/build-hybrid.sh`，接口和步骤按 `design.md` 的 D14：以实验的构建目录为工作目录，选项原样转交 genmake2；在同级目录 `<工作目录名>.hybrid` 里构建，其中生成的 `genmake_local` 先 source 原来的再把 `cxx/fortran` 追加到 `MODS` 末尾，并放一个内容为 `*` 的 `.gitignore`；genmake2 的标准输出和标准错误原样写进工作目录的 `genmake.out`（开始时先删掉旧的，后面的步骤失败时它仍留着），配方不解释其中的内容，genmake2 关包不算配方的失败；`make depend`；用生成的 Makefile 的 `DEFINES` 加 `PACKAGES_CONFIG.h`、`CPP_OPTIONS.h` 取出预处理宏，写成 `cxx_config.hpp`；以 C++17 编译 `cxx/src` 并打成静态库，选项含 `-omp` 时 C++ 也开 OpenMP；用生成的 Makefile 链接；成功后 `mitgcmuv` 在工作目录，任一步失败以非零退出且工作目录里没有 `mitgcmuv`。验证：夹具用例（桩 genmake2、make 和编译器驱动真实的配方脚本，夹具仓库自带一个 C++ 源文件）“成功时工作目录里有 `mitgcmuv`、退出码为 0”“C++ 编译失败得非零退出且没有 `mitgcmuv`”“链接失败得非零退出，上一次留下的 `mitgcmuv` 也被删掉”“传入 `-omp` 时 C++ 编译命令带 OpenMP 选项，不传时不带”“`CPP_OPTIONS.h` 里的宏出现在 `cxx_config.hpp` 里”“只在 Makefile 的 `DEFINES` 里的宏出现在 `cxx_config.hpp` 里”“工作目录的 `genmake_local` 给 `MODS` 赋值时，genmake2 看到的 `MODS` 保留原来的目录并以 `cxx/fortran` 结尾，原文件未被改动”“只设置编译选项的 `genmake_local` 照常生效”“桩 genmake2 像真的一样先删掉再重写当前目录的 `genmake.log`、把关包警告只打印到标准输出并以 0 退出时，工作目录的 `genmake.out` 含这段警告的原文，配方照常以 0 退出”“上一次留下的 `genmake.out` 被这一次的输出取代”“链接失败之后这一次的 `genmake.out` 仍在工作目录里”“真实的 `job.sh` 调用真实的配方、桩 genmake2 打印关包警告并以 0 退出时，结论为 `FAIL` 并指出包名，不进入比对”“构建之后冻结路径守卫仍然通过”通过
- [ ] 20.2 集群证据：本组合并时 `cxx/src` 和 `cxx/fortran` 下还没有源文件，`make compare` 结论为 `PASS`，结论行的构建方式仍为 `pure`

Suggested fixture level: expanded - 构建脚本，处理目录、文件和外部命令的失败路径
Minimal mergeable slice: atomic - 配方只有一个脚本和驱动它的夹具用例；这时还没有能让它构建的骨架，脚本离开夹具就没有任何验证

## 21. 骨架：C++ 驱动、单元测试与 Fortran 胶水

- [ ] 21.1 `cxx/src/main.cpp`，入口符号 `mitgcm_cxx_driver_`：按 `eesupp/src/main.F` 的顺序启动执行环境、检查启动错误、分发线程（只实现 OpenMP，没开时不开并行区、按线程编号顺序循环）、每个线程在启动错误标志未置位时依次检查线程数、调用驱动层、进入屏障，最后收尾；通过 `extern "C"` 入口调用 Fortran。`cxx/test/main_test.cpp` 在链接期替换这些入口并记录调用。验证：`make test` 覆盖“`nThreads` 为 1 的正常单线程”“启动出错时不调用驱动层但仍收尾并置致命错误”“OpenMP 两线程各调用一次、编号为 1 和 2”“线程数检查先于驱动层”“线程数检查把启动错误标志置位后，任何线程都不调用驱动层、不进入屏障，仍执行收尾”“没开 OpenMP 而 `nThreads` 为 2 时，第一个线程编号的线程数检查报告出错后驱动层一次也不被调用”；`make coverage` 与 `make tidy` 通过
- [ ] 21.2 不支持的配置编译失败，名单按 `design.md` 的 D16：`ALLOW_ADMTLM`、`ALLOW_HESSIAN_CODE`、`HAVE_PTHREADS`、`USE_SOLARIS_THREADING`、`USE_IRIX_THREADING`、`USE_EXEMPLAR_THREADING`、`USE_C90_THREADING`，错误消息指出是哪个宏；`USE_KAP_THREADING` 不导致失败。验证：`make test` 里这七个宏各有一条“带该宏编译必须失败且消息含宏名”的检查，另有一条“带 `USE_KAP_THREADING` 编译成功”
- [ ] 21.3 `cxx/fortran/main.F`：`PROGRAM`、`USE_GSL_IEEE` 的初始化调用、`CALL MITGCM_CXX_DRIVER`、按原样打印收尾消息并 `STOP`；同目录下的访问例程读写 COMMON（启动错误标志、线程数、线程完成标志与屏障、栈上限与信号注册）。验证：`make check` 通过（行数守卫、冻结路径一致、胶水覆盖守卫）；正常路径由任务 21.5 的对拍证明，启动出错的收尾由任务 22.4 证明
- [ ] 21.4 配方与驱动合在一起的夹具用例（真实的 `cxx/build-hybrid.sh` 和真实的 `cxx/src/main.cpp`，桩 genmake2 与 make，所在机器的 C++ 编译器）。验证：“桩 Makefile 的 `DEFINES` 含 `-DHAVE_PTHREADS` 时配方以非零退出，错误消息含 `HAVE_PTHREADS`”“不含时 C++ 编译通过”通过
- [ ] 21.5 集群证据，与任务 21.1 到 21.4 在同一个 PR 里：`make compare`（冒烟实验、主输入集、单进程）结论为 `PASS`，结论行的构建方式为 `hybrid`；`make compare EXP=cpl_aim+ocn` 结论为 `PASS`，日志显示大气和海洋经构建配方构建并通过入口符号检查、耦合器按纯 Fortran 构建
- [ ] 21.6 `AGENTS.md` 的 Directory Map 中 `cxx/` 一行由“尚未创建”改为事实，Source of Truth 表、`constraints.yaml` 的 `source_of_truth` 与 `CONTEXT.md`：混合构建一行由“就绪缺口”改为“单个对拍项可由 `make compare` 判定，全量尚未证明”；`CONTEXT.md` 的边界一节列出 C++ 驱动调用的 Fortran 入口。验证：`make check` 通过，`wc -l AGENTS.md` 不超过 320。PR 写明“直接用 genmake2 仍得到纯 Fortran 构建”没有专门的命令，属于评审项

Suggested fixture level: expanded - 程序入口的控制流和它的 Fortran 胶水，是共享入口点
Minimal mergeable slice: 任务 21.1 到 21.5 作为一个 PR 先合并。驱动、单元测试和胶水缺任何一部分，`master` 上的 `make compare` 都得 `FAIL`（判定器对 `cxx/src` 或 `cxx/fortran` 下有源文件的提交一律走构建配方并检查入口符号），合在一起才有第一次 `hybrid` 对拍；配方已在第 20 组先合并，文档同步（21.6）随后。这个 PR 超过 400 行上限时停下报给所有者，不把驱动和胶水拆开

## 22. 骨架：各运行方式上的对拍与资格证据

- [ ] 22.1 集群证据（已知良好）：骨架候选的 `make compare` 在 MPI、多线程、耦合三种运行方式以及一个备用输入集、一个开启 NetCDF 输出的输入集上结论都是 `PASS`、构建方式都是 `hybrid`；后两项以单进程运行（不带 `RUNMODE=`），兼作单进程的已知良好证据，四种运行方式因此各有一份。不通过时另开 issue 修 `cxx/` 下的代码，不改判定器
- [ ] 22.2 集群证据（已知错误）：在一个永不合并、只推到集群裸仓库的分支上，往 `cxx/fortran` 放入覆盖 `global_sum_tile.F`（在移植清单里、对数值有影响）且只改一个常数的文件；单进程、MPI、多线程、耦合各对拍一次，结论都是 `FAIL` 并指出不同的输出文件
- [ ] 22.3 集群证据（恢复）：回到骨架候选，四种运行方式各再做一次单项对拍，结论都是 `PASS`
- [ ] 22.4 集群证据（启动出错的收尾）：在另一个永不合并、只推到集群裸仓库的分支上，只改 `cxx/fortran` 里读取启动错误标志的访问例程，让它恒报告出错；`make compare`（冒烟实验、单进程）结论为 `FAIL`，判定器给出的日志末尾有 `PROGRAM MAIN: ends with fatal Error`，没有正常结束消息
- [ ] 22.5 上述证据存入 `migration/evidence/`。验证：每份证据含命令、退出码、候选提交、对拍项和结论行；`make check` 通过

Suggested fixture level: none - 只运行既有命令并把证据入库，不改代码
Minimal mergeable slice: atomic - 四类证据针对同一个骨架提交才构成资格证明

## 23. 骨架候选的全量对拍与就绪记录

- [ ] 23.1 前置检查：`migration/` 下的不可判定清单为空。非空时停下：豁免机制要先由后续 change 规定并修订完成标准，本组在那之后才开始。验证：清单的状态写进 PR
- [ ] 23.2 集群证据：骨架候选的 `make sweep` 每个对拍项结论都是 `PASS`、构建方式都是 `hybrid`，汇总退出码为 0；证据存入 `migration/evidence/`。有对拍项因时限得 `ERROR` 时按任务 13.2 的办法重跑并重读全量汇总
- [ ] 23.3 `AGENTS.md` 的 Source of Truth 表、“对拍今天证明了什么”一段与已知盲区，`constraints.yaml` 的 `source_of_truth`：混合构建由 `make sweep` 判定，不再是就绪缺口。验证：`make check` 通过，`wc -l AGENTS.md` 不超过 320
- [ ] 23.4 `migration/FEASIBILITY.md` 追加判定器资格的记录（四种运行方式的四类证据各指向哪份证据文件、不可判定清单的最终状态），`migration/cost-log.tsv` 追加核时，数字取自汇总输出的总核时。验证：`make check` 通过

Suggested fixture level: none - 只运行既有命令、入库证据并把文档改为事实
Minimal mergeable slice: atomic - 全量结论和据此修改的就绪表述必须同时成立
