"""What the scripts tell the stores, seen by two servers that answer like them.

    python3 scripts/ci/stores/test_stores.py
"""
import base64
import http.server
import json
import os
import subprocess
import sys
import tempfile
import threading
import unittest
import urllib.parse

HERE = os.path.dirname(os.path.abspath(__file__))
NOTES = os.path.join(HERE, "../../../docs/what-to-test.txt")


class Store(http.server.ThreadingHTTPServer):
    """Answers with [answers], by method and path. What is a function gets the body, and a number is a no."""

    def __init__(self, answers):
        super().__init__(("127.0.0.1", 0), Answer)
        self.answers = answers
        self.asked = []
        self.address = f"http://127.0.0.1:{self.server_port}"
        threading.Thread(target=self.serve_forever, daemon=True).start()

    def bodies(self, method, path):
        return [body for how, where, _, body in self.asked if (how, where) == (method, path)]


class Answer(http.server.BaseHTTPRequestHandler):
    def answer(self):
        url = urllib.parse.urlsplit(self.path)
        body = self.rfile.read(int(self.headers.get("Content-Length") or 0))
        if self.headers.get("Content-Type") == "application/json":
            body = json.loads(body)
        query = dict(urllib.parse.parse_qsl(url.query))
        self.server.asked.append((self.command, url.path, {**self.headers, "query": query}, body))
        answer = self.server.answers.get((self.command, url.path), (404, {"error": f"{self.command} {url.path}"}))
        if callable(answer):
            answer = answer(body)
        status, content = answer if isinstance(answer, tuple) else (200, answer)
        data = json.dumps(content).encode()
        self.send_response(status)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    do_GET = do_POST = do_PUT = do_PATCH = answer

    def log_message(self, *_):
        pass


def new_key(*algorithm):
    return subprocess.run(["openssl", "genpkey", *algorithm], capture_output=True, check=True, text=True).stdout


def part(token, index):
    text = token.split(".")[index]
    return base64.urlsafe_b64decode(text + "=" * (-len(text) % 4))


def is_signed(token, key, signature):
    """Whether openssl finds the [signature] of [token] right."""
    with tempfile.TemporaryDirectory() as folder:
        for name, content in (("key", key.encode()), ("signature", signature)):
            with open(f"{folder}/{name}", "wb") as file:
                file.write(content)
        return (
            subprocess.run(
                ["openssl", "dgst", "-sha256", "-prverify", f"{folder}/key", "-signature", f"{folder}/signature"],
                input=token.rpartition(".")[0].encode(),
                capture_output=True,
            ).returncode
            == 0
        )


def run(script, *arguments, **environment):
    return subprocess.run(
        [sys.executable, os.path.join(HERE, script), *arguments],
        env={"PATH": os.environ["PATH"], "PYTHONDONTWRITEBYTECODE": "1", **environment},
        capture_output=True,
        text=True,
        timeout=60,
    )


class PlayTest(unittest.TestCase):
    APP = "/androidpublisher/v3/applications/ai.flutterclaw.flutterclaw"
    EDIT = f"{APP}/edits/e1"

    @classmethod
    def setUpClass(cls):
        cls.key = new_key("-algorithm", "RSA", "-pkeyopt", "rsa_keygen_bits:2048")

    def setUp(self):
        self.commits = [{}]
        self.store = Store(
            {
                ("POST", "/token"): {"access_token": "of-google"},
                ("POST", f"{self.APP}/edits"): {"id": "e1"},
                ("GET", f"{self.EDIT}/tracks"): {
                    "tracks": [
                        {"track": "production", "releases": [{"status": "completed", "versionCodes": ["20"]}]},
                        {"track": "alpha", "releases": [{"status": "completed", "versionCodes": ["21"]}]},
                        {"track": "Friends", "releases": [{"status": "inProgress", "versionCodes": ["19"]}]},
                        {"track": "beta", "releases": [{"status": "draft", "versionCodes": ["18"]}]},
                        {"track": "wear:beta", "releases": [{"status": "completed", "versionCodes": ["2"]}]},
                        {"track": "internal"},
                    ]
                },
                ("GET", f"{self.EDIT}/bundles"): {"bundles": [{"versionCode": 20}, {"versionCode": 23}]},
                ("POST", f"/upload{self.EDIT}/bundles"): {"versionCode": 24},
                ("PUT", f"{self.EDIT}/tracks/alpha"): {},
                ("PUT", f"{self.EDIT}/tracks/Friends"): {},
                ("PUT", f"{self.EDIT}/tracks/internal"): {},
                ("POST", f"{self.EDIT}:commit"): lambda _: self.commits.pop(0),
            }
        )
        self.addCleanup(self.store.server_close)
        self.addCleanup(self.store.shutdown)

    def run_play(self, *arguments):
        account = {"client_email": "ci@example.com", "private_key": self.key, "token_uri": f"{self.store.address}/token"}
        return run("play.py", *arguments, PLAY_API=self.store.address, PLAY_SERVICE_ACCOUNT_JSON=json.dumps(account))

    def send(self):
        with tempfile.NamedTemporaryFile(suffix=".aab") as bundle:
            bundle.write(b"the app")
            bundle.flush()
            return self.run_play("send", bundle.name, NOTES)

    def test_signs_in_and_reaches_the_running_tests_only(self):
        done = self.send()
        self.assertEqual(done.returncode, 0, done.stderr)
        self.assertIn("Build 24 is on: alpha, Friends.", done.stdout)
        form = urllib.parse.parse_qs(self.store.bodies("POST", "/token")[0].decode())
        token = form["assertion"][0]
        self.assertEqual(json.loads(part(token, 1))["iss"], "ci@example.com")
        self.assertTrue(is_signed(token, self.key, part(token, 2)))
        self.assertEqual(self.store.bodies("POST", f"/upload{self.EDIT}/bundles"), [b"the app"])
        [put] = self.store.bodies("PUT", f"{self.EDIT}/tracks/alpha")
        [release] = put["releases"]
        self.assertEqual((release["versionCodes"], release["status"]), (["24"], "completed"))
        self.assertIn("Android: Settings", release["releaseNotes"][0]["text"])
        written = {path for method, path, _, _ in self.store.asked if method == "PUT"}
        self.assertEqual(written, {f"{self.EDIT}/tracks/alpha", f"{self.EDIT}/tracks/Friends"})
        inside = [headers for _, path, headers, _ in self.store.asked if path != "/token"]
        self.assertEqual({headers["Authorization"] for headers in inside}, {"Bearer of-google"})

    def test_the_first_one_goes_to_the_internal_test(self):
        self.store.answers[("GET", f"{self.EDIT}/tracks")] = {"tracks": [{"track": "production"}]}
        self.assertIn("is on: internal.", self.send().stdout)

    def test_leaves_a_draft_when_a_form_is_missing(self):
        self.commits = [(403, {"error": {"message": "You must complete the declaration."}}), {}]
        done = self.send()
        self.assertEqual(done.returncode, 1)
        self.assertIn("You must complete the declaration.", done.stderr)
        self.assertIn("as a draft for: alpha, Friends", done.stdout)
        puts = self.store.bodies("PUT", f"{self.EDIT}/tracks/alpha")
        self.assertEqual([put["releases"][0]["status"] for put in puts], ["completed", "draft"])

    def test_says_what_to_do_when_there_is_no_draft_either(self):
        self.commits = [(403, {}), (403, {})]
        done = self.send()
        self.assertEqual(done.returncode, 1)
        self.assertIn("Upload the App Bundle of this run in the Play Console", done.stderr)

    def test_knows_the_highest_build(self):
        self.assertEqual(self.run_play("check", "24").returncode, 0)
        late = self.run_play("check", "23")
        self.assertEqual(late.returncode, 1)
        self.assertIn("above 23", late.stderr)


class TestFlightTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.key = new_key("-algorithm", "EC", "-pkeyopt", "ec_paramgen_curve:P-256")

    def setUp(self):
        self.states = [None, "PROCESSING", "VALID"]
        self.store = Store(
            {
                ("GET", "/v1/apps"): {"data": [{"id": "app1"}]},
                ("GET", "/v1/builds"): lambda _: self.next_state(),
                ("GET", "/v1/builds/b22/betaBuildLocalizations"): {"data": []},
                ("POST", "/v1/betaBuildLocalizations"): (201, {}),
                ("PATCH", "/v1/betaBuildLocalizations/l1"): {},
                ("GET", "/v1/betaGroups"): {
                    "data": [
                        self.group("g1", "Team", inside=True, all_builds=True),
                        self.group("g2", "Family", inside=True),
                        self.group("g3", "Everybody", inside=False),
                    ]
                },
                ("POST", "/v1/betaGroups/g2/relationships/builds"): {},
                ("POST", "/v1/betaGroups/g3/relationships/builds"): {},
                ("POST", "/v1/betaAppReviewSubmissions"): (201, {}),
            }
        )
        self.addCleanup(self.store.server_close)
        self.addCleanup(self.store.shutdown)

    @staticmethod
    def group(id, name, inside, all_builds=False):
        attributes = {"name": name, "isInternalGroup": inside, "hasAccessToAllBuilds": all_builds}
        return {"id": id, "attributes": attributes}

    def next_state(self):
        state = self.states.pop(0) if len(self.states) > 1 else self.states[0]
        return {"data": state and [{"id": "b22", "attributes": {"processingState": state}}] or []}

    def run_testflight(self, *arguments):
        return run(
            "testflight.py",
            *arguments,
            ASC_API=self.store.address,
            ASC_PAUSE="0",
            ASC_KEY_P8=self.key.strip(),
            ASC_KEY_ID="KEY1",
            ASC_ISSUER_ID="issuer",
        )

    def give(self):
        return self.run_testflight("give", "2.0.0", "22", NOTES)

    def test_waits_for_apple_and_gives_it_to_all_groups(self):
        done = self.give()
        self.assertEqual(done.returncode, 0, done.stderr)
        self.assertIn("Build 22: PROCESSING\nBuild 22: VALID\n", done.stdout)
        query = [headers["query"] for _, path, headers, _ in self.store.asked if path == "/v1/builds"][0]
        self.assertEqual(
            (query["filter[app]"], query["filter[version]"], query["filter[preReleaseVersion.version]"]),
            ("app1", "22", "2.0.0"),
        )
        [words] = self.store.bodies("POST", "/v1/betaBuildLocalizations")
        self.assertEqual(words["data"]["attributes"]["locale"], "en-US")
        self.assertIn("Link WhatsApp", words["data"]["attributes"]["whatsNew"])
        self.assertNotIn("Android", words["data"]["attributes"]["whatsNew"])
        self.assertEqual(words["data"]["relationships"]["build"]["data"], {"type": "builds", "id": "b22"})
        for group in ("g2", "g3"):
            [added] = self.store.bodies("POST", f"/v1/betaGroups/{group}/relationships/builds")
            self.assertEqual(added, {"data": [{"type": "builds", "id": "b22"}]})
        self.assertIn("Team: gets every build by itself", done.stdout)
        self.assertEqual(len(self.store.bodies("POST", "/v1/betaAppReviewSubmissions")), 1)
        self.assertIn("Apple reviews it for: Everybody", done.stdout)

    def test_signs_as_apple_wants_it(self):
        self.give()
        token = self.store.asked[0][2]["Authorization"].removeprefix("Bearer ")
        header, claims, signature = json.loads(part(token, 0)), json.loads(part(token, 1)), part(token, 2)
        self.assertEqual(header, {"alg": "ES256", "kid": "KEY1", "typ": "JWT"})
        self.assertEqual((claims["iss"], claims["aud"]), ("issuer", "appstoreconnect-v1"))
        self.assertLessEqual(claims["exp"] - claims["iat"], 1200)
        self.assertEqual(len(signature), 64)
        with tempfile.TemporaryDirectory() as folder:
            numbers = [f"0x{signature[at : at + 32].hex()}" for at in (0, 32)]
            with open(f"{folder}/form", "w") as file:
                file.write("asn1=SEQUENCE:both\n[both]\nr=INTEGER:%s\ns=INTEGER:%s\n" % tuple(numbers))
            subprocess.run(
                ["openssl", "asn1parse", "-genconf", f"{folder}/form", "-noout", "-out", f"{folder}/packed"], check=True
            )
            with open(f"{folder}/packed", "rb") as file:
                self.assertTrue(is_signed(token, self.key, file.read()))

    def test_writes_over_the_words_that_are_there(self):
        there = {"data": [{"id": "l1", "attributes": {"locale": "en-US"}}]}
        self.store.answers[("GET", "/v1/builds/b22/betaBuildLocalizations")] = there
        self.assertEqual(self.give().returncode, 0)
        [words] = self.store.bodies("PATCH", "/v1/betaBuildLocalizations/l1")
        self.assertEqual(words["data"]["id"], "l1")
        self.assertEqual(self.store.bodies("POST", "/v1/betaBuildLocalizations"), [])

    def test_says_when_apple_does_not_take_it(self):
        self.states = ["INVALID"]
        done = self.give()
        self.assertEqual(done.returncode, 1)
        self.assertIn("Apple did not take the build", done.stderr)
        self.assertEqual(self.store.bodies("POST", "/v1/betaAppReviewSubmissions"), [])

    def test_passes_on_what_apple_says(self):
        refusal = (422, {"errors": [{"detail": "Another build is in review."}]})
        self.store.answers[("POST", "/v1/betaAppReviewSubmissions")] = refusal
        done = self.give()
        self.assertEqual(done.returncode, 1)
        self.assertIn("App Store Connect: 422", done.stderr)
        self.assertIn("Another build is in review.", done.stderr)

    def test_knows_the_highest_build(self):
        builds = {"data": [{"attributes": {"version": number}} for number in ("9", "21", "1.2.3")]}
        self.store.answers[("GET", "/v1/builds")] = builds
        self.assertEqual(self.run_testflight("check", "22").returncode, 0)
        late = self.run_testflight("check", "21")
        self.assertEqual(late.returncode, 1)
        self.assertIn("above 21", late.stderr)


if __name__ == "__main__":
    unittest.main()
