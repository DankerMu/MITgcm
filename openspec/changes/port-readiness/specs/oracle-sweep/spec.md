# Spec Delta

## Purpose

规定全量对拍：覆盖哪些对拍项，怎样限制并发与核时，怎样汇总结论，怎样发现和处置不可判定项，以及判定器的资格需要哪些入库的证据。

## ADDED Requirements

### Requirement: 覆盖范围由规则枚举

`make sweep` MUST 对范围内的每个实验、它的主输入集和每个备用输入集、每种适用的运行方式各做一次对拍。范围 MUST 由候选提交的目录内容按规则得出，MUST NOT 依赖手写的实验清单。范围是：`verification/` 下同时有 `code/` 和 `input/` 的实验，加上耦合实验 `cpl_aim+ocn`。汇总 MUST 报告实验数和对拍项数。

#### Scenario: 锁定版本上的全量范围
- **WHEN** 对锁定版本的目录树枚举范围
- **THEN** 得到 56 个实验，其中单进程对拍项 123 个、耦合对拍项 2 个，MPI 与多线程的对拍项数等于满足各自适用条件的组合数

#### Scenario: 只列出范围
- **WHEN** 运行 `make sweep-list`
- **THEN** 打印实验数、对拍项数和每个对拍项，不提交任何作业

#### Scenario: 备用构建目录
- **WHEN** 实验目录下有 `code_alt`、`code_min` 这类备用构建目录
- **THEN** 它们不产生对拍项

#### Scenario: 伴随与切线性的输入
- **WHEN** 实验目录下有 `input_ad`、`input_tap`、`input_oad` 及其带后缀的变体
- **THEN** 它们不产生对拍项

#### Scenario: 上游新增实验
- **WHEN** 锁定版本移动后目录树里多了一个同时有 `code/` 和 `input/` 的实验
- **THEN** 它自动进入范围，不需要修改任何清单

### Requirement: 并发与核时上限

同时运行的作业数 MUST NOT 超过 `constraints.yaml` 的 `refactor_contract.oracle.sweep.max_parallel_jobs`。一次全量对拍可能消耗的核时 MUST NOT 超过 `refactor_contract.oracle.sweep.max_core_hours`，这一点 MUST 在提交作业时由每个任务的时限保证：时限 = 核时上限 ÷（全量范围的任务数 × 每任务核数）。`EXPS=` MUST NOT 改变每个任务的时限。

每个实验一个任务，任务 MUST 依次处理该实验的全部适用对拍项，实验与运行方式相同的对拍项共用一次构建。到达时限被终止的任务里，没有结论的对拍项结论 MUST 为 `ERROR` 并注明原因是时限；已经写下结论的对拍项 MUST 保留其结论。

#### Scenario: 时限的计算
- **WHEN** 核时上限为 300、全量范围的任务数为 56、每个任务 8 核
- **THEN** 每个任务的时限是 40 分钟

#### Scenario: 限定范围不改变时限
- **WHEN** 运行 `make sweep EXPS="<两个实验>"`，核时上限为 300
- **THEN** 只提交两个任务，每个任务的时限仍是 40 分钟

#### Scenario: 并发数
- **WHEN** 全量对拍在运行
- **THEN** 任一时刻运行中的任务不超过 8 个

#### Scenario: 输入集多的实验
- **WHEN** 一个任务处理有 9 个输入集、三种运行方式都适用的实验
- **THEN** 它给出 27 个对拍项各自的结论，候选在这个任务里至多构建 3 次

#### Scenario: 任务超时
- **WHEN** 某个实验的任务到达时限被终止，这时它的 27 个对拍项里已有 20 个写下了结论
- **THEN** 这 20 个结论保留，其余 7 个结论为 `ERROR`，原因写明是时限，其它任务不受影响

#### Scenario: 上限配置算不出可用的时限
- **WHEN** 记录的上限算出的每任务时限不足一分钟
- **THEN** 拒绝提交，以退出码 2 停下

### Requirement: 汇总结论

全量对拍 MUST 给出每个对拍项的结论和各种结论的计数。全部为 `PASS` 时退出码 MUST 为 0；有 `ERROR` 时为 2；否则有 `FAIL` 时为 1。应有而没有结论的对拍项 MUST 按 `ERROR` 计。`make sweep-result` MUST 在不提交任何作业的情况下给出同一份汇总。

汇总 MUST 给出每个实验任务的用时和终止状态（完成、时限、其它），以及总核时（各任务用时乘核数之和），数据取自调度器的作业记账。

结论 MUST 按对拍项存放，同一候选的后一次结论覆盖前一次。汇总 MUST 只采用 `make sweep` 与 `make compare` 写下的结论；`make oracle-ref` 不写结论（见 `oracle-compare` 规格），只运行过它的对拍项 MUST 按缺结论计。带 `EXPS=` 的提交打印的汇总 MUST 写明是部分范围，MUST NOT 充当全量对拍的证据。不带 `EXPS=` 的 `make sweep-result` MUST 对全量范围重读，每个对拍项取最新的结论，并写明它来自哪一次提交的作业。

#### Scenario: 全部通过
- **WHEN** 每个对拍项的结论都是 `PASS`
- **THEN** 汇总给出对拍项总数，退出码为 0

#### Scenario: 一个对拍项不同
- **WHEN** 一个对拍项的结论是 `FAIL`，其余都是 `PASS`
- **THEN** 汇总列出该对拍项，退出码为 1

#### Scenario: 结论缺失
- **WHEN** 枚举出的某个对拍项没有结论文件
- **THEN** 它按 `ERROR` 计，汇总列出它，退出码为 2

#### Scenario: 只准备过参考的对拍项
- **WHEN** 锁定版本的某个对拍项没有做过对拍，只对它的实验、输入集、运行方式运行过成功的 `make oracle-ref`，随后运行 `make sweep-result REV=<锁定版本>`
- **THEN** 这个对拍项按 `ERROR` 计并列在汇总里，不显示为 `PASS`，退出码为 2

#### Scenario: 限定到部分实验
- **WHEN** 运行 `make sweep EXPS="<实验列表>"`
- **THEN** 只对这些实验的对拍项做对拍，汇总写明这是部分范围以及它覆盖了多少个实验

#### Scenario: 重读汇总
- **WHEN** 对同一个候选运行 `make sweep-result`
- **THEN** 不提交作业，给出与全量对拍结束时相同的汇总和退出码

#### Scenario: 用时与核时
- **WHEN** 一次全量对拍结束
- **THEN** 汇总列出每个实验任务的用时和终止状态，并给出总核时；`make sweep-result` 给出同样的数字

#### Scenario: 超时的对拍项重跑后并入全量汇总
- **WHEN** 全量对拍里某个实验的若干对拍项因时限得 `ERROR`，原因解决后运行 `make sweep REV=<同一候选> EXPS=<该实验>` 并全部得到 `PASS`，再运行不带 `EXPS=` 的 `make sweep-result`
- **THEN** 全量汇总里这些对拍项的结论是 `PASS` 并注明来自后一次提交的作业，其余对拍项的结论不变，退出码按合并后的结论计算

### Requirement: 稳定性与不可判定项

`make sweep REV=<锁定版本>` MUST 把锁定版本重新构建并运行，与参考输出比对。稳定性证据 MUST 来自这样一次重新构建并比对过的对拍，`make oracle-ref` 的成功 MUST NOT 充当稳定性证据。不可判定项 MUST 是这次重跑里结论为 `FAIL` 的对拍项，也就是重跑的输出与参考输出不同的对拍项；它们 MUST 连同不同的文件和差异类别列成清单。结论为 `ERROR` 的对拍项 MUST NOT 列为不可判定项，MUST 单独报告为还没有稳定性证据并写明原因；因时限得到的 `ERROR` 同样如此。

原因解决或所有者提高上限之后，`ERROR` 的对拍项 MUST 重跑；全量汇总里没有 `ERROR` 之前，清单 MUST NOT 定稿。判定器 MUST NOT 自动放宽比对规则，MUST NOT 自动把对拍项移出范围。

参考构建重跑这一步的出口条件是：清单已定稿并存入 `migration/`，且每一项都有所有者的书面决定。这不是本 change 的完成标准；完成标准只在 `hybrid-build` 规格的“骨架候选通过全量对拍”里定义。

#### Scenario: 参考构建重跑一致
- **WHEN** 锁定版本重新构建并运行后，每个对拍项的结论都是 `PASS`
- **THEN** 不可判定清单为空

#### Scenario: 某个对拍项重跑不一致
- **WHEN** 锁定版本重新构建并运行后，某个对拍项的结论是 `FAIL`
- **THEN** 它被列为不可判定项，并附上不同的文件；之后对任何候选的全量对拍，它继续如实报告结论，不被跳过

#### Scenario: 重跑里因时限得到 `ERROR`
- **WHEN** 锁定版本的全量对拍里某个对拍项因任务到达时限得 `ERROR`
- **THEN** 它不进不可判定清单，被单独报告为还没有稳定性证据；清单在它重跑得到 `PASS` 或 `FAIL` 之前不定稿

#### Scenario: 清单的出口条件
- **WHEN** 全量汇总里没有 `ERROR`，清单里有两项
- **THEN** 这两项各有一条所有者的书面决定记录在 `migration/` 下之后，参考构建重跑这一步才算完成；本 change 能否宣告完成另按 `hybrid-build` 规格判断

#### Scenario: 出现两个忽略类之外的差异
- **WHEN** 重跑暴露出一类既不是计时统计、也不是构建身份的差异
- **THEN** 比对器的忽略类不变，该差异连同受影响的对拍项交所有者决定

### Requirement: 判定器资格证据

单进程、MPI、多线程、耦合四种运行方式 MUST 各有四类入库的证据：参考构建重跑一致、已知良好的候选通过、已知错误的候选被拒、恢复后再次通过。每份证据 MUST 写明命令、退出码、候选提交、对拍项和结论行。已知错误的候选 MUST 带有语义差异，其构造 MUST NOT 修改冻结路径，MUST NOT 绕过任何提交钩子。

#### Scenario: 已知错误的候选
- **WHEN** 候选经由框架的 Fortran 胶水目录覆盖移植清单内一个对数值有影响的例程，并改动其中一个常数
- **THEN** 该运行方式下的对拍结论为 `FAIL`，报告指出不同的输出文件

#### Scenario: 恢复
- **WHEN** 在已知错误的候选之后，对已知良好的提交再次对拍
- **THEN** 结论为 `PASS`

#### Scenario: 证据文件的内容
- **WHEN** 一份证据存入 `migration/evidence/`
- **THEN** 它包含命令、退出码、候选提交、对拍项和结论行

### Requirement: 入库的证据不含私有名称

入库的证据 MUST 是判定器脱敏后的输出。本机 MUST 有一道守卫：含有 `.hpc.names` 里任何名称的文件 MUST NOT 被提交；守卫的报错 MUST NOT 回显这些值。`.hpc.names` 由判定器在连接集群时写入，记录真实的登录用户名、登录节点主机名、展开后的工作目录和计算节点名，以及 `.hpc.env` 里写的主机名（见 `oracle-compare` 规格）；守卫 MUST 以它为准，MUST NOT 只比对 `.hpc.env` 里的字面值。

`.hpc.env` 存在而 `.hpc.names` 不存在、其中没有用户名，或某个值含未展开的变量时，守卫 MUST 报错，MUST NOT 通过。两个文件都不存在时守卫 MUST 报告 0 个名称并通过。

#### Scenario: 暂存的文件含主机名
- **WHEN** `.hpc.names` 记有真实的主机名，且暂存的文件里出现它
- **THEN** 提交被阻止，报错给出文件名和行号，但不含该主机名

#### Scenario: `.hpc.env` 里是别名和未展开的路径
- **WHEN** `.hpc.env` 的主机是 SSH 别名、工作目录写作带 `$USER` 的路径，`.hpc.names` 记有真实的用户名和展开后的路径，暂存的文件里出现真实的用户名或展开后的路径
- **THEN** 提交被阻止，报错给出文件名和行号，但不含这些值

#### Scenario: 还没有取得真实名称
- **WHEN** `.hpc.env` 存在，而 `.hpc.names` 不存在，或其中没有用户名，或某个值含 `$USER` 这样的未展开变量
- **THEN** 守卫报错并说明要先连接一次集群以取得真实名称，提交被阻止

#### Scenario: 没有 `.hpc.env`
- **WHEN** 守卫在既没有 `.hpc.env` 也没有 `.hpc.names` 的环境里运行，例如 CI
- **THEN** 守卫报告 0 个名称并通过
