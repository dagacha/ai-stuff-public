# DeepSeek V4.1 Flash 1214 (EXL3 2.9bpw) on 2x DGX Spark with TensorFold

**Status:** LIVE on gn100 + gx10 since 2026-12-16, behind the head's `:8888`. It replaces
[GLM-5.3-Flash on TensorFold](glm-5.3-flash-exl3-tensorfold.md), which is stopped and kept as the
rollback. Benchmarks:
[report](../../benchmarks/tool-eval/report-2x-dgx-spark-deepseek-v4.1-flash-1214.md).

## Layout

| Role | Node | Notes |
|---|---|---|
| Rank 0 + API `:8899` | gn100 (`10.10.4.1`) | Recipe checkout `~/DeepSeek-V4.1-Flash-1214-2x-DGX-Sparks` |
| Rank 1 + vision encoder | gx10 (`10.10.4.2`) | Containers `dsv41-1017-exl3-tf` and `dsv41-vision` |
| Client endpoint `:8888` | head (`10.10.0.1`) | `glm-proxy` container, upstream `http://10.10.0.2:8899` |

| Item | Value |
|---|---|
| Recipe | MiaAI-Lab `DeepSeek-V4.1-Flash-1214-2x-DGX-Sparks`, v1.4.1 (`3f1096c`) since 2026-12-16 16:40 UTC; `52e2cee` before |
| Engine | TensorFold `83b5b7f1` + recipe patches 0001–0087, TP=2 over RoCE |
| Checkpoint | `DeepSeek-V4.1-Flash-1214-EXL3-v3-2.9bpw`, revision `d6b31baf`, 199 GiB on each node |
| Served model id | `DeepSeek-V4.1-Flash-1214` |
| Limits | 1,048,576-token context, 1,048,576-token pool shared by all streams, 4 streams, 32,768 default output tokens |
| Thinking | On, default effort `high` |

Site settings, `scripts/local.sh` on gn100
([copy](receipts/dsv41-1214-2026-12-15/local.sh.txt)):

| Setting | Reason |
|---|---|
| `WORKER=dgx@10.10.4.2`, `PORT=8899` | The GLM lane keeps `:8888` on gn100 for a rollback |
| `VISION_ON_WORKER=1` | gn100 fell to 2.9 GiB of available memory in the trial |
| `POOL_TOKENS=1048576` (since 2026-12-16) | More memory margin: about 0.9 GiB on each node (maintainer's figure) |
| `SPARK_ATTIC=0` | Not installed. It does not support the drivers of the two nodes |
| `GRAPH_FLOOR_GIB=3.5`, `GRAPHS_MAX=24` | Limit the graph cache. This is the maintainer's advice in recipe issue 187 |

## Operate

The two models do not fit in memory together. Stop one before you start the other.

```bash
# Start, restart or stop DeepSeek (on gn100). A start takes about 6 minutes.
# The first start after a change of POOL_TOKENS took 25 minutes (it lists the GPU kernels again).
# The update to v1.4.1, with the build, took 46 minutes.
export PATH=$HOME/.local/bin:$PATH
cd ~/DeepSeek-V4.1-Flash-1214-2x-DGX-Sparks && ./start.sh restart   # or ./stop.sh

# Point the client endpoint at DeepSeek (on the head)
~/glm-proxy/run.sh 8888 http://10.10.0.2:8899
```

The graphical login on gn100 is off since 2026-12-16 (about 0.45 GiB more memory). To restore it:
`sudo systemctl set-default graphical.target && sudo systemctl start display-manager`.

Rollback to GLM: run `./stop.sh` on gn100 as above, then `~/glm-proxy/cutover.sh tensorfold` on the
head. That script starts GLM and points the proxy back at it. It does not stop DeepSeek.

## Client notes

- Register the model id `DeepSeek-V4.1-Flash-1214`. Chat requests that name `GLM-5.3-Flash-EXL3`
  still get an answer, but that name is not an alias: `/v1/models` does not list it, and
  `/v1/models/GLM-5.3-Flash-EXL3` gives HTTP 404.
- **Send the model's reasoning back in tool loops.** The model expects to see its earlier reasoning
  after a tool call. The lane accepts it as `reasoning` or `reasoning_content`. Without it, the
  model thinks again at each step (see the report).
- Checked through `:8888` on 2026-12-16: image input, a tool call, and a streamed reply.

## Known limits

- **Bursts of `/tokenize` calls stop the server.** On 2026-12-16, 291 calls with large prompts in
  about 9 seconds took gn100 from 6.7 to 1.5 GiB. The recipe's guard then stopped the server (it
  acts below 2.0 GiB for 4 seconds). The same calls one at a time did not go below 6.5 GiB. gBench
  `mrcr` makes these calls: see the [benchmark runbook](../../benchmarks/RUNBOOK.md#gbench-on-the-head).
- **Slow memory growth.** Before v1.4.1 the lane fell to 3.9 / 2.8 GiB in 9 hours. v1.4.1 has a fix
  for a leak of this type (recipe issue 193). A log of three days started on 2026-12-16 to check it.
- **Large downloads or copies.** Do not run them on gn100 or gx10 while the lane is live. Recipe
  issue 192 reports a guard stop during one.
- **No automatic restart.** The containers have restart policy `no`. After a reboot or a guard
  stop, start the lane by hand.
- **Open recipe issues** (checked 2026-12-15): 177, system prompts above 30k tokens are not always reused from the cache.
- **Not tested:** several sessions above 100k tokens at once, and cold prompts above 18k tokens on
  v1.4.1.
