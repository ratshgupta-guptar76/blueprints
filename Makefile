MAKEFILE_DIR := $(shell dirname $(realpath $(firstword $(MAKEFILE_LIST))))

SCL := gf180mcu_as_sc_mcu7t3v3

# --- RTL sources ---------------------------------
RTL_MODULES := \
    dcim_pkg row_decoder shift_reg col_adder weight_load stream_out \
    adder_tree act_shift_chain lane_shift_accum shift_accum \
    dcim_array control_fsm sram_write_port dcim_top

RTL_SOURCES := $(addprefix $(MAKEFILE_DIR)/src/,$(addsuffix .sv,$(RTL_MODULES)))
RTL_SOURCES += $(MAKEFILE_DIR)/ip/sram_32x8_9T/vh/sram_32x8_9T.v
MUTATION_READY := $(patsubst $(MUTATION_DIR)/%.txt,%,$(wildcard $(MUTATION_DIR)/*.txt))

# --- Project paths -------------------------------
COCOTB_DIR     := $(MAKEFILE_DIR)/cocotb
RESULTS_DIR    := $(COCOTB_DIR)/results
SIM_BUILD_DIR  := $(COCOTB_DIR)/sim_build
COV_DIR        := $(COCOTB_DIR)/cov_annotated
MUTATION_DIR   := $(MAKEFILE_DIR)/scripts/mutation/tables


# --- Simulation configuration --------------------
SIM                ?= icarus
VERILATOR_COVERAGE ?= 1
export SIM

ifeq ($(COCOTB_FUNC_RUN),1)

# --- Unit under test -----------------------------
FUNC      ?= row_decoder
SIM_BUILD ?= $(SIM_BUILD_DIR)/$(FUNC)
COV_FILE  := $(SIM_BUILD)/coverage.dat
export COV_FILE

# --- cocotb entry points -------------------------
TOPLEVEL_LANG       ?= verilog
TOPLEVEL            := $(FUNC)
COCOTB_TEST_MODULES := functional.$(FUNC)_tb
VERILOG_SOURCES     += $(RTL_SOURCES)

# --- cocotb environment --------------------------
WAVES               ?= 1
COCOTB_RESULTS_FILE ?= $(RESULTS_DIR)/$(FUNC).xml
export WAVES
export COCOTB_RESULTS_FILE
export PYTHONPATH := $(COCOTB_DIR):$(PYTHONPATH)

# --- Simulator arguments -------------------------
ifeq ($(SIM),verilator)
    COMPILE_ARGS += --trace-fst --trace-structs

    ifeq ($(VERILATOR_COVERAGE),1)
        COMPILE_ARGS += --coverage-line --coverage-user
        SIM_ARGS     += +verilator+coverage+file+$(COV_FILE)
        SIM_ARGS     += --trace
    endif

endif

ifeq ($(SIM),icarus)
    COMPILE_ARGS += -g2012
endif

include $(shell cocotb-config --makefiles)/Makefile.sim

else

TOP = chip_top
CORE = A07_dcim_top

PDK_ROOT ?= $(MAKEFILE_DIR)/gf180mcu
PDK ?= gf180mcuD
PDK_TAG ?= 1.8.0

# gf180mcu_as_sc_mcu7t3v3 (the SCL this project builds with, see SCL above)
# isn't part of wafer-space/gf180mcu -- it's a separate application-specific
# library. Pinned to the exact commit this project has been validated against.
AS_SCL_REPO ?= https://github.com/AvalonSemiconductors/gf180mcu_as_sc_mcu7t3v3.git
AS_SCL_COMMIT ?= c35a86ac394e548c3de37e43a579fd770f1842a6

AVAILABLE_SLOTS = 1x1 0p5x1 1x0p5 0p5x0p5 workshop
DEFAULT_SLOT = workshop

FUNCTIONAL_TESTS := $(patsubst $(COCOTB_DIR)/functional/%_tb.py,%,\
                      $(wildcard $(COCOTB_DIR)/functional/*_tb.py))

# Slot can be any of AVAILABLE_SLOTS
SLOT ?= $(DEFAULT_SLOT)

ifeq ($(SLOT),default)
    SLOT = $(DEFAULT_SLOT)
endif

ifeq ($(filter $(SLOT),$(AVAILABLE_SLOTS)),)
    $(error $(SLOT) does not exist in AVAILABLE_SLOTS: $(AVAILABLE_SLOTS))
endif

ifneq ($(func-sim),)
    .DEFAULT_GOAL := func-sim
else ifneq ($(func-mut),)
    .DEFAULT_GOAL := func-mut
else ifneq ($(func),)
    .DEFAULT_GOAL := func
else
    .DEFAULT_GOAL := help
endif

help: ## Show this help message
	@echo 'Usage: make [target]'
	@echo ''
	@echo 'Available targets:'
	@grep -E '^[a-zA-Z_-]+:.*?## .*$$' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*?## "}; {printf "  %-20s %s\n", $$1, $$2}'
.PHONY: help

all: librelane ## Build the project (runs LibreLane)
.PHONY: all

clone-pdk: ## Clone the GF180MCU PDK repository (plus the gf180mcu_as_sc_mcu7t3v3 SCL)
	rm -rf $(MAKEFILE_DIR)/gf180mcu
	git clone https://github.com/wafer-space/gf180mcu.git $(MAKEFILE_DIR)/gf180mcu --depth 1 --branch ${PDK_TAG}
	rm -rf $(MAKEFILE_DIR)/.as_scl_tmp
	git init -q $(MAKEFILE_DIR)/.as_scl_tmp
	git -C $(MAKEFILE_DIR)/.as_scl_tmp remote add origin ${AS_SCL_REPO}
	git -C $(MAKEFILE_DIR)/.as_scl_tmp fetch --depth 1 origin ${AS_SCL_COMMIT}
	git -C $(MAKEFILE_DIR)/.as_scl_tmp checkout -q FETCH_HEAD
	mkdir -p $(MAKEFILE_DIR)/gf180mcu/gf180mcuD/libs.ref $(MAKEFILE_DIR)/gf180mcu/gf180mcuD/libs.tech/librelane
	cp -r $(MAKEFILE_DIR)/.as_scl_tmp/pdk/libs.ref/gf180mcu_as_sc_mcu7t3v3 $(MAKEFILE_DIR)/gf180mcu/gf180mcuD/libs.ref/
	cp -r $(MAKEFILE_DIR)/.as_scl_tmp/pdk/libs.tech/librelane/gf180mcu_as_sc_mcu7t3v3 $(MAKEFILE_DIR)/gf180mcu/gf180mcuD/libs.tech/librelane/
	rm -rf $(MAKEFILE_DIR)/.as_scl_tmp
.PHONY: clone-pdk

librelane: ## Run LibreLane flow (synthesis, PnR, verification)
	STD_CELL_LIBRARY=${SCL} librelane librelane/slots/slot_${SLOT}.yaml librelane/config.yaml --save-views-to $(MAKEFILE_DIR)/final --pdk ${PDK} --pdk-root ${PDK_ROOT} --manual-pdk
.PHONY: librelane

librelane-nodrc: ## Run LibreLane flow without DRC checks
	librelane librelane/slots/slot_${SLOT}.yaml librelane/config.yaml --save-views-to $(MAKEFILE_DIR)/final --pdk ${PDK} --pdk-root ${PDK_ROOT} --manual-pdk --skip KLayout.Antenna --skip KLayout.DRC --skip Magic.DRC
.PHONY: librelane-nodrc

librelane-klayoutdrc: ## Run LibreLane flow without magic DRC checks
	librelane librelane/slots/slot_${SLOT}.yaml librelane/config.yaml --save-views-to $(MAKEFILE_DIR)/final --pdk ${PDK} --pdk-root ${PDK_ROOT} --manual-pdk --skip Magic.DRC
.PHONY: librelane-klayoutdrc

librelane-magicdrc: ## Run LibreLane flow without KLayout DRC checks
	librelane librelane/slots/slot_${SLOT}.yaml librelane/config.yaml --save-views-to $(MAKEFILE_DIR)/final --pdk ${PDK} --pdk-root ${PDK_ROOT} --manual-pdk --skip KLayout.DRC
.PHONY: librelane-magicdrc

librelane-openroad: ## Open the last run in OpenROAD
	librelane librelane/slots/slot_${SLOT}.yaml librelane/config.yaml --pdk ${PDK} --pdk-root ${PDK_ROOT} --manual-pdk --last-run --flow OpenInOpenROAD
.PHONY: librelane-openroad

librelane-klayout: ## Open the last run in KLayout
	librelane librelane/slots/slot_${SLOT}.yaml librelane/config.yaml --pdk ${PDK} --pdk-root ${PDK_ROOT} --manual-pdk --last-run --flow OpenInKLayout
.PHONY: librelane-klayout

librelane-padring: ## Only create the padring
	PDK_ROOT=${PDK_ROOT} PDK=${PDK} python3 scripts/flow/padring.py librelane/slots/slot_${SLOT}.yaml librelane/config.yaml
.PHONY: librelane-padring

lint: ## Lint RTL sources with Verilator
	verilator --lint-only -Wall --top-module dcim_top $(RTL_SOURCES)
.PHONY: lint

sim: ## Run RTL simulation with cocotb
	cd $(COCOTB_DIR) && PDK_ROOT=${PDK_ROOT} PDK=${PDK} SLOT=${SLOT} python3 chip_top_tb.py
.PHONY: sim

func: ## Run a functional cocotb test with func=<module name>
	@if [ -z "$(func)" ]; then echo "Usage: make func=<module name>"; exit 2; fi
	@mkdir -p $(RESULTS_DIR) $(SIM_BUILD_DIR)
	@rm -f $(COCOTB_DIR)/dump.fst
	@status=0; \
	$(MAKE) -C $(COCOTB_DIR) -f $(MAKEFILE_DIR)/Makefile \
		COCOTB_FUNC_RUN=1 \
		FUNC=$(func) \
		SIM_BUILD=$(SIM_BUILD_DIR)/$(func) \
		VERILATOR_COVERAGE=$(VERILATOR_COVERAGE) \
		sim || status=$$?; \
	if [ -f "$(COCOTB_DIR)/dump.fst" ]; then \
		mv $(COCOTB_DIR)/dump.fst $(SIM_BUILD_DIR)/$(func)/$(func).fst; \
		echo "Waveform relocated to: $(SIM_BUILD_DIR)/$(func)/$(func).fst"; \
	fi; \
	exit $$status
ifeq ($(VERILATOR_COVERAGE),1)
	@mkdir -p $(COV_DIR)/$(func)
	@if [ -f "$(SIM_BUILD_DIR)/$(func)/coverage.dat" ]; then \
		echo ; \
		echo "====================================="; \
		echo "Coverage report - $(func)"; \
		echo "====================================="; \
		verilator_coverage \
			--annotate $(COV_DIR)/$(func) \
			--annotate-min 1 \
			$(SIM_BUILD_DIR)/$(func)/coverage.dat; \
	else \
		echo "Warning: No coverage.dat found in $(SIM_BUILD_DIR)/$(func)/"; \
	fi
endif
.PHONY: func

func-sim: ## View functional cocotb waveforms in Surfer
	@if [ -z "$(func-sim)" ]; then echo "Usage: make func-sim=<module name>"; exit 2; fi
	@w=$(SIM_BUILD_DIR)/$(func-sim)/$(func-sim).fst; \
	if [ ! -f "$$w" ]; then echo "No waveform for $(func-sim). Run: make func=$(func-sim)"; exit 2; fi; \
	surfer -s $(COCOTB_DIR)/surfer/$(func-sim).surf.ron $$w

func-all: ## Run all functional cocotb tests
	@if [ -z "$(FUNCTIONAL_TESTS)" ]; then \
		echo "ERROR: no testbenches found in $(COCOTB_DIR)/functional/"; exit 2; fi
	@failed=""; \
	for test in $(FUNCTIONAL_TESTS); do \
		echo "=== $$test ==="; \
		$(MAKE) --no-print-directory -f $(MAKEFILE_DIR)/Makefile func=$$test || failed="$$failed $$test"; \
	done; \
	echo ""; \
	if [ -n "$$failed" ]; then echo "FAILED:$$failed"; exit 1; \
	else echo "All $(words $(FUNCTIONAL_TESTS)) functional tests passed."; fi
.PHONY: func-all

func-mut: ## Run functional + mutation for one module with func-mut=<module>
	@if [ -z "$(func-mut)" ]; then echo "Usage: make func-mut=<module name>"; exit 2; fi
	@m="$(func-mut)"; \
	if [ ! -f "$(COCOTB_DIR)/functional/$${m}_tb.py" ]; then \
		echo "ERROR: no testbench functional/$${m}_tb.py"; exit 2; fi; \
	if [ ! -f "$(MUTATION_DIR)/$${m}.txt" ]; then \
		echo "ERROR: no mutation table scripts/mutation/tables/$${m}.txt"; exit 2; fi; \
	echo "=== func-mut: $$m ==="; \
	status=0; \
	echo "--- functional ($$m) ---"; \
	$(MAKE) --no-print-directory -f $(MAKEFILE_DIR)/Makefile func-mut= func=$$m || status=1; \
	echo "--- mutation ($$m) ---"; \
	( cd $(MAKEFILE_DIR) && MAKEFLAGS= ./scripts/mutation/mutate.sh $$m ) || status=1; \
	echo ""; \
	if [ $$status -eq 0 ]; then echo "func-mut $$m: PASS"; \
	else echo "func-mut $$m: FAIL"; fi; \
	exit $$status
.PHONY: func-mut

func-mut-all: ## Run functional + mutation for every module with both a tb and a mutation table
	@modules=$$(ls $(MUTATION_DIR)/*.txt 2>/dev/null | sed 's|.*/||; s|\.txt$$||'); \
	if [ -z "$$modules" ]; then \
		echo "ERROR: no mutation tables in $(MUTATION_DIR)/"; exit 2; fi; \
	failed=""; passed=""; \
	for m in $$modules; do \
		if [ ! -f "$(COCOTB_DIR)/functional/$${m}_tb.py" ]; then \
			echo "=== $$m: SKIP (mutation table but no testbench) ==="; \
			continue; \
		fi; \
		echo "=============================================="; \
		echo "=== func-mut-all: $$m ==="; \
		echo "=============================================="; \
		mstatus=0; \
		$(MAKE) --no-print-directory -f $(MAKEFILE_DIR)/Makefile func-mut= func=$$m || mstatus=1; \
		( cd $(MAKEFILE_DIR) && MAKEFLAGS= ./scripts/mutation/mutate.sh $$m ) || mstatus=1; \
		if [ $$mstatus -eq 0 ]; then passed="$$passed $$m"; \
		else failed="$$failed $$m"; fi; \
	done; \
	echo ""; \
	echo "=============================================="; \
	echo "func-mut-all summary"; \
	echo "=============================================="; \
	echo "PASS:$$passed"; \
	if [ -n "$$failed" ]; then echo "FAIL:$$failed"; exit 1; \
	else echo "All modules passed functional + mutation."; fi
.PHONY: func-mut-all

sim-gl: ## Run gate-level simulation with cocotb (after copy-final)
	cd $(COCOTB_DIR) && GL=1 PDK_ROOT=${PDK_ROOT} PDK=${PDK} SLOT=${SLOT} python3 chip_top_tb.py
.PHONY: sim-gl

# Forced to verilator: Icarus has a confirmed event-scheduling bug on this
# netlist's zero-delay, CTS-hold-buffered flop-to-flop shift chains (wrong
# values in GL mode only; RTL mode and Verilator GL mode are both correct).
sim-gl-core: ## Run gate-level simulation for the core (A07_dcim_top) with cocotb (after librelane-core)
	cd $(COCOTB_DIR) && GL=1 SIM=verilator PDK_ROOT=${PDK_ROOT} PDK=${PDK} STD_CELL_LIBRARY=${SCL} python3 A07_dcim_top_tb.py
.PHONY: sim-gl-core

sim-view: ## View simulation waveforms in GTKWave
	gtkwave cocotb/sim_build/chip_top.fst
.PHONY: sim-view

render-core-image: ## Render an image from the final layout (after copy-final)
	mkdir -p img/
	PDK_ROOT=${PDK_ROOT} PDK=${PDK} python3 scripts/flow/lay2img.py final/gds/${CORE}.gds img/${CORE}.png --width 2048 --oversampling 4
.PHONY: copy-final

clean: ## Remove cocotb build artefacts, results and waveforms
	rm -rf $(RESULTS_DIR) $(SIM_BUILD_DIR) $(COV_DIR)
	rm -f $(COCOTB_DIR)/dump.fst $(COCOTB_DIR)/dump.vcd $(COCOTB_DIR)/results.xml
.PHONY: clean

# PYTHONPATH here makes librelane_plugin_padframe_bridge/ (in
# scripts/python/) discoverable by LibreLane's plugin loader, which
# registers Odb.AddPadframePowerBridge and the ClassicWithPadframeBridge
# flow that config_core.yaml's meta.flow now references -- see that
# package's __init__.py for why the padframe power bridge needs to be a
# real flow step (not a separate manual script run between two flow
# invocations).
librelane-core: ## Run LibreLane flow for core only (no padring)
	PYTHONPATH="$(MAKEFILE_DIR)/scripts/python:$$PYTHONPATH" STD_CELL_LIBRARY=${SCL} librelane librelane/config_core.yaml --save-views-to $(MAKEFILE_DIR)/final --pdk ${PDK} --pdk-root ${PDK_ROOT} --manual-pdk
.PHONY: librelane-core

librelane-core-pdn: ## Run LibreLane flow for core only, stopping after the PDN core ring
	PYTHONPATH="$(MAKEFILE_DIR)/scripts/python:$$PYTHONPATH" STD_CELL_LIBRARY=${SCL} librelane librelane/config_core.yaml --save-views-to $(MAKEFILE_DIR)/final --pdk ${PDK} --pdk-root ${PDK_ROOT} --manual-pdk --to OpenROAD.GeneratePDN
.PHONY: librelane-core-pdn

# librelane-openroad/-klayout above always resolve librelane/config.yaml
# (chip_top), but --last-run just grabs whichever run directory under
# librelane/runs/ is newest overall, regardless of which config produced
# it -- so after any librelane-core* run, those targets pick up a
# core-flow run and OpenROAD's OpenGUI step fails ("missing required
# input 'def'") because that run's structure doesn't match what
# config.yaml's own flow expects. These target config_core.yaml instead.
librelane-core-openroad: ## Open the last core run in OpenROAD
	PYTHONPATH="$(MAKEFILE_DIR)/scripts/python:$$PYTHONPATH" librelane librelane/config_core.yaml --pdk ${PDK} --pdk-root ${PDK_ROOT} --manual-pdk --last-run --flow OpenInOpenROAD
.PHONY: librelane-core-openroad

librelane-core-klayout: ## Open the last core run in KLayout
	PYTHONPATH="$(MAKEFILE_DIR)/scripts/python:$$PYTHONPATH" librelane librelane/config_core.yaml --pdk ${PDK} --pdk-root ${PDK_ROOT} --manual-pdk --last-run --flow OpenInKLayout
.PHONY: librelane-core-klayout

# quadrant_workshop.yaml is passed *after* config.yaml (reverse of the
# slot-based targets above) so its MACROS block -- which fully replaces
# config.yaml's MACROS key, LibreLane config merges are a shallow top-level
# replace, not a deep merge -- wins. It lives in librelane/ (not
# librelane/slots/) so being the last file on the command line doesn't
# move LibreLane's `design_dir` away from librelane/, which would break
# config.yaml's `dir::../src/...` paths. See that file's own header for
# the full floorplan rationale.
librelane-quadrant: ## Run LibreLane flow for chip_top (workshop-slot die), DCIM core confined to a 1110x1110 top-left quadrant
	STD_CELL_LIBRARY=${SCL} librelane librelane/config.yaml librelane/quadrant_workshop.yaml --save-views-to $(MAKEFILE_DIR)/final --pdk ${PDK} --pdk-root ${PDK_ROOT} --manual-pdk
.PHONY: librelane-quadrant
endif