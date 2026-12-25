#!/usr/bin/env python3
"""Run the reusable workflow's actual script against a fake GitHub API."""
import json
import os
import subprocess
import sys
import threading
import unittest
from http.server import BaseHTTPRequestHandler, HTTPServer

WORKFLOW = ".github/workflows/pr-evidence.yml"
yq = lambda query: subprocess.run(["yq", "-er", query, WORKFLOW], capture_output=True, text=True, check=True).stdout
SCRIPT = yq(".jobs.pr-evidence.steps[0].run")
INPUTS = {name: yq(f'.on.workflow_call.inputs."{name}".default').strip()
          for name in ("ui-files", "ignore-files", "min-lines", "ignore-authors")}
SHA = "a" * 40
IMAGE = f"![After](https://github.com/acme/shop/blob/{SHA}/after.png?raw=true)"


class Api(BaseHTTPRequestHandler):
    def do_GET(self):
        path = self.path.removeprefix("/repos/acme/shop/")
        pull = self.server.pull
        if path == "pulls/7":
            answer = {"user": {"login": pull["author"]}, "body": pull["body"]}
        elif path.startswith("pulls/7/files"):
            page = int(path.rsplit("=", 1)[1])
            answer = [{"filename": n, "changes": c} for n, c in pull["files"][(page - 1) * 100:page * 100]]
        else:
            answer = {"size": 1} if path in pull["contents"] else None
        self.send_response(pull["status"] if answer is None else 200)
        self.end_headers()
        self.wfile.write(json.dumps(answer).encode())

    def log_message(self, *_):
        pass


class PrEvidence(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.server = HTTPServer(("127.0.0.1", 0), Api)
        threading.Thread(target=cls.server.serve_forever, daemon=True).start()
        cls.addClassCleanup(cls.server.server_close)
        cls.addClassCleanup(cls.server.shutdown)

    def check(self, body, files=(("web/cart.tsx", 40),), author="sam", contents=(), status=404):
        self.server.pull = {"body": body, "files": list(files), "author": author, "contents": contents, "status": status}
        run = subprocess.run([sys.executable, "-c", SCRIPT], capture_output=True, text=True, env={
            "PATH": os.environ["PATH"], "GITHUB_REPOSITORY": "acme/shop", "GH_TOKEN": "fake", "PULL": "7",
            "GITHUB_API_URL": f"http://127.0.0.1:{self.server.server_port}",
            **{name.upper().replace("-", "_"): value for name, value in INPUTS.items()}})
        return run.returncode, run.stdout + run.stderr

    def test_passes(self):
        for name, arguments in {
            "capture that loads": {"body": IMAGE, "contents": [f"contents/after.png?ref={SHA}"]},
            "capture on a branch with slashes": {
                "body": "![After](https://github.com/acme/shop/blob/pr-assets/fix/cart/after.png?raw=true)",
                "contents": ["contents/after.png?ref=pr-assets%2Ffix%2Fcart"]},
            "upload": {"body": "https://github.com/user-attachments/assets/12ab-34cd"},
            "linked video": {"body": f"[Flow](https://github.com/acme/shop/blob/{SHA}/flow.mp4)",
                             "contents": [f"contents/flow.mp4?ref={SHA}"]},
            "explained": {"body": "- No visible change: the page is behind a flag."},
            "no UI": {"body": None, "files": [("server/cart.ts", 400)]},
            "tests only": {"body": "", "files": [("web/cart.test.tsx", 400), ("web/e2e/cart.tsx", 90)]},
            "a few lines": {"body": "", "files": [("web/cart.tsx", 9)]},
            "bot": {"body": "", "author": "renovate[bot]"},
        }.items():
            with self.subTest(name):
                code, output = self.check(**arguments)
                self.assertEqual(code, 0, output)

    def test_fails(self):
        for name, arguments, message in [
            ("nothing", {"body": None}, "No screenshot"),
            ("captures not uploaded", {"body": "Screenshots exist but are not uploaded."}, "No screenshot"),
            ("no reason", {"body": "No visible change:"}, "No screenshot"),
            ("template comment", {"body": "<!-- No visible change: why -->"}, "No screenshot"),
            ("code block", {"body": f"```md\n{IMAGE}\n```"}, "No screenshot"),
            ("local path", {"body": "![After](./after.png)"}, "No screenshot"),
            ("deleted branch", {"body": IMAGE}, "does not load"),
            ("UI on the second page", {"body": "", "files": [("a.ts", 1)] * 100 + [("web/cart.tsx", 40)]}, "No screenshot"),
        ]:
            with self.subTest(name):
                code, output = self.check(**arguments)
                self.assertEqual(code, 1, output)
                self.assertIn(message, output)

    def test_an_api_error_is_not_a_missing_capture(self):
        code, output = self.check(IMAGE, status=500)
        self.assertEqual(code, 1)
        self.assertNotIn("::error", output)


if __name__ == "__main__":
    unittest.main()
