#!/usr/bin/env python3
"""Gives a build that was uploaded to App Store Connect to the testers of TestFlight.

    testflight.py check <build>                       fails when Apple cannot take this build
    testflight.py give <version> <build> <notes.txt>  waits until Apple is done with it, and gives it to all groups

ASC_KEY_P8, ASC_KEY_ID and ASC_ISSUER_ID are a key of App Store Connect. The App Store is never touched.
"""
import os
import sys
import time
import urllib.parse

from api import Refused, call, fail, notes, tell, token

BUNDLE = "ai.flutterclaw.flutterclaw"
# What a key cannot do at an identifier, and how Apple's page calls it.
BY_HAND = {
    "APP_GROUPS": "App Groups",
    "USERNOTIFICATIONS_COMMUNICATION": "Communication Notifications",
    "USERNOTIFICATIONS_TIMESENSITIVE": "Time Sensitive Notifications",
}
PARTS = {BUNDLE: list(BY_HAND), f"{BUNDLE}.Share": ["APP_GROUPS"], f"{BUNDLE}.FlutterClawWidgets": ["APP_GROUPS"]}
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
        apps = self.find("apps", {"filter[bundleId]": BUNDLE})
        app = next((app for app in apps if app["attributes"]["bundleId"] == BUNDLE), None)
        if not app:
            fail(f"This key of App Store Connect does not see the app {BUNDLE}.")
        self.app = app["id"]
        self.language = app["attributes"]["primaryLocale"]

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

    def write(self, method, path, kind, attributes=None, id=None, build=None):
        data = {"type": kind}
        if id:
            data["id"] = id
        if attributes:
            data["attributes"] = attributes
        if build:
            data["relationships"] = {"build": {"data": {"type": "builds", "id": build}}}
        return self._call(method, f"/v1/{path}", {"data": data})

    def builds(self, query):
        # Apple says nothing of builds in some states when it is not asked for them.
        states = "PROCESSING,FAILED,INVALID,VALID"
        return self.find("builds", {"filter[app]": self.app, "filter[processingState]": states, **query})

    def newest(self):
        """The highest build number that Apple has."""
        numbers = [build["attributes"]["version"] for build in self.builds({"fields[builds]": "version"})]
        return max((int(number) for number in numbers if number.isdigit()), default=0)

    def missing(self):
        """What a person still has to turn on, a line for each identifier."""
        known = self.find("bundleIds", {"filter[identifier]": ",".join(PARTS)})
        ids = {each["attributes"]["identifier"]: each["id"] for each in known}
        lines = []
        for part, needs in PARTS.items():
            rights = self._rights(ids[part]) if part in ids else ()
            if names := [BY_HAND[need] for need in needs if need not in rights]:
                lines.append(f"{part}: {', '.join(names)}")
        return lines

    def _rights(self, id):
        # Apple refuses a limit here, although its description of the question has one.
        answer = self._call("GET", f"/v1/bundleIds/{id}/bundleIdCapabilities")
        return {right["attributes"]["capabilityType"] for right in answer["data"]}

    def finished(self, version, number):
        """The build once Apple has looked through it, and where it stands with testers."""
        query = {"filter[version]": number, "filter[preReleaseVersion.version]": version}
        for left in reversed(range(TRIES)):
            found = self.builds(query)
            state = found[0]["attributes"]["processingState"] if found else "not there yet"
            if state == "VALID":
                build = found[0]["id"]
                about = self._call("GET", f"/v1/builds/{build}/buildBetaDetail")["data"]
                states = [about["attributes"][f"{side}BuildState"] for side in ("internal", "external")]
                if "PROCESSING" not in states:
                    print(f"Build {number} is ready", flush=True)
                    return build, about
            print(f"Build {number}: {state}", flush=True)
            if state in ("FAILED", "INVALID"):
                break
            if left:
                time.sleep(PAUSE)
        fail("Apple did not take the build. The mail to the account and App Store Connect say why.")

    def tell_testers(self, build, text):
        """Writes "What to Test"."""
        kind = "betaBuildLocalizations"
        there = self.find(kind, {"filter[build]": build})
        ours = [each["id"] for each in there if each["attributes"]["locale"] == self.language]
        if ours:
            self.write("PATCH", f"{kind}/{ours[0]}", kind, {"whatsNew": text}, id=ours[0])
        else:
            self.write("POST", kind, kind, {"locale": self.language, "whatsNew": text}, build=build)

    def give(self, build, about):
        """To all groups. Testers from outside wait until Apple has reviewed it."""
        inside, outside = [], []
        for group in self.find("betaGroups", {"filter[app]": self.app}):
            what = group["attributes"]
            (inside if what["isInternalGroup"] else outside).append(what["name"])
            # A group that gets every build by itself takes none from us.
            if not (what["isInternalGroup"] and what.get("hasAccessToAllBuilds")):
                self._add(group["id"], build)
        tell(f"TestFlight has it for: {', '.join(inside) or 'nobody of your team'}.")
        if outside:
            # Otherwise somebody would have to press a button after the review.
            kind = "buildBetaDetails"
            self.write("PATCH", f"{kind}/{about['id']}", kind, {"autoNotifyEnabled": True}, id=about["id"])
            self._submit(build, about["attributes"]["externalBuildState"], ", ".join(outside))

    def _add(self, group, build):
        """Apple sometimes does not find a build that it has just shown."""
        for left in reversed(range(5)):
            try:
                body = {"data": [{"type": "builds", "id": build}]}
                return self._call("POST", f"/v1/betaGroups/{group}/relationships/builds", body)
            except Refused as refusal:
                if refusal.status != 404 or not left:
                    raise
                time.sleep(PAUSE)

    def _submit(self, build, state, names):
        if state == "READY_FOR_BETA_SUBMISSION":
            kind = "betaAppReviewSubmissions"
            self.write("POST", kind, kind, build=build)
            tell(f"Apple reviews it for: {names}. They get it after that by themselves.")
        elif state in ("WAITING_FOR_BETA_REVIEW", "IN_BETA_REVIEW"):
            tell(f"Apple is reviewing it already for: {names}.")
        elif state in ("BETA_APPROVED", "READY_FOR_BETA_TESTING", "IN_BETA_TESTING"):
            tell(f"TestFlight has it for: {names}.")
        else:
            fail(f"Apple does not give it to: {names}. It says {state}. Look at the build in App Store Connect.")


def _two_numbers(signature):
    """openssl packs the two numbers of a signature into DER. A token has them one after the other."""
    at = 3 if signature[1] & 0x80 else 2
    numbers = b""
    for _ in range(2):
        size = signature[at + 1]
        numbers += int.from_bytes(signature[at + 2 : at + 2 + size], "big").to_bytes(32, "big")
        at += 2 + size
    return numbers


def check(connect, number):
    if lines := connect.missing():
        fail(
            "Apple would not sign the app yet, and no key can change that. docs/release.md says how a person does. "
            "What is missing at https://developer.apple.com/account/resources/identifiers/list:\n" + "\n".join(lines)
        )
    newest = connect.newest()
    print(f"The highest build at Apple is {newest}.")
    if int(number) <= newest:
        fail(f"Apple has build {newest}. Raise the number in pubspec.yaml above it, and push a new tag.")


def main(arguments):
    names = ("ASC_KEY_P8", "ASC_KEY_ID", "ASC_ISSUER_ID")
    secrets = [os.environ.get(name) for name in names]
    if missing := [name for name, secret in zip(names, secrets) if not secret]:
        fail(f"The secret {' and '.join(missing)} is missing. See docs/release.md.")
    match arguments:
        case ["check", number]:
            check(Connect(*secrets), number)
        case ["give", version, number, path]:
            text = notes(path, other="Android", limit=4000)
            connect = Connect(*secrets)
            build, about = connect.finished(version, number)
            connect.tell_testers(build, text)
            connect.give(build, about)
        case _:
            raise SystemExit(__doc__)


if __name__ == "__main__":
    try:
        main(sys.argv[1:])
    except Refused as refusal:
        fail(f"App Store Connect: {refusal}")
