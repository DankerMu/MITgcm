# Proposal

## Why

可行性研究（`migration/FEASIBILITY.md`，门禁 G0，2026-12-22 批准）给出了移植路线，同时列出了开工前的缺口：判定器只构建纯 Fortran、只跑单进程和主输入集、只比 `%MON` 行；混合构建只被一次性探针证明过，还不是命令；第一行 C++ 落地时生效的质量门槛一条都没装。带着这些缺口去细化移植 change，第一个移植 PR 就得同时修改判定器和被它判定的代码。

本 change 在任何例程被移植之前补齐这些缺口，并用只移植 `main.F` 的骨架证明：判定器能在范围内每个实验、每种运行方式上判定混合构建。

## What Changes

- **判定器覆盖全部运行方式和输入集**：在单进程之外增加 MPI、多线程、耦合三种运行方式和 68 个备用输入集；适用范围沿用 `verification/testreport` 的规则。
- **比对规则收紧**：运行输出里的每个普通文件默认逐字节比对；标准输出和标准错误全文比对，只放过计时统计和构建身份两个忽略类；NetCDF 文件按内容比对，只放过三个构建身份属性。**BREAKING**：现行规则只比 `%MON` 行和 `.data`/`.meta` 文件，收紧后同一个候选可能从 `PASS` 变成 `FAIL`。
- **构建完整性失败即错**：genmake2 关掉实验启用的包时，这次构建判为失败：发生在参考侧结论为 `ERROR`，发生在候选侧结论为 `FAIL`，哪一侧都不会是 `PASS`。现状是 23 个开启 NetCDF 输出的输入集在计算节点上会被悄悄去掉 `mnc` 包、跑完并判为一致。
- **NetCDF Fortran 依赖由判定器固定**：计算节点没有该库的开发文件，判定器把 Ubuntu 官方软件包解包到工作目录供构建使用。
- **全量对拍**：新增 `make sweep`，同时最多 8 个作业，单次核时不超过 300。
- **判定器资格证据**：每种运行方式留下四类证据（参考构建重跑一致、已知良好通过、已知错误被拒、恢复后通过），日志脱敏后入库。
- **构建配方与骨架**：`cxx/` 下新增唯一的混合构建脚本 `cxx/build-hybrid.sh` 和只移植 `main.F` 的 C++ 驱动；候选的 `cxx/src` 或 `cxx/fortran` 下有源文件时，判定器改用构建配方构建它，并校验可执行文件里确有 C++ 驱动的入口符号，否则结论为 `FAIL`。
- **C++ 质量门槛**：单元测试、每文件 80% 行覆盖率、测试配对、clang-tidy、CodeQL 全部成为 CI 阻塞项；C++ 命名和目录约定定稿并由守卫检查。

## Capabilities

### New Capabilities

- `oracle-compare`: 一个对拍项如何构建、运行和比对，以及什么情况下结论是 `PASS`、`FAIL`、`ERROR`。
- `oracle-sweep`: 全量对拍的覆盖范围、并发与核时上限、汇总结论、不可判定项的处置，以及判定器资格证据。
- `hybrid-build`: 构建配方、骨架的行为，以及判定器如何认定一个候选是混合构建。
- `cxx-quality-gates`: C++ 源码进入仓库必须通过的单元测试、覆盖率、配对、静态分析和命名检查。

### Modified Capabilities

无。`openspec/specs/` 下还没有已归档的能力。

## Impact

- **关键路径**：`scripts/oracle/` 的三个文件和 `constraints.yaml` 的 `refactor_contract.oracle` 段都会改动，每一行都需要所有者评审。本 change 的所有 PR 由所有者合并，不自动合并。
- **新增目录**：`cxx/src`、`cxx/fortran`、`cxx/test`、`migration/evidence`。
- **不改动**：`model/`、`eesupp/`、`pkg/`、`verification/`、`tools/genmake2` 与锁定版本。
- **新增依赖**：`libnetcdff-dev` 4.5.4（Ubuntu 官方软件包，只存在于集群工作目录）；守卫工具 gcovr、clang-tidy 和 Python 的 netCDF4 模块，版本固定在 `constraints.yaml`；GitHub 的 CodeQL。不引入任何第三方 C++ 库。
- **集群核时**：单个对拍项约 0.3 核时。本 change 安排两次全量对拍（参考构建重跑、骨架候选），每次上限 300 核时。此外是各任务列出的单项对拍（恢复验证是四种运行方式各一次单项对拍，不是全量），以及超时或出错的对拍项在原因解决后按实验重跑；重跑的每个任务时限不变，消耗不超过上限里按任务数占的那一份。
- **命令面**：`make compare`、`make compare-result`、`make oracle-ref` 增加可选参数 `INPUT=` 和 `RUNMODE=`（前两个保留 `REV=`），不带参数时仍针对冒烟实验的主输入集、单进程。`make oracle-ref` 的行为有一处改变：它只准备参考输出并报告是否就绪，不再在结论的位置写 `PASS`；写结论的只有 `make compare` 和 `make sweep`。新增 `make sweep`、`make sweep-result`（可选参数 `REV=`、`EXPS=`）、`make sweep-list`、`make test`、`make coverage`、`make tidy`。
- **本机文件**：新增不入库的 `.hpc.names`，由判定器在连接集群时写入真实的主机名、用户名、节点名和工作目录，供脱敏和私有名称守卫使用。
- **约定文件**：`AGENTS.md` 中“命名未定”“混合构建是就绪缺口”“单元测试延期”等行随对应任务改为事实；该文件已到 320 行上限，新增内容必须靠压缩或迁出等量旧内容换取。
