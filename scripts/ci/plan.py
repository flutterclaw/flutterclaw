#!/usr/bin/env python3
"""Decides which jobs of the workflow "ci" have to run, and tells GitHub.

    scripts/ci/plan.py            in a job of the workflow
    scripts/ci/test_plan.py       the test of this file

A job that has passed for the same commit does not run again, so what comes to master as it was on its branch is not
checked twice. On a branch the slow jobs for a single platform only run when something changes that they are about. On
master everything runs that has not passed, so nothing stays unchecked. In doubt a job runs.
"""

import json
import os
import re
import sys
import urllib.request

# How the names of its jobs begin.
JOBS = {
    "packages": "Packages: ",
    "app": "App: format",
    "app_tests": "App: tests",
    "android": "Android: app",
    "android_tests": "Android: Kotlin",
    "iphone_linux": "iPhone: ",
    "ios": "iOS build",
    "ios_release": "iOS release",
}

# Changes the outcome of every job.
ALL = r"\.github/(workflows/ci\.yml|actions/)|\.flutter-version$|pubspec\.lock$|scripts/ci/(test_)?plan\.py$"
IOS = (
    r"ios/|packages/[^/]+/(ios|pigeons)/|packages/[^/]+/pubspec\.yaml$|pubspec\.yaml$|assets/"
    r"|lib/main\.dart$|lib/boot/|scripts/ci/(check-ios-app|newest-xcode)\.sh$"
)
# Jobs that are not listed run for every change.
ABOUT = {
    "android_tests": r"android/|packages/[^/]+/(android|pigeons)/|scripts/ci/sandbox-conformance\.sh$",
    "iphone_linux": r"tool/iphone_linux/|packages/fc_native/ios/fc_native/Sources/(FcVm|fc_native/Machine)/",
    "ios": IOS,
    "ios_release": IOS,
}

# GitHub names no more files of one comparison.
MOST_FILES = 300


def touched(job, files):
    """Whether a job is about one of the files. None stands for files that nobody knows."""
    if files is None or job not in ABOUT:
        return True
    return any(re.match(ALL, file) or re.match(ABOUT[job], file) for file in files)


def passed(job, runs):
    """Whether all parts of a job have passed in one of the runs, each a list of (name, conclusion)."""
    for run in runs:
        parts = [conclusion for name, conclusion in run if name.startswith(JOBS[job])]
        if parts and all(conclusion == "success" for conclusion in parts):
            return True
    return False


def plan(files, runs, everything):
    return {job: (everything or touched(job, files)) and not passed(job, runs) for job in JOBS}


def ask(path):
    request = urllib.request.Request(
        f"{os.environ['GITHUB_API_URL']}/repos/{os.environ['GITHUB_REPOSITORY']}/{path}",
        headers={"Authorization": f"Bearer {os.environ['GITHUB_TOKEN']}", "Accept": "application/vnd.github+json"},
    )
    with urllib.request.urlopen(request, timeout=30) as answer:
        return json.load(answer)


def changed_files(base, head):
    files = ask(f"compare/{base}...{head}").get("files", [])
    if len(files) >= MOST_FILES:
        return None
    return [name for file in files for name in (file["filename"], file.get("previous_filename")) if name]


def runs_of(commit):
    """What the other runs for the commit say. Those of a pull request are for another state of the files."""
    runs = ask(f"actions/workflows/ci.yml/runs?head_sha={commit}&per_page=20")["workflow_runs"]
    return [
        [(job["name"], job["conclusion"]) for job in ask(f"actions/runs/{run['id']}/jobs?per_page=100")["jobs"]]
        for run in runs
        if str(run["id"]) != os.environ["GITHUB_RUN_ID"] and run["event"] == "push"
    ]


def careful(question, otherwise):
    try:
        return question()
    except (OSError, KeyError, ValueError) as error:
        print(f"::warning::GitHub did not answer, so more runs than has to: {error}")
        return otherwise


def main():
    event = os.environ["GITHUB_EVENT_NAME"]
    commit = os.environ["GITHUB_SHA"]
    files, runs = None, []
    if event == "pull_request":
        with open(os.environ["GITHUB_EVENT_PATH"], encoding="utf-8") as file:
            request = json.load(file)["pull_request"]
        files = careful(lambda: changed_files(request["base"]["sha"], request["head"]["sha"]), None)
    elif event == "push":
        files = careful(lambda: changed_files("master", commit), None)
        runs = careful(lambda: runs_of(commit), [])
    # Whoever starts it by hand wants all of it.
    everything = event == "workflow_dispatch" or os.environ["GITHUB_REF"] == "refs/heads/master"
    lines = [f"{job}={str(runs_now).lower()}" for job, runs_now in plan(files, runs, everything).items()]
    print("\n".join(lines))
    with open(os.environ["GITHUB_OUTPUT"], "a", encoding="utf-8") as output:
        output.write("\n".join(lines) + "\n")


if __name__ == "__main__":
    sys.exit(main())
