# Golden Model for src/sram_write_port.sv

COLS: int | None = None     # Default Null values for golden_tb().
ROWS: int | None = None     # Values overwritten during actual testing.


# ---------- Golden Reference ----------
def golden_ref(state: dict, w_en: int, row_addr: int, w_buf: int, edge: str) -> dict:
    """Next state of the write port after one clock edge.

    Behaviour:
        posedge: wr_req <- w_en; if w_en: wr_data <- w_buf, wr_addr <- row_addr
        negedge: wr_en  <- wr_req

    Args:
        state (dict) : current {"wr_data", "wr_addr", "wr_req", "wr_en"}
        w_en (int)   : write request sampled at the edge
        row_addr (int): row address sampled at the edge
        w_buf (int)  : write data sampled at the edge
        edge (str)   : "pos" or "neg"

    Returns:
        dict : next state

    Raises:
        RuntimeError : If COLS/ROWS have not been set by the testbench before use.
    """
    if COLS is None or ROWS is None:
        raise RuntimeError("golden.sram_write_port.COLS/ROWS not set")

    nxt = dict(state)
    if edge == "pos":
        nxt["wr_req"] = w_en & 1
        if w_en:
            nxt["wr_data"] = w_buf & ((1 << COLS) - 1)
            nxt["wr_addr"] = row_addr & (ROWS - 1)
    elif edge == "neg":
        nxt["wr_en"] = state["wr_req"]
    else:
        raise ValueError(f"edge must be 'pos' or 'neg', got {edge!r}")
    return nxt


def reset_state() -> dict:
    return {"wr_data": 0, "wr_addr": 0, "wr_req": 0, "wr_en": 0}


def golden_tb() -> None:
    global COLS, ROWS
    COLS, ROWS = 4, 4
    s = reset_state()
    trace = []
    # cycle 0: w_en pulse with data 0xA to row 2
    for (w_en, addr, buf) in [(1, 2, 0xA), (0, 3, 0x5), (0, 3, 0x5)]:
        s = golden_ref(s, w_en, addr, buf, "pos")
        trace.append(("pos", dict(s)))
        s = golden_ref(s, w_en, addr, buf, "neg")
        trace.append(("neg", dict(s)))
    for edge, st in trace:
        print(edge, st)
    assert trace[0][1] == {"wr_data": 0xA, "wr_addr": 2, "wr_req": 1, "wr_en": 0}
    assert trace[1][1]["wr_en"] == 1          # enable follows at the negedge
    assert trace[2][1]["wr_req"] == 0 and trace[2][1]["wr_data"] == 0xA   # held, no new w_en
    assert trace[3][1]["wr_en"] == 0          # one-period pulse
    print("golden_tb: OK")


if __name__ == "__main__":
    golden_tb()
