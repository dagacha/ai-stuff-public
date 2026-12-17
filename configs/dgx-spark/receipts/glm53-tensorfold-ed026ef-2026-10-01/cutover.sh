#!/bin/bash
# Flip the GLM endpoint on the head (:8888) between backends.
#   cutover.sh tensorfold   stop vLLM TP3 (head+gx10+gn100), start TensorFold on gn100+gx10, proxy head:8888 -> gn100:8888
#   cutover.sh vllm         stop TensorFold + proxy, restart vLLM TP3 on the head
#   cutover.sh status
set -euo pipefail
VLLM=~/GLM-5.3-Flash-EXL3-2x-DGX-Sparks
TF_HEAD=dgx@10.10.0.2
TF_DIR=GLM-5.3-Flash-EXL3-2x-DGX-Sparks-TensorFold
case "${1:-status}" in
  tensorfold)
    echo "== stopping vLLM TP3"; (cd $VLLM && ./stop.sh) || true
    docker rm -f glm-proxy >/dev/null 2>&1 || true
    echo "== starting TensorFold on gn100 (+gx10)"
    ssh -o BatchMode=yes $TF_HEAD "cd ~/$TF_DIR && ./start.sh ${TF_ARGS:---max-tokens 65536}" 
    echo "== proxy head:8888 -> gn100:8888"; ~/glm-proxy/run.sh 8888 http://10.10.0.2:8888
    sleep 2; curl -s -o /dev/null -w 'head :8888 health %{http_code}\n' http://127.0.0.1:8888/health ;;
  vllm)
    echo "== stopping proxy + TensorFold"; docker rm -f glm-proxy >/dev/null 2>&1 || true
    ssh -o BatchMode=yes $TF_HEAD "cd ~/$TF_DIR && ./stop.sh" || true
    echo "== starting vLLM TP3"; (cd $VLLM && SKIP_BUILD=1 SKIP_PULL=1 ./start-tp3.sh start) ;;
  status)
    docker ps --format '{{.Names}}' | grep -E 'glm' || true
    ssh -o BatchMode=yes $TF_HEAD "docker ps --format '{{.Names}}' | grep -E 'glm|tf' || true; curl -s -m 3 http://127.0.0.1:8888/health || true"; echo
    curl -s -m 3 -o /dev/null -w 'head :8888 health %{http_code}\n' http://127.0.0.1:8888/health || true ;;
  *) echo "usage: $0 tensorfold|vllm|status"; exit 1 ;;
esac
