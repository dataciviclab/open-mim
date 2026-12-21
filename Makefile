# CLI toolkit del Lab. La memoria DuckDB è controllata da safe_connect
# (lab-connectors) via env DUCKDB_MEMORY_LIMIT (default 2GB); nei runner CI
# con RAM ridotta il pipeline imposta limiti conservativi.
TOOLKIT ?= toolkit
PYTHON ?= python

# Selezione anni: vuoto = tutti gli anni configurati;
# "latest" = ultimo anno configurato per ogni dataset; oppure lista
# esplicita comma-separated (es. 2024,2025).
# In CI arriva dal reusable (input `years` -> DCL_PIPELINE_YEARS).
YEARS ?= $(DCL_PIPELINE_YEARS)
STEP ?= all

# --- Layer del repo ---------------------------------------------------------
#   support/   = support dataset (anagrafica scuole)
#   datasets/  = dataset principali
#   compose/   = compose (leggono i clean dei dataset)
SUPPORT := $(shell find support -name dataset.yml 2>/dev/null | sort)
DATASETS := $(shell find datasets -name dataset.yml 2>/dev/null | sort)
COMPOSE  := $(shell find compose -name dataset.yml 2>/dev/null | sort)

SUPPORT_BATCH := .tmp/support.txt
DATASET_BATCH := .tmp/datasets.txt
COMPOSE_BATCH := .tmp/compose.txt
ALL_BATCH := .tmp/all.txt
CHECK_BATCH := .tmp/check.txt
YEAR_FLAG = $(if $(strip $(YEARS)),--years "$(strip $(YEARS))",)

# config_for(<slug>): dataset.yml di un singolo dataset/dataset compose
config_for = $(firstword $(wildcard datasets/$(1)/dataset.yml compose/$(1)/dataset.yml support/$(1)/dataset.yml))

.PHONY: seeds run run-all run-batch run-raw run-clean run-mart compose batch-all \
        check test clean clean-runs registry registry-write help FORCE

$(SUPPORT_BATCH): FORCE
	@mkdir -p .tmp
	@printf '%s\n' $(SUPPORT) > $@

$(DATASET_BATCH): FORCE
	@mkdir -p .tmp
	@printf '%s\n' $(DATASETS) > $@

$(COMPOSE_BATCH): FORCE
	@mkdir -p .tmp
	@printf '%s\n' $(COMPOSE) > $@

$(ALL_BATCH): FORCE
	@mkdir -p .tmp
	@printf '%s\n' $(DATASETS) $(COMPOSE) > $@

$(CHECK_BATCH): FORCE
	@mkdir -p .tmp
	@printf '%s\n' $(SUPPORT) $(DATASETS) $(COMPOSE) > $@

# --- Support seeds (eseguire prima dei dataset principali) ------------------

seeds: $(SUPPORT_BATCH)
	@if grep -q . $(SUPPORT_BATCH); then \
		$(TOOLKIT) run --batch $(SUPPORT_BATCH) --step all; \
	else \
		echo "Nessun support dataset"; \
	fi

# --- Dataset principali + compose -------------------------------------------

run: $(ALL_BATCH)
	@$(TOOLKIT) run --batch $(ALL_BATCH) --step all $(YEAR_FLAG)

run-all: seeds run

compose: $(COMPOSE_BATCH)
	@if grep -q . $(COMPOSE_BATCH); then \
		$(TOOLKIT) run --batch $(COMPOSE_BATCH) --step all $(YEAR_FLAG); \
	else \
		echo "Nessun compose dataset"; \
	fi

# Fasi sui singoli dataset: richiedono gli input del layer in locale
# (raw per clean, clean per mart). I compose si lanciano con `make compose`.
run-raw: $(DATASET_BATCH)
	@$(TOOLKIT) run --batch $(DATASET_BATCH) --step raw $(YEAR_FLAG)

run-clean: $(DATASET_BATCH)
	@$(TOOLKIT) run --batch $(DATASET_BATCH) --step clean $(YEAR_FLAG)

run-mart: $(DATASET_BATCH)
	@$(TOOLKIT) run --batch $(DATASET_BATCH) --step mart $(YEAR_FLAG)

# Batch selettivo: batch.txt generato dal workflow (solo i dataset toccati
# dalla PR mergiata); su schedule/dispatch la CI usa run-all.
run-batch:
	@if [ -s batch.txt ]; then \
		$(TOOLKIT) run --batch batch.txt --step $(STEP) $(YEAR_FLAG); \
	else \
		echo "Nessun dataset da processare"; \
	fi

batch-all:
	@printf '%s\n' $(DATASETS) $(COMPOSE) > batch.txt
	@echo "📦 $$(grep -c . batch.txt) dataset in batch.txt"

# Singolo dataset: make run/<slug> (compat: make run-<slug>)
run/% run-%:
	@cfg="$(call config_for,$*)"; \
	test -n "$$cfg" || { echo "❌ Dataset '$*' non trovato"; exit 1; }; \
	$(TOOLKIT) run --config "$$cfg" $(YEAR_FLAG)

status/% status-%:
	@cfg="$(call config_for,$*)"; \
	test -n "$$cfg" || { echo "❌ Dataset '$*' non trovato"; exit 1; }; \
	$(TOOLKIT) inspect runs --config "$$cfg"

# --- Validazione config -------------------------------------------------------

# Preflight aggregato su support + dataset + compose (tutti gli anni).
check: $(CHECK_BATCH)
	@if grep -q . $(CHECK_BATCH); then \
		$(TOOLKIT) run preflight --batch $(CHECK_BATCH); \
	else \
		echo "Nessuna config"; \
	fi

# --- Test ---------------------------------------------------------------------

test:
	$(PYTHON) -m pytest tests/

# --- Pulizia -----------------------------------------------------------------

clean:
	rm -rf out/data/_runs out/data/probe out/data/raw out/data/clean out/data/mart out/data/cross .tmp/ batch.txt

clean-runs:
	rm -rf out/data/_runs/

FORCE:

# --- Registry (artifact catalogo — dry-run di default) -----------------------

registry:
	$(TOOLKIT) registry build

registry-write:
	$(TOOLKIT) registry build --write

help:
	@echo "open-mim — Makefile (toolkit)"
	@echo ""
	@echo "  make check                       preflight aggregato di tutte le config"
	@echo "  make run-all                     seeds + batch dataset e compose"
	@echo "  make run                         batch dataset + compose (senza seeds)"
	@echo "  make compose                     solo compose"
	@echo "  make run-raw|run-clean|run-mart  batch dei dataset su un solo layer"
	@echo "  make run/<slug>                  pipeline di un dataset (es. run/mim-alunni-corso-eta)"
	@echo "  make status/<slug>               ultimo run e stato di un dataset"
	@echo "  make batch-all + run-batch       esecuzione selettiva da batch.txt"
	@echo "  make test                        pytest su tests/"
	@echo "  make registry | registry-write   catalogo artifact"
	@echo "  make clean | clean-runs          pulizia output / run record"
	@echo ""
	@echo "Variabili: YEARS=latest|2024,2025  STEP=all|raw|clean|mart (run-batch)"
