#!/usr/bin/env python3
"""Push the localized store metadata in metadata/<locale>/ to one App Store version.

    scripts/push_metadata.py 1.3.0                  # description, keywords, promo text
    scripts/push_metadata.py 1.3.0 --app-info       # ...and the app name / subtitle
    scripts/push_metadata.py 1.3.0 --cancel-review  # pull a version out of review first

Files per locale: description.txt, keywords.txt, promotional_text.txt (both platforms), and
optionally promotional_text.macos.txt, which the MAC_OS record gets instead. The shared text
advertises widgets, and the Mac app has none (the widget extension is iOS-only), so since 1.4.1
every locale has a Mac one (RELEASE-1.4.1.md, owner decision of 2026-10-21).

It never submits. Submitting is scripts/release.py finish <version> <build>, which checks
that the submission actually holds the version (release.py header). This script used to
cancel any submission waiting for review and then submit every editable version itself —
through appStoreVersionSubmissions, the endpoint Apple replaced with reviewSubmissions — so
running it "to push the description", as the release routine says to, would also have
submitted the version for review. Metadata and submission are now separate steps.
"""

import os
import sys
import time
import json
import jwt
import requests
from dotenv import load_dotenv

load_dotenv(os.path.join(os.path.dirname(__file__), ".env"))

API_KEY_ID = os.environ["ASC_API_KEY_ID"]
ISSUER_ID = os.environ["ASC_ISSUER_ID"]
KEY_PATH = os.path.expanduser(os.environ["ASC_KEY_PATH"])
BUNDLE_ID = "yyh.stride.habittracker"
BASE_URL = "https://api.appstoreconnect.apple.com/v1"

LOCALE_MAP = {
    "en-US": "en-US",
    "zh-Hans": "zh-Hans",
    "zh-Hant": "zh-Hant",
    "ja": "ja",
    "ko": "ko",
    "es-ES": "es-ES",
    "es-MX": "es-MX",  # 1.5.2: es-ES's text (test_release.py), its own keywords
}

META_DIR = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "metadata")


def generate_token():
    with open(KEY_PATH, "r") as f:
        private_key = f.read()
    now = int(time.time())
    payload = {
        "iss": ISSUER_ID,
        "iat": now,
        "exp": now + 1200,
        "aud": "appstoreconnect-v1",
    }
    return jwt.encode(payload, private_key, algorithm="ES256", headers={"kid": API_KEY_ID})


def hdrs():
    return {
        "Authorization": f"Bearer {generate_token()}",
        "Content-Type": "application/json",
    }


def get(path, params=None):
    r = requests.get(f"{BASE_URL}{path}", headers=hdrs(), params=params)
    r.raise_for_status()
    return r.json()


def post(path, data):
    r = requests.post(f"{BASE_URL}{path}", headers=hdrs(), json=data)
    if not r.ok:
        print(f"  POST {path} failed: {r.status_code}")
        print(f"  {r.text[:500]}")
    r.raise_for_status()
    return r.json()


def patch(path, data):
    r = requests.patch(f"{BASE_URL}{path}", headers=hdrs(), json=data)
    if not r.ok:
        print(f"  PATCH {path} failed: {r.status_code}")
        print(f"  {r.text[:500]}")
    r.raise_for_status()
    return r.json()


def delete(path):
    r = requests.delete(f"{BASE_URL}{path}", headers=hdrs())
    if not r.ok:
        print(f"  DELETE {path} failed: {r.status_code}")
        print(f"  {r.text[:500]}")
    r.raise_for_status()
    return r


def find_app():
    data = get("/apps", params={"filter[bundleId]": BUNDLE_ID})
    apps = data.get("data", [])
    if not apps:
        print(f"No app found with bundle ID {BUNDLE_ID}")
        sys.exit(1)
    app = apps[0]
    print(f"App: {app['attributes']['name']} (ID: {app['id']})")
    return app["id"]


def get_versions(app_id):
    data = get(f"/apps/{app_id}/appStoreVersions", params={
        "filter[appStoreState]": "PREPARE_FOR_SUBMISSION,WAITING_FOR_REVIEW,IN_REVIEW,READY_FOR_SALE",
        "limit": 10,
    })
    return data.get("data", [])


def cancel_submission(version_id):
    """Cancel a version submission (works for WAITING_FOR_REVIEW)."""
    # Find the submission resource
    data = get(f"/appStoreVersions/{version_id}/appStoreVersionSubmission")
    submission = data.get("data")
    if submission:
        submission_id = submission["id"]
        print(f"  Cancelling submission {submission_id}...")
        delete(f"/appStoreVersionSubmissions/{submission_id}")
        print("  Submission cancelled.")
        return True
    else:
        print("  No active submission found.")
        return False


def push_metadata(version_id, platform):
    """Push all localized metadata for a version of `platform` (IOS or MAC_OS)."""
    locs = get(f"/appStoreVersions/{version_id}/appStoreVersionLocalizations")
    existing = {l["attributes"]["locale"]: l["id"] for l in locs.get("data", [])}
    print(f"  Existing localizations: {list(existing.keys())}")

    for meta_locale, asc_locale in LOCALE_MAP.items():
        locale_dir = os.path.join(META_DIR, meta_locale)
        if not os.path.isdir(locale_dir):
            print(f"  Skipping {asc_locale} — no metadata directory")
            continue

        desc_file = os.path.join(locale_dir, "description.txt")
        kw_file = os.path.join(locale_dir, "keywords.txt")
        promo_file = os.path.join(locale_dir, "promotional_text.txt")
        mac_promo_file = os.path.join(locale_dir, "promotional_text.macos.txt")
        if platform == "MAC_OS" and os.path.exists(mac_promo_file):
            promo_file = mac_promo_file

        desc = open(desc_file).read().strip() if os.path.exists(desc_file) else ""
        kw = open(kw_file).read().strip() if os.path.exists(kw_file) else ""
        promo = open(promo_file).read().strip() if os.path.exists(promo_file) else ""
        if len(promo) > 170:
            sys.exit(f"  ✗ {asc_locale} {os.path.basename(promo_file)} is {len(promo)} characters "
                     f"(ASC allows 170); nothing more was pushed")
        if len(kw) > 100:
            print(f"  WARNING: {asc_locale} keywords are {len(kw)} chars (max 100), truncating")
            kw = kw[:100]
            last_comma = kw.rfind(",")
            if last_comma > 0:
                kw = kw[:last_comma]

        # whatsNew is not allowed on the first version (1.0)
        attrs = {
            "description": desc,
            "keywords": kw,
            "promotionalText": promo,
        }

        if asc_locale in existing:
            print(f"  Updating {asc_locale}...")
            patch(f"/appStoreVersionLocalizations/{existing[asc_locale]}", {
                "data": {
                    "type": "appStoreVersionLocalizations",
                    "id": existing[asc_locale],
                    "attributes": attrs,
                }
            })
        else:
            print(f"  Creating {asc_locale}...")
            post("/appStoreVersionLocalizations", {
                "data": {
                    "type": "appStoreVersionLocalizations",
                    "attributes": {
                        "locale": asc_locale,
                        **attrs,
                    },
                    "relationships": {
                        "appStoreVersion": {
                            "data": {"type": "appStoreVersions", "id": version_id}
                        }
                    }
                }
            })
    print("  Metadata push complete.")


def push_app_info(app_id):
    """Push localized app name and subtitle via appInfoLocalizations."""
    infos = get(f"/apps/{app_id}/appInfos")
    # Not info_list[0]: while a version is being prepared the app has two appInfos, the live one
    # (READY_FOR_DISTRIBUTION, whose name ASC refuses to change: 409 "The field 'name' can not
    # be modified in the current state", 2026-10-22) and the editable one the new version made.
    editable = [i for i in infos.get("data", [])
                if i["attributes"].get("state", i["attributes"].get("appStoreState"))
                in ("PREPARE_FOR_SUBMISSION", "DEVELOPER_REJECTED", "REJECTED")]
    if len(editable) != 1:
        print(f"  {len(editable)} editable appInfos (want 1), skipping name/subtitle push. "
              "Run release.py prepare <version> first.")
        return
    info_id = editable[0]["id"]
    locs = get(f"/appInfos/{info_id}/appInfoLocalizations")
    existing = {l["attributes"]["locale"]: l["id"] for l in locs.get("data", [])}
    print(f"  Existing appInfo localizations: {list(existing.keys())}")

    for meta_locale, asc_locale in LOCALE_MAP.items():
        locale_dir = os.path.join(META_DIR, meta_locale)
        if not os.path.isdir(locale_dir):
            continue
        name_file = os.path.join(locale_dir, "name.txt")
        subtitle_file = os.path.join(locale_dir, "subtitle.txt")
        name = open(name_file).read().strip() if os.path.exists(name_file) else ""
        subtitle = open(subtitle_file).read().strip() if os.path.exists(subtitle_file) else ""
        if not name and not subtitle:
            continue
        attrs = {}
        if name:
            attrs["name"] = name
        if subtitle:
            attrs["subtitle"] = subtitle

        if asc_locale in existing:
            print(f"  Updating appInfo {asc_locale}: name={name!r}, subtitle={subtitle!r}")
            patch(f"/appInfoLocalizations/{existing[asc_locale]}", {
                "data": {
                    "type": "appInfoLocalizations",
                    "id": existing[asc_locale],
                    "attributes": attrs,
                }
            })
        else:
            print(f"  Creating appInfo {asc_locale}: name={name!r}, subtitle={subtitle!r}")
            post("/appInfoLocalizations", {
                "data": {
                    "type": "appInfoLocalizations",
                    "attributes": {"locale": asc_locale, **attrs},
                    "relationships": {
                        "appInfo": {
                            "data": {"type": "appInfos", "id": info_id}
                        }
                    }
                }
            })
    print("  App info push complete.")


def main():
    args = sys.argv[1:]
    flags = {a for a in args if a.startswith("--")}
    positional = [a for a in args if not a.startswith("--")]
    unknown = flags - {"--app-info", "--cancel-review"}
    if len(positional) != 1 or unknown:
        print(__doc__)
        sys.exit(2)
    target = positional[0]

    app_id = find_app()
    versions = [v for v in get_versions(app_id) if v["attributes"]["versionString"] == target]
    if not versions:
        print(f"No version {target} in PREPARE_FOR_SUBMISSION / review / sale. "
              f"Create it first: scripts/release.py prepare {target}")
        sys.exit(1)

    pushed = 0
    for v in versions:
        state = v["attributes"]["appStoreState"]
        platform = v["attributes"].get("platform", "unknown")
        vid = v["id"]
        print(f"\nVersion {target} ({platform}): {state} [ID: {vid}]")

        if state in ("WAITING_FOR_REVIEW", "IN_REVIEW"):
            if "--cancel-review" not in flags:
                print("  In review, so not editable. Re-run with --cancel-review to pull it out of "
                      "review first (then submit again with release.py finish).")
                continue
            print("  Attempting to cancel submission...")
            try:
                cancel_submission(vid)
                time.sleep(2)
            except Exception as e:
                print(f"  Failed to cancel: {e} — skipping (IN_REVIEW may be uncancellable).")
                continue

        new_state = get(f"/appStoreVersions/{vid}")["data"]["attributes"]["appStoreState"]
        print(f"  Current state: {new_state}")
        if new_state != "PREPARE_FOR_SUBMISSION":
            print(f"  Not editable ({new_state}), skipping.")
            continue
        print("  Pushing version metadata...")
        push_metadata(vid, platform)
        pushed += 1

    # Once, not per version record: the name and subtitle belong to the app, not to a platform.
    if "--app-info" in flags and pushed:
        print("\nPushing app name & subtitle...")
        push_app_info(app_id)

    print(f"\nPushed metadata to {pushed} version record(s) of {target}. Nothing was submitted; "
          f"submit with: scripts/release.py finish {target} <build>")
    sys.exit(0 if pushed else 1)


if __name__ == "__main__":
    main()
