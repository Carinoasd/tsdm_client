#!/usr/bin/env python3
"""Generate an AltStore / SideStore source JSON from GitHub Releases."""

from __future__ import annotations

import argparse
import json
import os
import plistlib
import subprocess
import sys
import urllib.error
import urllib.request
from pathlib import Path
from typing import Any

DEFAULT_REPO = "Carinoasd/tsdm_client"
IPA_ASSET_NAME = "tsdm_client.ipa"
BUNDLE_IDENTIFIER = "com.tsdm.tsdmClient"
MIN_OS_VERSION = "13.0"
TINT_COLOR = "#19A6E6"

REPO_ROOT = Path(__file__).resolve().parent.parent
INFO_PLIST = REPO_ROOT / "ios" / "Runner" / "Info.plist"
ENTITLEMENTS = REPO_ROOT / "ios" / "Runner" / "Runner.entitlements"


def read_app_permissions() -> dict[str, Any]:
    """Read what the app declares, so the source never lists less than the IPA has.

    AltStore compares the source with the installed app and refuses an app that has a privacy permission or an
    entitlement the source does not list.
    """
    with INFO_PLIST.open("rb") as f:
        info = plistlib.load(f)
    privacy = {
        key: value
        for key, value in sorted(info.items())
        if key.startswith("NS") and key.endswith("UsageDescription") and isinstance(value, str)
    }
    with ENTITLEMENTS.open("rb") as f:
        entitlements = sorted(plistlib.load(f).keys())
    return {"entitlements": entitlements, "privacy": privacy}


def fetch_releases(repo: str, token: str | None, limit: int = 30) -> list[dict[str, Any]]:
    """Fetch recent releases from the GitHub REST API."""
    url = f"https://api.github.com/repos/{repo}/releases?per_page={limit}"
    headers = {
        "Accept": "application/vnd.github+json",
        "User-Agent": "tsdm_client-altstore-generator",
    }
    if token:
        headers["Authorization"] = f"Bearer {token}"

    req = urllib.request.Request(url, headers=headers)
    try:
        with urllib.request.urlopen(req, timeout=30) as resp:
            return json.loads(resp.read().decode("utf-8"))
    except urllib.error.HTTPError as exc:
        body = exc.read().decode("utf-8", errors="replace")
        raise RuntimeError(f"GitHub API request failed ({exc.code}): {body}") from exc


def read_build_version(tag: str) -> str | None:
    """Read versionCode from version.json at the given git tag if available."""
    try:
        out = subprocess.check_output(
            ["git", "show", f"{tag}:version.json"],
            stderr=subprocess.DEVNULL,
            text=True,
        )
        data = json.loads(out)
        code = data.get("versionCode")
        return str(code) if code is not None else None
    except (subprocess.CalledProcessError, json.JSONDecodeError, OSError):
        return None


def build_version_entry(release: dict[str, Any]) -> dict[str, Any] | None:
    """Convert a GitHub release into an AltStore version entry if it has an IPA asset."""
    if release.get("draft") or release.get("prerelease"):
        return None

    tag = release.get("tag_name") or ""
    if not tag.startswith("v"):
        return None

    ipa_asset = next(
        (a for a in release.get("assets", []) if a.get("name") == IPA_ASSET_NAME),
        None,
    )
    if ipa_asset is None:
        return None

    entry: dict[str, Any] = {
        "version": tag.removeprefix("v"),
    }
    build_version = read_build_version(tag)
    if build_version is not None:
        entry["buildVersion"] = build_version

    entry["date"] = release["published_at"]
    body = (release.get("body") or "").strip()
    if body:
        entry["localizedDescription"] = body
    entry["downloadURL"] = ipa_asset["browser_download_url"]
    entry["size"] = ipa_asset["size"]
    entry["minOSVersion"] = MIN_OS_VERSION

    digest = ipa_asset.get("digest") or ""
    if digest.startswith("sha256:"):
        entry["sha256"] = digest.removeprefix("sha256:")

    return entry


def build_source(repo: str, releases: list[dict[str, Any]]) -> dict[str, Any]:
    """Build the complete AltStore source dictionary."""
    owner, name = repo.split("/", 1)
    source_url = f"https://{owner.lower()}.github.io/{name}/altstore.json"
    icon_url = (
        f"https://raw.githubusercontent.com/{repo}/master/"
        "ios/Runner/Assets.xcassets/AppIcon.appiconset/Icon-App-1024x1024@1x.png"
    )
    repo_url = f"https://github.com/{repo}"

    versions = [
        entry
        for release in releases
        if (entry := build_version_entry(release)) is not None
    ]

    return {
        "name": "TSDM Client",
        "identifier": f"{BUNDLE_IDENTIFIER}.source",
        "sourceURL": source_url,
        "subtitle": "天使动漫论坛官方客户端",
        "description": "天使动漫论坛（TSDM，Discuz! X5）官方跨平台客户端的 AltStore / SideStore 软件源。",
        "iconURL": icon_url,
        "website": repo_url,
        "tintColor": TINT_COLOR,
        "featuredApps": [BUNDLE_IDENTIFIER],
        "apps": [
            {
                "name": "TSDM Client",
                "bundleIdentifier": BUNDLE_IDENTIFIER,
                "developerName": owner,
                "subtitle": "天使动漫论坛官方客户端",
                "localizedDescription": (
                    "天使动漫论坛（TSDM，Discuz! X5）官方跨平台客户端，"
                    "支持浏览与发帖、网盘链接识别、帖内音频后台播放、TTS 朗读、"
                    "收藏追踪、跨设备同步、桌面小组件与快捷键等功能。"
                ),
                "iconURL": icon_url,
                "tintColor": TINT_COLOR,
                "category": "social",
                "appPermissions": read_app_permissions(),
                "versions": versions,
            },
        ],
        "news": [],
    }


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--repo",
        default=DEFAULT_REPO,
        help="GitHub repository in owner/name format (default: %(default)s)",
    )
    parser.add_argument(
        "--output",
        default="download-page/altstore.json",
        help="Output JSON file path (default: %(default)s)",
    )
    parser.add_argument(
        "--limit",
        type=int,
        default=30,
        help="Maximum number of GitHub releases to inspect (default: %(default)s)",
    )
    args = parser.parse_args(argv)

    token = os.environ.get("GH_TOKEN") or os.environ.get("GITHUB_TOKEN")
    releases = fetch_releases(args.repo, token, limit=args.limit)
    source = build_source(args.repo, releases)

    output_path = Path(args.output)
    output_path.parent.mkdir(parents=True, exist_ok=True)
    output_path.write_text(
        json.dumps(source, ensure_ascii=False, indent=2) + "\n",
        encoding="utf-8",
    )
    version_count = len(source["apps"][0]["versions"])
    print(f"Wrote {output_path} with {version_count} iOS release(s) from {args.repo}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
