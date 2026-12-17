#!/usr/bin/env python3
"""Regression tests for large JSON request scanning."""
import asyncio
import json
import os
import sys
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import proxy
from request_scan import ScanLimitError, scan_request


def rewrite(body):
    return asyncio.run(proxy.rewrite_request(body))


class LargeRequest(unittest.TestCase):
    def setUp(self):
        self.video = b'"' + b'x' * (4 * 1024 * 1024 + 1) + b'"'

    def test_file_text_and_nested_type_do_not_trigger_decode(self):
        body = (b'{"messages":[{"content":[{"type":"text","text":"file"},'
                b'{"type":"video","video":' + self.video +
                b',"nested":{"type":"file"}}]}],"other":{"type":"file"}}')
        out, shape = rewrite(body)
        self.assertTrue(out == body)
        self.assertEqual(shape, "large")

    def test_escaped_drop_key_preserves_video_and_nested_fields(self):
        body = (b'{"\\u006e":1,"messages":[{"content":[{"type":"video","video":' +
                self.video + b'}]}],"other":{"n":7},"text":"hello"}')
        expected = (b'{"messages":[{"content":[{"type":"video","video":' +
                    self.video + b'}]}],"other":{"n":7},"text":"hello"}')
        self.assertTrue(rewrite(body)[0] == expected)

    def test_drop_combinations_and_duplicates(self):
        cases = [
            (b'"n":1,"logprobs":true,"video":' + self.video,
             b'"video":' + self.video),
            (b'"video":' + self.video + b',"n":1,"logprobs":true',
             b'"video":' + self.video),
            (b'"n":1,"video":' + self.video + b',"n":2,"other":3,"top_logprobs":4',
             b'"video":' + self.video + b',"other":3'),
        ]
        for before, after in cases:
            with self.subTest(before=before[:50]):
                self.assertTrue(rewrite(b'{' + before + b'}')[0] == b'{' + after + b'}')

    def test_last_duplicate_messages_and_type_control_file_detection(self):
        body = (b'{"messages":[{"content":[{"type":"file"}]}],'
                b'"messages":[{"content":[{"type":"file","type":"video","video":' +
                self.video + b'}]}]}')
        out, shape = rewrite(body)
        self.assertTrue(out == body)
        self.assertEqual(shape, "large")

    def test_actual_escaped_file_is_rewritten(self):
        body = (b'{"video":' + self.video + b',"messages":[{"content":['
                b'{"type":"\\u0066ile","file":{"filename":"x.txt",'
                b'"file_data":"data:text/plain;base64,aGVsbG8="}}]}]}')
        result = json.loads(rewrite(body)[0])
        self.assertEqual(result["messages"][0]["content"][0]["type"], "text")
        self.assertIn("hello", result["messages"][0]["content"][0]["text"])

    def test_malformed_large_body_is_preserved(self):
        body = b'{"n":1,"video":' + self.video + b',}'
        self.assertTrue(rewrite(body)[0] == body)


class Scanner(unittest.TestCase):
    def test_decoded_keys_duplicate_values_and_spans(self):
        cases = [
            (b'{"n":1,"logprobs":2}', False, b'{}'),
            (b'{"n":1,"x":2,"n":3}', False, b'{"x":2}'),
            (b'{"\\u006d\\u0065\\u0073\\u0073\\u0061\\u0067\\u0065\\u0073":'
             b'[{"content":[{"type":"\\u0066ile"}]}]}', True, None),
            (b'{"messages":[{"content":[{"type":"file"}],"content":[] }]}', False, None),
            (b'{"messages":[{"content":[{"type":"file","type":"text"}]}]}', False, None),
            (b'{"messages":[{"content":[{"type":"text","type":"file"}]}]}', True, None),
        ]
        for body, expected_found, expected_body in cases:
            with self.subTest(body=body):
                found, spans = scan_request(body, proxy.DROP)
                self.assertEqual(found, expected_found)
                out = body
                for start, end in reversed(spans):
                    out = out[:start] + out[end:]
                self.assertEqual(out, expected_body if expected_body is not None else body)

    def test_invalid_json_and_utf8_are_rejected(self):
        for body in (b'{"n":1,}', b'{"video":"\xff"}', b'{"x":01}', b'{"x":"\\q"}'):
            with self.subTest(body=body), self.assertRaises(ValueError):
                scan_request(body, proxy.DROP)

    def test_resource_limits_are_distinct_from_invalid_json(self):
        body = b'{"x":' + b'[' * 130 + b'0' + b']' * 130 + b'}'
        with self.assertRaises(ScanLimitError):
            scan_request(body, proxy.DROP)


if __name__ == "__main__":
    unittest.main()
