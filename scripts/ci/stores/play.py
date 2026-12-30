#!/usr/bin/env python3
"""Hands an App Bundle to the testers on Google Play.

    play.py check <build>                    fails when Google already has this build, or a later one
    play.py send <bundle.aab> <notes.txt>    puts it on every test that is running

PLAY_SERVICE_ACCOUNT_JSON is the key of a service account. Without it, both only say what is left to do by hand.
Production is never touched.
"""
import json
import os
import sys
import time
import urllib.parse

from api import Refused, call, fail, notes, tell, token

PACKAGE = "ai.flutterclaw.flutterclaw"
API = os.environ.get("PLAY_API", "https://androidpublisher.googleapis.com")
APP = f"/androidpublisher/v3/applications/{PACKAGE}"
BY_HAND = (
    'Take the App Bundle from "android", under Artifacts on the page of this run, and upload it in the Play Console, '
    "under Test and release. docs/release.md has the texts for the forms."
)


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
        self.open()

    def _call(self, method, path, body=None, **more):
        return call(method, API + path, self.bearer, body, **more)

    def open(self):
        """Begins an edit, which ends the one before. Nothing in it counts until it is committed."""
        self.edit = f"{APP}/edits/" + self._call("POST", f"{APP}/edits", {})["id"]

    def tracks(self):
        return self._call("GET", f"{self.edit}/tracks").get("tracks", [])

    def newest(self):
        """The highest build number that Google has."""
        bundles = self._call("GET", f"{self.edit}/bundles").get("bundles", [])
        released = [code for track in self.tracks() for release in _releases(track) for code in _codes(release)]
        return max([bundle["versionCode"] for bundle in bundles] + released, default=0)

    def offer(self, path, tests, text, status):
        """Puts the bundle on the [tests] and returns its build number."""
        with open(path, "rb") as file:
            bundle = file.read()
        code = self._call(
            "POST",
            f"/upload{self.edit}/bundles?uploadType=media",
            bundle,
            content_type="application/octet-stream",
        )["versionCode"]
        # Google refuses notes in a language that the page of the app does not have.
        language = self._call("GET", f"{self.edit}/details")["defaultLanguage"]
        release = {
            "versionCodes": [str(code)],
            "status": status,
            "releaseNotes": [{"language": language, "text": text}],
        }
        for test in tests:
            place = f"{self.edit}/tracks/{urllib.parse.quote(test, safe='')}"
            self._call("PUT", place, {"track": test, "releases": [release]})
        self._commit()
        return code

    def _commit(self):
        # Without this, Google would stop the review of a build that waits for it, and begin again.
        address = f"{self.edit}:commit?changesInReviewBehavior=ERROR_IF_IN_REVIEW"
        try:
            self._call("POST", address)
        except Refused as refusal:
            # After Google has refused an app, a person has to send the changes to the review.
            if "set the query parameter changesNotSentForReview to true" not in refusal.text:
                raise
            self._call("POST", f"{address}&changesNotSentForReview=true")
            tell('Google Play waits for you: press "Send for review" in the Play Console, under Publishing overview.')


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
    names = ", ".join(tests)
    try:
        code = play.offer(path, tests, text, "completed")
        tell(f"Google Play has build {code} for: {names}. Google may look at it before the testers get it.")
        return
    except Refused as refusal:
        print(f"Google does not give it to testers yet: {refusal}\n", flush=True)
    # Most often the form about a new permission is missing. The Play Console offers it when a draft needs it.
    try:
        play.open()
        code = play.offer(path, tests, text, "draft")
    except Refused as refusal:
        fail(f"Google Play did not take the build: {refusal}\n{BY_HAND}")
    tell(
        f"Google Play waits for you: build {code} is a draft for: {names}. Open it in the Play Console, fill in the "
        "forms that it asks for, with the texts of docs/release.md, and start it."
    )


def _releases(track):
    return track.get("releases", [])


def _codes(release):
    return [int(code) for code in release.get("versionCodes", [])]


def main(arguments):
    secret = os.environ.get("PLAY_SERVICE_ACCOUNT_JSON")
    match arguments:
        case ["check", _] if not secret:
            print("There is no key for Google Play.")
        case ["send", _, _] if not secret:
            tell(f"Google Play waits for you, because there is no key for it. {BY_HAND}")
        case ["check", build]:
            newest = Play(json.loads(secret)).newest()
            print(f"The highest build at Google is {newest}.")
            if int(build) <= newest:
                fail(f"Google Play has build {newest}. Raise the number in pubspec.yaml above it, and push a new tag.")
        case ["send", bundle, path]:
            send(Play(json.loads(secret)), bundle, notes(path, other="iPhone", limit=500))
        case _:
            raise SystemExit(__doc__)


if __name__ == "__main__":
    try:
        main(sys.argv[1:])
    except Refused as refusal:
        fail(f"Google Play: {refusal}")
