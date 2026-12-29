#!/usr/bin/env python3
"""Uploads an App Bundle to the open test of Google Play.

    PLAY_SERVICE_ACCOUNT_JSON=... publish-play.py <bundle.aab>

DRAFT=true leaves the release as a draft. Needs openssl, and no packages.
"""
import base64
import json
import os
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request

PACKAGE = "ai.flutterclaw.flutterclaw"
API = os.environ.get("PLAY_API", "https://androidpublisher.googleapis.com")
EDITS = f"/androidpublisher/v3/applications/{PACKAGE}/edits"


def encode(data):
    return base64.urlsafe_b64encode(data).rstrip(b"=")


def call(method, url, body=None, headers=None):
    request = urllib.request.Request(url, data=body, method=method, headers=headers or {})
    try:
        with urllib.request.urlopen(request, timeout=600) as response:
            return json.loads(response.read() or b"{}")
    except urllib.error.HTTPError as error:
        sys.exit(f"{method} {urllib.parse.urlsplit(url).path}: {error.code}\n{error.read().decode(errors='replace')}")


def sign_in(account):
    now = int(time.time())
    claims = {
        "iss": account["client_email"],
        "scope": "https://www.googleapis.com/auth/androidpublisher",
        "aud": account["token_uri"],
        "iat": now,
        "exp": now + 3600,
    }
    unsigned = encode(b'{"alg":"RS256","typ":"JWT"}') + b"." + encode(json.dumps(claims).encode())
    with tempfile.NamedTemporaryFile("w") as key:  # readable by this user only
        key.write(account["private_key"])
        key.flush()
        signature = subprocess.run(
            ["openssl", "dgst", "-sha256", "-sign", key.name], input=unsigned, capture_output=True, check=True
        ).stdout
    form = urllib.parse.urlencode(
        {
            "grant_type": "urn:ietf:params:oauth:grant-type:jwt-bearer",
            "assertion": (unsigned + b"." + encode(signature)).decode(),
        }
    )
    return call("POST", account["token_uri"], form.encode())["access_token"]


def main():
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    secret = os.environ.get("PLAY_SERVICE_ACCOUNT_JSON", "")
    if not secret:
        sys.exit("The secret PLAY_SERVICE_ACCOUNT_JSON is missing. See docs/release.md.")
    with open(sys.argv[1], "rb") as file:
        bundle = file.read()
    signed_in = {"Authorization": "Bearer " + sign_in(json.loads(secret))}
    edit = call("POST", API + EDITS, b"", signed_in)["id"]
    uploaded = call(
        "POST",
        f"{API}/upload{EDITS}/{edit}/bundles?uploadType=media",
        bundle,
        signed_in | {"Content-Type": "application/octet-stream"},
    )
    code = str(uploaded["versionCode"])
    status = "draft" if os.environ.get("DRAFT") == "true" else "completed"
    release = {"versionCodes": [code], "status": status}
    call(
        "PUT",
        f"{API}{EDITS}/{edit}/tracks/beta",
        json.dumps({"track": "beta", "releases": [release]}).encode(),
        signed_in | {"Content-Type": "application/json"},
    )
    call("POST", f"{API}{EDITS}/{edit}:commit", b"", signed_in)
    print(f"Build {code} is on the open testing track ({status}).")


if __name__ == "__main__":
    main()
