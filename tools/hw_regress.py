#!/usr/bin/env python3
"""Load each design on the real card, run its test, and write down what happened.

    python3 tools/hw_regress.py --target <jtag-target>              # every design with a bitstream
    python3 tools/hw_regress.py --target <jtag-target> 01 05 06     # some of them
    python3 tools/hw_regress.py --list

The target is the string that tools/jtag_scan.tcl prints. Bitstreams are taken from
--bits (default output_release/, which tools/release.py fills), so what is tested here is
byte for byte what a release contains; the record holds each file's SHA-256.

For every design the PC first lets go of the card (driver unloaded, PCIe endpoint removed),
because reconfiguring an FPGA under a live driver can take the machine down. Only the
volatile configuration memory is written, never the flash. Unloading drivers and rescanning
the bus need sudo without a password prompt.

Needs vivado on PATH, or --vivado.
"""
import argparse
import datetime
import hashlib
import json
from pathlib import Path
import platform
import re
import subprocess
import sys
import time

REPO = Path(__file__).resolve().parents[1]
HOST = REPO / "host"
BRINGUP = HOST / "pcie_bringup.sh"


def tcl(script, *args):
    """A check that Vivado runs over JTAG. {target} and {ltx} are filled in later."""
    return ["{vivado}", "-nojournal", "-nolog", "-notrace", "-mode", "batch",
            "-source", str(REPO / "tools" / script), "-tclargs", "{target}", *args]


def python(*args):
    return [sys.executable, *args]


# pcie: the test talks to the card through the XDMA driver, so the PC must enumerate it.
DESIGNS = {
    "00_clk_probe": dict(pcie=False, checks=[tcl("check_clk_probe.tcl", "{ltx}")]),
    "01_golden_pcie": dict(pcie=True, checks=[python("-m", "pytest", "-q", "-s", "-p", "no:cacheprovider", "tests")]),
    "02_ddr4_cal": dict(pcie=False, checks=[tcl("check_ddr4_bist.tcl", "{ltx}"), tcl("check_ddr4_cal.tcl")]),
    "03_qsfp_ibert": dict(pcie=False, checks=[tcl("check_ibert.tcl", "{ltx}")]),
    "04_pcie_ddr4": dict(pcie=True, checks=[python("test_pcie_ddr4.py")]),
    "05_pcie_stream": dict(pcie=True, checks=[python("test_pcie_stream.py")]),
    "06_board_mgmt": dict(pcie=True, checks=[python("test_board_mgmt.py")]),
}

# Lines worth keeping in the record, out of everything the tools print.
EVIDENCE = re.compile(r"^(PASS|FAIL|RESULT|PROBE|LINK|NOTE|All \d|MIG_|errors_cap|\d+ passed|\d+ failed|(bram|uram): )")


def sh(command, timeout, cwd=HOST):
    """Run, never raise. Returns (exit code, output); a timeout is exit code 124."""
    try:
        done = subprocess.run(command, cwd=cwd, text=True, timeout=timeout,
                              stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        return done.returncode, done.stdout
    except subprocess.TimeoutExpired as late:
        text = late.stdout or ""
        return 124, (text.decode() if isinstance(text, bytes) else text) + f"\nFAIL: no end after {timeout} s"


def find(bits, name):
    bit = bits / f"{name}.bit"
    return bit if bit.is_file() else None


def link():
    """Negotiated PCIe link, as sysfs reports it for the first Xilinx endpoint."""
    for device in sorted(Path("/sys/bus/pci/devices").glob("*")):
        if (device / "vendor").read_text().strip() == "0x10ee":
            def read(name):
                return (device / name).read_text().strip()
            return f"{read('current_link_speed')} x{read('current_link_width')} of x{read('max_link_width')}"
    return None


def run(name, bit, args):
    spec, ltx = DESIGNS[name], bit.with_suffix(".ltx")
    fill = {"vivado": args.vivado, "target": args.target, "ltx": str(ltx)}
    record = {"design": name, "bitstream": bit.name, "sha256": hashlib.sha256(bit.read_bytes()).hexdigest(),
              "started": datetime.datetime.now().astimezone().isoformat(timespec="seconds"), "evidence": []}
    begin = time.monotonic()

    def step(label, command, timeout):
        code, output = sh(command, timeout)
        lines = [line.strip() for line in output.splitlines()]
        record["evidence"] += [line for line in lines if EVIDENCE.match(line)]
        if code:
            record["failed_step"], record["tail"] = label, lines[-15:]
        return not code

    good = (step("detach", [str(BRINGUP), "detach"], 60)
            and step("program", [args.vivado, "-nojournal", "-nolog", "-notrace", "-mode", "batch", "-source",
                                 str(REPO / "tools/program.tcl"), "-tclargs", args.target, str(bit)], 300))
    if good and spec["pcie"]:
        good = step("attach", [str(BRINGUP), "attach"], 180)
        record["pcie_link"] = link()
    for command in spec["checks"]:
        good = good and step(Path(command[1] if len(command) < 9 else command[7]).name,
                             [part.format(**fill) for part in command], args.timeout)
    record["result"] = "PASS" if good else "FAIL"
    record["seconds"] = round(time.monotonic() - begin, 1)
    return record


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("designs", nargs="*", help="numbers or names; default: all that have a bitstream")
    parser.add_argument("--target", help="JTAG target from tools/jtag_scan.tcl")
    parser.add_argument("--bits", type=Path, default=REPO / "output_release", help="directory with <design>.bit and .ltx")
    parser.add_argument("--out", type=Path, default=REPO / "output_regress", help="where the record goes")
    parser.add_argument("--vivado", default="vivado")
    parser.add_argument("--timeout", type=int, default=300, help="seconds for one test")
    parser.add_argument("--list", action="store_true", help="show the designs and whether they are built")
    args = parser.parse_args()

    names = [n for n in DESIGNS if not args.designs or any(n == d or n.startswith(d + "_") for d in args.designs)]
    if args.list:
        for name in names:
            print(f"{name:16} {'ready' if find(args.bits, name) else 'no bitstream in ' + str(args.bits)}")
        return 0
    if not args.target:
        parser.error("--target is required; on a machine with two cables the first one may be the wrong board")
    if args.designs and len(names) < len(set(args.designs)):
        parser.error(f"unknown design in {args.designs}; known: {', '.join(DESIGNS)}")

    records = []
    for name in names:
        bit = find(args.bits, name)
        missing = f"no bitstream in {args.bits}" if not bit else None
        if missing:
            records.append({"design": name, "result": "NOT RUN", "evidence": [missing]})
            print(f"{name:16} NOT RUN  {missing}", flush=True)
            continue
        record = run(name, bit, args)
        records.append(record)
        print(f"{name:16} {record['result']:7}  {record['seconds']:.0f} s  {record.get('pcie_link') or ''}", flush=True)
        for line in record["evidence"] if record["result"] == "PASS" else record.get("tail", []):
            print(f"    {line}", flush=True)

    commit = subprocess.run(["git", "describe", "--always", "--dirty"], cwd=REPO, text=True, capture_output=True).stdout.strip()
    args.out.mkdir(parents=True, exist_ok=True)
    path = args.out / f"{datetime.datetime.now():%Y%m%d-%H%M%S}.json"
    path.write_text(json.dumps({"commit": commit, "kernel": platform.release(), "records": records}, indent=1) + "\n")
    print(f"record: {path}")
    return any(record["result"] != "PASS" for record in records)


if __name__ == "__main__":
    sys.exit(main())
