#!/usr/bin/env python3
"""Tests for proxy.py. No GPU and no network: the upstream is a local stub.

    python3 -m venv /tmp/v && /tmp/v/bin/pip install aiohttp==3.11.* pypdf==6.21.4
    /tmp/v/bin/python test_proxy.py
"""
import asyncio, base64, contextlib, io, json, os, sys, threading, time, unittest
from aiohttp import web
from aiohttp.test_utils import TestClient, TestServer

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import proxy

SENTENCE = "The access code is 4711."


def make_pdf(text: str) -> bytes:
    """A one-page PDF with one line of text."""
    stream = f"BT /F1 12 Tf 72 720 Td ({text}) Tj ET".encode()
    objs = [b"<< /Type /Catalog /Pages 2 0 R >>",
            b"<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
            b"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents 4 0 R"
            b" /Resources << /Font << /F1 5 0 R >> >> >>",
            b"<< /Length %d >>\nstream\n" % len(stream) + stream + b"\nendstream",
            b"<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>"]
    out, offsets = b"%PDF-1.4\n", []
    for i, o in enumerate(objs, 1):
        offsets.append(len(out))
        out += b"%d 0 obj\n" % i + o + b"\nendobj\n"
    xref = len(out)
    out += b"xref\n0 %d\n0000000000 65535 f \n" % (len(objs) + 1)
    out += b"".join(b"%010d 00000 n \n" % o for o in offsets)
    out += b"trailer\n<< /Size %d /Root 1 0 R >>\nstartxref\n%d\n%%%%EOF\n" % (len(objs) + 1, xref)
    return out


def data_url(raw: bytes, mime: str = "application/pdf") -> str:
    return f"data:{mime};base64," + base64.b64encode(raw).decode()


def file_part(raw: bytes, mime: str = "application/pdf", name: str = "doc.pdf") -> dict:
    return {"type": "file", "file": {"filename": name, "file_data": data_url(raw, mime)}}


def chat(*parts, **extra) -> dict:
    return {"model": "m", "messages": [{"role": "user", "content": list(parts)}], **extra}


def rewrite(body: bytes) -> bytes:
    """The request body that the proxy sends upstream."""
    return asyncio.run(proxy.rewrite_request(body))[0]


def parts_of(body: bytes) -> list:
    return json.loads(body)["messages"][0]["content"]


class Rewrite(unittest.TestCase):
    SAVED = ("MAX_FILE_BYTES", "MAX_TEXT_CHARS", "MAX_TOTAL_TEXT_BYTES", "PDF_TIMEOUT", "PDF_WORKER",
             "PDF_JOBS", "PDF_WAIT", "CACHE_MAX_BYTES", "CACHE_MAX_ENTRIES", "LARGE_BODY")

    def setUp(self):
        proxy.CACHE.clear()
        self.saved = {k: getattr(proxy, k) for k in self.SAVED}

    def tearDown(self):
        for k, v in self.saved.items():
            setattr(proxy, k, v)
        proxy.CACHE.clear()

    def test_pdf_becomes_text_in_place(self):
        body = json.dumps(chat({"type": "text", "text": "before"}, file_part(make_pdf(SENTENCE)),
                               {"type": "text", "text": "after"})).encode()
        parts = parts_of(rewrite(body))
        self.assertEqual([p["type"] for p in parts], ["text", "text", "text"])
        self.assertIn(SENTENCE, parts[1]["text"])
        self.assertEqual((parts[0]["text"], parts[2]["text"]), ("before", "after"))

    def test_request_without_file_or_dropped_field_is_not_changed(self):
        body = b'{"model": "m",  "messages": [{"role": "user", "content": "hi"}]}'
        self.assertEqual(rewrite(body), body)

    def test_dropped_fields(self):
        out = json.loads(rewrite(json.dumps(chat({"type": "text", "text": "x"}, n=1, logprobs=True)).encode()))
        self.assertNotIn("n", out)
        self.assertNotIn("logprobs", out)

    def test_escaped_type_and_field_name(self):
        body = json.dumps(chat(file_part(make_pdf(SENTENCE)))).encode()
        body = body.replace(b'"type": "file"', b'"type": "\\u0066ile"').replace(b'"file": {', b'"\\u0066ile": {')
        self.assertNotIn(b'"file"', body)
        parts = parts_of(rewrite(body))
        self.assertEqual(parts[0]["type"], "text")
        self.assertIn(SENTENCE, parts[0]["text"])

    def test_messages_that_are_not_a_list_pass_through(self):
        for bad in (5, "abc", {"role": "user"}, None, True):
            body = json.dumps({"model": "m", "messages": bad, "x": "file"}).encode()
            self.assertEqual(rewrite(body), body, bad)

    def test_declared_text_type_wins_over_the_pdf_signature(self):
        notes = b"%PDF is the signature of a PDF file."
        part = parts_of(rewrite(json.dumps(chat(file_part(notes, "text/plain", "notes.txt"))).encode()))[0]
        self.assertIn(notes.decode(), part["text"])

    def test_pdf_signature_is_used_for_a_generic_type(self):
        for mime in ("application/octet-stream", ""):
            proxy.CACHE.clear()
            part = file_part(make_pdf(SENTENCE), mime)
            if not mime:
                part["file"]["file_data"] = part["file"]["file_data"].split(",", 1)[1]   # bare base64
            self.assertIn(SENTENCE, parts_of(rewrite(json.dumps(chat(part)).encode()))[0]["text"], mime)

    def test_binary_file_becomes_a_note(self):
        part = parts_of(rewrite(json.dumps(chat(file_part(b"\xff\xfe\x00\x01", "application/zip"))).encode()))[0]
        self.assertEqual(part["type"], "text")
        self.assertIn("could not be read", part["text"])

    def test_attachment_over_the_size_limit_becomes_a_note(self):
        proxy.MAX_FILE_BYTES = 1000
        part = parts_of(rewrite(json.dumps(chat(file_part(b"a" * 5000, "text/plain"))).encode()))[0]
        self.assertIn("too large", part["text"])
        self.assertNotIn("aaaa", part["text"])

    def test_text_over_the_output_limit_becomes_a_note(self):
        proxy.MAX_TEXT_CHARS = 10
        part = parts_of(rewrite(json.dumps(chat(file_part(make_pdf(SENTENCE)))).encode()))[0]
        self.assertIn("too large", part["text"])
        self.assertNotIn(SENTENCE, part["text"])

    def test_extraction_over_the_time_limit_becomes_a_note(self):
        proxy.PDF_TIMEOUT = 0.5
        proxy.PDF_WORKER = [sys.executable, "-c", "import time; time.sleep(30)"]
        t0 = time.time()
        part = parts_of(rewrite(json.dumps(chat(file_part(make_pdf(SENTENCE)))).encode()))[0]
        self.assertLess(time.time() - t0, 10)
        self.assertIn("could not be read", part["text"])

    def test_worker_that_fails_becomes_a_note(self):
        proxy.PDF_WORKER = [sys.executable, "-c", "import sys; sys.exit(1)"]   # for example: memory limit
        part = parts_of(rewrite(json.dumps(chat(file_part(make_pdf(SENTENCE)))).encode()))[0]
        self.assertIn("could not be read", part["text"])

    def test_cache_has_no_upload_and_no_failed_result(self):
        pdf = make_pdf(SENTENCE)
        body = json.dumps(chat(file_part(pdf), file_part(b"\xff\xfe", "application/pdf"))).encode()
        rewrite(body)
        self.assertEqual(len(proxy.CACHE), 1)
        upload = base64.b64encode(pdf).decode()
        for key, text in proxy.CACHE.items():
            self.assertRegex(key, r"^[0-9a-f]{64}$")
            self.assertNotIn(upload[:60], text)
        proxy.PDF_WORKER = [sys.executable, "-c", "import sys; sys.exit(1)"]   # the second turn uses the cache
        self.assertIn(SENTENCE, parts_of(rewrite(body))[0]["text"])

    def test_cache_has_a_total_size_limit(self):
        proxy.CACHE_MAX_BYTES = 800
        for i in range(5):
            rewrite(json.dumps(chat(file_part(make_pdf(f"{SENTENCE} Document {i}. " + "x" * 40)))).encode())
        self.assertLessEqual(proxy.CACHE.bytes, 800)
        self.assertLessEqual(sum(len(t.encode()) for t in proxy.CACHE.values()), 800)
        self.assertGreaterEqual(len(proxy.CACHE), 1)

    def test_cache_counts_bytes_not_characters(self):
        proxy.CACHE_MAX_BYTES, proxy.CACHE_MAX_ENTRIES = 1000, 100
        for i in range(5):
            proxy.CACHE.put(f"{i:064x}", "\u00fc" * 100)      # 200 bytes, 100 characters
        self.assertLessEqual(proxy.CACHE.bytes, 1000)
        self.assertLessEqual(sum(len(t.encode()) for t in proxy.CACHE.values()), 1000)
        self.assertGreaterEqual(len(proxy.CACHE), 1)

    def test_cache_keeps_the_entry_limit(self):
        proxy.CACHE_MAX_BYTES, proxy.CACHE_MAX_ENTRIES = 10 ** 9, 2
        for i in range(5):
            proxy.CACHE.put(f"{i:064x}", "text")
        self.assertEqual(len(proxy.CACHE), 2)

    def test_total_output_limit_counts_every_attachment(self):
        first = f"[Attached file doc.pdf]\n{SENTENCE}\n[End of file doc.pdf]"
        cost = lambda text: len(json.dumps({"type": "text", "text": text}, ensure_ascii=False).encode())
        proxy.MAX_TOTAL_TEXT_BYTES = cost(first) + cost(proxy.too_large_note("doc.pdf"))
        parts = parts_of(rewrite(json.dumps(chat(file_part(make_pdf(SENTENCE)),
                                                  file_part(make_pdf("Second code 815. " + "x" * 200)))).encode()))
        self.assertIn(SENTENCE, parts[0]["text"])
        self.assertIn("too large", parts[1]["text"])
        self.assertNotIn("815", parts[1]["text"])

    def test_total_output_limit_counts_a_cache_hit(self):
        pdf = make_pdf(SENTENCE)
        rewrite(json.dumps(chat(file_part(pdf))).encode())        # the cache now holds the text
        proxy.PDF_WORKER = [sys.executable, "-c", "import sys; sys.exit(1)"]
        first = f"[Attached file doc.pdf]\n{SENTENCE}\n[End of file doc.pdf]"
        cost = lambda text: len(json.dumps({"type": "text", "text": text}, ensure_ascii=False).encode())
        proxy.MAX_TOTAL_TEXT_BYTES = cost(first) + cost(proxy.too_large_note("doc.pdf"))
        parts = parts_of(rewrite(json.dumps(chat(file_part(pdf), file_part(pdf))).encode()))
        self.assertIn(SENTENCE, parts[0]["text"])
        self.assertIn("too large", parts[1]["text"])

    def test_serialized_replacements_fit_budget_and_preserve_other_parts(self):
        proxy.MAX_TOTAL_TEXT_BYTES = 180
        before, after = {"type": "text", "text": "before"}, {"type": "text", "text": "after"}
        files = [file_part(b'"\n\\' * 30, "text/plain", "\ud800" + "x" * 1000) for _ in range(10)]
        parts = parts_of(rewrite(json.dumps(chat(before, *files, after)).encode()))
        self.assertEqual((parts[0], parts[-1]), (before, after))
        self.assertTrue(all(p["type"] == "text" for p in parts))
        cost = sum(len(json.dumps(p, ensure_ascii=False).encode()) for p in parts[1:-1])
        self.assertLessEqual(cost, proxy.MAX_TOTAL_TEXT_BYTES)

    def test_cache_charges_retained_python_strings(self):
        proxy.CACHE_MAX_BYTES = 10000
        for i in range(5):
            proxy.CACHE.put(f"{i:064x}", "x" * 2000 + "\U0001f600")
        retained = sum(sys.getsizeof(k) + sys.getsizeof(v) for k, v in proxy.CACHE.items())
        self.assertLessEqual(retained, proxy.CACHE.bytes)
        self.assertLessEqual(proxy.CACHE.bytes, proxy.CACHE_MAX_BYTES)

    def test_data_url_requires_base64_marker_and_strict_alphabet(self):
        for data in ("data:text/plain,SGVsbG8=", "data:text/plain;base64,SGVs!bG8=", "SGVs!bG8="):
            with self.subTest(data=data), self.assertRaises(Exception):
                proxy.decode_upload(data)

    def test_percent_escaped_payload_uses_decoded_size_limit(self):
        proxy.MAX_FILE_BYTES = 65536
        raw = b"x" * 50000
        encoded = base64.b64encode(raw).decode()
        escaped = "".join("%%%02X" % ord(c) for c in encoded)
        part = file_part(raw, "text/plain")
        part["file"]["file_data"] = "data:text/plain;base64," + escaped
        result = parts_of(rewrite(json.dumps(chat(part)).encode()))
        self.assertIn(raw.decode(), result[0]["text"])

    def test_decode_upload_unquotes_a_data_url_payload(self):
        raw = make_pdf(SENTENCE)
        mime, got = proxy.decode_upload(data_url(raw).replace("=", "%3D"))[1:]
        self.assertEqual((mime, got), ("application/pdf", raw))

    def test_large_body_without_a_file_part_is_not_decoded(self):
        proxy.LARGE_BODY = 1000
        body = b'{"messages": [{"role": "user", "content": "' + b"x" * 5000   # incomplete JSON
        self.assertEqual(asyncio.run(proxy.rewrite_request(body)), (body, "large"))

    def test_large_body_with_an_escaped_file_part_is_converted(self):
        proxy.LARGE_BODY = 1000
        body = json.dumps(chat({"type": "text", "text": "y" * 4000}, file_part(make_pdf(SENTENCE)))).encode()
        body = body.replace(b'"type": "file"', b'"type": "\\u0066ile"').replace(b'"file": {', b'"\\u0066ile": {')
        self.assertNotIn(b'"file"', body)
        self.assertIn(SENTENCE, parts_of(rewrite(body))[1]["text"])


class Log400(unittest.TestCase):
    def test_line_has_no_content_no_file_name_and_no_raw_error(self):
        body = json.dumps({"messages": [
            {"role": "user", "content": [{"type": "text", "text": "SECRETTEXT"},
                                         file_part(make_pdf(SENTENCE), name="SECRETNAME.pdf"),
                                         {"type": "SECRETTYPE", "SECRETKEY": 1}]},
            {"role": "SECRETROLE", "content": "x"}]}).encode()
        _, shape = asyncio.run(proxy.rewrite_request(body))
        upstream = json.dumps({"error": {"message": "bad SECRETMSG", "type": "invalid_request_error"}}).encode()
        line = proxy.line_400("10.0.0.9", "/v1/chat/completions", upstream, shape)
        self.assertNotIn("SECRET", line)
        self.assertNotIn(base64.b64encode(make_pdf(SENTENCE)).decode()[:20], line)
        self.assertIn("file", line)                      # the shape is from before the rewrite
        self.assertIn("invalid_request_error", line)
        self.assertIn("other", line)

    def test_line_has_no_free_form_error_codes_and_no_unknown_paths(self):
        _, shape = asyncio.run(proxy.rewrite_request(json.dumps(chat({"type": "text", "text": "x"})).encode()))
        upstream = json.dumps({"error": {"type": "SECRETFILE.pdf", "code": "SECRETCODE"}}).encode()
        line = proxy.line_400("10.0.0.9", "/v1/projects/SECRETPROJECT/files", upstream, shape)
        self.assertNotIn("SECRET", line)
        self.assertIn("error=-", line)
        self.assertIn("other", line)
        known = proxy.line_400("10.0.0.9", "/v1/chat/completions",
                              b'{"error": {"type": "invalid_request_error"}}', shape)
        self.assertIn("/v1/chat/completions", known)
        self.assertIn("error=invalid_request_error", known)

    def test_supported_routes_are_labeled(self):
        for path in ("/v1/responses", "/v1/messages"):
            self.assertEqual(proxy.route_label(path), path)
        self.assertEqual(proxy.route_label("/v1/messages/private"), "other")

    def test_line_is_bounded(self):
        body = json.dumps({"messages": [{"role": "user", "content": [{"type": "text", "text": "x"}] * 20}] * 300}).encode()
        _, shape = asyncio.run(proxy.rewrite_request(body))
        self.assertNotEqual(shape, "large")
        self.assertIn("earlier", shape)
        self.assertLessEqual(len(shape), 2100)
        line = proxy.line_400("10.0.0.9", "/v1/" + "p" * 5000, b'{"error": {"type": "' + b"t" * 5000 + b'"}}', shape)
        self.assertLess(len(line), 3000)


class Workers(unittest.IsolatedAsyncioTestCase):
    """The PDF worker pool: bounded wait for a slot, and no stuck slot after a timeout."""

    def setUp(self):
        proxy.CACHE.clear()
        self.saved = {k: getattr(proxy, k) for k in Rewrite.SAVED}

    def tearDown(self):
        for k, v in self.saved.items():
            setattr(proxy, k, v)
        proxy.CACHE.clear()


    async def test_worker_waits_for_exit_after_stdout_eof(self):
        proxy.PDF_WORKER = [sys.executable, "-c",
                            "import os,time; os.write(1,b'valid'); os.close(1); time.sleep(.1)"]
        self.assertEqual(await proxy.pdf_text(b"%PDF"), "valid")

    async def test_admission_precedes_decode_and_is_shared(self):
        proxy.PDF_JOBS, proxy.PDF_WAIT = 1, 0.1
        sem = proxy.pdf_jobs()
        await sem.acquire()
        original = proxy.decode_upload
        calls = []
        def track(data):
            calls.append(data)
            return original(data)
        proxy.decode_upload = track
        try:
            obj = chat(*[file_part(b"hello", "text/plain") for _ in range(5)])
            start = asyncio.get_running_loop().time()
            await proxy.convert_files(obj)
            self.assertLess(asyncio.get_running_loop().time() - start, 0.35)
            self.assertEqual(calls, [])
        finally:
            proxy.decode_upload = original
            sem.release()

    async def test_cancelled_decode_holds_slot_until_thread_finishes(self):
        proxy.PDF_JOBS, proxy.PDF_WAIT = 1, 0.05
        started, release = threading.Event(), threading.Event()
        original = proxy.decode_upload

        def slow(data):
            started.set()
            release.wait(5)
            raise ValueError("invalid upload")

        proxy.decode_upload = slow
        first = asyncio.create_task(proxy.convert_files(chat(file_part(b"hello", "text/plain"))))
        try:
            self.assertTrue(await asyncio.to_thread(started.wait, 2))
            first.cancel()
            await asyncio.sleep(0)
            self.assertFalse(first.done())
            second = chat(file_part(b"other", "text/plain"))
            await proxy.convert_files(second)
            self.assertIn("too large", second["messages"][0]["content"][0]["text"])
        finally:
            release.set()
            try:
                with self.assertRaises(asyncio.CancelledError):
                    await first
            finally:
                proxy.decode_upload = original

    async def test_a_queued_pdf_request_does_not_wait_for_every_worker_timeout(self):
        proxy.PDF_JOBS, proxy.PDF_WAIT, proxy.PDF_TIMEOUT = 1, 0.2, 30
        proxy.PDF_WORKER = [sys.executable, "-c", "import time; time.sleep(1)"]
        body = json.dumps(chat(file_part(make_pdf(SENTENCE)))).encode()
        first = asyncio.create_task(proxy.rewrite_request(body))
        await asyncio.sleep(0.1)                       # the first request holds the only slot
        t0 = time.time()
        out, _ = await proxy.rewrite_request(body)
        self.assertLess(time.time() - t0, 0.6)         # the slot wait has a limit
        self.assertIn("too large", json.loads(out)["messages"][0]["content"][0]["text"])
        await first

    async def test_a_timeout_with_unread_worker_output_frees_the_slot(self):
        proxy.PDF_JOBS, proxy.PDF_WAIT, proxy.PDF_TIMEOUT = 1, 5, 0.5
        proxy.PDF_WORKER = [sys.executable, "-c",
                            "import sys, time; sys.stdout.write('x' * (4 << 20)); sys.stdout.flush();"
                            " time.sleep(30)"]
        body = json.dumps(chat(file_part(make_pdf(SENTENCE)))).encode()
        out, _ = await asyncio.wait_for(proxy.rewrite_request(body), 20)
        self.assertIn("could not be read", json.loads(out)["messages"][0]["content"][0]["text"])
        proxy.PDF_WORKER, proxy.PDF_TIMEOUT = self.saved["PDF_WORKER"], 30   # the real worker, no timeout
        out, _ = await asyncio.wait_for(
            proxy.rewrite_request(json.dumps(chat(file_part(make_pdf("Second code 815.")))).encode()), 30)
        self.assertIn("815", json.loads(out)["messages"][0]["content"][0]["text"])


class EndToEnd(unittest.IsolatedAsyncioTestCase):
    """A request through the proxy handler to a stub upstream that refuses file parts, as the engine does."""

    async def asyncSetUp(self):
        proxy.CACHE.clear()
        self.seen = []

        async def upstream(request):
            obj = await request.json()
            self.seen.append(obj)
            types = [p.get("type") for m in obj["messages"] for p in (m["content"] if isinstance(m["content"], list) else [])]
            if "file" in types or obj.get("fail"):
                return web.json_response({"error": {"message": "text parts only SECRETMSG", "type": "invalid_request_error"}}, status=400)
            return web.json_response({"choices": [{"message": {"role": "assistant", "content": "ok", "reasoning_content": "r"}}]})

        up = web.Application()
        up.router.add_post("/v1/chat/completions", upstream)
        self.up = TestServer(up)
        await self.up.start_server()
        self.saved = proxy.UPSTREAM
        proxy.UPSTREAM = f"http://127.0.0.1:{self.up.port}"
        self.client = TestClient(TestServer(proxy.make_app()))
        await self.client.start_server()

    async def asyncTearDown(self):
        proxy.UPSTREAM = self.saved
        await self.client.close()
        await self.up.close()

    async def test_pdf_turn_returns_200_and_upstream_gets_text(self):
        r = await self.client.post("/v1/chat/completions", json=chat(file_part(make_pdf(SENTENCE))))
        self.assertEqual(r.status, 200)
        self.assertEqual((await r.json())["choices"][0]["message"]["reasoning"], "r")
        self.assertIn(SENTENCE, self.seen[0]["messages"][0]["content"][0]["text"])

    async def test_upstream_status_is_kept_and_the_400_log_is_safe(self):
        err = io.StringIO()
        with contextlib.redirect_stderr(err):
            r = await self.client.post("/v1/chat/completions",
                                       json=chat(file_part(b"\xff\xfe", name="SECRETNAME.pdf"), fail=True))
        self.assertEqual(r.status, 400)                  # the note does not change the upstream status
        self.assertIn("could not be read", self.seen[0]["messages"][0]["content"][0]["text"])
        line = err.getvalue()
        self.assertIn("400 ", line)
        self.assertIn("file", line)
        self.assertNotIn("SECRET", line)


if __name__ == "__main__":
    unittest.main(verbosity=1)
