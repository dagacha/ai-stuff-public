#!/usr/bin/env python3
"""Transparent reverse proxy for the GLM OpenAI endpoint.

Forwards every request to UPSTREAM and renames the response key
``reasoning_content`` -> ``reasoning`` inside choices[].message / choices[].delta
(TensorFold emits the former, the vLLM lane emitted the latter), for both JSON
and SSE streaming replies. Request fields TensorFold v0.6.0 refuses with HTTP 400
but v0.5.0 / vLLM ignored or served (``logprobs``, ``top_logprobs``, ``n``) are
dropped from JSON POST bodies. OpenAI ``file`` content parts (zcode sends PDFs this
way; the engine refuses them) are replaced with the file's extracted text. A request
that needs none of these changes passes through byte for byte.

PDF text extraction runs in a worker process (``proxy.py --pdf-text``) with a memory
limit, a CPU limit and a time limit. A request waits at most ``PDF_WAIT`` seconds for a
free slot across all its attachments. ``MAX_TOTAL_TEXT_BYTES`` bounds their serialized
replacement parts, and ``CACHE_MAX_BYTES`` bounds retained PDF text and keys.
Tests: ``python3 -m unittest discover``.
"""
import asyncio, base64, collections, hashlib, io, json, os, sys
from urllib.parse import unquote_to_bytes

UPSTREAM = os.environ.get("UPSTREAM", "http://10.10.0.2:8888").rstrip("/")
PORT = int(os.environ.get("PORT", "8888"))
HOP = {"connection", "keep-alive", "proxy-authenticate", "proxy-authorization", "te",
       "trailers", "transfer-encoding", "upgrade", "host", "content-length", "content-encoding"}

# Limits for ``file`` parts. They are separate from the 512 MiB body limit, which is for video.
MAX_FILE_BYTES = int(os.environ.get("MAX_FILE_MB", "32")) * 1024 * 1024       # one decoded attachment
MAX_TEXT_CHARS = int(os.environ.get("MAX_TEXT_CHARS", str(2 * 1024 * 1024)))  # text of one attachment
PDF_TIMEOUT = float(os.environ.get("PDF_TIMEOUT", "60"))                      # seconds for one PDF
PDF_MEM_BYTES = int(os.environ.get("PDF_MEM_MB", "1024")) * 1024 * 1024       # address space of one worker
PDF_JOBS = int(os.environ.get("PDF_JOBS", "2"))                               # workers at the same time
PDF_WAIT = float(os.environ.get("PDF_WAIT", "5"))                            # seconds to wait for a free worker
MAX_TOTAL_TEXT_BYTES = int(os.environ.get("MAX_TOTAL_TEXT_MB", "8")) * 1024 * 1024  # all files of one request
CACHE_MAX_BYTES = 16 * 1024 * 1024                                            # all cached PDF texts
CACHE_MAX_ENTRIES = int(os.environ.get("CACHE_MAX_ENTRIES", "512"))           # cache entries
LARGE_BODY = int(os.environ.get("LARGE_BODY_MB", "4")) * 1024 * 1024         # JSON decode cut-off
MAX_ATTACHMENT_BODY = 64 * 1024 * 1024  # full JSON rewrite, not video pass-through
PDF_WORKER = [sys.executable, os.path.abspath(__file__), "--pdf-text"]


def pdf_worker(max_chars: int):
    """Worker process: PDF on stdin, text on stdout. Exit 3 = more text than the limit."""
    import resource
    cpu = int(PDF_TIMEOUT) + 1
    resource.setrlimit(resource.RLIMIT_AS, (PDF_MEM_BYTES, PDF_MEM_BYTES))
    resource.setrlimit(resource.RLIMIT_CPU, (cpu, cpu))
    from pypdf import PdfReader
    n, out = 0, []
    for page in PdfReader(io.BytesIO(sys.stdin.buffer.read())).pages:
        text = page.extract_text() or ""
        n += len(text) + 2
        if n > max_chars:
            sys.exit(3)
        out.append(text)
    sys.stdout.buffer.write("\n\n".join(out).strip().encode("utf-8", "replace"))


if __name__ == "__main__" and sys.argv[1:2] == ["--pdf-text"]:
    pdf_worker(int(sys.argv[2]))
    sys.exit(0)

from aiohttp import web, ClientSession, ClientTimeout
from request_scan import ScanLimitError, scan_request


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


DROP = ("logprobs", "top_logprobs", "n")


class TextCache(collections.OrderedDict):
    """SHA-256 of the upload -> extracted PDF text. Never the upload. Bounded by bytes and entries."""
    OVERHEAD = 128      # rough cost of one OrderedDict entry and bookkeeping

    def __init__(self):
        super().__init__()
        self.bytes = 0

    def clear(self):
        super().clear()
        self.bytes = 0

    @classmethod
    def cost(cls, digest: str, text: str) -> int:
        return sys.getsizeof(text) + sys.getsizeof(digest) + cls.OVERHEAD

    def get_text(self, digest: str):
        text = self.get(digest)
        if text is not None:
            self.move_to_end(digest)
        return text

    def put(self, digest: str, text: str):
        """Add an entry, then drop the oldest until both limits hold."""
        if digest in self:
            self.bytes -= self.cost(digest, self[digest])
        self[digest] = text
        self.bytes += self.cost(digest, text)
        while self and (self.bytes > CACHE_MAX_BYTES or len(self) > CACHE_MAX_ENTRIES):
            k, v = self.popitem(last=False)
            self.bytes -= self.cost(k, v)


CACHE = TextCache()


class TooLarge(Exception):
    pass


def too_large_note(name: str) -> str:
    """The note for a file over a size limit, a busy proxy, or a request out of output budget."""
    return f"[Attached file {name}: too large for this server; it was not read]"


def pdf_jobs() -> asyncio.Semaphore:
    loop = asyncio.get_running_loop()
    if getattr(pdf_jobs, "loop", None) is not loop:
        pdf_jobs.loop, pdf_jobs.sem, pdf_jobs.waiters = loop, asyncio.Semaphore(PDF_JOBS), 0
    return pdf_jobs.sem


async def finish_shielded(task):
    """Keep resource cleanup running even if the caller is cancelled again."""
    try:
        return await asyncio.shield(task)
    except asyncio.CancelledError:
        while not task.done():
            try:
                await asyncio.shield(task)
            except asyncio.CancelledError:
                continue
            except Exception:
                break
        if not task.cancelled():
            task.exception()
        raise


async def pdf_text(raw: bytes) -> str:
    """The text of a PDF, from a worker process with memory, CPU, time and output limits."""
    p = await asyncio.create_subprocess_exec(
        *PDF_WORKER, str(MAX_TEXT_CHARS), stdin=asyncio.subprocess.PIPE,
        stdout=asyncio.subprocess.PIPE, stderr=asyncio.subprocess.DEVNULL)
    feed = asyncio.create_task(feed_worker(p, raw))
    read = asyncio.create_task(read_worker(p.stdout, MAX_TEXT_CHARS * 4))
    async def complete():
        _, result, _ = await asyncio.gather(feed, read, p.wait())
        return result
    work = asyncio.create_task(complete())
    try:
        out, over = await asyncio.wait_for(asyncio.shield(work), PDF_TIMEOUT)
    except BaseException:
        if p.returncode is None:
            try:
                p.kill()
            except ProcessLookupError:
                pass
        feed.cancel()
        async def cleanup():
            await asyncio.gather(feed, read, p.wait(), work, return_exceptions=True)
        await finish_shielded(asyncio.create_task(cleanup()))
        raise
    if over or p.returncode == 3:
        raise TooLarge
    if p.returncode != 0:
        raise ValueError("the PDF worker failed")
    return out.decode("utf-8", "replace")


async def feed_worker(p, raw: bytes):
    """Write the upload to the worker. A worker that died early (a full pipe) is not an error here."""
    try:
        p.stdin.write(raw)
        await p.stdin.drain()
    except (BrokenPipeError, ConnectionResetError):
        pass
    finally:
        try:
            p.stdin.close()
        except Exception:
            pass


async def read_worker(stream, limit: int):
    """(output, over) of the worker, to EOF. Reading continues after ``limit`` so that a paused pipe
    cannot block the process cleanup; the output is dropped in that case."""
    chunks, n, over = [], 0, False
    while True:
        b = await stream.read(65536)
        if not b:
            return b"".join(chunks), over
        n += len(b)
        if n > limit:
            over, chunks = True, []
        else:
            chunks.append(b)


def decode_upload(data: str):
    """(digest, media type, bytes) of a base64 data URL or bare base64."""
    limit = 4 * ((MAX_FILE_BYTES + 2) // 3)
    if data[:5].lower() == "data:":
        end = data.find(",", 5)
        if end < 12 or data[end - 7:end].lower() != ";base64":
            raise ValueError("data URL is not base64")
        mime = data[5:data.index(";", 5, end)].strip().lower()
        start = end + 1
        if data.find("%", start) < 0:
            if len(data) - start > limit:
                raise TooLarge
            payload = data[start:]
        else:
            if len(data) - start > 3 * limit:
                raise TooLarge
            payload = bytearray()
            while start < len(data):
                end = min(start + 65536, len(data))
                if end < len(data):
                    # Keep a partial %xx escape for the next chunk.
                    mark = data.rfind("%", end - 2, end)
                    if mark >= 0:
                        end = mark
                payload.extend(unquote_to_bytes(data[start:end]))
                if len(payload) > limit:
                    raise TooLarge
                start = end
    else:
        mime, payload = "", data
        if len(payload) > limit:
            raise TooLarge
    raw = base64.b64decode(payload, validate=True)
    if len(raw) > MAX_FILE_BYTES:
        raise TooLarge
    return hashlib.sha256(data.encode()).hexdigest(), mime, raw


async def file_text(name: str, data: str, wait_budget: list) -> str:
    """Read one attachment only after admission to the bounded worker pool."""
    too_large = too_large_note(name)
    sem = pdf_jobs()
    acquired = False
    try:
        if len(data) > 12 * ((MAX_FILE_BYTES + 2) // 3) + 256:
            return too_large
        if pdf_jobs.waiters >= PDF_JOBS or wait_budget[0] <= 0:
            return too_large
        pdf_jobs.waiters += 1
        start = asyncio.get_running_loop().time()
        try:
            await asyncio.wait_for(sem.acquire(), wait_budget[0])
            acquired = True
        except asyncio.TimeoutError:
            return too_large
        finally:
            wait_budget[0] = max(0, wait_budget[0] - (asyncio.get_running_loop().time() - start))
            pdf_jobs.waiters -= 1
        decode = asyncio.create_task(asyncio.to_thread(decode_upload, data))
        digest, mime, raw = await finish_shielded(decode)
        # A declared PDF or text type decides. The signature decides only for no type or a generic type.
        if mime == "application/pdf" or (mime in ("", "application/octet-stream") and raw.startswith(b"%PDF")):
            text = CACHE.get_text(digest)
            if text is None:
                text = await pdf_text(raw)
                if not text:
                    return f"[Attached file {name}: this PDF has no extractable text (scanned?); it could not be read]"
                CACHE.put(digest, text)
        else:
            text = raw.decode("utf-8")
        if len(text) > MAX_TEXT_CHARS:
            return too_large
        return f"[Attached file {name}]\n{text}\n[End of file {name}]"
    except TooLarge:
        return too_large
    except Exception:
        return f"[Attached file {name}: could not be read by this server]"
    finally:
        if acquired:
            sem.release()


async def convert_files(obj: dict) -> bool:
    """Replace file parts, bounding the full serialized replacement parts in each request."""
    changed, budget, wait_budget = False, MAX_TOTAL_TEXT_BYTES, [PDF_WAIT]
    overflow = {"type": "text", "text": "[Attached file: too large for this server; it was not read]"}
    overflow_cost = len(json.dumps(overflow, ensure_ascii=False).encode())
    msgs = obj.get("messages")
    for m in msgs if isinstance(msgs, list) else []:
        c = m.get("content") if isinstance(m, dict) else None
        if not isinstance(c, list):
            continue
        kept = 0
        for i, part in enumerate(c):
            if isinstance(part, dict) and part.get("type") == "file":
                changed = True
                if budget < overflow_cost:
                    continue
                f = part.get("file") if isinstance(part.get("file"), dict) else {}
                name = f.get("filename")
                if not isinstance(name, str) or not name or len(name) > budget:
                    name = "attachment"
                name = name.encode("utf-8", "replace").decode()
                data = f.get("file_data")
                if isinstance(data, str):
                    text = await file_text(name, data, wait_budget)
                else:
                    text = f"[Attached file {name}: file ids are not supported by this server]"
                replacement = {"type": "text", "text": text}
                cost = len(json.dumps(replacement, ensure_ascii=False).encode())
                c[kept], cost = (replacement, cost) if cost <= budget else (overflow, overflow_cost)
                budget -= cost
            elif kept != i:
                c[kept] = part
            kept += 1
        del c[kept:]
    return changed


ROLES = {"system", "developer", "user", "assistant", "tool", "function", "message"}
PARTS = {"text", "image_url", "video_url", "file", "input_audio", "audio_url", "refusal",
         "input_text", "input_image", "input_file", "output_text"}


def shape(obj: dict) -> str:
    """Roles and content-part types of a request, for the 400 log. Only names from the two sets above
    appear; each other value is ``other``. No content, no file name, no key name. About 2000 characters
    at most: the last messages are kept."""
    msgs = obj.get("messages")
    if not isinstance(msgs, list):
        msgs = obj.get("input") if isinstance(obj.get("input"), list) else []
    out, size = [], 0
    for m in reversed(msgs):
        role, c = (m.get("role") or m.get("type"), m.get("content")) if isinstance(m, dict) else (None, m)
        role = role if isinstance(role, str) and role in ROLES else "other"
        if isinstance(c, list):
            types = [p.get("type") if isinstance(p, dict) else None for p in c[:12]]
            parts = "[" + ",".join(t if isinstance(t, str) and t in PARTS else "other" for t in types) \
                    + (f",+{len(c) - 12}" if len(c) > 12 else "") + "]"
        else:
            parts = "str" if isinstance(c, str) else "none" if c is None else "other"
        size += len(role) + len(parts) + 4
        if size > 1900:
            out.append(f"+{len(msgs) - len(out)} earlier")
            break
        out.append(f"{role}:{parts}")
    return " | ".join(reversed(out))


def scan_large(body: bytes) -> tuple[bytes, bool]:
    """Remove top-level fields without decoding or copying individual media values."""
    has_file, spans = scan_request(body, DROP)
    if has_file or not spans:
        return body, has_file
    view = memoryview(body)
    chunks, start = [], 0
    for left, right in spans:
        chunks.append(view[start:left])
        start = right
    chunks.append(view[start:])
    return b"".join(chunks), False


async def rewrite_request(body: bytes):
    """(the body to send upstream, the shape of the ORIGINAL request for the 400 log)."""
    if not body:
        return body, "empty"
    if len(body) > min(LARGE_BODY, MAX_ATTACHMENT_BODY):
        try:
            body, has_file = await asyncio.to_thread(scan_large, body)
        except ScanLimitError:
            raise web.HTTPBadRequest(text="JSON structure exceeds the proxy scan limits") from None
        except ValueError:
            return body, "large"   # leave invalid JSON for upstream validation
        if not has_file:
            return body, "large"
        if len(body) > MAX_ATTACHMENT_BODY:
            raise web.HTTPRequestEntityTooLarge(
                max_size=MAX_ATTACHMENT_BODY, actual_size=len(body),
                text="Requests with file parts cannot exceed 64 MiB")
    try:
        obj = await asyncio.to_thread(json.loads, body)
    except Exception:
        return body, "not-json"
    if not isinstance(obj, dict):
        return body, "not-object"
    shp = shape(obj)                      # before the rewrite: a file part shows as ``file``
    changed = await convert_files(obj)
    if not changed and not any(k in obj for k in DROP):
        return body, shp
    for k in DROP:
        obj.pop(k, None)
    return (await asyncio.to_thread(json.dumps, obj, ensure_ascii=False)).encode(), shp


# Error labels of the engine that may appear in the 400 log. Each other value is not logged, so an
# unexpected upstream token (a file name, an identifier) cannot reach the log.
ERROR_LABELS = {"invalid_request_error", "invalid_value", "unsupported_media_type", "bad_request",
                "context_length_exceeded", "not_found_error", "authentication_error",
                "permission_error", "rate_limit_error", "api_error", "overloaded_error",
                "server_error", "timeout", "invalid_request"}
ROUTES = {"/v1/chat/completions", "/v1/completions", "/v1/embeddings", "/v1/models",
          "/v1/responses", "/v1/messages", "/health"}


def route_label(path: str) -> str:
    """A route name for the log. Only the paths in ROUTES appear; each other path is ``other``, so a
    path parameter or a client-supplied name stays out of the log."""
    p = path.rstrip("/") or "/"
    return p if p in ROUTES else "other"


def line_400(remote, path: str, data: bytes, shp: str) -> str:
    """The log line for an upstream HTTP 400: client, route, error type or code, request shape.
    The upstream message is not logged: it can repeat request content."""
    code = "-"
    try:
        err = json.loads(data).get("error") if len(data) <= 65536 else None
        for v in (err.get("type"), err.get("code")) if isinstance(err, dict) else ():
            if v in ERROR_LABELS:
                code = v
                break
    except Exception:
        pass
    return f"400 {remote} {route_label(path)} error={code} shape: {shp}"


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
    shp = "-"
    if request.method == "POST":
        body, shp = await rewrite_request(body)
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
        if up.status == 400:
            print(line_400(request.remote, request.rel_url.raw_path, data, shp), file=sys.stderr, flush=True)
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


def make_app() -> web.Application:
    app = web.Application(client_max_size=512 * 1024 * 1024)
    app.on_startup.append(on_startup)
    app.on_cleanup.append(on_cleanup)
    app.router.add_route("*", "/{tail:.*}", handle)
    return app


if __name__ == "__main__":
    print(f"glm-proxy: :{PORT} -> {UPSTREAM}", file=sys.stderr, flush=True)
    web.run_app(make_app(), host="0.0.0.0", port=PORT, access_log=None, handler_cancellation=True)
