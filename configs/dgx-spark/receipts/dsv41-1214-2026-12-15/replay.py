#!/usr/bin/env python3
"""Run one benchmark script of this directory behind a relay, with a memory watcher on both nodes.

  UPSTREAM=http://<server>:<port> RECIPE_DIR=<recipe checkout> python3 replay.py recheck-2026-12-16/run.sh

- Relay: the script uses $URL. The relay sends /tokenize calls one at a time (a burst stopped the server).
- Watcher: one sample each second from each node. No work starts before both nodes report. The run stops
  with exit 3 when a node is below MIN_MIB or its samples are older than MAX_AGE seconds. The relay then
  sends no more requests, and the VulcanBench sandboxes of this run are removed.
- Limits: only the four gBench scripts, and only one replay at a time on this client. It does not see a
  replay that another client starts. A change of NODES must name both nodes of the server in UPSTREAM.
- Output: each run gets a new directory in RUNS. The script finds it in $RUN_DIR.
"""
import fcntl, http.client, http.server, os, signal, subprocess, sys, tempfile, threading, time, urllib.parse

E = os.environ.get
MIN_MIB, MAX_AGE, START_WAIT = int(E("MIN_MIB", "3000")), float(E("MAX_AGE", "5")), float(E("START_WAIT", "30"))
NODES = dict(n.split("=") for n in E("NODES", "gn100=dgx@10.10.0.2,gx10=dgx@10.10.2.2").split(","))
SAMPLE = "while :; do awk '/MemAvail/{print int($2/1024)}' /proc/meminfo || exit; sleep 1; done"
HERE = os.path.dirname(os.path.realpath(__file__))
SCRIPTS = [os.path.join(HERE, s) for s in ("run-benchmarks.sh", "recheck-2026-12-16/run.sh", "pool1m-2026-12-16/run.sh", "v1.4.1-2026-12-16/relay/run.sh")]


def relay(upstream, stop):
    up, one = urllib.parse.urlsplit(upstream), threading.Lock()

    class H(http.server.BaseHTTPRequestHandler):
        def log_message(self, *a): pass

        def forward(self):
            body = self.rfile.read(int(self.headers.get("Content-Length") or 0))
            if stop.is_set(): return self.send_error(503, "replay stopped")  # also for a request that waited for the lock
            c = http.client.HTTPConnection(up.hostname, up.port, timeout=3600)
            c.request(self.command, self.path, body or None, {k: v for k, v in self.headers.items() if k.lower() in ("content-type", "accept", "authorization")})
            r = c.getresponse()
            self.send_response(r.status); self.send_header("Content-Type", r.getheader("Content-Type") or "application/json"); self.end_headers()
            while d := r.read1(65536): self.wfile.write(d); self.wfile.flush()
            c.close()

        def do_GET(self):
            if self.path.startswith("/tokenize"):
                with one: self.forward()
            else: self.forward()
        do_POST = do_GET

    s = http.server.ThreadingHTTPServer(("127.0.0.1", 0), H)
    threading.Thread(target=s.serve_forever, daemon=True).start()
    return f"http://127.0.0.1:{s.server_port}"


def remove_sandboxes(run):
    """VulcanBench starts detached containers, so a signal to the job does not stop them. Their workspace is in the run directory."""
    def docker(*a): return subprocess.run(["docker", *a], stdout=subprocess.PIPE, text=True, timeout=60).stdout
    try:
        if ids := docker("ps", "-aq").split():
            found = docker("inspect", "--format", "{{.Id}}{{range .Mounts}} {{.Source}}{{end}}", *ids).splitlines()
            if mine := [l.split()[0] for l in found if f" {os.path.realpath(run)}/" in l]: docker("rm", "-f", *mine)
    except (OSError, subprocess.TimeoutExpired) as e: print("sandbox cleanup failed:", e, file=sys.stderr)


def main():
    if len(sys.argv) != 2 or not E("UPSTREAM"): print(__doc__, file=sys.stderr); return 2
    script = os.path.realpath(sys.argv[1])
    if script not in SCRIPTS: print("replay.py runs only:", *SCRIPTS, sep="\n  ", file=sys.stderr); return 2
    if len(NODES) != 2 or len(set(NODES.values())) != 2: print("NODES must name two different nodes.", file=sys.stderr); return 2
    lock = open(os.path.expanduser("~/.dsv41-replay.lock"), "a")  # held until this process ends
    try: fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError: print("Another replay is running.", file=sys.stderr); return 2
    runs = E("RUNS", os.path.expanduser("~/runs")); os.makedirs(runs, exist_ok=True)
    run = tempfile.mkdtemp(prefix=time.strftime("dsv41-replay-%Y%m%d-%H%M%S-"), dir=runs); print("run directory:", run, flush=True)
    last, faults, children, stop, log = {}, [], [], threading.Event(), open(run + "/mem1s.log", "w", buffering=1)

    def spawn(cmd, **k): p = subprocess.Popen(cmd, start_new_session=True, **k); children.append(p); return p

    def read(node, p):
        for line in p.stdout:
            if line.strip().isdigit():
                now, v = time.monotonic(), int(line)
                if v < MIN_MIB: faults.append(f"low memory {node}={v} MiB")
                if node in last and now - last[node][0] > MAX_AGE: faults.append(f"no new samples from {node}")
                last[node] = (now, v); log.write(f"{time.strftime('%FT%T')} {node} {v}\n")

    def problem():
        if faults: return faults[0]
        for n in NODES:
            if n not in last: return f"no samples from {n}"
            if time.monotonic() - last[n][0] > MAX_AGE: return f"no new samples from {n}"

    def abort(why):
        stop.set()
        line = f"{time.strftime('%FT%T%z')} ABORT {why}"; print(line, flush=True)
        with open(run + "/steps.log", "a") as f: f.write(line + "\n")
        return 3

    for s in (signal.SIGTERM, signal.SIGHUP): signal.signal(s, lambda *a: sys.exit(143))
    try:
        for n, target in NODES.items():
            p = spawn(["ssh", "-n", "-o", "BatchMode=yes", "-o", "ConnectTimeout=10", "-o", "ServerAliveInterval=5", target, SAMPLE], stdout=subprocess.PIPE, text=True)
            threading.Thread(target=read, args=(n, p), daemon=True).start()
        end = time.monotonic() + START_WAIT
        while len(last) < len(NODES) and time.monotonic() < end: time.sleep(0.1)
        if why := problem(): return abort("before start: " + why)
        job = spawn(["bash", script], env=dict(os.environ, URL=relay(E("UPSTREAM"), stop), RUN_DIR=run, REPLAY_PID=str(os.getpid())), cwd=run, stdin=subprocess.DEVNULL)
        while True:
            ended = job.poll() is not None  # before the check, so a fault at the end of the job counts
            if why := problem(): return abort(why)
            if ended: return job.returncode
            time.sleep(0.5)
    finally:
        stop.set()
        for sig in (signal.SIGTERM, signal.SIGKILL):
            for p in children:
                try: os.killpg(p.pid, sig)
                except ProcessLookupError: pass
            time.sleep(1)
        remove_sandboxes(run)


if __name__ == "__main__": sys.exit(main())
