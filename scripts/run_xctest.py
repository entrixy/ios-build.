#!/usr/bin/env python3
"""Stream XCTest output and bound a stalled launch separately from test runtime."""
import json
import os
from pathlib import Path
import signal
import subprocess
import threading
import time


def run_xctest(command, *, startup_timeout=300, timeout=3600, case_timeout=300, report_path=None, timeout_diagnostics=None, on_case_finished=None):
    started = threading.Event()
    last_test = []
    active_case = []
    observer_errors = []
    began = time.monotonic()
    process = subprocess.Popen(command,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,
                               text=True,errors='replace',bufsize=1,start_new_session=True)

    def consume():
        for line in process.stdout:
            print(line,end='',flush=True)
            if line.startswith(('Test Suite ', 'Test Case ')):
                last_test[:] = [line.strip()[:300]]
                started.set()
            if line.startswith('Test Case ') and line.rstrip().endswith(' started.'):
                active_case[:] = [time.monotonic(), line.strip()[:300]]
            elif line.startswith('Test Case ') and (' passed (' in line or ' failed (' in line):
                active_case.clear()
                if on_case_finished:
                    try: on_case_finished(line.strip())
                    except Exception as error: observer_errors.append(error)
            elif line.lstrip().startswith('t = ') and active_case:
                # Actual XCTest action output proves progress. Our own
                # heartbeat and application network noise do not reset this.
                active_case[0] = time.monotonic()

    reader = threading.Thread(target=consume,daemon=True)
    reader.start()

    def report(phase):
        value = dict(kind='xctest-process-progress',phase=phase,tests_started=started.is_set(),
                     elapsed_seconds=round(time.monotonic()-began,1),exit_code=process.poll(),
                     last_test=last_test[0] if last_test else None)
        if report_path:
            path = Path(report_path);path.parent.mkdir(parents=True,exist_ok=True)
            pending = path.with_suffix('.next')
            pending.write_text(json.dumps(value,indent=2)+'\n');pending.replace(path)
        return value

    def stop():
        if process.poll() is None:
            try: os.killpg(process.pid,signal.SIGTERM)
            except ProcessLookupError: pass
            except PermissionError: process.terminate()
            try: process.wait(timeout=10)
            except subprocess.TimeoutExpired:
                try: os.killpg(process.pid,signal.SIGKILL)
                except ProcessLookupError: pass
                except PermissionError: process.kill()
                process.wait(timeout=10)

    next_heartbeat = 0
    def timed_out(phase, allowance):
        # Capture the stalled app while it still exists, before terminating
        # the owned test process. Diagnostic failure cannot turn this green.
        if timeout_diagnostics:
            try: timeout_diagnostics()
            except Exception as error:
                print('Timeout diagnostics failed: '+type(error).__name__,flush=True)
        stop();report(phase)
        raise subprocess.TimeoutExpired(command,allowance)

    try:
        while process.poll() is None:
            elapsed = time.monotonic()-began
            if not started.is_set() and elapsed >= startup_timeout:
                stop();report('startup-timeout')
                print('XCTest never started a test suite; stopping this launch without replaying any scenario',flush=True)
                raise subprocess.TimeoutExpired(command,startup_timeout)
            if elapsed >= timeout:
                timed_out('runtime-timeout',timeout)
            case = active_case[:]
            if case and time.monotonic()-case[0] >= case_timeout:
                timed_out('test-case-timeout',case_timeout)
            if elapsed >= next_heartbeat:
                print('XCTest progress: '+json.dumps(report('running' if started.is_set() else 'waiting-for-first-test')),flush=True)
                next_heartbeat = elapsed+30
            time.sleep(min(0.1,max(0.01,startup_timeout/10)))
        reader.join(timeout=35)
        if process.returncode == 0 and not started.is_set():
            report('no-tests')
            raise RuntimeError('xcodebuild exited without starting a test suite')
        if process.returncode:
            report('failed')
            raise subprocess.CalledProcessError(process.returncode,command)
        if reader.is_alive():
            report('observer-timeout')
            raise RuntimeError('XCTest output/evidence observer did not finish')
        if observer_errors:
            report('observer-failed')
            raise observer_errors[0]
        report('passed')
    finally:
        stop()
        reader.join(timeout=2)
        if not reader.is_alive():
            process.stdout.close()

