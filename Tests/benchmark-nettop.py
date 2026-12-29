"""Manual macOS benchmark. Only aggregate metrics leave memory."""
import resource
import statistics
import subprocess
import threading
import time


def child_cpu():
    r = resource.getrusage(resource.RUSAGE_CHILDREN)
    return r.ru_utime + r.ru_stime


def measure(intervals, stdin):
    args = ["/usr/bin/nettop", "-P", "-L", str(intervals + 1), "-s", "1",
            "-d", "-n", "-x", "-t", "external", "-t", "undefined",
            "-J", "time,bytes_in,bytes_out"]
    cpu = child_cpu()
    start = time.monotonic()
    with subprocess.Popen(args, stdin=stdin, stdout=subprocess.PIPE) as proc:
        timer = threading.Timer(intervals + 5, proc.kill)
        timer.start()
        try:
            # communicate() would close stdin early and invalidate the test.
            rows = proc.stdout.read().decode(errors="replace").splitlines()
            if proc.wait() or sum(row.startswith("time,") for row in rows) != intervals + 1:
                raise RuntimeError("nettop failed or returned incomplete samples")
        finally:
            timer.cancel()
    elapsed = time.monotonic() - start
    cost = child_cpu() - cpu
    print(f"{intervals=} pipe={stdin == subprocess.PIPE} wall={elapsed:.3f}s "
          f"cpu={cost:.3f}s core={100 * cost / elapsed:.2f}%")
    return cost


if __name__ == "__main__":
    eof, pipe = [], []
    for _ in range(3):
        eof.append(measure(1, subprocess.DEVNULL))
        pipe.append(measure(1, subprocess.PIPE))
    print(f"CPU reduction: {1 - statistics.mean(pipe) / statistics.mean(eof):.1%}")
    measure(10, subprocess.PIPE)
