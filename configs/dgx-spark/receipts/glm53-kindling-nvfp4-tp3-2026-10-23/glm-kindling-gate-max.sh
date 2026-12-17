#!/bin/bash
# kindling NVFP4 TP=3 at Reasoning Effort: Max (= full thinking, the fair match for TensorFold thinking-on 91/87). Same seeds/flags as the gate.
export PATH=$HOME/.local/bin:$PATH TOOL_EVAL_BASE_URL=http://10.10.0.1:8888
M=GLM-5.3-Flash-EXL3; S="--seed 42 --temperature 1.0 --top-p 0.95 --timeout 600"; K="--backend-kwargs {\"chat_template_kwargs\":{\"reasoning_effort\":\"max\"}}"
cd ~/runs
echo "== $(date) tool-eval hardmode max";  tool-eval-bench run --model $M --hardmode-only $S $K
echo "== $(date) tool-eval full max";      tool-eval-bench run --model $M $S $K
echo "== $(date) MAX GATE DONE"
