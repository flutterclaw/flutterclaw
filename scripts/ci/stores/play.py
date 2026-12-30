#!/usr/bin/env python3
"""Hands an App Bundle to the testers on Google Play.

    play.py check <build>                    fails when Google already has this build, or a later one
    play.py send <bundle.aab> <notes.txt>    puts it on every test that is running

PLAY_SERVICE_ACCOUNT_JSON is the key of a service account. Production is never touched.
"""
import json
import os
import sys
import time
import urllib.parse

from api import Refused, call, notes, token

PACKAGE = "ai.flutterclaw.flutterclaw"
API = os.environ.get("PLAY_API", "https://androidpublisher.googleapis.com")
APP = f"/androidpublisher/v3/applications/{PACKAGE}"


class Play:
    def __init__(self, account):
        now = int(time.time())
        claims = {
            "iss": account["client_email"],
            "scope": "https://www.googleapis.com/auth/androidpublisher",
            "aud": account["token_uri"],
            "iat": now,
            "exp": now + 3600,
        }
        form = {
            "grant_type": "urn:ietf:params:oauth:grant-type:jwt-bearer",
            "assertion": token({"alg": "RS256", "typ": "JWT"}, claims, account["private_key"]),
        }
        answer = call(
            "POST",
            account["token_uri"],
            body=urllib.parse.urlencode(form).encode(),
            content_type="application/x-www-form-urlencoded",
        )
        self.bearer = answer["access_token"]
        # Nothing in an edit counts before it is committed.
        self.edit = f"{APP}/edits/" + self._call("POST", f"{APP}/edits", {})["id"]

    def _call(self, method, path, body=None, **more):
        return call(method, API + path, self.bearer, body, **more)

    def tracks(self):
        return self._call("GET", f"{self.edit}/tracks").get("tracks", [])

    def newest(self):
        """The highest build number that Google has."""
        bundles = self._call("GET", f"{self.edit}/bundles").get("bundles", [])
        released = [code for track in self.tracks() for release in _releases(track) for code in _codes(release)]
        return max([bundle["versionCode"] for bundle in bundles] + released, default=0)

    def upload(self, path):
        with open(path, "rb") as file:
            bundle = file.read()
        answer = self._call(
            "POST",
            f"/upload{self.edit}/bundles?uploadType=media",
            bundle,
            content_type="application/octet-stream",
        )
        return answer["versionCode"]

    def release(self, track, code, text, status):
        release = {
            "versionCodes": [str(code)],
            "status": status,
            "releaseNotes": [{"language": "en-US", "text": text}],
        }
        self._call("PUT", f"{self.edit}/tracks/{track}", {"track": track, "releases": [release]})

    def commit(self):
        self._call("POST", f"{self.edit}:commit")


def running_tests(tracks):
    """The tests that have a release now, or the internal one where there is none yet."""
    running = [
        track["track"]
        for track in tracks
        # Those with a colon are for watches, cars and televisions.
        if track["track"] != "production" and ":" not in track["track"]
        if any(release.get("status") in ("completed", "inProgress") for release in _releases(track))
    ]
    return running or ["internal"]


def send(play, path, text):
    tests = running_tests(play.tracks())
    code = play.upload(path)
    for test in tests:
        play.release(test, code, text, "completed")
    try:
        play.commit()
        print(f"Build {code} is on: {', '.join(tests)}. Google may look at it before testers get it.")
        return True
    except Refused as refusal:
        print(f"Google did not take build {code}: {refusal}\n", file=sys.stderr)
    # Most often a form about a permission is missing. The Play Console shows it once a build that needs it is there.
    try:
        for test in tests:
            play.release(test, code, text, "draft")
        play.commit()
        print(
            f"Build {code} is in the Play Console as a draft for: {', '.join(tests)}. Fill in what is open under "
            "Policy and programs, App content, and start it there. docs/release.md has the texts."
        )
    except Refused as refusal:
        print(
            f"Not as a draft either: {refusal}\nUpload the App Bundle of this run in the Play Console, under Test and "
            "release, and fill in what is open under Policy and programs, App content.",
            file=sys.stderr,
        )
    return False


def _releases(track):
    return track.get("releases", [])


def _codes(release):
    return [int(code) for code in release.get("versionCodes", [])]


def main(arguments):
    secret = os.environ.get("PLAY_SERVICE_ACCOUNT_JSON")
    if not secret:
        return "PLAY_SERVICE_ACCOUNT_JSON is missing. See docs/release.md."
    match arguments:
        case ["check", build]:
            newest = Play(json.loads(secret)).newest()
            print(f"The highest build at Google is {newest}.")
            return None if int(build) > newest else f"Raise the build number in pubspec.yaml above {newest}."
        case ["send", bundle, path]:
            text = notes(path, other="iPhone", limit=500)
            return None if send(Play(json.loads(secret)), bundle, text) else 1
    return __doc__


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv[1:]))
    except Refused as refusal:
        sys.exit(f"Google Play: {refusal}")
