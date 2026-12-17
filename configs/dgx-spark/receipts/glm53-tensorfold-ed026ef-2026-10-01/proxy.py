#!/usr/bin/env python3
"""Transparent reverse proxy for the GLM OpenAI endpoint.

Forwards every request to UPSTREAM unchanged and renames the response key
``reasoning_content`` -> ``reasoning`` inside choices[].message / choices[].delta
(TensorFold emits the former, the vLLM lane emitted the latter), for both JSON
and SSE streaming replies. Everything else passes through byte for byte.
"""
import asyncio, json, os, sys
from aiohttp import web, ClientSession, ClientTimeout

UPSTREAM = os.environ.get("UPSTREAM", "http://10.10.0.2:8888").rstrip("/")
PORT = int(os.environ.get("PORT", "8888"))
HOP = {"connection", "keep-alive", "proxy-authenticate", "proxy-authorization", "te",
       "trailers", "transfer-encoding", "upgrade", "host", "content-length", "content-encoding"}


def rename(obj):
    try:
        for ch in obj.get("choices") or []:
            for k in ("delta", "message"):
                d = ch.get(k)
                if isinstance(d, dict) and "reasoning_content" in d and "reasoning" not in d:
                    d["reasoning"] = d.pop("reasoning_content")
    except AttributeError:
        pass
    return obj


def fix_line(line: bytes) -> bytes:
    if not line.startswith(b"data:"):
        return line
    payload = line[5:].strip()
    if not payload or payload == b"[DONE]":
        return line
    try:
        obj = json.loads(payload)
    except ValueError:
        return line
    return b"data: " + json.dumps(rename(obj), ensure_ascii=False, separators=(",", ":")).encode()


async def handle(request: web.Request):
    body = await request.read()
    headers = {k: v for k, v in request.headers.items() if k.lower() not in HOP}
    url = UPSTREAM + request.rel_url.raw_path
    if request.rel_url.query_string:
        url += "?" + request.rel_url.query_string
    sess: ClientSession = request.app["sess"]
    try:
        up = await sess.request(request.method, url, headers=headers, data=body, allow_redirects=False)
    except Exception as e:  # upstream down
        return web.json_response({"error": {"message": f"upstream unavailable: {e}", "type": "proxy_error"}}, status=502)
    ctype = up.headers.get("Content-Type", "")
    out_headers = {k: v for k, v in up.headers.items() if k.lower() not in HOP}
    try:
        if ctype.startswith("text/event-stream"):
            resp = web.StreamResponse(status=up.status, headers=out_headers)
            await resp.prepare(request)
            buf = b""
            async for chunk in up.content.iter_any():
                buf += chunk
                while True:
                    i = buf.find(b"\n")
                    if i < 0:
                        break
                    line, buf = buf[:i], buf[i + 1:]
                    await resp.write(fix_line(line.rstrip(b"\r")) + b"\n")
            if buf:
                await resp.write(fix_line(buf))
            await resp.write_eof()
            return resp
        data = await up.read()
        if ctype.startswith("application/json") and b"reasoning_content" in data:
            try:
                data = json.dumps(rename(json.loads(data)), ensure_ascii=False).encode()
            except ValueError:
                pass
        return web.Response(status=up.status, headers=out_headers, body=data)
    finally:
        up.release()


async def on_startup(app):
    app["sess"] = ClientSession(timeout=ClientTimeout(total=None, sock_connect=10, sock_read=None), auto_decompress=True)


async def on_cleanup(app):
    await app["sess"].close()


app = web.Application(client_max_size=512 * 1024 * 1024)
app.on_startup.append(on_startup)
app.on_cleanup.append(on_cleanup)
app.router.add_route("*", "/{tail:.*}", handle)

if __name__ == "__main__":
    print(f"glm-proxy: :{PORT} -> {UPSTREAM}", file=sys.stderr, flush=True)
    web.run_app(app, host="0.0.0.0", port=PORT, access_log=None)
