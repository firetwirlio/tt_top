# ttsky26d-psu: single entry point. The build server and agents only call make targets.
# Targets are listed in docs/repo-structure.md. A target that isn't built yet fails with
# "NOT IMPLEMENTED: <target>"; it never passes silently.

SHELL := /bin/bash
.SHELLFLAGS := -eu -o pipefail -c
.DEFAULT_GOAL := help

PY    ?= python3
IMAGE := $(shell sed -n 's/^IIC_OSIC_TOOLS_IMAGE=//p' env/versions.txt)
PDK   := $(shell sed -n 's/^PDK=//p' env/versions.txt)

# EDA steps run in the pinned container (the image's default PDK is not sky130, so PDK is
# passed in). USE_CONTAINER=0 uses host tools for lint (host GHDL, Python).
USE_CONTAINER ?= 1
ifeq ($(USE_CONTAINER),1)
CTR := docker run --rm -u $(shell id -u):$(shell id -g) -e PDK=$(PDK) \
       -v $(CURDIR):/foss/designs/ttsky26d-psu -w /foss/designs/ttsky26d-psu $(IMAGE) --skip
else
CTR :=
endif

RUNNER := $(PY) verif/runner/run.py

.PHONY: help setup check-env lint regmap quick full decisions-log harden export precheck fpga-bringup fpga-uart hil

# Design to harden: a directory under layout/digital/ (the TT top cell by default).
DESIGN ?= tt_um_cdbn_psu

help: ## List targets
	@grep -E '^[a-zA-Z_-]+:.*## ' $(MAKEFILE_LIST) | sed -E 's/:.*## /\t/' | expand -t 16
	@echo "Not implemented yet: $(NOT_IMPLEMENTED)"

setup: ## Submodules, git hooks, environment check
	scripts/setup.sh

check-env: ## Verify tool versions against env/versions.txt (host + container)
	scripts/check_env.sh
	$(CTR) scripts/check_env.sh --container

lint: ## VHDL analyze (GHDL), SV parse, Python/shell/Tcl syntax
ifeq ($(USE_CONTAINER),1)
	$(CTR) env LINT_SCOPE=container scripts/lint.sh
	LINT_SCOPE=host scripts/lint.sh
else
	scripts/lint.sh
endif

# Run the independent SAR interface timing probe with host GHDL.
GHDL ?= ghdl
.PHONY: sar-settling
sar-settling: ## Sweep the SAR data-to-DONE timing at 50 MHz
ifeq ($(USE_CONTAINER),1)
	$(CTR) make USE_CONTAINER=0 sar-settling
else
	mkdir -p build/sar-settling
	cd build/sar-settling && "$(GHDL)" -a --std=08 ../../rtl/regmap/gen/regmap_pkg.vhd \
	    ../../rtl/src/sync2/sync2.vhd ../../rtl/src/sar_if/sar_if.vhd ../../verif/sar_if/tb_sar_settling.vhd \
	    ../../verif/sar_if/tb_sar_rearm.vhd
	cd build/sar-settling && "$(GHDL)" -e --std=08 tb_sar_settling
	set -o pipefail; cd build/sar-settling && for skew in 1000 1100; do \
	    "$(GHDL)" -r --std=08 tb_sar_settling -gsettle_ps=$$skew --assert-level=error || exit 1; \
	done | sed 's/^.*(report note): \(@@CHECK .*\)$$/\1/'
	cd build/sar-settling && "$(GHDL)" -e --std=08 tb_sar_rearm
	set -o pipefail; cd build/sar-settling && for timeout in 54 64 65; do \
	    "$(GHDL)" -r --std=08 tb_sar_rearm -gtimeout_clks=$$timeout --assert-level=error || exit 1; \
	done | sed 's/^.*(report note): \(@@CHECK .*\)$$/\1/'
endif

.PHONY: sar-ownership
sar-ownership: ## Prove a published SAR code has a post-launch DONE edge
ifeq ($(USE_CONTAINER),1)
	$(CTR) make USE_CONTAINER=0 sar-ownership
else
	mkdir -p build/sar-ownership
	cd build/sar-ownership && "$(GHDL)" --synth --std=08 --out=verilog \
	    ../../rtl/regmap/gen/regmap_pkg.vhd ../../rtl/src/sync2/sync2.vhd \
	    ../../rtl/src/sar_if/sar_if.vhd -e sar_if > dut.v
	cd build/sar-ownership && yosys -Q -q -l proof.log -s ../../verif/sar_if/ownership.ys
	@echo "@@CHECK sar_if.post_launch_done PASS"
endif

regmap: ## Regenerate regmap views from regmap.yaml; fail if they differ from git
	$(PY) scripts/regmap_gen.py
	@if ! git diff --quiet -- rtl/regmap/gen || [ -n "$$(git ls-files --others --exclude-standard rtl/regmap/gen)" ]; then \
	    git status --short -- rtl/regmap/gen; \
	    echo "regmap: generated files differ from git; commit rtl/regmap/gen with regmap.yaml" >&2; exit 1; fi

quick: ## Fast sim-point subset (dev loop, agents)
	$(RUNNER) --set quick

full: ## Every sim point in verif/simpoints.yaml (the PR gate); records check counts
	$(RUNNER) --set full --record

.PHONY: prove-gate-commands
prove-gate-commands: ## Prove the gate interlock and asynchronous shutdown commands at the top pins
	$(CTR) verif/gate_safety/prove.sh

.PHONY: sar-pex
sar-pex: ## Extract the shipped SAR GDS and check ADC conversions on SKY130A
	$(CTR) $(PY) analog/sim/sar/replay.py $(SAR_PEX_ARGS)

harden: ## LibreLane run for DESIGN (default: TT top cell); VHDL -> Verilog first
	$(CTR) scripts/harden.sh $(DESIGN)

export: ## Dry-run TT export of DESIGN into build/export (EXPORT_TO_TT=1 writes tt/; human gate)
	scripts/export.sh $(DESIGN)

precheck: ## TT precheck (pinned tt-support-tools) on build/export
	$(CTR) scripts/precheck.sh $(DESIGN)

decisions-log: ## Regenerate docs/decisions/LOG.md from the D-files
	$(PY) scripts/decisions_log.py

VIVADO := vivado -mode batch -nojournal -notrace
FPGA_OUT := build/fpga

fpga-bringup: ## SCU35 blink test: build the bitstream, program over JTAG, check DONE
	mkdir -p $(FPGA_OUT)/bringup
	$(VIVADO) -log $(FPGA_OUT)/bringup/build.log -source fpga/build.tcl \
	    -tclargs blink_top $(FPGA_OUT)/bringup fpga/xdc/scu35_bringup.xdc fpga/bringup/blink_top.vhd
	$(VIVADO) -log $(FPGA_OUT)/bringup/program.log -source fpga/program.tcl \
	    -tclargs $(FPGA_OUT)/bringup/blink_top.pdi

UART_SRCS := fpga/uart/uart_rx.vhd fpga/uart/uart_tx.vhd fpga/uart/byte_fifo.vhd

fpga-uart: ## SCU35 UART loopback: build, program, echo test on all three USB-UART ports
	mkdir -p $(FPGA_OUT)/uart
	$(VIVADO) -log $(FPGA_OUT)/uart/build.log -source fpga/build.tcl \
	    -tclargs uart_loop_top $(FPGA_OUT)/uart fpga/xdc/scu35_bringup.xdc fpga/xdc/scu35_uart.xdc \
	    $(UART_SRCS) fpga/bringup/uart_loop_top.vhd
	$(VIVADO) -log $(FPGA_OUT)/uart/program.log -source fpga/program.tcl \
	    -tclargs $(FPGA_OUT)/uart/uart_loop_top.pdi
	$(PY) hil/host/uart_loopback.py

HIL_SRCS := $(UART_SRCS) fpga/uart/uart_bridge.vhd hil/plant_rtl/buckboost_plant.vhd \
            fpga/hil/gate_gen.vhd fpga/hil/hil_core.vhd fpga/hil/hil_top.vhd

hil: ## FPGA HIL: xsim reference run, build + program the SCU35, run scenarios, score
	fpga/hil/tb/run_hil_core_tb.sh
	mkdir -p $(FPGA_OUT)/hil
	$(VIVADO) -log $(FPGA_OUT)/hil/build.log -source fpga/build.tcl \
	    -tclargs hil_top $(FPGA_OUT)/hil fpga/xdc/scu35_bringup.xdc fpga/xdc/scu35_uart.xdc \
	    $(HIL_SRCS)
	$(VIVADO) -log $(FPGA_OUT)/hil/program.log -source fpga/program.tcl \
	    -tclargs $(FPGA_OUT)/hil/hil_top.pdi
	$(PY) hil/host/run_harness.py board --sim build/hil_core_tb

# --- not built yet ---------------------------------------------------------------
NOT_IMPLEMENTED := sim-rtl sim-hil sim-analog sim-corners gl-sim sta drc lvs pex \
                   sim-post fpga dashboard context

.PHONY: $(NOT_IMPLEMENTED)
$(NOT_IMPLEMENTED):
	@echo "NOT IMPLEMENTED: $@" >&2; exit 1

.PHONY: test-host-supervisor
test-host-supervisor: ## Exercise host supervision over SPI on the synthesized core
	$(CTR) fw/tests/run.sh

.PHONY: test-boost-loop
test-boost-loop: ## Exercise the reference control loop over SPI through the switching plant
	$(CTR) hil/model/tests/boost_loop/run.sh
