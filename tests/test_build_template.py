"""scripts/build_template.py: what it accepts, and what it tells Seizu."""

from pathlib import Path

import build_template
import pytest

DIGEST = "sha256:" + "a" * 64
IMAGE = f"ghcr.io/mappedsky/seizu-e2b-sandbox-image-agent@{DIGEST}"


def test_defaults_name_the_template_after_its_target() -> None:
    request = build_template.parse_args(["--target", "proxy", "--image", IMAGE])
    assert request.name == "seizu-litellm-proxy"
    assert request.tags == []
    assert request.check is True


def test_repeated_tags_are_kept_once_in_order() -> None:
    request = build_template.parse_args(
        ["--target", "agent", "--image", IMAGE, "--tag", "0.1.0", "--tag", "latest", "--tag", "0.1.0"]
    )
    assert request.tags == ["0.1.0", "latest"]


@pytest.mark.parametrize(
    "image",
    [
        "ghcr.io/mappedsky/seizu-e2b-sandbox-image-agent:0.1.0",
        "ghcr.io/mappedsky/seizu-e2b-sandbox-image-agent",
        "ghcr.io/mappedsky/seizu-e2b-sandbox-image-agent@sha256:abc",
        f"seizu-e2b-sandbox-image-agent@{DIGEST}",
    ],
)
def test_an_image_not_named_by_digest_is_refused(image: str) -> None:
    with pytest.raises(SystemExit):
        build_template.parse_args(["--target", "agent", "--image", image])


@pytest.mark.parametrize("name", ["Seizu-Agent", "seizu agent", "seizu/agent"])
def test_a_name_e2b_would_refuse_is_refused(name: str) -> None:
    with pytest.raises(SystemExit):
        build_template.parse_args(["--target", "agent", "--image", IMAGE, "--name", name])


@pytest.mark.parametrize("tag", ["has space", "a:b", "x" * 129])
def test_a_tag_e2b_would_refuse_is_refused(tag: str) -> None:
    with pytest.raises(SystemExit):
        build_template.parse_args(["--target", "agent", "--image", IMAGE, "--tag", tag])


def test_each_target_has_a_check() -> None:
    for target in build_template.SETTINGS:
        assert build_template.check_script(target).startswith("#!/usr/bin/env bash")


def test_report_pins_the_build_id(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch, capsys: pytest.CaptureFixture[str]
) -> None:
    summary, output = tmp_path / "summary.md", tmp_path / "output"
    monkeypatch.setenv("GITHUB_STEP_SUMMARY", str(summary))
    monkeypatch.setenv("GITHUB_OUTPUT", str(output))
    request = build_template.parse_args(["--target", "agent", "--image", IMAGE, "--tag", "0.1.0"])

    build_template.report(request, "b1d-123")

    setting = "SANDBOX_AGENT_E2B_TEMPLATE=seizu-agent:b1d-123"
    assert setting in capsys.readouterr().out
    assert setting in summary.read_text()
    assert output.read_text() == "build_id=b1d-123\nreference=seizu-agent:b1d-123\n"


def test_no_api_key_stops_before_building(monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.delenv("E2B_API_KEY", raising=False)

    def fail(_: object) -> str:
        raise AssertionError("built without a key")

    monkeypatch.setattr(build_template, "build", fail)
    assert build_template.main(["--target", "agent", "--image", IMAGE]) == 2
