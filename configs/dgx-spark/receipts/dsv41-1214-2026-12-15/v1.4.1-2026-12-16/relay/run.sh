#!/usr/bin/env bash
# DeepSeek V4.1 Flash 1214 (TP=2, gn100+gx10, :8899), runbook set of 2026-12-11. Client: spark-head over CX7.
# Corrected after the run (PR 170 review): logs the real exit status and exits nonzero after a failed step.
# The version that made these receipts is in commit c306e8a.
# Replay: only through ../../replay.py. It must be the parent process. It sets URL and RUN_DIR, watches the memory of both nodes, and uses a new directory.
[ "${REPLAY_PID:-}" = "$PPID" ] && [ -n "${URL:-}" ] && [ -n "${RUN_DIR:-}" ] || { echo "Run this script through replay.py. See its header." >&2; exit 2; }
# The streaming test needs a checkout of the recipe at 3f1096c. It goes directly to UPSTREAM, as in the first run.
[ -f "${RECIPE_DIR:-}/tools/smoothness.py" ] && [ -f "$RECIPE_DIR/tools/served_model.py" ] || { echo "Set RECIPE_DIR to a checkout of the recipe." >&2; exit 2; }
FAILED=0
cd "$RUN_DIR" || exit 2
M=DeepSeek-V4.1-Flash-1214; CKPT=$HOME/models/dsv41-1214-tokenizer; W=/var/tmp/gbench-$USER
N=dgx@10.10.0.2
step() { # name, command...
  local n=$1; shift
  curl -sf -m 120 $URL/v1/chat/completions -H 'Content-Type: application/json' \
    -d "{\"model\":\"$M\",\"max_tokens\":4,\"messages\":[{\"role\":\"user\",\"content\":\"Reply OK\"}],\"chat_template_kwargs\":{\"enable_thinking\":false}}" >/dev/null \
    || { echo "$(date -Is) ABORT before $n: server does not answer" | tee -a steps.log; exit 1; }
  echo "$(date -Is) START $n" | tee -a steps.log
  "$@" > "$n.log" 2>&1; local rc=$?; [ $rc = 0 ] || FAILED=1
  echo "$(date -Is) END $n rc=$rc faults=$(ssh -o BatchMode=yes $N 'docker logs dsv41-1017-exl3-tf 2>&1 | grep -c -E "SharedFeedbackLost|PoolExhausted|round failed"')" | tee -a steps.log
}
gb() { PATH="$W/shim:$PATH" "$W/venv/bin/gbench" --models "$CKPT" --served-model-id $M --remote-endpoint $URL/v1 --tokenizer "$CKPT" "$@"; }
quick()  { HF_HUB_OFFLINE=1 gb --preset quick --text-only --no-stress-test --results-dir ./results-perf; }
golden() { HF_HUB_OFFLINE=1 gb --golden-only --results-dir ./results-golden --golden-tasks function_call_single identify_person \
  location_identification math_canonical multimodal_vision_landmark safety_boundary structured_json template_multi_turn \
  template_multi_turn_twin template_tool_response template_tool_response_twin tool_call_minimal translation_romance two_rivers_zurich; }
mrcr()   { GBENCH_MRCR_WINDOW=262144 gb --evals-only --evals mrcr --eval-limit 50 --eval-thinking --max-output-tokens 32768 --results-dir ./results-evals; }
te()     { TOOL_EVAL_BASE_URL=$URL $HOME/.local/share/uv/tools/tool-eval-bench/bin/tool-eval-bench run --model $M --seed 42 --temperature 1.0 --top-p 0.95 --timeout 600 "$@"; }
vb()     { ( cd ~/VulcanBench && source .venv/bin/activate && export OPENAI_BASE_URL=$URL/v1 OPENAI_API_KEY=local-dummy \
  VULCANBENCH_OPENAI_EXTRA_PAYLOAD='{"max_tokens":16000,"temperature":1.0,"top_p":0.95,"reasoning_effort":"high"}' &&
  vulcanbench run --suite $1 --model openai:$M --no-judges --fail-under 0 --output-dir "$RUN_DIR/vulcanbench" --max-concurrency 1 ); }
smooth() { python3 "$RECIPE_DIR/tools/smoothness.py" --url "$UPSTREAM" --model $M --json smoothness.json; }
step smoothness smooth
step gbench-mrcr mrcr
step gbench-quick quick
echo "$(date -Is) ALL DONE failed=$FAILED" | tee -a steps.log
exit $FAILED
