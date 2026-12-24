# Glossary

本项目把 MITgcm（MIT 大气海洋环流模式）重构为「C++ 框架 + Fortran 数值内核」。下列术语在代码、文档与提交说明中统一使用；英文名用于标识符，中文名用于讨论。

## Language

### 重构

**Framework（框架）**:
用 C++ 编写、取代 Fortran 执行环境与驱动层的那部分程序，位于 `cxx/`。
_Avoid_: runtime, wrapper, 外壳

**Kernel（内核）**:
保留为 Fortran 的代码：`model/` 中驱动层以外的部分、`pkg/` 下的全部功能包、`eesupp/inc` 的头文件，以及列入任一 `*_ad_diff.list` 的源文件。
_Avoid_: legacy code, 旧代码

**Driver（驱动层）**:
时间步进主干之上的调度代码：`the_model_main`、固定量初始化的调度，以及不在求导清单里的 `packages_*` 分发。它是 C++ 框架要取代的部分；时间步进主干与参数读取不属于驱动层。
_Avoid_: main loop, 主程序

**Time-stepping spine（时间步进主干）**:
自动微分工具必须以 Fortran 源码求导的五个调度文件：`the_main_loop`、`main_do_loop`、`forward_step`、`initialise_varia`、`packages_init_variables`。属于内核，不移植。
_Avoid_: main loop, 主循环

**Hybrid build（混合构建）**:
由 C++ 框架链接 Fortran 内核得到的可执行文件。
_Avoid_: C++ 版, new build

**Skeleton（骨架）**:
只移植程序入口 `main.F` 的最小 C++ 框架：启动执行环境、分发线程、调用 Fortran 驱动层、收尾。用来证明判定器能判定混合构建，不含其它被移植的例程。
_Avoid_: prototype, demo, 原型

**Build recipe（构建配方）**:
把一个实验构建成混合构建的那一个脚本，位于 `cxx/`；判定器和科研构建都调用它，仓库里只有这一份实现。
_Avoid_: build system, 构建系统

**Reference build（参考构建）**:
完全由 Fortran 源码得到的可执行文件，源码取自锁定版本。
_Avoid_: 原版, old build, baseline build

**Oracle pin（锁定版本）**:
`constraints.yaml` 中记录的一个提交号，规定参考构建使用哪一份源码。
_Avoid_: baseline commit, 基线版本

### 对拍

**Experiment（实验）**:
`verification/` 下一个可独立构建与运行的模式配置目录，含编译期配置 `code/`、运行期输入 `input/` 与 upstream 提供的 `results/`。
_Avoid_: test case, 用例, 算例

**Reference output（参考输出）**:
参考构建在验证集群计算节点上运行某个实验得到的全部输出，是对拍的标准答案。
_Avoid_: 把 `results/output.txt` 称作参考输出（那是 upstream 在别的平台上生成的，不作标准答案）

**Judge（判定器）**:
`scripts/oracle/` 下的程序：在验证集群上构建并运行参考与候选，比对两份输出，给出结论。
_Avoid_: test harness, 测试框架

**Comparator（比对器）**:
判定器中比较两份运行输出的那一部分（`compare-runs.py`）。
_Avoid_: diff 脚本

**Candidate（候选）**:
被对拍的那个提交，以及由它构建并运行得到的输出。
_Avoid_: 新版, 待测版本

**Input set（输入集）**:
一个实验的一套运行期输入：`input/` 是主输入集，`input.<名字>` 是备用输入集，备用输入集里缺的文件取自主输入集。
_Avoid_: 用例, 算例, extra run

**Run mode（运行方式）**:
一次运行如何并行：单进程、MPI 多进程、多线程，或耦合（三个可执行文件在同一次 MPI 启动中运行）。每种运行方式有自己的构建选项和启动命令。
_Avoid_: leg, 腿, 模式（后者指 MITgcm 本身）

**Compare case（对拍项）**:
一次对拍判定的最小单位：一个实验、一个输入集、一种运行方式和一个候选的组合。
_Avoid_: 用例, test case

**Verdict（结论）**:
判定器对一个对拍项给出的结果：`PASS`（候选复现参考输出）、`FAIL`（候选没有复现参考输出：两者不同，或候选自己的构建或运行失败）、`ERROR`（无法判定：参考侧的构建或运行失败、对拍项不适用、超时、没有可比内容，或比对器没有给出结论）。
_Avoid_: 结果, status

**Sweep（全量对拍）**:
对范围内每个实验的每个适用对拍项各做一次对拍，并给出一份汇总结论。
_Avoid_: 回归测试, full test

**Unjudgeable（不可判定）**:
参考构建自己重新构建并运行一次，输出就与参考输出不同的对拍项。它不能用来判定候选，如何处置由所有者决定。
_Avoid_: flaky, 不稳定用例

**Ignore class（忽略类）**:
比对器在全文比对时放过的一类行，按固定模式识别。只有计时统计和构建身份两类；新增一类需要所有者批准。
_Avoid_: 白名单, tolerance

**Monitor statistics（监视统计量）**:
模式运行时写入 STDOUT 的 `%MON` 行，逐项给出各状态场的最小值、最大值、均值与标准差等。
_Avoid_: 日志, diagnostics（后者专指 `pkg/diagnostics` 的输出）

**Pickup**:
保存继续积分所需完整模式状态的重启文件，文件名以 `pickup` 开头，由 `.data` 与 `.meta` 成对组成。
_Avoid_: restart file, checkpoint（后者在 MITgcm 中指版本标签）

### 并行

**Tile（分块）**:
水平计算域被划分成的矩形子域，内部大小为 `sNx`×`sNy`，以 `(bi,bj)` 编号；一个进程可以拥有多个 tile。
_Avoid_: block, subdomain, patch

**Overlap（重叠区）**:
tile 四周宽度为 `OLx`、`OLy` 的边缘区域，存放相邻 tile 内部数据的副本。业界也称 halo；C++ 标识符用哪个词尚未定，见 `CONTEXT.md` 的 Open Terminology Questions。

**Exchange（交换）**:
用相邻 tile 的内部数据填充重叠区的操作，Fortran 中由 `EXCH_*` 例程完成。
_Avoid_: halo update, sync, 同步

**Global sum（全局求和）**:
对全部 tile、全部进程上的一个场求和的操作，Fortran 中由 `GLOBAL_SUM_*` 例程完成；求和顺序决定浮点结果的末位。
_Avoid_: reduce, 归约
