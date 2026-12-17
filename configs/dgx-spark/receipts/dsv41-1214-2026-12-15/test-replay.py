"""Offline tests for replay.py and the benchmark scripts. Stubs only: no server, no SSH, no benchmark.
   python3 configs/dgx-spark/receipts/dsv41-1214-2026-12-15/test-replay.py"""
import http.server, os, pathlib, shutil, subprocess, sys, tempfile, threading, time, unittest
HERE = pathlib.Path(__file__).resolve().parent
GBENCH = ["run-benchmarks.sh", "recheck-2026-12-16/run.sh", "pool1m-2026-12-16/run.sh", "v1.4.1-2026-12-16/relay/run.sh"]
# The stub prints one sample each 0.2 s from the file named after the SSH target. No file: no samples.
SSH = '#!/bin/bash\nfor a; do case $a in dgx@*) f=$STUB/$a;; esac; done\nwhile :; do [ -s "$f" ] && cat "$f"; sleep 0.2; done\n'

# The stub lists three containers: a sandbox of this run, one of a run with a similar name, and one with no mount.
DOCKER = '''#!/bin/bash
case $1 in
  ps) echo mine; echo other; echo bare;;
  inspect) r=$(cat $STUB/run); echo "mine $r/vulcanbench/x/workspace"; echo "other $r-2/vulcanbench/x/workspace"; echo "bare ";;
  rm) echo "$@" >> $STUB/removed;;
esac
'''


class Replay(unittest.TestCase):
    def setUp(self):
        self.t = pathlib.Path(tempfile.mkdtemp()); (self.t / "bin").mkdir()
        for n, body in (("ssh", SSH), ("docker", DOCKER)): (self.t / "bin" / n).write_text(body); (self.t / "bin" / n).chmod(0o755)
        shutil.copy(HERE / "replay.py", self.t)  # replay.py accepts only the script names of its own directory
        self.node("a", 6000); self.node("b", 6000)
        self.env = dict(os.environ, STUB=str(self.t), PATH=f"{self.t}/bin:{os.environ['PATH']}", RUNS=str(self.t / "runs"), HOME=str(self.t),
                        NODES="a=dgx@a,b=dgx@b", UPSTREAM="http://127.0.0.1:9", MAX_AGE="2", START_WAIT="3")

    def node(self, n, v): (self.t / f"dgx@{n}").write_text(f"{v}\n" if v else "")

    def start(self, body, name="run-benchmarks.sh", **env):
        s = self.t / name; s.parent.mkdir(exist_ok=True); s.write_text("echo $RUN_DIR > $STUB/run; touch $STUB/started\n" + body)
        return subprocess.Popen([sys.executable, self.t / "replay.py", s], env={**self.env, **env}, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)

    def wait_started(self):
        for _ in range(60):
            if (self.t / "started").exists(): return
            time.sleep(0.1)
        self.fail("job did not start")

    def finish(self, p): out = p.communicate(timeout=20)[0]; return p.returncode, out

    def test_exit_status_and_fresh_directory(self):
        for rc in (0, 7): self.assertEqual(self.finish(self.start(f"pwd; exit {rc}"))[0], rc)
        self.assertEqual(len(list((self.t / "runs").iterdir())), 2)

    def test_needs_a_target(self):
        rc, _ = self.finish(self.start("", UPSTREAM="")); self.assertEqual(rc, 2); self.assertFalse((self.t / "started").exists())

    def test_refuses_a_script_that_ignores_the_selected_server(self):
        rc, out = self.finish(self.start("", name="vulcanbench/v3-medium.sh")); self.assertEqual(rc, 2, out); self.assertFalse((self.t / "started").exists())

    def test_needs_two_different_nodes(self):
        for nodes in ("a=dgx@a", "a=dgx@a,b=dgx@a"):
            rc, out = self.finish(self.start("", NODES=nodes)); self.assertEqual(rc, 2, out); self.assertFalse((self.t / "started").exists())

    def test_refuses_a_second_replay(self):
        p = self.start("sleep 4"); self.wait_started(); (self.t / "started").unlink()
        rc, out = self.finish(self.start("", UPSTREAM="http://127.0.0.1:10", RUNS=str(self.t / "runs2")))
        self.assertEqual(rc, 2, out); self.assertFalse((self.t / "started").exists()); self.assertEqual(self.finish(p)[0], 0)

    def test_low_sample_just_before_the_job_ends_is_an_abort(self):
        rc, out = self.finish(self.start("echo 2999 > $STUB/dgx@b; until grep -q 2999 mem1s.log; do sleep 0.01; done"))
        self.assertEqual(rc, 3, out); self.assertIn("ABORT low memory b=2999", out)

    def test_abort_drops_queued_requests(self):
        seen, release = [], threading.Event()
        class H(http.server.BaseHTTPRequestHandler):
            def log_message(s, *a): pass
            def do_POST(s): seen.append(s.path); release.wait(15); s.send_response(200); s.end_headers()
        srv = http.server.ThreadingHTTPServer(("127.0.0.1", 0), H); threading.Thread(target=srv.serve_forever, daemon=True).start()
        p = self.start("for i in 1 2; do curl -s -d x $URL/tokenize & done; sleep 1; touch $STUB/queued; sleep 30", UPSTREAM=f"http://127.0.0.1:{srv.server_port}")
        while not (self.t / "queued").exists() and p.poll() is None: time.sleep(0.05)
        self.node("b", 2999); steps = pathlib.Path((self.t / "run").read_text().strip()) / "steps.log"
        while not steps.exists() and p.poll() is None: time.sleep(0.01)
        release.set(); rc, out = self.finish(p); srv.shutdown(); self.assertEqual((rc, seen), (3, ["/tokenize"]), out)

    def test_abort_removes_only_the_sandboxes_of_this_run(self):
        p = self.start("sleep 30"); self.wait_started(); self.node("b", 2999); rc, out = self.finish(p); self.assertEqual(rc, 3, out)
        self.assertTrue((self.t / "removed").exists(), "no sandbox removed"); self.assertEqual((self.t / "removed").read_text(), "rm -f mine\n")

    def test_does_not_start_when_one_node_is_silent_or_low(self):
        for v in (None, 2999):
            self.node("b", v); rc, out = self.finish(self.start("")); self.assertEqual(rc, 3, out); self.assertFalse((self.t / "started").exists())

    def test_stops_the_job_when_one_node_goes_low_or_silent(self):
        for v in (2999, None):
            self.node("b", 6000); (self.t / "started").unlink(missing_ok=True)
            p = self.start("(sleep 5; touch $STUB/late) & sleep 30"); self.wait_started(); self.node("b", v)
            rc, out = self.finish(p); self.assertEqual(rc, 3, out); self.assertIn("ABORT", out)
        time.sleep(5); self.assertFalse((self.t / "late").exists(), "a child of the job is still alive")

    def test_relay_sends_tokenize_one_at_a_time(self):
        seen = {"/tokenize": [0, 0], "/v1/chat/completions": [0, 0]}; lock = threading.Lock()
        class H(http.server.BaseHTTPRequestHandler):
            def log_message(s, *a): pass
            def do_POST(s):
                s.rfile.read(int(s.headers["Content-Length"])); c = seen[s.path]
                with lock: c[0] += 1; c[1] = max(c)
                time.sleep(0.2)
                with lock: c[0] -= 1
                s.send_response(200); s.end_headers(); s.wfile.write(b"ok")
        srv = http.server.ThreadingHTTPServer(("127.0.0.1", 0), H); threading.Thread(target=srv.serve_forever, daemon=True).start()
        job = 'for p in tokenize v1/chat/completions; do for i in 1 2 3 4; do curl -sf -d x $URL/$p & P="$P $!"; done; wait $P; done'
        rc, out = self.finish(self.start(job, UPSTREAM=f"http://127.0.0.1:{srv.server_port}")); srv.shutdown()
        self.assertEqual((rc, seen["/tokenize"][1]), (0, 1), out); self.assertGreater(seen["/v1/chat/completions"][1], 1)

    def test_gbench_scripts_refuse_to_run_alone(self):
        env = {k: v for k, v in self.env.items() if k not in ("URL", "RUN_DIR", "UPSTREAM")}
        (self.t / "bin/curl").write_text("#!/bin/sh\nexit 7\n"); (self.t / "bin/curl").chmod(0o755)  # never reach a real server
        ready = dict(URL="http://127.0.0.1:9", RUN_DIR=str(self.t), RECIPE_DIR=str(self.t)); (self.t / "tools").mkdir()
        for n in ("smoothness.py", "served_model.py"): (self.t / "tools" / n).touch()
        for f in GBENCH:
            for extra in ({}, ready, dict(ready, REPLAY_PID="1")):
                p = subprocess.run(["bash", HERE / f], env={**env, **extra}, capture_output=True, text=True, timeout=20)
                self.assertEqual(p.returncode, 2, f); self.assertIn("replay.py", p.stderr, f)

    def test_streaming_tool_is_checked_before_any_work(self):
        p = subprocess.run(["bash", HERE / GBENCH[3]], env=dict(self.env, URL="http://127.0.0.1:9", RUN_DIR=str(self.t), REPLAY_PID=str(os.getpid())), capture_output=True, text=True, timeout=20)
        self.assertEqual(p.returncode, 2); self.assertIn("RECIPE_DIR", p.stderr); self.assertFalse((self.t / "steps.log").exists())

    def test_vulcanbench_fails_on_an_incomplete_run(self):
        for f in HERE.rglob("*.sh"):
            for l in f.read_text().splitlines():
                if "vulcanbench run" in l: self.assertIn("--fail-under 0", l, f)
        for f in GBENCH: self.assertIn('--output-dir "$RUN_DIR/vulcanbench"', (HERE / f).read_text(), f)  # replay.py finds the sandboxes by this path


if __name__ == "__main__": unittest.main()
