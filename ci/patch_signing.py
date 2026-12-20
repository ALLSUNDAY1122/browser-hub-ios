#!/usr/bin/env python3
"""Patch signing settings for Browser Hub extension targets on EAS.

EAS CLI only knows the main bundle ID at job-preparation time (the Xcode
project is generated on the worker), so eas/configure_ios_credentials
assigns a provisioning profile only to the main target. The Share and
Widget extensions end up with manual signing but no profile, and the
archive fails. This script:

1. Sets CODE_SIGN_STYLE=Manual, CODE_SIGN_IDENTITY and
   PROVISIONING_PROFILE_SPECIFIER on the extension targets' build
   settings in the generated project.pbxproj.
2. Extends the generated Gymfile export_options provisioningProfiles
   mapping to cover all three bundle IDs.

Provisioning profiles themselves are installed by the build step from
ci/profiles/ (internal) or ci/profiles-public/ (public); profiles
contain no private keys.

Usage: patch_signing.py [--variant internal|public]
- internal (default): jp.allsunday1122.browserhubpoc* profiles below.
- public: jp.allsunday1122.browserhub* profiles read from
  ci/profiles-public/profiles.json.
"""

import argparse
import json
import re
import sys
from pathlib import Path

INTERNAL_PROFILES = {
    "jp.allsunday1122.browserhubpoc": (
        "browserhubpoc_appstore_eas",
        "01646e55-9ef9-4057-b1e0-f2165055832c",
    ),
    "jp.allsunday1122.browserhubpoc.share": (
        "browserhubpoc_share_appstore_eas",
        "b5fae812-3b10-4e23-85c8-b9b8b118e0e6",
    ),
    "jp.allsunday1122.browserhubpoc.widget": (
        "browserhubpoc_widget_appstore_eas",
        "d0814041-71c8-4a5c-808e-99aa9d84c945",
    ),
}


def load_profiles(variant: str) -> dict:
    if variant == "internal":
        return INTERNAL_PROFILES
    manifest = Path("ci/profiles-public/profiles.json")
    if not manifest.exists():
        print(f"ERROR: {manifest} not found")
        sys.exit(1)
    data = json.loads(manifest.read_text())
    profiles = {}
    for bundle_id, info in data["profiles"].items():
        if "PUBLIC_" in info["uuid"] or "PLACEHOLDER" in info["uuid"]:
            print(
                f"ERROR: profile UUID for {bundle_id} is still a placeholder; "
                "place the real public profiles in ci/profiles-public/ first"
            )
            sys.exit(1)
        profiles[bundle_id] = (info["name"], info["uuid"])
    return profiles


def extension_ids(profiles: dict) -> list:
    return [b for b in profiles if b.endswith(".share") or b.endswith(".widget")]


def set_setting(block: str, key: str, value: str) -> str:
    pattern = re.compile(rf"({key}\s*=\s*)(\"[^\"]*\"|[^;]+);")
    if pattern.search(block):
        return pattern.sub(rf"\g<1>{value};", block, count=1)
    indent_match = re.search(r"\n(\s+)[A-Z_]+ =", block)
    indent = indent_match.group(1) if indent_match else "\t\t\t\t"
    return block + f"\n{indent}{key} = {value};"


def patch_pbxproj(path: Path, profiles: dict, variant: str) -> None:
    text = path.read_text()
    changed = []
    # Internal: EAS assigns the main target's profile, so only the
    # extensions need patching. Public: EAS only knows the internal
    # bundle ID, so the main target's Public blocks need patching too.
    targets = list(profiles) if variant == "public" else extension_ids(profiles)

    def block_bundle_id(block: str):
        # Match the exact PRODUCT_BUNDLE_IDENTIFIER line so that
        # jp.allsunday1122.browserhub does not match ...browserhubpoc blocks.
        match = re.search(r'PRODUCT_BUNDLE_IDENTIFIER\s*=\s*"?([^";]+)"?;', block)
        return match.group(1) if match else None

    def repl(match: re.Match) -> str:
        block = match.group(1)
        bundle_id = block_bundle_id(block)
        if bundle_id in targets:
            name, _uuid = profiles[bundle_id]
            block = set_setting(block, "CODE_SIGN_STYLE", "Manual")
            block = set_setting(block, "CODE_SIGN_IDENTITY", '"Apple Distribution"')
            block = set_setting(
                block, "PROVISIONING_PROFILE_SPECIFIER", f'"{name}"'
            )
            if variant == "public":
                block = set_setting(block, "DEVELOPMENT_TEAM", "MN3D2ZM44N")
            changed.append(bundle_id)
        return "buildSettings = {" + block + "};"

    text = re.sub(r"buildSettings = \{([^}]*)\};", repl, text, flags=re.DOTALL)
    path.write_text(text)
    print(f"patched pbxproj build settings for: {sorted(set(changed))}")
    missing = [b for b in targets if b not in changed]
    if missing:
        print(f"ERROR: no build settings block found for {missing}")
        sys.exit(1)


def patch_gymfile(profiles: dict) -> None:
    candidates = [Path("ios/Gymfile"), Path("Gymfile"), Path("ios/fastlane/Gymfile")]
    gymfile = next((p for p in candidates if p.exists()), None)
    if gymfile is None:
        print("ERROR: Gymfile not found")
        sys.exit(1)
    text = gymfile.read_text()
    mapping = ",\n".join(
        f'    "{bundle_id}" => "{uuid}"' for bundle_id, (_n, uuid) in profiles.items()
    )
    new_block = "provisioningProfiles: {\n" + mapping + "\n  }"
    if re.search(r"provisioningProfiles:\s*\{[^}]*\}", text, flags=re.DOTALL):
        text = re.sub(
            r"provisioningProfiles:\s*\{[^}]*\}", new_block, text, flags=re.DOTALL
        )
    else:
        text = text.replace(
            "export_options({", "export_options({\n  " + new_block + ",", 1
        )
    gymfile.write_text(text)
    print(f"patched {gymfile} provisioningProfiles mapping (3 bundle IDs)")


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--variant", choices=["internal", "public"], default="internal")
    args = parser.parse_args()
    profiles = load_profiles(args.variant)
    patch_pbxproj(Path("ios/BrowserHubPoC.xcodeproj/project.pbxproj"), profiles, args.variant)
    patch_gymfile(profiles)


if __name__ == "__main__":
    main()
