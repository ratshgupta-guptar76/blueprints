# ======================================================================================
# Project   : DCIM INT8 Matrix-Vector Macro (Chipathon 2026, Team A7 - Blueprints)
# File      : sram_write_port_tb.py
# Author    : R. Gupta
# Date      : Dec-12-2026
# --------------------------------------------------------------------------------------
# DUT       : sram_write_port.sv
# Type      : Sequential, mixed-edge (posedge data/address, negedge enable), async reset
# Latency   : wr_data/wr_addr 1 posedge after w_en; wr_en the following negedge
# Framework : cocotb / Icarus, Verilator
#
# DESCRIPTION
# ***********
#   Registered SRAM write port. Captures the assembled row (w_buf) and its address on
#   the rising edge where w_en is high, then raises the word-line enable (wr_en) on
#   the next falling edge for exactly one period. wr_data/wr_addr change only on
#   rising edges and wr_en only on falling edges, so the word line never switches
#   while the bitlines or the address are moving (the write race this module fixes).
#
# SPECIFICATION
# *************
#   @ negedge rst_n
#       wr_data = '0, wr_addr = '0, wr_req = 0, wr_en = 0
#   @ posedge clk
#       wr_req  <- w_en
#       if (w_en) wr_data <- w_buf, wr_addr <- row_addr
#   @ negedge clk
#       wr_en   <- wr_req
#
# PARAMETERS
# **********
#   ROWS, COLS (adopted from dcim_pkg::ROWS, dcim_pkg::COLS)
#
# --------------------------------------------------------------------------------------
# DEPENDENCIES: src/dcim_pkg.sv, src/sram_write_port.sv
#
# LIMITATIONS:  w_en is a 1-cycle pulse in the design (wfull, COLS cycles apart).
#               The random test keeps at least one idle cycle between pulses.
# --------------------------------------------------------------------------------------
# Revision History:
# Date        | Engineer      | Version  | Description
# ------------+---------------+----------+----------------------------------------------
# Dec-12-2026 | R. Gupta      | * v1.0   | Initial testbench for the registered write port
# ======================================================================================

import random

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import FallingEdge, RisingEdge, Timer

import golden.sram_write_port as ref
from golden.sram_write_port import golden_ref, reset_state

PERIOD_NS = 10


def _sample(dut) -> dict:
    return {"wr_data": int(dut.wr_data.value), "wr_addr": int(dut.wr_addr.value),
            "wr_req": int(dut.wr_req.value), "wr_en": int(dut.wr_en.value)}


async def _reset(dut) -> None:
    dut.w_en.value = 0
    dut.row_addr.value = 0
    dut.w_buf.value = 0
    dut.rst_n.value = 0
    await Timer(2, "ns")
    dut.rst_n.value = 1
    await RisingEdge(dut.clk)


def _setup(dut) -> tuple[int, int]:
    rows, cols = int(dut.ROWS.value), int(dut.COLS.value)
    ref.ROWS, ref.COLS = rows, cols
    cocotb.start_soon(Clock(dut.clk, PERIOD_NS, "ns").start())
    return rows, cols


@cocotb.test()
async def test_async_reset(dut) -> None:
    """Asynchronous reset clears every register without a clock edge.

    Method :
        > Directed

    Stimulus :
        - capture a non-zero row, wait until wr_en is high
        - drop rst_n between clock edges

    Catches :
        - a register missing from the reset branch
        - reset made synchronous, or its polarity inverted
    """
    rows, cols = _setup(dut)
    await _reset(dut)

    await FallingEdge(dut.clk)
    dut.w_en.value = 1
    dut.row_addr.value = rows - 1
    dut.w_buf.value = (1 << cols) - 1
    await RisingEdge(dut.clk)              # capture
    dut.w_en.value = 0
    await FallingEdge(dut.clk)             # wr_en rises
    await Timer(1, "ns")
    s = _sample(dut)
    assert s["wr_en"] == 1 and s["wr_data"] != 0 and s["wr_addr"] != 0, f"setup failed: {s}"

    dut.rst_n.value = 0
    await Timer(1, "ns")                   # no clock edge
    assert _sample(dut) == reset_state(), f"async reset did not clear: {_sample(dut)}"
    dut.rst_n.value = 1
    await RisingEdge(dut.clk)


@cocotb.test()
async def test_capture_and_pulse_timing(dut) -> None:
    """One request: data/address load on the posedge, wr_en is a one-period negedge pulse.

    Method :
        > Directed

    Stimulus :
        - single w_en pulse with a known row and address
        - w_buf/row_addr changed right after the capture edge (as the shifter does)

    Catches :
        - capture on the wrong edge or a cycle late
        - wr_en launched from the rising edge (would reopen the write race)
        - wr_en held for more or less than one period
        - wr_data/wr_addr following w_buf after the capture (not registered)
    """
    rows, cols = _setup(dut)
    await _reset(dut)
    data, addr = 0xA5A5A5A5 & ((1 << cols) - 1), 5 % rows

    await FallingEdge(dut.clk)
    dut.w_en.value = 1
    dut.row_addr.value = addr
    dut.w_buf.value = data
    await RisingEdge(dut.clk)                       # capture edge
    await Timer(1, "ns")
    assert int(dut.wr_data.value) == data, "wr_data not captured on the w_en posedge"
    assert int(dut.wr_addr.value) == addr, "wr_addr not captured on the w_en posedge"
    assert int(dut.wr_en.value) == 0, "wr_en rose on the rising edge (must wait for the negedge)"

    dut.w_en.value = 0
    dut.w_buf.value = (~data) & ((1 << cols) - 1)   # shifter moves on
    dut.row_addr.value = (addr + 1) % rows

    await FallingEdge(dut.clk)
    await Timer(1, "ns")
    assert int(dut.wr_en.value) == 1, "wr_en did not rise on the negedge after capture"

    await RisingEdge(dut.clk)
    await Timer(1, "ns")
    assert int(dut.wr_en.value) == 1, "wr_en dropped on a rising edge (must last one full period)"
    assert int(dut.wr_data.value) == data, "wr_data changed while wr_en was high"
    assert int(dut.wr_addr.value) == addr, "wr_addr changed while wr_en was high"

    await FallingEdge(dut.clk)
    await Timer(1, "ns")
    assert int(dut.wr_en.value) == 0, "wr_en pulse longer than one period"
    assert int(dut.wr_data.value) == data, "wr_data not held after the write"


@cocotb.test()
async def test_no_capture_without_w_en(dut) -> None:
    """With w_en low the port holds its outputs while w_buf/row_addr toggle every cycle.

    Method :
        > Directed

    Stimulus :
        - capture one row, then toggle w_buf and row_addr every cycle for 20 cycles

    Catches :
        - enable ignored (wr_data/wr_addr track w_buf/row_addr)
        - wr_en asserted without a request
    """
    rows, cols = _setup(dut)
    await _reset(dut)
    await FallingEdge(dut.clk)
    dut.w_en.value = 1
    dut.row_addr.value = 3 % rows
    dut.w_buf.value = 0x0F0F0F0F & ((1 << cols) - 1)
    await RisingEdge(dut.clk)
    dut.w_en.value = 0
    await FallingEdge(dut.clk)             # wr_en rises
    await FallingEdge(dut.clk)             # wr_en falls
    await Timer(1, "ns")                   # sample after the edge's updates settle
    held = _sample(dut)
    assert held["wr_en"] == 0
    for i in range(20):
        dut.w_buf.value = random.getrandbits(cols)
        dut.row_addr.value = random.randrange(rows)
        await RisingEdge(dut.clk)
        await Timer(1, "ns")
        s = _sample(dut)
        assert s["wr_data"] == held["wr_data"] and s["wr_addr"] == held["wr_addr"], \
            f"cycle {i}: outputs followed inputs with w_en low: {s}"
        await FallingEdge(dut.clk)
        await Timer(1, "ns")
        assert int(dut.wr_en.value) == 0, f"cycle {i}: wr_en asserted without a request"


@cocotb.test()
async def test_random_vs_golden_and_edge_discipline(dut) -> None:
    """Constrained-random requests compared to the golden model at every edge.

    Method :
        > Constrained random (1000 cycles, seeded)

    Stimulus :
        - w_en 1-cycle pulses with random gaps (>= 1 idle cycle), random data/address
        - w_buf/row_addr randomised every cycle, as the real front-end moves them

    Catches :
        - any next-state mismatch against golden.sram_write_port
        - wr_en changing on a rising edge, or wr_data/wr_addr/wr_req changing on a
          falling edge
        - wr_data/wr_addr changing while wr_en is high (the write-race invariant)
    """
    rows, cols = _setup(dut)
    random.seed(0xD1A)
    await _reset(dut)

    # align to a falling edge so inputs are always driven mid-cycle
    await FallingEdge(dut.clk)
    model = golden_ref(reset_state(), 0, 0, 0, "neg")
    await Timer(1, "ns")
    assert _sample(dut) == model, f"post-reset state {_sample(dut)}"

    gap, writes = 1, 0
    for cyc in range(1000):
        w_en = 1 if (gap >= 1 and random.random() < 0.3) else 0
        gap = 0 if w_en else gap + 1
        writes += w_en
        addr, buf = random.randrange(rows), random.getrandbits(cols)
        dut.w_en.value, dut.row_addr.value, dut.w_buf.value = w_en, addr, buf

        await RisingEdge(dut.clk)
        pre = dict(model)
        model = golden_ref(model, w_en, addr, buf, "pos")
        await Timer(1, "ns")
        got = _sample(dut)
        assert got == model, f"cycle {cyc} posedge: dut {got} != golden {model}"
        assert got["wr_en"] == pre["wr_en"], f"cycle {cyc}: wr_en changed on a rising edge"
        if pre["wr_en"]:
            assert (got["wr_data"], got["wr_addr"]) == (pre["wr_data"], pre["wr_addr"]), \
                f"cycle {cyc}: data/address changed while wr_en was high"

        await FallingEdge(dut.clk)
        pre = dict(model)
        model = golden_ref(model, w_en, addr, buf, "neg")
        await Timer(1, "ns")
        got = _sample(dut)
        assert got == model, f"cycle {cyc} negedge: dut {got} != golden {model}"
        assert (got["wr_data"], got["wr_addr"], got["wr_req"]) == \
               (pre["wr_data"], pre["wr_addr"], pre["wr_req"]), \
            f"cycle {cyc}: a posedge register changed on a falling edge"

    assert writes > 100, f"too few write requests exercised ({writes})"
