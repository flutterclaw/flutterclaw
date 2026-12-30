#!/usr/bin/env python3
"""The test of plan.py. Needs no network."""

import os
import re
import unittest

import plan

HERE = os.path.dirname(os.path.abspath(__file__))


def running(files, runs=(), everything=False):
    return {job for job, runs_now in plan.plan(files, runs, everything).items() if runs_now}


ALWAYS = {"packages", "app", "app_tests", "android"}


class PlanTest(unittest.TestCase):
    def test_a_branch_leaves_out_what_it_does_not_touch(self):
        self.assertEqual(running(["lib/features/chat/page.dart", "docs/ios/notes.md"]), ALWAYS)
        self.assertEqual(
            running(["packages/fc_native/ios/fc_native/Package.swift"]), ALWAYS | {"ios", "ios_release"}
        )
        self.assertEqual(running(["packages/fc_native/android/build.gradle.kts"]), ALWAYS | {"android_tests"})
        self.assertIn("iphone_linux", running(["tool/iphone_linux/init/init.c"]))
        self.assertEqual(
            running(["packages/fc_native/pigeons/line.dart"]), ALWAYS | {"ios", "ios_release", "android_tests"}
        )

    def test_in_doubt_everything_runs(self):
        everything = set(plan.JOBS)
        self.assertEqual(running(None), everything)
        self.assertEqual(running([".flutter-version"]), everything)
        self.assertEqual(running(["docs/a.md"], everything=True), everything)

    def test_what_has_passed_for_the_commit_does_not_run_again(self):
        run = [
            ("App: tests 1 of 2", "success"),
            ("App: tests 2 of 2", "failure"),
            ("App: format, analysis, texts", "success"),
            ("iOS build and tests", "skipped"),
            ("Android: app", None),
        ]
        left = running(None, [run], everything=True)
        self.assertEqual(left, set(plan.JOBS) - {"app"})
        again = [("App: tests 1 of 2", "success"), ("App: tests 2 of 2", "success")]
        self.assertNotIn("app_tests", running(None, [run, again], everything=True))

    def test_the_workflow_has_these_jobs(self):
        with open(os.path.join(HERE, "../../.github/workflows/ci.yml"), encoding="utf-8") as file:
            workflow = file.read()
        names = re.findall(r'^    name: "?(.+?)"?$', workflow, re.MULTILINE)
        for job, start in plan.JOBS.items():
            self.assertEqual(len([name for name in names if name.startswith(start)]), 1, job)
            self.assertEqual(workflow.count(f"if: needs.plan.outputs.{job} == 'true'"), 1, job)
            self.assertIn(f"      {job}: ${{{{ steps.plan.outputs.{job} }}}}\n", workflow)


if __name__ == "__main__":
    unittest.main()
