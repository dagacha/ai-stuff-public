#!/usr/bin/env python3
"""Local Linux port of VulcanBench's pi harness (upstream = macOS sandbox-exec, one hardcoded Meta model).

Applied to ~/VulcanBench-main (origin/main 49a64e95). Idempotent. Changes:
  harness/agent/pi_agent.py
    - provider "local" (any model id from the operator's models.json; key env PI_LOCAL_API_KEY)
    - with --agent-container: pi runs inside a docker container (the task's sandbox image, workspace
      bind-mounted, node + pi bundle mounted read-only) instead of /usr/bin/sandbox-exec
    - VULCANBENCH_PI_THINKING overrides the --thinking value (the harness effort vocabulary has no "off")
    - the container gets NPM_CONFIG_OFFLINE=true (npx must fail fast, not wait for the registry)
    - the API key goes to docker by variable NAME only, so its value is not in the recorded argv
  harness/agent/loop.py
    - for the pi harness the agent container image is the task's sandbox image (toolchain parity with the
      native loop), not a fixed agent image
Writes the resulting diff next to this script (vulcanbench-pi-linux.patch)
This script is the source of the port; the .patch file is its output. To apply a newer version of this
script to a checkout that has an older port:  git -C ~/VulcanBench-main checkout harness/agent/pi_agent.py
harness/agent/loop.py   and then run this script again.
"""
import pathlib, subprocess, sys

ROOT = pathlib.Path.home() / "VulcanBench-main"


def sub(path, old, new, count=1):
    p = ROOT / path
    s = p.read_text()
    if new in s:
        return
    if s.count(old) != count:
        sys.exit(f"{path}: expected {count} match(es) of {old[:60]!r}, found {s.count(old)}")
    p.write_text(s.replace(old, new))


P = "harness/agent/pi_agent.py"
sub(P, "from harness.agent.cli_agents import (\n    CliAgentOutcome,",
    "from harness.agent.cli_agents import (\n    CliAgentOutcome,\n    _agent_container_argv,\n    _kill_agent_container,")
sub(P, 'CHILD_KEY_ENV = {"meta": "MUSE_API_KEY"}',
    'CHILD_KEY_ENV = {"meta": "MUSE_API_KEY", "local": "PI_LOCAL_API_KEY"}\n'
    '# Local port: provider "local" = an operator-run OpenAI-compatible server listed in models.json.\n'
    'LOCAL_KEYS = ("PI_LOCAL_API_KEY",)\n\n\n'
    'def _keys_for(model: str) -> tuple[str, ...]:\n'
    '    return LOCAL_KEYS if model.startswith("local/") else MODELS.get(model, ())')
sub(P, "        has_key = any(os.environ.get(k) for keys in MODELS.values() for k in keys)",
    "        has_key = any(\n            os.environ.get(k) for keys in (*MODELS.values(), LOCAL_KEYS) for k in keys\n        )")
sub(P, '        if agent_container:\n            raise ProviderError("Pi runs locally under the outer sandbox, not in a container")\n'
       "        if model not in MODELS:",
    "        if not _keys_for(model):")
sub(P, "        if effort is None:\n            raise ProviderError(\"Pi requires an explicit thinking level\")",
    "        effort = os.environ.get(\"VULCANBENCH_PI_THINKING\") or effort\n"
    "        if effort is None:\n            raise ProviderError(\"Pi requires an explicit thinking level\")")
sub(P, "        key = next((os.environ[k] for k in MODELS[model] if os.environ.get(k)), None)",
    "        key = next((os.environ[k] for k in _keys_for(model) if os.environ.get(k)), None)")
sub(P, "            raise ProviderError(f\"Pi needs one of {', '.join(MODELS[model])} for {model}\")",
    "            raise ProviderError(f\"Pi needs one of {', '.join(_keys_for(model))} for {model}\")")
sub(P, """        cmd = [
            "/usr/bin/sandbox-exec",
            "-f",
            str(profile_path),
            str(node),
""", """        container_name = f"vb-pi-{uuid.uuid4().hex[:12]}" if agent_container else None
        if agent_container:
            # Local Linux port: docker is the boundary. Workspace + run scratch are the only writable
            # mounts; node and the pi install are read-only; default network (the model server).
            pi_root = Path(os.environ.get("VULCANBENCH_PI_MOUNT") or cli.parents[5]).resolve()
            node_root = node.parents[1]
            child_env = {
                k: env[k]
                for k in ("PI_CODING_AGENT_DIR", "PI_OFFLINE", "TMPDIR", "TMP", "TEMP")
            }
            child_env["HOME"] = str(scratch)
            # npx/npm must fail fast instead of waiting on the registry (parity with the network-off sandbox)
            child_env["NPM_CONFIG_OFFLINE"] = "true"
            prefix = _agent_container_argv(
                agent_container,
                workspace,
                container_name,
                {scratch: str(scratch), node_root: f"{node_root}:ro", pi_root: f"{pi_root}:ro"},
                child_env,
            )
            # The API key goes by NAME only: docker reads the value from the environment of this
            # process (env= of Popen below). The value must not be in argv, which the trace records.
            prefix[-1:-1] = ["--env", CHILD_KEY_ENV[provider]]
            context = ""
        else:
            prefix = ["/usr/bin/sandbox-exec", "-f", str(profile_path)]
            context = sandbox_context(scratch)
        cmd = [
            *prefix,
            str(node),
""")
sub(P, "            sandbox_context(scratch) + prompt,\n        ]", "            context + prompt,\n        ]")
sub(P, """            execution_boundary=(
                "macOS outer sandbox;""", """            execution_boundary=(
                f"docker container ({agent_container.image}); workspace/session writes; default network; "
                "no web tools; API key in the agent environment"
                if agent_container
                else "macOS outer sandbox;""")
sub(P, """        def kill() -> None:
            with suppress(ProcessLookupError):
                os.killpg(proc.pid, signal.SIGKILL)
""", """        def kill() -> None:
            if container_name:
                _kill_agent_container(container_name)
            with suppress(ProcessLookupError):
                os.killpg(proc.pid, signal.SIGKILL)
""")

L = "harness/agent/loop.py"
sub(L, "                        image=default_agent_image(cli_adapter.harness_id),",
    "                        image=(\n"
    "                            # local pi port: run pi in the task's own sandbox image\n"
    "                            getattr(executor, \"image\", None)\n"
    "                            if cli_adapter.harness_id == \"pi\" and getattr(executor, \"image\", None)\n"
    "                            else default_agent_image(cli_adapter.harness_id)\n"
    "                        ),")

for f in (P, L):
    subprocess.run([str(ROOT / ".venv/bin/python"), "-m", "py_compile", str(ROOT / f)], check=True)
diff = subprocess.run(["git", "-C", str(ROOT), "diff", "--", P, L], capture_output=True, text=True).stdout
pathlib.Path(__file__).with_name("vulcanbench-pi-linux.patch").write_text(diff, newline="\n")
print(f"patched; diff {len(diff.splitlines())} lines")
