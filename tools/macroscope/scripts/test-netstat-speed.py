#!/usr/bin/env python3
"""Measure netstat invocation speed for different flag combinations."""
import time
import subprocess

commands = [
    ['netstat', '-ib'],
    ['netstat', '-nib'],
    ['netstat', '-i'],
    ['netstat', '-s'],
]

for cmd in commands:
    times = []
    for i in range(3):
        t = time.time()
        result = subprocess.run(cmd, capture_output=True, text=True)
        elapsed = time.time() - t
        times.append(elapsed)
    avg = sum(times) / len(times)
    print(f"{' '.join(cmd):20s} avg={avg:.3f}s min={min(times):.3f}s max={max(times):.3f}s exit={result.returncode}")