"""What both stores need: requests with JSON, a sign-in with a key of ours, and the text for testers.

Python alone is enough, with openssl for the signatures.
"""
import base64
import json
import os
import subprocess
import tempfile
import time
import urllib.error
import urllib.request


class Refused(Exception):
    """A store said no. The text is what it said."""

    def __init__(self, status, text):
        super().__init__(f"{status}: {text}")
        self.status = status
        self.text = text


def token(header, claims, key, change=lambda signature: signature):
    """A JSON Web Token signed with the private [key]. [change] brings the signature into the form a store wants."""
    unsigned = b".".join(_encode(json.dumps(part).encode()) for part in (header, claims))
    with tempfile.NamedTemporaryFile("w") as file:  # Only this user can read it.
        file.write(key)
        file.flush()
        signature = subprocess.run(
            ["openssl", "dgst", "-sha256", "-sign", file.name], input=unsigned, capture_output=True, check=True
        ).stdout
    return (unsigned + b"." + _encode(change(signature))).decode()


def call(method, url, bearer=None, body=None, content_type="application/json"):
    """The answer of a store. Reading is tried again when the store or the network stumbles, and writing is not."""
    data = body if body is None or isinstance(body, bytes) else json.dumps(body).encode()
    headers = {"Content-Type": content_type} if data is not None else {}
    if bearer:
        headers["Authorization"] = f"Bearer {bearer}"
    for left in reversed(range(4 if method == "GET" else 1)):
        try:
            request = urllib.request.Request(url, data=data, method=method, headers=headers)
            with urllib.request.urlopen(request, timeout=900) as response:
                return json.loads(response.read() or b"{}")
        except urllib.error.HTTPError as error:
            if error.code < 500 or not left:
                raise Refused(error.code, error.read().decode(errors="replace")) from None
        except urllib.error.URLError as error:
            if not left:
                raise Refused("no answer", str(error.reason)) from None
        time.sleep(5)


def notes(path, other, limit):
    """What testers read, without the lines that begin with the name of the [other] kind of phone."""
    with open(path, encoding="utf-8") as file:
        text = "".join(line for line in file if not line.startswith(f"- {other}:")).strip()
    size = len(text.encode("utf-16-le")) // 2  # As the stores count.
    if size > limit:
        fail(f"{path} has {size} characters, and {limit} are allowed.")
    return text


def tell(text):
    """Says what the owner of the app wants to know. On GitHub it stands on the page of the run too."""
    print(text, flush=True)
    if page := os.environ.get("GITHUB_STEP_SUMMARY"):
        with open(page, "a", encoding="utf-8") as file:
            file.write(text + "\n\n")


def fail(text):
    """Ends the script, and says why on the page of the run too."""
    if os.environ.get("GITHUB_ACTIONS"):
        line = text.replace("%", "%25").replace("\r", "%0D").replace("\n", "%0A")
        print(f"::error::{line}", flush=True)
    raise SystemExit(text)


def _encode(data):
    return base64.urlsafe_b64encode(data).rstrip(b"=")
