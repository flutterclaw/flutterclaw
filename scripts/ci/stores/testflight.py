#!/usr/bin/env python3
"""Gives a build that was uploaded to App Store Connect to the testers of TestFlight.

    testflight.py check <build>                       fails when Apple already has this build, or a later one
    testflight.py give <version> <build> <notes.txt>  waits until Apple is done with it, and gives it to all groups

ASC_KEY_P8, ASC_KEY_ID and ASC_ISSUER_ID are a key of App Store Connect. The App Store is never touched.
"""
import os
import sys
import time
import urllib.parse

from api import Refused, call, notes, token

BUNDLE = "ai.flutterclaw.flutterclaw"
API = os.environ.get("ASC_API", "https://api.appstoreconnect.apple.com")
PAUSE = float(os.environ.get("ASC_PAUSE", "30"))
# Apple usually needs less than half an hour.
TRIES = 180


class Connect:
    def __init__(self, key, key_id, issuer):
        self._key = key if key.endswith("\n") else key + "\n"
        self._key_id = key_id
        self._issuer = issuer
        self._bearer = None
        self._until = 0
        self.app = self.find("apps", {"filter[bundleId]": BUNDLE})[0]["id"]

    def _call(self, method, path, body=None):
        now = int(time.time())
        if now > self._until - 120:
            self._until = now + 1000  # Apple allows twenty minutes.
            header = {"alg": "ES256", "kid": self._key_id, "typ": "JWT"}
            claims = {"iss": self._issuer, "iat": now, "exp": self._until, "aud": "appstoreconnect-v1"}
            self._bearer = token(header, claims, self._key, change=_two_numbers)
        return call(method, API + path, self._bearer, body)

    def find(self, what, query):
        """All of [what], also where the answer has several pages."""
        path = f"/v1/{what}?{urllib.parse.urlencode({'limit': 200, **query})}"
        found = []
        while path:
            answer = self._call("GET", path)
            found += answer["data"]
            after = answer.get("links", {}).get("next")
            path = after and after.removeprefix(API)
        return found

    def write(self, method, path, kind, attributes=None, relationships=None, id=None):
        data = {"type": kind}
        if id:
            data["id"] = id
        if attributes:
            data["attributes"] = attributes
        if relationships:
            data["relationships"] = {
                name: {"data": {"type": other, "id": key}} for name, (other, key) in relationships.items()
            }
        return self._call(method, f"/v1/{path}", {"data": data})

    def newest(self):
        """The highest build number that Apple has."""
        builds = self.find("builds", {"filter[app]": self.app, "fields[builds]": "version"})
        numbers = [build["attributes"]["version"] for build in builds]
        return max((int(number) for number in numbers if number.isdigit()), default=0)

    def finished(self, version, number):
        """The build, once Apple has looked through it."""
        query = {
            "filter[app]": self.app,
            "filter[version]": number,
            "filter[preReleaseVersion.version]": version,
        }
        for left in reversed(range(TRIES)):
            found = self.find("builds", query)
            state = found[0]["attributes"]["processingState"] if found else "not there yet"
            print(f"Build {number}: {state}", flush=True)
            if state == "VALID":
                return found[0]["id"]
            if state in ("FAILED", "INVALID"):
                break
            if left:
                time.sleep(PAUSE)
        raise SystemExit("Apple did not take the build. The mail to the account and App Store Connect say why.")

    def tell(self, build, text):
        """Writes "What to Test"."""
        there = self.find(f"builds/{build}/betaBuildLocalizations", {})
        ours = [each["id"] for each in there if each["attributes"]["locale"] == "en-US"]
        kind = "betaBuildLocalizations"
        if ours:
            self.write("PATCH", f"{kind}/{ours[0]}", kind, {"whatsNew": text}, id=ours[0])
        else:
            words = {"locale": "en-US", "whatsNew": text}
            self.write("POST", kind, kind, words, {"build": ("builds", build)})

    def give(self, build):
        """To all groups. Testers from outside wait until Apple has reviewed it."""
        outside = []
        for group in self.find("betaGroups", {"filter[app]": self.app}):
            about = group["attributes"]
            if not about["isInternalGroup"]:
                outside.append(about["name"])
            elif about.get("hasAccessToAllBuilds"):
                print(f"{about['name']}: gets every build by itself")
                continue
            path = f"/v1/betaGroups/{group['id']}/relationships/builds"
            self._call("POST", path, {"data": [{"type": "builds", "id": build}]})
            print(f"{about['name']}: has it")
        if outside:
            self.write(
                "POST", "betaAppReviewSubmissions", "betaAppReviewSubmissions", None, {"build": ("builds", build)}
            )
            print("Apple reviews it for: " + ", ".join(outside))


def _two_numbers(signature):
    """openssl packs the two numbers of a signature into DER. A token has them one after the other."""
    at = 3 if signature[1] & 0x80 else 2
    numbers = b""
    for _ in range(2):
        size = signature[at + 1]
        numbers += int.from_bytes(signature[at + 2 : at + 2 + size], "big").to_bytes(32, "big")
        at += 2 + size
    return numbers


def main(arguments):
    names = ("ASC_KEY_P8", "ASC_KEY_ID", "ASC_ISSUER_ID")
    secrets = [os.environ.get(name) for name in names]
    if not all(secrets):
        return f"{' and '.join(n for n, s in zip(names, secrets) if not s)} missing. See docs/release.md."
    match arguments:
        case ["check", number]:
            newest = Connect(*secrets).newest()
            print(f"The highest build at Apple is {newest}.")
            return None if int(number) > newest else f"Raise the build number in pubspec.yaml above {newest}."
        case ["give", version, number, path]:
            text = notes(path, other="Android", limit=4000)
            connect = Connect(*secrets)
            build = connect.finished(version, number)
            connect.tell(build, text)
            connect.give(build)
            return None
    return __doc__


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv[1:]))
    except Refused as refusal:
        sys.exit(f"App Store Connect: {refusal}")
