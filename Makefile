# Makefile — the single command entry point of this fork's control plane.
# Model builds are NOT here: genmake2 generates a per-experiment Makefile inside
# verification/<experiment>/build, on the verification cluster (see AGENTS.md).
# Every guard reads its thresholds from constraints.yaml.

SHELL := /bin/bash
.DEFAULT_GOAL := check

# Pass literal arguments via the environment, never as make or shell code.
# Distinguish an omitted EXPS (all experiments) from an empty selection.
ifneq ($(origin EXPS),undefined)
override EXPS := $(value EXPS)
export EXPS
endif
override EXP := $(value EXP)
override INPUT := $(value INPUT)
override RUNMODE := $(value RUNMODE)
override REV := $(value REV)
export EXP INPUT RUNMODE REV

GUARDS := scripts/guards
PIN = $(shell python3 $(GUARDS)/constraint.py refactor_contract.oracle.pin)
GITLEAKS := gitleaks git --no-banner --no-color --redact

.PHONY: setup check precommit lint anti-drift naming naming-staged private-names \
	private-names-staged frozen glue-shadow glue-shadow-staged baseline \
	size complexity duplicate-code dead-code static tidy fmt fmt-check secrets secrets-staged \
	test test-pairing coverage test-guardrails oracle-ref compare compare-result sweep-list sweep sweep-result census census-names

# ── Setup ──────────────────────────────────────────────────────
# Check the OpenMP print fixture's toolchain before the long self-test.
define require_guard_tools
	@missing=0; for tool in cpp gfortran $(1); do \
		command -v $$tool >/dev/null 2>&1 || { echo "$@: missing tool \"$$tool\""; missing=1; }; done; \
		[ $$missing -eq 0 ] || { echo "$@: install the missing tools (uv: https://docs.astral.sh/uv/, brew install gcc cppcheck gitleaks)"; exit 1; }
	@printf 'program probe\nuse omp_lib\nend\n' | gfortran -fopenmp -fsyntax-only -x f95 - >/dev/null 2>&1 || \
		{ echo "$@: gfortran with -fopenmp is required"; exit 1; }
endef

# Activates the hooks, closes the push path to upstream, points gh at the fork,
# and fails when a tool a guard needs is missing.
setup:
	git config core.hooksPath .git-hooks
	@if git remote get-url upstream >/dev/null 2>&1; then \
		git remote set-url --push upstream DISABLED && echo "setup: push to upstream disabled"; fi
	@if command -v gh >/dev/null 2>&1 && git remote get-url origin >/dev/null 2>&1; then \
		gh repo set-default "$$(git remote get-url origin)" && echo "setup: gh default repository is origin"; \
	else echo "setup: gh or origin missing — gh default repository not set"; fi
	$(call require_guard_tools,python3 uv uvx cppcheck gitleaks)
	@[ -f .hpc.env ] || echo "setup: copy .hpc.env.example to .hpc.env to enable make oracle-ref / make compare"
	@echo "setup: done."

# ── Static guards (local and CI) ───────────────────────────────
check: naming private-names frozen glue-shadow baseline lint anti-drift static fmt-check secrets test-pairing
	@echo "check: all static guards passed."

# Fast subset run by .git-hooks/pre-commit.
precommit: naming-staged private-names-staged frozen glue-shadow-staged size dead-code secrets-staged test-pairing

lint: size complexity

anti-drift: duplicate-code dead-code

naming:
	@bash .git-hooks/check-naming.sh --since-pin

naming-staged:
	@bash .git-hooks/check-naming.sh

private-names:
	@bash $(GUARDS)/check-private-names.sh --since-pin

private-names-staged:
	@bash $(GUARDS)/check-private-names.sh

frozen:
	@bash $(GUARDS)/check-frozen.sh

glue-shadow:
	@bash $(GUARDS)/check-glue-shadow.sh

glue-shadow-staged:
	@bash $(GUARDS)/check-glue-shadow.sh --staged

baseline:
	@bash $(GUARDS)/check-baseline.sh

size:
	@bash $(GUARDS)/check-size.sh

complexity:
	@bash $(GUARDS)/check-complexity.sh

duplicate-code:
	@bash $(GUARDS)/check-duplicates.sh

dead-code:
	@bash $(GUARDS)/check-dead-code.sh

static:
	@bash $(GUARDS)/check-static.sh

tidy:
	@bash $(GUARDS)/check-tidy.sh

fmt:
	@bash $(GUARDS)/check-format.sh --fix

fmt-check:
	@bash $(GUARDS)/check-format.sh

# Commits made since the oracle pin, then tracked changes not yet committed.
secrets:
	@command -v gitleaks >/dev/null 2>&1 || { echo "secrets: required tool \"gitleaks\" not found — brew install gitleaks" >&2; exit 2; }
	@$(GITLEAKS) --log-opts="$(PIN)..HEAD" .
	@$(GITLEAKS) --pre-commit .
	@$(GITLEAKS) --pre-commit --staged .
	@echo "secrets: commits since the oracle pin and uncommitted changes scanned, no leaks."

secrets-staged:
	@command -v gitleaks >/dev/null 2>&1 || { echo "secrets: required tool \"gitleaks\" not found — brew install gitleaks" >&2; exit 2; }
	@$(GITLEAKS) --pre-commit --staged .
	@echo "secrets: staged changes scanned, no leaks."

test-pairing:
	@bash $(GUARDS)/check-test-pairing.sh

# ── C++ unit tests ─────────────────────────────────────────────
test:
	@bash $(GUARDS)/run-tests.sh

coverage:
	@bash $(GUARDS)/check-coverage.sh

# ── Guard self-proof ───────────────────────────────────────────
test-guardrails:
	$(call require_guard_tools)
	@bash scripts/test-guardrails.sh

# ── Oracle (list locally, build and compare on the cluster) ────
sweep sweep-result:
	@bash scripts/oracle/hpc.sh $@

sweep-list:
	@uv run --offline --no-project -- python scripts/oracle/sweep.py

oracle-ref:
	@bash scripts/oracle/hpc.sh ref "$$EXP" "$$INPUT" "$$RUNMODE"

compare:
	@bash scripts/oracle/hpc.sh compare "$$EXP" "$$REV" "$$INPUT" "$$RUNMODE"

compare-result:
	@bash scripts/oracle/hpc.sh result "$$EXP" "$$REV" "$$INPUT" "$$RUNMODE"

# ── Migration ──────────────────────────────────────────────────
# The source census behind migration/FEASIBILITY.md: every count it cites.
census:
	@python3 migration/census.py

# TSV: filename, originating path, port-set membership (1 = allowed).
census-names:
	@uv run --offline --no-project -- python migration/census.py --names
