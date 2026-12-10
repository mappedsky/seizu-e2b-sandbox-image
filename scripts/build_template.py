#!/usr/bin/env python3
"""Build an E2B template from a published image, then check it in a sandbox.

This is how an image from this repository reaches E2B: E2B pulls the image by
digest, adds its own runtime and the ``user`` account, and stores the result as
a template in the team the API key belongs to. The template is then checked the
way Seizu will use it, with the same check the image passed in CI, run as
``user`` in a sandbox created from the new build.

    E2B_API_KEY=e2b_... scripts/build_template.py \\
        --target agent \\
        --image ghcr.io/mappedsky/seizu-e2b-sandbox-image-agent@sha256:... \\
        --name seizu-agent --tag 0.1.0

It prints the setting to give Seizu, pinned to the new build's id
(``<name>:<build id>``). A tag can be moved to another build by anyone holding
the team's API key; a build id cannot.
"""

import argparse
import os
import re
import sys
from collections.abc import Sequence
from dataclasses import dataclass
from pathlib import Path

CHECKS = Path(__file__).resolve().parent.parent / "checks"

# What Seizu calls each template's setting.
SETTINGS = {
    "agent": "SANDBOX_AGENT_E2B_TEMPLATE",
    "proxy": "SANDBOX_AGENT_CREDENTIAL_PROXY_E2B_TEMPLATE",
}
DEFAULT_NAMES = {"agent": "seizu-agent", "proxy": "seizu-litellm-proxy"}

# E2B's rules for template names and tags.
NAME_RE = re.compile(r"^[a-z0-9_-]{1,128}$")
TAG_RE = re.compile(r"^[A-Za-z0-9_.-]{1,128}$")
# A digest, not a tag: the template must be built from exactly the image whose
# provenance was verified.
IMAGE_RE = re.compile(r"^[a-z0-9.-]+(?::[0-9]+)?/[a-z0-9._/-]+@sha256:[0-9a-f]{64}$")

SANDBOX_USER = "user"
SANDBOX_HOME = "/home/user"
CHECK_PATH = f"{SANDBOX_HOME}/seizu-template-check.sh"
CHECK_TIMEOUT_SECONDS = 300


@dataclass(frozen=True)
class Request:
    target: str
    image: str
    name: str
    tags: list[str]
    check: bool


def parse_args(argv: Sequence[str]) -> Request:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--target", required=True, choices=sorted(SETTINGS), help="which image this is")
    parser.add_argument("--image", required=True, help="the image, by digest: <registry>/<repository>@sha256:<hex>")
    parser.add_argument("--name", help="template name (default: seizu-agent or seizu-litellm-proxy)")
    parser.add_argument("--tag", action="append", default=[], help="a tag for the build; repeatable")
    parser.add_argument("--no-check", action="store_true", help="skip checking the template in a sandbox")
    args = parser.parse_args(argv)

    name = args.name or DEFAULT_NAMES[args.target]
    problems = []
    if not IMAGE_RE.match(args.image):
        problems.append(f"--image must name an image by digest (<registry>/<repository>@sha256:<hex>): {args.image!r}")
    if not NAME_RE.match(name):
        problems.append(f"--name must be 1-128 lowercase letters, digits, '-' or '_': {name!r}")
    problems.extend(
        f"--tag must be 1-128 letters, digits, '.', '-' or '_': {tag!r}" for tag in args.tag if not TAG_RE.match(tag)
    )
    if problems:
        parser.error("; ".join(problems))
    return Request(
        target=args.target, image=args.image, name=name, tags=list(dict.fromkeys(args.tag)), check=not args.no_check
    )


def check_script(target: str) -> str:
    return (CHECKS / f"{target}.sh").read_text()


def build(request: Request) -> str:
    """Build the template and return its build id."""
    from e2b import Template, default_build_logger

    template = Template().from_image(request.image).set_user(SANDBOX_USER).set_workdir(SANDBOX_HOME)
    print(f"Building E2B template {request.name!r} from {request.image}", flush=True)
    info = Template.build(template, request.name, tags=request.tags or None, on_build_logs=default_build_logger())
    print(f"Built {info.name} build {info.build_id} (template {info.template_id}), tags: {', '.join(info.tags) or '-'}")
    return info.build_id


def check(request: Request, build_id: str) -> None:
    """Run the target's check in a sandbox of the new build, as Seizu's user."""
    from e2b import Sandbox

    reference = f"{request.name}:{build_id}"
    print(f"Checking {reference} in a sandbox", flush=True)
    sandbox = Sandbox.create(
        template=reference, timeout=CHECK_TIMEOUT_SECONDS + 120, metadata={"purpose": "seizu-template-check"}
    )
    try:
        sandbox.files.write(CHECK_PATH, check_script(request.target))
        result = sandbox.commands.run(
            f"bash {CHECK_PATH}",
            user=SANDBOX_USER,
            cwd=SANDBOX_HOME,
            timeout=CHECK_TIMEOUT_SECONDS,
            on_stdout=lambda line: print(f"      {line}", end="" if line.endswith("\n") else "\n"),
            on_stderr=lambda line: print(f"      {line}", end="" if line.endswith("\n") else "\n", file=sys.stderr),
        )
        if result.exit_code != 0:
            raise SystemExit(f"FAIL  the check exited {result.exit_code} in {reference}")
    finally:
        sandbox.kill()
    print(f"ok    {reference} passed its check")


def report(request: Request, build_id: str) -> None:
    setting = f"{SETTINGS[request.target]}={request.name}:{build_id}"
    print(f"\nPoint Seizu at this build:\n\n    {setting}\n")
    summary = os.environ.get("GITHUB_STEP_SUMMARY")
    if summary:
        with open(summary, "a") as handle:
            handle.write(f"### `{request.name}`\n\n")
            handle.write(f"- Image: `{request.image}`\n- Build: `{build_id}`\n")
            handle.write(f"- Tags: {', '.join(f'`{t}`' for t in request.tags) or '-'}\n\n")
            handle.write(f"```\n{setting}\n```\n\n")
    output = os.environ.get("GITHUB_OUTPUT")
    if output:
        with open(output, "a") as handle:
            handle.write(f"build_id={build_id}\n")
            handle.write(f"reference={request.name}:{build_id}\n")


def main(argv: Sequence[str] | None = None) -> int:
    request = parse_args(sys.argv[1:] if argv is None else argv)
    if not os.environ.get("E2B_API_KEY"):
        print("E2B_API_KEY is not set: the template is built in the team that key belongs to", file=sys.stderr)
        return 2
    build_id = build(request)
    if request.check:
        check(request, build_id)
    report(request, build_id)
    return 0


if __name__ == "__main__":
    sys.exit(main())
