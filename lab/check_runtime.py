"""Measure isolated backend readiness and peak RSS; no UI or live bot."""
import json
import os
from pathlib import Path
import resource
import socket
import statistics
import subprocess
import sys
import tempfile
import time
import urllib.request

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))

def worker(flag):
    from lab.benchmark_envelopes import fixture
    import recap_reroll as recap
    raw = fixture(60)
    for _ in range(5):
        recap.pcm_envelopes(raw)
    # On macOS ru_maxrss is bytes. Self and child peaks are separate,
    # not simultaneous whole-application memory measurements.
    print(json.dumps({"python_peak_mib": round(resource.getrusage(resource.RUSAGE_SELF).ru_maxrss / 1048576, 2),
                      "child_peak_mib": round(resource.getrusage(resource.RUSAGE_CHILDREN).ru_maxrss / 1048576, 2)}))


def free_port():
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        return sock.getsockname()[1]


def readiness(flag):
    with tempfile.TemporaryDirectory(prefix="momentum-lab-boot-") as data:
        port = free_port()
        env = dict(os.environ, MOMENTUM_DATA=data, MOMENTUM_LAB_BLOOD=flag)
        start = time.perf_counter()
        proc = subprocess.Popen([sys.executable, str(ROOT / "momentum.py"), "--port", str(port),
                                 "--no-bot"], env=env, stdout=subprocess.DEVNULL,
                                stderr=subprocess.DEVNULL)
        try:
            while time.perf_counter() - start < 8:
                if proc.poll() is not None:
                    raise RuntimeError("The isolated backend stopped early")
                try:
                    with urllib.request.urlopen(f"http://127.0.0.1:{port}/health", timeout=.2) as res:
                        if res.status == 200:
                            return 1000 * (time.perf_counter() - start)
                except OSError:
                    time.sleep(.005)
            raise TimeoutError("Backend readiness exceeded 8 seconds")
        finally:
            proc.terminate()
            try:
                proc.wait(timeout=3)
            except subprocess.TimeoutExpired:
                proc.kill()
                proc.wait()


if __name__ == "__main__":
    if len(sys.argv) > 1:
        worker(sys.argv[1])
    else:
        results = {}
        for flag, label in (("0", "python"), ("1", "blood_opt_in")):
            env = dict(os.environ, MOMENTUM_LAB_BLOOD=flag)
            mem = json.loads(subprocess.check_output([sys.executable, __file__, flag], env=env))
            times = [readiness(flag) for _ in range(5)]
            results[label] = {**mem, "backend_ready_ms": round(statistics.median(times), 2)}
        print(json.dumps(results, indent=2))
