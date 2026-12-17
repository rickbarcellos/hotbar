"""Pure comparisons for the push-only consumer. No verifier, platform client or authority source."""

import base64
import hashlib
import json
import re
from pathlib import Path
from typing import Any

ROOT = Path(__file__).resolve().parent
VERSION = "hotbar-managed-consumer-v1"
CONTRACT_SHA = "20cf8ec21c0556ac59fd4866ffc14f40130714958a695cfdfc3302b6f51be813"
RUNTIME = (
    "boundary.py",
    "push.py",
    "upstream.json",
    "session.py",
    "listener.py",
    "controller/Functional.swift",
    "controller/Identity.swift",
    "controller/ReleaseControls.swift",
    "controller/UpdateRow.swift",
    "audit.py",
    "receipt.py",
    "consumer.py",
    "receiver.py",
)
TICKET = {
    "version",
    "plan",
    "push",
    "jobs",
    "check_run_id",
    "history",
    "marker",
    "artifact",
    "recipient",
    "accepted",
}


def require(ok, label):
    if not ok:
        raise ValueError(label)


def sha(data):
    return hashlib.sha256(data).hexdigest()


def canonical(value):
    return json.dumps(value, sort_keys=True, separators=(",", ":"), allow_nan=False).encode("ascii")


def parse(raw) -> dict[str, Any]:
    require(type(raw) is bytes and 0 < len(raw) <= 32768 and raw.isascii(), "record bytes")
    obj = json.loads(raw)
    require(type(obj) is dict and canonical(obj) == raw, "record encoding")
    return obj


def pin(value, width=64):
    require(
        type(value) is str and re.fullmatch(f"[0-9a-f]{{{width}}}", value) and value != "0" * width, "digest"
    )
    return value


def number(value):
    require(type(value) is str and re.fullmatch("[1-9][0-9]{0,19}", value), "numeric ID")
    return value


def contract():
    raw = (ROOT / "upstream.json").read_bytes()
    require(sha(raw) == CONTRACT_SHA, "upstream contract")
    return json.loads(raw)


def controller_digest():
    files = {}
    for name in RUNTIME:
        path = ROOT / name
        require(
            path.resolve(strict=True) == path and path.is_file() and path.stat().st_nlink == 1, "source input"
        )
        files[name] = base64.b64encode(path.read_bytes()).decode("ascii")
    return sha(canonical(files))


def check_jobs(jobs: list[dict[str, Any]], current):
    require(type(jobs) is list and len(jobs) == 3, "three jobs")
    for job, name in zip(jobs, ("revision", "pair", "functional"), strict=True):
        expected = {
            "name": name,
            "id": number(job["id"]),
            "check_run_id": number(job["check_run_id"]),
            "status": "in_progress" if name == "functional" else "completed",
            "conclusion": None if name == "functional" else "success",
        }
        require(canonical(job) == canonical(expected), "job binding")
    for field in ("id", "check_run_id"):
        require(len({row[field] for row in jobs}) == 3, "distinct job assignments")
    require(current == jobs[-1]["check_run_id"], "active check")


def check_artifact(t, p, m):
    s = p["scope"]
    expected = {
        "id": int(m["artifact_id"]),
        "name": "sealed-pair-" + p["run_id"],
        "expired": False,
        "digest": "sha256:" + m["archive_sha256"],
        "workflow_run": {
            "id": int(p["run_id"]),
            "repository_id": int(s["repository_id"]),
            "head_repository_id": int(s["repository_id"]),
            "head_sha": p["head"],
            "head_branch": s["branch"],
        },
    }
    require(canonical(t["artifact"]) == canonical(expected), "sealed artifact")


def check_reviews(t, p, m, signer):
    q = {"plan": p, "pair_job_id": signer, "marker": m}
    review = sha(canonical(q))

    def row(role, env, name, digest):
        return {
            "state": "approved",
            "user": {"id": int(p["owner_id"])},
            "environments": [{"name": p["scope"][name], "id": int(p[env])}],
            "comment": f"HB1 {role} {digest}",
        }

    release = row("release", "release_environment_id", "signer_environment", m["plan_sha256"])
    qa = row("qa", "qa_environment_id", "consumer_environment", review)
    require(
        type(t["history"]) is list
        and sorted(map(canonical, t["history"])) == sorted(map(canonical, [release, qa])),
        "two distinct owner approvals",
    )


def compare(raw: bytes, workflow: bytes):
    require(type(workflow) is bytes and workflow, "actual workflow")
    t = parse(raw)
    require(set(t) == TICKET and t["version"] == VERSION, "push adapter version")
    c = contract()
    p = t["plan"]
    s = c["scope"]
    require(set(p) == {"scope", *c["unbound"]} and canonical(p["scope"]) == canonical(s), "exact plan")
    for key in ("owner_id", "release_environment_id", "qa_environment_id", "run_id"):
        number(p[key])
    require(p["release_environment_id"] != p["qa_environment_id"], "same environment")
    require(pin(p["head"], 40) not in (s["base"], s["candidate"], s["tree"]), "workflow child")
    require(
        pin(p["controller_sha256"]) == controller_digest() and pin(p["workflow_sha256"]) == sha(workflow),
        "reviewed bytes",
    )
    pin(p["input_sha256"])
    expected = {
        "before": s["candidate"],
        "after": p["head"],
        "created": False,
        "deleted": False,
        "forced": False,
    }
    require(canonical(t["push"]) == canonical(expected), "first push")
    check_jobs(t["jobs"], t["check_run_id"])
    _, signer, qa = t["jobs"]
    require(type(t["marker"]) is str, "one identical visible result")
    m = parse(t["marker"].encode("ascii"))
    require(set(m) == set(c["marker_fields"]), "marker fields")
    number(m["artifact_id"])
    for key in set(m) - {"artifact_id"}:
        pin(m[key], 40 if key.endswith("cdhash") else 64)
    require(
        m["plan_sha256"] == sha(canonical(p))
        and m["first_cdhash"] != m["second_cdhash"]
        and m["first_archive"] != m["second_archive"],
        "marker mismatch",
    )
    check_artifact(t, p, m)
    check_reviews(t, p, m, signer["id"])
    accepted = t["accepted"]
    require(
        type(accepted) is list and len(accepted) == 2 and pin(accepted[0]) != pin(accepted[1]),
        "acceptance hashes",
    )
    pin(t["recipient"])
    hashes = [
        p["controller_sha256"],
        p["workflow_sha256"],
        p["input_sha256"],
        t["recipient"],
        *accepted,
        *(
            m[k]
            for k in (
                "plan_sha256",
                "archive_sha256",
                "cms_sha256",
                "handoff_sha256",
                "first_archive",
                "second_archive",
                "xml",
            )
        ),
    ]
    require(len(set(hashes)) == len(hashes), "distinct approvals and evidence")
    identity = {
        "version": VERSION,
        "ticket_sha256": sha(raw),
        "repository_id": s["repository_id"],
        "owner_id": p["owner_id"],
        "run_id": p["run_id"],
        "head": p["head"],
        "pair_job_id": signer["id"],
        "functional_job_id": qa["id"],
    }
    return {
        "binding": {
            **identity,
            "repository": s["repository"],
            "ref": "refs/heads/" + s["branch"],
            "attempt": "1",
        },
        "controller_sha256": p["controller_sha256"],
        "a_cdhash": m["first_cdhash"],
        "b_cdhash": m["second_cdhash"],
        "a_sha": m["first_archive"],
        "b_sha": m["second_archive"],
        "feed_sha": m["xml"],
        "commitment": p["input_sha256"],
        "handoff_sha": m["handoff_sha256"],
        "accepted": t["accepted"],
        "delivery": t["recipient"],
    }
