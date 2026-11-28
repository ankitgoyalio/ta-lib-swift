#!/usr/bin/env python3
"""Compare the Swift candle API against pinned predicate and candle settings fixtures."""

import argparse
import json
from pathlib import Path
import re
import subprocess
import tempfile


PATTERN_CASE = re.compile(
    r'pb_reset\(\);\s*(build_\w+)\(\);\s*e\s*=\s*pb_check_mcdc(_p)?\('
    r'"(CDL\w+)",\s*TA_\w+,\s*(?:([0-9.]+),\s*)?(cond_\w+)\)'
)
CONFIRMING_PATTERNS = {"CDLHIKKAKE", "CDLHIKKAKEMOD"}


def compile_reference(upstream, library, functions, work):
    regtest = upstream / "src/tools/ta_regtest"
    candles = regtest / "ta_test_func"
    source = (candles / "test_candlestick.c").read_text()
    builders = {}
    for builder, parameterized, name, penetration, condition in PATTERN_CASE.findall(source):
        macro = "CANDLE_PENETRATION_SCENARIO" if parameterized else "CANDLE_SCENARIO"
        arguments = [name, builder, *([penetration] if penetration else []), condition]
        builders[name] = f"    {macro}({', '.join(arguments)});\n"

    registration = work / "candle_scenarios.inc"
    registration.write_text("".join(builders[function] for function in functions))
    executable = work / "candle_scenarios"
    include = [upstream / "include", upstream / "src/ta_common", upstream / "src/ta_func",
               regtest, candles, work]
    subprocess.run([
        "cc", "-O2", "-ffp-contract=off", "-ffunction-sections", "-fdata-sections", "-Wl,-dead_strip",
        *(f"-I{directory}" for directory in include),
        Path(__file__).with_name("candle_scenarios.c"), library, "-o", executable,
    ], check=True)
    confirmations = sorted(CONFIRMING_PATTERNS.intersection(functions))
    return subprocess.check_output([executable, *confirmations], text=True).splitlines()


def request(server, method, params):
    server.stdin.write(json.dumps({"method": method, "params": params}) + "\n")
    server.stdin.flush()
    return json.loads(server.stdout.readline())


def compare(server, reference, functions):
    current = None
    checked = dict.fromkeys(functions, 0)
    streams = dict.fromkeys(functions, 0)
    metadata = set()
    stream = None
    lines = []
    for line in reference:
        kind, _, data = line.partition(" ")
        if kind == "CANDLE_STREAM_END":
            function = current["function"]
            actual = request(server, "candle_scenario_stream", {
                "funcName": function,
                "candleSettings": stream["settings"],
                "candleScenario": lines,
                "gen_n": stream["count"],
            })
            if actual.get("ok") != 1 or actual.get("legs") != 1:
                raise ValueError(f"{function} settings row {streams[function]} streaming mismatch: {actual}")
            streams[function] += 1
            stream = None
        elif kind == "CANDLE_STREAM":
            stream = json.loads(data)
            lines = []
        elif stream is not None:
            lines.append(line)
        elif kind == "CANDLE_METADATA":
            expected = json.loads(data)
            function = expected["identifier"]
            actual = request(server, "candle_scenario_metadata", {"funcName": function})
            if actual != expected:
                raise ValueError(f"{function} metadata: {actual}, expected {expected}")
            metadata.add(function)
        elif kind == "CANDLE_INPUT":
            current = json.loads(data)
        elif kind == "CANDLE_CASE":
            case = json.loads(data)
            function = current["function"]
            params = {
                "funcName": function,
                **{key: value for key, value in current.items() if key != "function"},
                "candleSettings": case["settings"],
                "startIdx": case["start"],
                "endIdx": case["end"],
            }
            actual = request(server, f"TA_{function}", params)
            expected = case["values"]
            if (actual.get("retCode"), actual.get("outBegIdx"), actual.get("outNBElement")) != (
                0, case["offset"], len(expected)
            ) or actual.get("outInteger") != expected:
                values = actual.get("outInteger", [])
                mismatch = next((
                    case["offset"] + i for i, (got, want) in enumerate(zip(values, expected))
                    if got != want
                ), None)
                head = {key: value for key, value in actual.items() if key != "outInteger"}
                raise ValueError(f"{function} case {checked[function]} batch mismatch at bar {mismatch}: {head}")
            lookback = request(server, "abstract_get_lookback", {
                "funcName": function,
                "candleSettings": case["settings"],
            })
            if lookback.get("lookback") != case["lookback"]:
                raise ValueError(f"{function} case {checked[function]} lookback: {lookback}, expected {case['lookback']}")
            if lookback.get("displayShift") != case["shift"]:
                raise ValueError(f"{function} case {checked[function]} Display Shift: {lookback}, expected {case['shift']}")
            checked[function] += 1

    tape_counts = {name: 2 if name in CONFIRMING_PATTERNS else 1 for name in functions}
    if metadata != set(functions):
        raise ValueError(f"Incomplete candle metadata coverage: {metadata}")
    if any(count != 10 * tape_counts[name] for name, count in checked.items()):
        raise ValueError(f"Incomplete candle settings coverage: {checked}")
    if any(count != (0 if name == "CDLDOJI" else 5 * tape_counts[name]) for name, count in streams.items()):
        raise ValueError(f"Incomplete candle stream settings coverage: {streams}")
    print(
        f"Passed {sum(checked.values())} batch, Lookback and Display Shift legs and {sum(streams.values())} "
        f"stream legs on pinned predicate tapes, plus metadata for {len(functions)} candlestick patterns"
    )


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("upstream", type=Path)
    parser.add_argument("library", type=Path)
    parser.add_argument("swift_server", type=Path)
    parser.add_argument("functions", nargs="+")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="ta-candle-scenarios-") as work:
        reference = compile_reference(args.upstream, args.library, args.functions, Path(work))
    with subprocess.Popen(
        [args.swift_server], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True
    ) as server:
        try:
            compare(server, reference, args.functions)
        finally:
            server.stdin.close()


if __name__ == "__main__":
    main()
