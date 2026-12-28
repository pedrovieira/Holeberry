import argparse
import os
import sys
import time
from concurrent.futures import ThreadPoolExecutor

import test_command


def positive_int(text):
    try:
        value = int(text)
    except ValueError:
        raise argparse.ArgumentTypeError("must be an integer") from None
    if value < 1:
        raise argparse.ArgumentTypeError("must be 1 or more")
    return value


def parse_args(argv):
    parser = argparse.ArgumentParser(
        description="Run the holeberry command suite against one binary."
    )
    parser.add_argument("binary", help="path to the holeberry test binary")
    parser.add_argument(
        "--arch",
        choices=("arm64", "x86_64"),
        default=None,
        help="run the binary with arch -<arch>",
    )
    parser.add_argument(
        "-k",
        dest="filter_text",
        default=None,
        metavar="TEXT",
        help="run only cases whose name or file contains TEXT",
    )
    parser.add_argument(
        "--jobs",
        type=positive_int,
        default=8,
        metavar="N",
        help="number of cases to run at once (default 8, minimum 1)",
    )
    return parser.parse_args(argv)


def run_one_case(binary, arch, case, access_helper):
    try:
        return test_command.run_case(binary, arch, case, access_helper)
    except Exception as exc:  # noqa: BLE001
        return {
            "name": case["name"],
            "file": case.get("_file", ""),
            "passed": False,
            "messages": [f"runner error: {type(exc).__name__}: {exc}"],
            "elapsed": 0.0,
        }


def main(argv):
    options = parse_args(argv)
    binary = options.binary
    if os.path.exists(binary):
        binary = os.path.abspath(binary)
    cases = test_command.load_cases(options.filter_text)
    if not cases:
        print("No cases matched.", file=sys.stderr)
        return 1
    access_helper = test_command.AccessHelper()
    start = time.monotonic()
    passed = 0
    failed = 0
    try:
        try:
            executor = ThreadPoolExecutor(max_workers=options.jobs)
            try:
                futures = []
                for case in cases:
                    futures.append(
                        executor.submit(
                            run_one_case,
                            binary,
                            options.arch,
                            case,
                            access_helper,
                        )
                    )
                for index in range(len(cases)):
                    case = cases[index]
                    result = futures[index].result()
                    elapsed = result["elapsed"]
                    if result["passed"]:
                        passed += 1
                        print("PASS {} ({:.2f}s)".format(case["name"], elapsed))
                    else:
                        failed += 1
                        print("FAIL {} ({:.2f}s)".format(case["name"], elapsed))
                        for message in result["messages"]:
                            for line in message.splitlines():
                                print("    " + line)
            finally:
                executor.shutdown(wait=True, cancel_futures=True)
        except KeyboardInterrupt:
            print("Interrupted.", file=sys.stderr)
            return 130
    finally:
        access_helper.cleanup()
    total = time.monotonic() - start
    print()
    print(
        f"{len(cases)} cases: {passed} passed, {failed} failed in {total:.2f}s"
    )
    if failed:
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
