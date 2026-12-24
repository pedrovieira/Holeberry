"""Unacquired-job re-run safeguards, exercised without network access."""

import contextlib
import io
from pathlib import Path
import sys
import unittest
from unittest.mock import patch

CI_DIR = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(CI_DIR))

import rerun_unacquired  # noqa: E402

REPO = "owner/repo"
RUN_ID = "42"
WORKFLOW_ID = 7
BRANCH = "feature/test"
REPO_ID = 1001
NOT_ACQUIRED = "The job was not acquired by Runner of type hosted even after multiple attempts"
CONCURRENCY = "Canceling since a higher priority waiting request for 'CI-1' exists"


def job(job_id, name, conclusion, runner_name="xcode-27", steps=None):
    return {
        "id": job_id,
        "name": name,
        "conclusion": conclusion,
        "runner_name": runner_name,
        "steps": [] if steps is None else steps,
    }


def run_payload(**overrides):
    value = {
        "id": 42,
        "status": "completed",
        "conclusion": "failure",
        "run_attempt": 1,
        "workflow_id": WORKFLOW_ID,
        "event": "pull_request",
        "head_branch": BRANCH,
        "run_number": 10,
        "head_repository": {"id": REPO_ID},
    }
    value.update(overrides)
    return value


def not_acquired_job(job_id, name):
    return job(job_id, name, "cancelled", runner_name="", steps=[])


class FakeGh:
    """Stand-in for call_gh that records calls and returns canned responses."""

    def __init__(self, run, jobs_pages, annotations, workflow_pages):
        self.run = run
        self.jobs_pages = jobs_pages
        self.annotations = annotations
        self.workflow_pages = workflow_pages
        self.calls = []

    def __call__(self, args):
        self.calls.append(args)
        endpoint = next((arg for arg in args if arg.startswith("repos/")), "")
        if endpoint == f"repos/{REPO}/actions/runs/{RUN_ID}":
            return self.run
        if endpoint == f"repos/{REPO}/actions/runs/{RUN_ID}/rerun-failed-jobs":
            return None
        if endpoint == (
            f"repos/{REPO}/actions/runs/{RUN_ID}/attempts/{self.run['run_attempt']}/jobs?per_page=100"
        ):
            return self.pages(self.jobs_pages, args)
        if "/workflows/" in endpoint and endpoint.endswith("/runs"):
            return self.pages(self.workflow_pages, args)
        if "/check-runs/" in endpoint and endpoint.endswith("/annotations"):
            job_id = int(endpoint.split("/check-runs/", 1)[1].split("/", 1)[0])
            return self.annotations.get(job_id, [])
        raise AssertionError(f"Unexpected gh call: {args}")

    @staticmethod
    def pages(pages, args):
        if "--paginate" in args and "--slurp" in args:
            return pages
        return pages[:1]


class RerunUnacquiredTests(unittest.TestCase):
    def fake(self, run=None, jobs_pages=None, annotations=None, workflow_pages=None):
        return FakeGh(
            run_payload() if run is None else run,
            [{"jobs": []}] if jobs_pages is None else jobs_pages,
            annotations or {},
            workflow_pages or [],
        )

    def process(self, fake):
        output = io.StringIO()
        with patch.object(rerun_unacquired, "call_gh", fake), contextlib.redirect_stdout(output):
            result = rerun_unacquired.process_run(REPO, RUN_ID)
        return result, output.getvalue(), fake.calls

    def assert_posted(self, calls):
        posts = [call for call in calls if "POST" in call]
        self.assertEqual(len(posts), 1, calls)

    def assert_not_posted(self, calls):
        posts = [call for call in calls if "POST" in call]
        self.assertEqual(posts, [], calls)

    def test_not_acquired_job_with_successful_jobs_is_rerun(self):
        fake = self.fake(
            jobs_pages=[{"jobs": [
                job(1, "test", "success"),
                not_acquired_job(2, "app-tests"),
            ]}],
            annotations={2: [{"message": NOT_ACQUIRED}]},
        )
        status, output, calls = self.process(fake)
        self.assertIsNone(status)
        self.assert_posted(calls)
        self.assertIn("app-tests", output)
        self.assertIn("attempt 1", output)
        annotation_calls = [call for call in calls if "/check-runs/" in " ".join(call)]
        self.assertEqual(len(annotation_calls), 1)
        self.assertIn("check-runs/2/annotations", annotation_calls[0][-1])

    def test_several_not_acquired_jobs_with_skipped_dependent_is_rerun(self):
        fake = self.fake(
            jobs_pages=[{"jobs": [
                not_acquired_job(1, "test"),
                not_acquired_job(2, "app-tests"),
                job(3, "drift", "skipped", runner_name=""),
            ]}],
            annotations={
                1: [{"message": NOT_ACQUIRED}, {"message": "Runner capacity notice"}],
                2: [{"message": NOT_ACQUIRED}],
            },
        )
        status, output, calls = self.process(fake)
        self.assertIsNone(status)
        self.assert_posted(calls)
        self.assertIn("test", output)
        self.assertIn("app-tests", output)

    def test_real_failure_is_not_rerun(self):
        fake = self.fake(
            jobs_pages=[{"jobs": [
                job(1, "test", "success"),
                job(2, "app-tests", "failure", steps=[{"name": "Run tests"}]),
            ]}],
        )
        status, output, calls = self.process(fake)
        self.assertIsNone(status)
        self.assert_not_posted(calls)
        self.assertIn("job app-tests failed for another reason", output)

    def test_real_failure_plus_not_acquired_job_is_not_rerun(self):
        fake = self.fake(
            jobs_pages=[{"jobs": [
                not_acquired_job(1, "test"),
                job(2, "app-tests", "failure", steps=[{"name": "Run tests"}]),
            ]}],
            annotations={1: [{"message": NOT_ACQUIRED}]},
        )
        status, output, calls = self.process(fake)
        self.assertIsNone(status)
        self.assert_not_posted(calls)
        self.assertIn("job app-tests failed for another reason", output)

    def test_cancelled_run_is_not_rerun(self):
        fake = self.fake(run=run_payload(conclusion="cancelled"))
        status, output, calls = self.process(fake)
        self.assertIsNone(status)
        self.assert_not_posted(calls)
        self.assertEqual(len(calls), 1)
        self.assertEqual(len(output.strip().splitlines()), 1)

    def test_cancelled_job_with_concurrency_annotation_is_not_rerun(self):
        fake = self.fake(
            jobs_pages=[{"jobs": [not_acquired_job(1, "test")]}],
            annotations={1: [{"message": CONCURRENCY}]},
        )
        status, output, calls = self.process(fake)
        self.assertIsNone(status)
        self.assert_not_posted(calls)
        self.assertIn("test", output)
        self.assertEqual(len(output.strip().splitlines()), 1)

    def test_cancelled_job_with_steps_or_runner_is_not_rerun(self):
        cases = [
            job(1, "with-steps", "cancelled", runner_name="", steps=[{"name": "Run"}]),
            job(1, "with-runner", "cancelled", runner_name="xcode-27", steps=[]),
        ]
        for cancelled in cases:
            with self.subTest(job=cancelled["name"]):
                fake = self.fake(
                    jobs_pages=[{"jobs": [cancelled]}],
                    annotations={1: [{"message": NOT_ACQUIRED}]},
                )
                status, output, calls = self.process(fake)
                self.assertIsNone(status)
                self.assert_not_posted(calls)
                self.assertIn(cancelled["name"], output)
                self.assertFalse(any("/check-runs/" in " ".join(call) for call in calls))

    def test_timed_out_job_is_not_rerun(self):
        fake = self.fake(
            jobs_pages=[{"jobs": [job(1, "timed-out", "timed_out", runner_name="", steps=[])]}],
            annotations={1: [{"message": NOT_ACQUIRED}]},
        )
        status, output, calls = self.process(fake)
        self.assertIsNone(status)
        self.assert_not_posted(calls)
        self.assertIn("timed-out", output)

    def test_rerun_attempt_limit(self):
        for attempt, rerun in ((1, True), (2, True), (3, True), (4, False)):
            with self.subTest(attempt=attempt):
                fake = self.fake(
                    run=run_payload(run_attempt=attempt),
                    jobs_pages=[{"jobs": [not_acquired_job(1, "test")]}],
                    annotations={1: [{"message": NOT_ACQUIRED}]},
                )
                status, output, calls = self.process(fake)
                self.assertIsNone(status)
                if rerun:
                    self.assert_posted(calls)
                    self.assertIn(f"attempt {attempt}", output)
                else:
                    self.assert_not_posted(calls)
                    self.assertEqual(len(output.strip().splitlines()), 1)

    def test_newer_pull_request_run_blocks_rerun(self):
        fake = self.fake(
            jobs_pages=[{"jobs": [not_acquired_job(1, "test")]}],
            annotations={1: [{"message": NOT_ACQUIRED}]},
            workflow_pages=[{"workflow_runs": [
                {"run_number": 9, "head_repository": {"id": REPO_ID}},
                {"run_number": 11, "head_repository": {"id": REPO_ID}},
            ]}],
        )
        status, output, calls = self.process(fake)
        self.assertIsNone(status)
        self.assert_not_posted(calls)
        self.assertIn("newer pull request run", output)
        self.assertNotIn(BRANCH, output)
        workflow_calls = [call for call in calls if any("/workflows/" in arg for arg in call)]
        self.assertEqual(len(workflow_calls), 1)
        args = workflow_calls[0]
        self.assertIn("--method", args)
        self.assertIn("GET", args)
        self.assertIn("event=pull_request", args)
        self.assertIn(f"branch={BRANCH}", args)
        self.assertIn("per_page=100", args)

    def test_newer_run_from_another_fork_with_same_branch_is_ignored(self):
        fake = self.fake(
            jobs_pages=[{"jobs": [not_acquired_job(1, "test")]}],
            annotations={1: [{"message": NOT_ACQUIRED}]},
            workflow_pages=[{"workflow_runs": [
                {"run_number": 11, "head_repository": {"id": 9999}},
                {"run_number": 12, "head_repository": None},
            ]}],
        )
        status, output, calls = self.process(fake)
        self.assertIsNone(status)
        self.assert_posted(calls)

    def test_push_run_skips_newer_run_check(self):
        fake = self.fake(
            run=run_payload(event="push", head_branch="main"),
            jobs_pages=[{"jobs": [not_acquired_job(1, "test")]}],
            annotations={1: [{"message": NOT_ACQUIRED}]},
            workflow_pages=[{"workflow_runs": [
                {"run_number": 11, "head_repository": {"id": REPO_ID}},
            ]}],
        )
        status, output, calls = self.process(fake)
        self.assertIsNone(status)
        self.assert_posted(calls)
        self.assertFalse(any("/workflows/" in " ".join(call) for call in calls))

    def test_jobs_on_two_pages_are_all_read(self):
        fake = self.fake(
            jobs_pages=[
                {"jobs": [job(1, "test", "success"), not_acquired_job(2, "lint")]},
                {"jobs": [not_acquired_job(3, "app-tests")]},
            ],
            annotations={
                2: [{"message": NOT_ACQUIRED}],
                3: [{"message": NOT_ACQUIRED}],
            },
        )
        status, output, calls = self.process(fake)
        self.assertIsNone(status)
        self.assert_posted(calls)
        self.assertIn("lint", output)
        self.assertIn("app-tests", output)

        failing = self.fake(
            jobs_pages=[
                {"jobs": [not_acquired_job(2, "lint")]},
                {"jobs": [job(3, "app-tests", "failure", steps=[{"name": "Run tests"}])]},
            ],
            annotations={2: [{"message": NOT_ACQUIRED}]},
        )
        status, output, calls = self.process(failing)
        self.assertIsNone(status)
        self.assert_not_posted(calls)
        self.assertIn("app-tests", output)

    def test_untrusted_branch_is_passed_as_one_argument_and_not_printed(self):
        branch = "feature/$(touch pwned) ?x=1"
        fake = self.fake(
            run=run_payload(head_branch=branch),
            jobs_pages=[{"jobs": [not_acquired_job(1, "test")]}],
            annotations={1: [{"message": NOT_ACQUIRED}]},
            workflow_pages=[{"workflow_runs": []}],
        )
        status, output, calls = self.process(fake)
        self.assertIsNone(status)
        self.assert_posted(calls)
        workflow_calls = [call for call in calls if any("/workflows/" in arg for arg in call)]
        self.assertEqual(len(workflow_calls), 1)
        self.assertEqual(workflow_calls[0].count(f"branch={branch}"), 1)
        self.assertNotIn(branch, output)

    def test_decide_rerun_does_not_send_post(self):
        fake = self.fake(
            jobs_pages=[{"jobs": [not_acquired_job(1, "test")]}],
            annotations={1: [{"message": NOT_ACQUIRED}]},
            workflow_pages=[{"workflow_runs": []}],
        )
        with patch.object(rerun_unacquired, "call_gh", fake):
            rerun, reason, jobs, attempt = rerun_unacquired.decide_rerun(REPO, RUN_ID)
        self.assertTrue(rerun)
        self.assertTrue(reason)
        self.assertEqual([item["name"] for item in jobs], ["test"])
        self.assertEqual(attempt, 1)
        self.assert_not_posted(fake.calls)


if __name__ == "__main__":
    unittest.main()
