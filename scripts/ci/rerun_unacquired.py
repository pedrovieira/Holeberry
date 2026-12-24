#!/usr/bin/env python3
"""Re-run a failed workflow run when every failed job lost its runner."""

import argparse
import json
import os
import subprocess

MAX_RERUNS = 3
NOT_ACQUIRED_PREFIX = "The job was not acquired by Runner"


def call_gh(args):
    result = subprocess.run(
        ["gh", *args],
        stdout=subprocess.PIPE,
        text=True,
    )
    if result.returncode != 0:
        raise SystemExit(result.returncode)
    if not result.stdout.strip():
        return None
    return json.loads(result.stdout)


def paginated_items(pages, key):
    items = []
    for page in pages:
        items.extend(page[key])
    return items


def get_jobs(repo, run_id, attempt):
    endpoint = f"repos/{repo}/actions/runs/{run_id}/attempts/{attempt}/jobs?per_page=100"
    pages = call_gh(["api", "--paginate", "--slurp", endpoint])
    return paginated_items(pages, "jobs")


def has_not_acquired_annotation(repo, job_id):
    annotations = call_gh(["api", f"repos/{repo}/check-runs/{job_id}/annotations"])
    return any(
        annotation["message"].startswith(NOT_ACQUIRED_PREFIX)
        for annotation in annotations
    )


def is_not_acquired(repo, job):
    if job["conclusion"] != "cancelled":
        return False
    if job["steps"]:
        return False
    if job["runner_name"]:
        return False
    return has_not_acquired_annotation(repo, job["id"])


def head_repository_id(run):
    repository = run["head_repository"]
    if repository is None:
        return None
    return repository["id"]


def has_newer_pull_request_run(repo, run):
    endpoint = f"repos/{repo}/actions/workflows/{run['workflow_id']}/runs"
    args = [
        "api",
        "--paginate",
        "--slurp",
        "--method",
        "GET",
        endpoint,
        "-f",
        "event=pull_request",
        "-f",
        f"branch={run['head_branch']}",
        "-f",
        "per_page=100",
    ]
    pages = call_gh(args)
    current_repo_id = head_repository_id(run)
    current_number = run["run_number"]
    for other in paginated_items(pages, "workflow_runs"):
        if head_repository_id(other) != current_repo_id:
            continue
        if other["run_number"] > current_number:
            return True
    return False


def job_name(job):
    return job["name"]


def decide_rerun(repo, run_id):
    """Return (rerun, reason, failed_jobs, attempt); this never sends a POST."""
    run = call_gh(["api", f"repos/{repo}/actions/runs/{run_id}"])
    status = run["status"]
    conclusion = run["conclusion"]
    if status != "completed" or conclusion != "failure":
        reason = (
            f"Run {run_id} is not a completed failure "
            f"(status {status}, conclusion {conclusion}); not re-running"
        )
        return False, reason, [], None
    attempt = run["run_attempt"]
    if attempt > MAX_RERUNS:
        reason = f"Run {run_id} attempt {attempt} is past the re-run limit ({MAX_RERUNS}); not re-running"
        return False, reason, [], attempt
    jobs = get_jobs(repo, run_id, attempt)
    failed = [
        job
        for job in jobs
        if job["conclusion"] not in ("success", "skipped", "neutral")
    ]
    if not failed:
        reason = f"Run {run_id} has no failed jobs; not re-running"
        return False, reason, [], attempt
    for job in failed:
        if not is_not_acquired(repo, job):
            return False, f"job {job_name(job)} failed for another reason", [], attempt
    if run["event"] == "pull_request" and has_newer_pull_request_run(repo, run):
        reason = f"Run {run_id} has a newer pull request run; not re-running"
        return False, reason, [], attempt
    return True, "all failed jobs lost their runner", failed, attempt


def rerun_failed_jobs(repo, run_id):
    call_gh([
        "api",
        "--method",
        "POST",
        f"repos/{repo}/actions/runs/{run_id}/rerun-failed-jobs",
    ])


def process_run(repo, run_id):
    rerun, reason, jobs, attempt = decide_rerun(repo, run_id)
    if not rerun:
        print(reason)
        return
    rerun_failed_jobs(repo, run_id)
    names = ", ".join(job_name(job) for job in jobs)
    print(f"Re-ran failed jobs on attempt {attempt}: {names}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("run_id")
    args = parser.parse_args()
    repo = os.environ["GITHUB_REPOSITORY"]
    process_run(repo, args.run_id)


if __name__ == "__main__":
    main()
