#!/usr/bin/env python3
"""Stream selected Xcode diagnostics, preserve first errors, bound owned processes."""
import argparse
import collections
import os
import pathlib
import queue
import re
import signal
import subprocess
import sys
import threading
import time

INTERESTING = re.compile(r"STOREKIT_|PASS:|error:|fatal error:|warning:|Test Case|Test Suite|Testing started|Executed [0-9]+ tests?|\*\* (?:BUILD|TEST|TEST BUILD) (?:SUCCEEDED|FAILED) \*\*|Timed out|timed out|Failed to|IDETestOperationsObserverDebug|Testing failed|Testing cancelled", re.I)

def run(stage, timeout, log, command):
    print(f"STOREKIT_STAGE {stage}.begin timeout={timeout}s", flush=True)
    start=time.monotonic()
    # No detached sessions or daemon. The MCP runner retains process ancestry.
    proc=subprocess.Popen(command, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                          text=True, encoding="utf-8", errors="replace", bufsize=1)
    lines=queue.Queue()
    def read():
        try:
            for line in proc.stdout:
                lines.put(line)
        finally:
            lines.put(None)
    reader=threading.Thread(target=read, daemon=True)
    reader.start()
    tail=collections.deque(maxlen=35)
    timed_out=False
    eof=False
    try:
        with open(log,"w",encoding="utf-8") as out:
            while not eof:
                remaining=timeout-(time.monotonic()-start)
                if remaining<=0:
                    timed_out=True
                    break
                try:
                    line=lines.get(timeout=min(1,remaining))
                except queue.Empty:
                    continue
                if line is None:
                    eof=True
                else:
                    out.write(line)
                    tail.append(line)
                    if INTERESTING.search(line):
                        print(line.rstrip(),flush=True)
            if not timed_out:
                try:
                    rc=proc.wait(timeout=max(0.1,timeout-(time.monotonic()-start)))
                except subprocess.TimeoutExpired:
                    timed_out=True
    finally:
        if proc.poll() is None:
            # Signal only the exact child we launched. Never kill broad Xcode services.
            proc.terminate()
            try:
                proc.wait(timeout=12)
            except subprocess.TimeoutExpired:
                proc.kill()
                proc.wait(timeout=8)
    if timed_out:
        print(f"STOREKIT_STAGE {stage}.timeout elapsed={time.monotonic()-start:.1f}s; not a transaction verdict",flush=True)
        rc=124
    if rc:
        print(f"STOREKIT_STAGE {stage}.failed exit={rc}; last output:",flush=True)
        for line in tail: print(line.rstrip(),flush=True)
    else:
        print(f"STOREKIT_STAGE {stage}.passed elapsed={time.monotonic()-start:.1f}s",flush=True)
    return rc

def main():
    parser=argparse.ArgumentParser()
    parser.add_argument("stage")
    parser.add_argument("timeout",type=int)
    parser.add_argument("log",type=pathlib.Path)
    parser.add_argument("command",nargs=argparse.REMAINDER)
    args=parser.parse_args()
    if not args.command or args.timeout<=0: raise SystemExit(2)
    sys.exit(run(args.stage,args.timeout,args.log,args.command))
if __name__=="__main__":
    main()
