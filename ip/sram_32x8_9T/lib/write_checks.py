"""Write-port timing checks shared by gen_lib.py and gen_bitcell_lib.py.

The checks constrain WBL/WBLB against the falling edge of WL. Values were
measured on the extracted 32x8 array (ngspice, tt/ss/ff), not guessed:

- A cell already takes the new bitline value when WL is still high 0.2 ns
  after WBL/WBLB flip (ideal 0.2 ns edges). With 0.5 ns edges and WBLB
  lagging WBL by 0.25 ns, the first corruption is at 0.4 ns (tt) and
  0.5 ns (ss). HOLD = +0.25 ns requires the data to stay put 0.25 ns after
  WL falls, which leaves about 0.45 ns of margin to the first measured
  corruption.
- A full write completes within 0.6 ns (tt) / 0.8 ns (ss) of the bitlines
  settling. SETUP = 1.5 ns gives about 2x margin.

Without these checks STA cannot see a WBL change racing the WL fall. It did
not, in the Sep 2026 signoff run, while the real overlap was up to 1.8 ns.
"""

WRITE_HOLD_NS = 0.25
WRITE_SETUP_NS = 1.5


def write_wl_checks(f, ind, related):
    """Emit hold_falling/setup_falling checks of the enclosing pin against `related`."""
    for ttype, val in (("hold_falling", WRITE_HOLD_NS), ("setup_falling", WRITE_SETUP_NS)):
        f.write(f'{ind}timing () {{\n')
        f.write(f'{ind}  related_pin : "{related}";\n')
        f.write(f'{ind}  timing_type : {ttype};\n')
        f.write(f'{ind}  rise_constraint (scalar) {{ values("{val}"); }}\n')
        f.write(f'{ind}  fall_constraint (scalar) {{ values("{val}"); }}\n')
        f.write(f'{ind}}}\n')
