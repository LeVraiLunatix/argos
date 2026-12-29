"""Writes apps.json, the AltStore source, from a built IPA.

    python tools/altstore_source.py Argos.ipa owner/repository tag

The IPA goes in the release `tag`; the source is read from the latest release, so AltStore
always sees the newest one.
"""
import json, plistlib, sys, zipfile
from datetime import datetime, timezone
from pathlib import Path

ICON = "ClaudeVision/ios/ClaudeVision/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png"


def source(ipa: Path, repo: str, tag: str) -> dict:
    with zipfile.ZipFile(ipa) as archive:
        info = plistlib.loads(archive.read("Payload/ClaudeVision.app/Info.plist"))
    # AltStore refuses to install an app whose permissions differ from the ones listed here.
    privacy = {key: value for key, value in info.items() if key.endswith("UsageDescription")}
    assert privacy and info["CFBundleDisplayName"] == "Argos"
    return {
        "name": "Argos",
        "apps": [{
            "name": "Argos",
            "bundleIdentifier": info["CFBundleIdentifier"],
            "developerName": "Lunatix",
            "localizedDescription": "Argos : ton assistant dans les lunettes Ray-Ban Meta.",
            "iconURL": f"https://raw.githubusercontent.com/{repo}/main/{ICON}",
            "tintColor": "0F5C6E",
            "appPermissions": {"entitlements": [], "privacy": privacy},
            "versions": [{
                "version": info["CFBundleShortVersionString"],
                "buildVersion": info["CFBundleVersion"],
                "date": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
                "minOSVersion": info["MinimumOSVersion"],
                "downloadURL": f"https://github.com/{repo}/releases/download/{tag}/Argos.ipa",
                "size": ipa.stat().st_size,
            }],
        }],
    }


if __name__ == "__main__":
    ipa, repo, tag = Path(sys.argv[1]), sys.argv[2], sys.argv[3]
    Path("apps.json").write_text(json.dumps(source(ipa, repo, tag), ensure_ascii=False, indent=2),
                                 encoding="utf-8")
    print("apps.json written for", tag)
