# CONTEXT.md

> Project identity, bounded contexts, and invariants for this repository.
> `AGENTS.md` is the operating contract; `openspec/glossary.md` defines the domain vocabulary; this file defines the boundaries and invariants that agents must respect when applying both.

## Project Identity

This fork refactors MITgcm (the MIT General Circulation Model) into a C++ framework over Fortran numerical kernels. The owner's words: "数值内核还用fortran" (the numerical kernels stay in Fortran).

- **Primary users / consumers**: the fork owner's research runs.
- **Business goal**: replace the Fortran execution environment and the driver above the time-stepping spine with C++17 while every forward experiment keeps producing the outputs of the pure-Fortran reference.
- **Lifecycle**: years; the port ends in a clean cutover that deletes the ported Fortran sources.

## Domain Language

Canonical terms and their prohibited aliases live in `openspec/glossary.md`. Read it before naming a domain concept; never define a term here.

## Bounded Contexts

| Context | Owns | Key terms (defined in `openspec/glossary.md`) | Forbidden logic | Integration boundary |
|---------|------|-----------|-----------------|----------------------|
| Framework (C++, `cxx/`) | process start-up, MPI topology, low-level exchanges, global sums, messages, timers, the dispatch above the time-stepping spine | Framework, Driver, Tile, Overlap, Exchange, Global sum | numerical kernels; the time loop; namelist reading; any silent fallback to the Fortran driver | a Fortran `PROGRAM` calls the C++ driver; C++ reaches `COMMON` state only through Fortran accessor routines; the interop layer itself is not designed yet |
| Kernel (Fortran, `model/` minus the driver, `pkg/`, `eesupp/inc`, every source in an `*_ad_diff.list`) | dynamics, solvers, advection and diffusion, physics packages, the time-stepping spine, parameter reading | Kernel, Time-stepping spine | changes to numerics; process control | called by the driver, Fortran today and C++ after cutover |
| Legacy driver and execution environment (Fortran: the port set that `make census` prints) | the reference behavior of everything the framework replaces; the adjoint path | Driver, Reference build | new features | the oracle source; the C++ path may call and link it where that is reasonable; deleted at clean cutover |
| Oracle (`verification/`, `scripts/oracle/`) | experiments, the reference output, the comparison | Experiment, Reference output, Oracle pin, Monitor statistics, Pickup | edits that make a candidate pass | `make compare`, executed on the verification cluster |

## Core Invariants

- For every experiment in scope, candidate and reference run trees have the same regular files by relative path, excluding `.gitignore` and `prepare_run.log`. Skip symlinks. Compare each file byte for byte by default. Compare all lines of standard output and error, allowing only timing and build identity values to differ in matching fields at the same position. Compare NetCDF content exactly except for the values of three required root attributes, `build_user`, `build_host` and `build_date`.
- The reference output comes from the oracle pin, built and run on the same cluster node class and in the same job as the candidate. `verification/*/results/output.txt` is not the standard answer.
- Kernel numerics do not change. Fortran under `model/`, `eesupp/`, `pkg/` and everything under `verification/` stays byte-identical to the oracle pin, except allowlisted interop glue.
- The model is never built or run on the local machine, and a verdict is always bound to a commit.
- The Fortran driver is deleted only when every forward experiment in scope passes with the hybrid build, adjoint builds work under the C++ driver, and the owner approves.
- A source listed in any `*_ad_diff.list` is Kernel: the AD tools need it as Fortran, so it is never ported and never deleted. Parameter reading (`ini_parms.F`, `set_parms.F`, `packages_boot.F`, `eeset_parms.F`) is Kernel by the owner's decision.
- The program entry is a Fortran `PROGRAM` compiled with the experiment's flags: gfortran applies its run-time options there.
- Scope includes the 55 forward experiments and their secondary inputs in applicable single-process, MPI and OpenMP modes. The coupled experiment `cpl_aim+ocn` runs only in coupled mode. Its coupler executable stays pure Fortran.
- Until that deletion, the Fortran driver generates the reference output, serves adjoint builds, and may be called and linked by the C++ path where that is reasonable (owner's decision, 2026-12-22).

## Public Interfaces and Contracts

| Interface | Contract source | Backward compatibility rule | Test seam |
|-----------|-----------------|-----------------------------|-----------|
| Runtime input files (`data`, `data.pkg`, `eedata`, package namelists, binary inputs) | `verification/<experiment>/input/` | read unchanged by the hybrid build | `make compare` |
| Compile-time configuration (`SIZE.h`, CPP option headers, `packages.conf`) | `verification/<experiment>/code/` | honored unchanged | `make compare` |
| Standard output and error (`output.txt`, `STDOUT.*`, `STDERR.*`, `stderr.txt`) | reference output | full text including `%MON`, except timing and build identity values | `make compare` |
| NetCDF files (`.nc`) | reference output | same dimensions, variables, types, shapes, attributes and data. Only the values of the required root attributes `build_user`, `build_host` and `build_date` may differ | `make compare` |
| Regular files throughout the run tree | reference output | byte-identical by default, with the exceptions in Core Invariants | `make compare` |
| `tools/genmake2`, optfiles, `verification/testreport` | upstream | keep working for pure-Fortran and adjoint builds | review-only: no command covers them yet |

## Forbidden Logic & Irreversible Operations

| Rule | Scope | Why |
|------|-------|-----|
| No force-push, no `--no-verify` | every branch | they bypass every block-level guard |
| No push, PR or issue to the upstream MITgcm repository | all remotes | this is a private research fork of a public project |
| No direct commit to `master` | agents | changes land through reviewed PRs |
| No third-party dependency without the owner's approval | `cxx/` | a dependency binds portability and the build to it |
| No edit to the reference, the pin, the allowlist or the comparator to make a candidate pass | Oracle context | it replaces the standard answer with the candidate's |
| No deletion of Fortran driver or `eesupp/` files before the cutover preconditions hold | Legacy driver context | irreversible for the oracle source and the adjoint path |

## Open Terminology Questions

| Question | Why it matters | Candidate terms | Owner |
|----------|----------------|-----------------|-------|
| Which word names the tile border region in C++ identifiers? | the Fortran source says overlap (`OLx`, `OLy`); HPC usage says halo | Overlap, Halo | fork owner |
