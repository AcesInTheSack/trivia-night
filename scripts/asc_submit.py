#!/usr/bin/env python3
"""Prepare an App Store version in App Store Connect and submit it for review.

Uses the same API key as the TestFlight workflow. Steps:
  1. find or create the iOS version (VERSION), released automatically after approval
  2. attach build BUILD once Apple has finished processing it
  3. set "What's New" (release_notes.txt) and the App Review notes
  4. replace the iPhone screenshots with SCREENSHOT_DIR/*.png, in SCREENSHOT_ORDER
  5. submit for review (only when SUBMIT=1)

Problems are printed as ::error:: lines so they show up as GitHub annotations.
"""
import hashlib
import json
import os
import sys
import time
import urllib.error
import urllib.request

import jwt  # pyjwt

API = "https://api.appstoreconnect.apple.com"
BUNDLE_ID = os.environ.get("BUNDLE_ID", "com.acesinthesack.trivianight")
VERSION = os.environ["VERSION"]
BUILD = os.environ["BUILD"]
NOTES_FILE = os.environ.get("RELEASE_NOTES", "release_notes.txt")
SHOT_DIR = os.environ.get("SCREENSHOT_DIR", "")
SHOT_ORDER = [s for s in os.environ.get("SCREENSHOT_ORDER", "").split() if s]
SUBMIT = os.environ.get("SUBMIT") == "1"
REVIEW_NOTES = os.environ.get("REVIEW_NOTES", "")


def token():
    key = open(os.environ["KEY_PATH"]).read()
    now = int(time.time())
    return jwt.encode(
        {"iss": os.environ["ASC_ISSUER_ID"], "iat": now, "exp": now + 1100, "aud": "appstoreconnect-v1"},
        key, algorithm="ES256", headers={"kid": os.environ["ASC_KEY_ID"], "typ": "JWT"})


def call(method, path, body=None, ok_missing=False):
    url = path if path.startswith("http") else API + path
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(url, data=data, method=method, headers={
        "Authorization": "Bearer " + token(), "Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req) as r:
            raw = r.read()
            return json.loads(raw) if raw else {}
    except urllib.error.HTTPError as e:
        text = e.read().decode("utf-8", "ignore")
        if ok_missing and e.code == 404:
            return None
        fail(f"{method} {path} -> HTTP {e.code}: {text[:1500]}")


def fail(msg):
    print(f"::error::{msg}".replace("\n", " "))
    sys.exit(1)


def note(msg):
    print(f"::notice::{msg}")


# 1. App and version ---------------------------------------------------------
app = call("GET", f"/v1/apps?filter[bundleId]={BUNDLE_ID}")["data"]
if not app:
    fail(f"No app with bundle ID {BUNDLE_ID}")
app_id = app[0]["id"]

versions = call("GET", f"/v1/apps/{app_id}/appStoreVersions?filter[platform]=IOS&limit=20")["data"]
for v in versions:
    print("existing version", v["attributes"]["versionString"], v["attributes"]["appStoreState"])
editable = {"PREPARE_FOR_SUBMISSION", "DEVELOPER_REJECTED", "REJECTED", "METADATA_REJECTED", "INVALID_BINARY"}
ver = next((v for v in versions if v["attributes"]["versionString"] == VERSION), None)
if ver and ver["attributes"]["appStoreState"] not in editable:
    fail(f"Version {VERSION} is already {ver['attributes']['appStoreState']}; nothing to do")
if not ver:
    pending = next((v for v in versions if v["attributes"]["appStoreState"] in editable), None)
    if pending:
        ver = call("PATCH", f"/v1/appStoreVersions/{pending['id']}", {"data": {
            "type": "appStoreVersions", "id": pending["id"],
            "attributes": {"versionString": VERSION}}})["data"]
        note(f"Renamed the draft version to {VERSION}")
    else:
        ver = call("POST", "/v1/appStoreVersions", {"data": {
            "type": "appStoreVersions",
            "attributes": {"platform": "IOS", "versionString": VERSION, "releaseType": "AFTER_APPROVAL"},
            "relationships": {"app": {"data": {"type": "apps", "id": app_id}}}}})["data"]
        note(f"Created version {VERSION}")
ver_id = ver["id"]
call("PATCH", f"/v1/appStoreVersions/{ver_id}", {"data": {
    "type": "appStoreVersions", "id": ver_id, "attributes": {"releaseType": "AFTER_APPROVAL"}}})

# 2. Build -------------------------------------------------------------------
build = None
for _ in range(40):
    builds = call("GET", f"/v1/builds?filter[app]={app_id}&filter[version]={BUILD}"
                         f"&filter[preReleaseVersion.version]={VERSION}")["data"]
    if builds and builds[0]["attributes"]["processingState"] == "VALID":
        build = builds[0]
        break
    state = builds[0]["attributes"]["processingState"] if builds else "not found yet"
    print(f"build {BUILD}: {state}; waiting")
    time.sleep(30)
if not build:
    fail(f"Build {BUILD} of {VERSION} isn't ready in App Store Connect")
if build["attributes"].get("usesNonExemptEncryption") is None:
    call("PATCH", f"/v1/builds/{build['id']}", {"data": {
        "type": "builds", "id": build["id"], "attributes": {"usesNonExemptEncryption": False}}})
call("PATCH", f"/v1/appStoreVersions/{ver_id}/relationships/build",
     {"data": {"type": "builds", "id": build["id"]}})
note(f"Attached build {BUILD}")

# 3. What's New and review notes ----------------------------------------------
locs = call("GET", f"/v1/appStoreVersions/{ver_id}/appStoreVersionLocalizations")["data"]
loc = next((l for l in locs if l["attributes"]["locale"] == "en-US"), locs[0] if locs else None)
if not loc:
    fail("Version has no localization")
notes_text = open(NOTES_FILE).read().strip()
call("PATCH", f"/v1/appStoreVersionLocalizations/{loc['id']}", {"data": {
    "type": "appStoreVersionLocalizations", "id": loc["id"], "attributes": {"whatsNew": notes_text}}})
note("Set What's New")

if REVIEW_NOTES:
    detail = call("GET", f"/v1/appStoreVersions/{ver_id}/appStoreReviewDetail", ok_missing=True)
    if detail and detail.get("data"):
        did = detail["data"]["id"]
        call("PATCH", f"/v1/appStoreReviewDetails/{did}", {"data": {
            "type": "appStoreReviewDetails", "id": did, "attributes": {"notes": REVIEW_NOTES}}})
    else:
        call("POST", "/v1/appStoreReviewDetails", {"data": {
            "type": "appStoreReviewDetails",
            "attributes": {
                "contactFirstName": os.environ.get("CONTACT_FIRST", ""),
                "contactLastName": os.environ.get("CONTACT_LAST", ""),
                "contactPhone": os.environ.get("CONTACT_PHONE", ""),
                "contactEmail": os.environ.get("CONTACT_EMAIL", ""),
                "demoAccountRequired": False,
                "notes": REVIEW_NOTES},
            "relationships": {"appStoreVersion": {"data": {"type": "appStoreVersions", "id": ver_id}}}}})
    note("Set App Review notes")

# 4. iPhone screenshots --------------------------------------------------------
if SHOT_DIR and SHOT_ORDER:
    sets = call("GET", f"/v1/appStoreVersionLocalizations/{loc['id']}/appScreenshotSets")["data"]
    for s in sets:
        print("screenshot set", s["attributes"]["screenshotDisplayType"])
    iphone_types = ["APP_IPHONE_67", "APP_IPHONE_69"]
    target = next((s for t in iphone_types for s in sets if s["attributes"]["screenshotDisplayType"] == t), None)
    if not target:
        target = call("POST", "/v1/appScreenshotSets", {"data": {
            "type": "appScreenshotSets", "attributes": {"screenshotDisplayType": "APP_IPHONE_67"},
            "relationships": {"appStoreVersionLocalization": {"data": {
                "type": "appStoreVersionLocalizations", "id": loc["id"]}}}}})["data"]
    set_id = target["id"]
    for attempt in range(30):
        old = call("GET", f"/v1/appScreenshotSets/{set_id}/relationships/appScreenshots?limit=50")["data"]
        print(f"{len(old)} screenshots in {target['attributes']['screenshotDisplayType']} (check {attempt + 1})")
        if not old:
            break
        for o in old:
            call("DELETE", f"/v1/appScreenshots/{o['id']}", ok_missing=True)
        time.sleep(6)
    else:
        fail("Old iPhone screenshots wouldn't clear from the set")
    for name in SHOT_ORDER:
        path = os.path.join(SHOT_DIR, name)
        blob = open(path, "rb").read()
        shot = call("POST", "/v1/appScreenshots", {"data": {
            "type": "appScreenshots", "attributes": {"fileName": name, "fileSize": len(blob)},
            "relationships": {"appScreenshotSet": {"data": {"type": "appScreenshotSets", "id": set_id}}}}})["data"]
        for op in shot["attributes"]["uploadOperations"]:
            part = blob[op["offset"]:op["offset"] + op["length"]]
            req = urllib.request.Request(op["url"], data=part, method=op["method"],
                                         headers={h["name"]: h["value"] for h in op["requestHeaders"]})
            urllib.request.urlopen(req).read()
        call("PATCH", f"/v1/appScreenshots/{shot['id']}", {"data": {
            "type": "appScreenshots", "id": shot["id"],
            "attributes": {"uploaded": True, "sourceFileChecksum": hashlib.md5(blob).hexdigest()}}})
        print("uploaded", name)
    for _ in range(40):
        shots = call("GET", f"/v1/appScreenshotSets/{set_id}/appScreenshots?limit=50")["data"]
        states = [s["attributes"]["assetDeliveryState"]["state"] for s in shots]
        if any(st == "FAILED" for st in states):
            errs = [s["attributes"]["assetDeliveryState"].get("errors") for s in shots]
            fail(f"A screenshot was rejected: {errs}")
        if all(st == "COMPLETE" for st in states):
            break
        time.sleep(10)
    note(f"Uploaded {len(SHOT_ORDER)} iPhone screenshots")

# 5. Submit ----------------------------------------------------------------------
if not SUBMIT:
    note("Prepared only (SUBMIT not set)")
    sys.exit(0)
open_subs = call("GET", f"/v1/reviewSubmissions?filter[app]={app_id}&filter[platform]=IOS"
                        f"&filter[state]=READY_FOR_REVIEW")["data"]
sub = open_subs[0] if open_subs else call("POST", "/v1/reviewSubmissions", {"data": {
    "type": "reviewSubmissions", "attributes": {"platform": "IOS"},
    "relationships": {"app": {"data": {"type": "apps", "id": app_id}}}}})["data"]
items = call("GET", f"/v1/reviewSubmissions/{sub['id']}/items")["data"]
if not items:
    call("POST", "/v1/reviewSubmissionItems", {"data": {
        "type": "reviewSubmissionItems",
        "relationships": {
            "reviewSubmission": {"data": {"type": "reviewSubmissions", "id": sub["id"]}},
            "appStoreVersion": {"data": {"type": "appStoreVersions", "id": ver_id}}}}})
done = call("PATCH", f"/v1/reviewSubmissions/{sub['id']}", {"data": {
    "type": "reviewSubmissions", "id": sub["id"], "attributes": {"submitted": True}}})["data"]
note(f"Submitted {VERSION} ({BUILD}) for App Review: {done['attributes'].get('state')}")
