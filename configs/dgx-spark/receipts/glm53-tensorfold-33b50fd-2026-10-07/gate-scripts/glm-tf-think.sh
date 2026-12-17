#!/bin/bash
export PATH=$HOME/.local/bin:$PATH TOOL_EVAL_BASE_URL=http://10.10.0.1:8888
M=GLM-5.3-Flash-EXL3
S="--seed 42 --temperature 1.0 --top-p 0.95 --timeout 900 --backend-kwargs {\"max_tokens\":32768,\"reasoning_effort\":\"high\"}"
echo "== $(date) tool-eval full think-on"; tool-eval-bench run --model $M $S
echo "== $(date) tool-eval hardmode think-on"; tool-eval-bench run --model $M --hardmode-only $S
echo "== $(date) THINK DONE"
