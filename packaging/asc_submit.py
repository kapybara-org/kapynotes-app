#!/usr/bin/env python3
#
# Takes an uploaded iOS build, or the Mac App Store's with ASC_PLATFORM=MAC_OS,
# through to App Review.
#
#   packaging/asc_submit.py build     wait until App Store Connect has processed the build
#   packaging/asc_submit.py prepare   create the version (or swap in an earlier one waiting for
#                                     review), attach the build, set What's New, and remove
#                                     any phased release
#   packaging/asc_submit.py submit    send the version to App Review
#   packaging/asc_submit.py status    print where the version stands
#   packaging/asc_submit.py testflight
#                                     give the processed build to TestFlight's internal group,
#                                     with What to Test, and touch no App Store version
#   packaging/asc_submit.py approved  exit 0 if the version is Pending Developer Release, or
#                                     NOT_PENDING_EXIT (5), changing nothing, naming its state
#   packaging/asc_submit.py release   release a version in Pending Developer Release and wait
#                                     until App Store Connect says it is out
#
# With HOLD=true the version is prepared and then left in Prepare for
# Submission, so the listing (name, subtitle, description, keywords,
# screenshots) can be edited by hand before it goes to review: prepare never
# swaps out an earlier version waiting for review (it exits DEFERRED_EXIT
# instead, changing nothing), submit refuses to send anything, and status
# expects PREPARE_FOR_SUBMISSION. A later run without HOLD submits the version;
# its prepare only re-attaches the same build and What's New, which leaves the
# rest of the listing as it was edited.
#
# Reads from the environment:
#
#   VER           the version string, for example 1.35.1
#   BUILD         the build number, for example 43
#   NOTES_FILE    What's New for this version (prepare and status)
#   ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_PATH
#                 an App Store Connect team API key and the path of its .p8
#   BUILD_WAIT_MINUTES  how long "build" waits for processing; default 60
#   HOLD          "true" to prepare the version and stop before review
#   MANUAL        "true" for a version that waits for its release by hand once approved
#   REVIEW_NOTES_FILE  optional, prepare: App Review's notes, with [password] and
#                 [passphrase] filled from STORE_REVIEW_PASSWORD and STORE_REVIEW_PASSPHRASE
#   WHAT_TO_TEST  testflight only, optional: the file TestFlight shows as What to Test
#   RELEASE_WAIT_MINUTES  how long "release" waits for the version to be out; default 60
#
# testflight is a beta's whole store step. It never reads or writes an App
# Store version or a review submission: it checks the build is VALID, sets its
# What to Test when a file is given, and adds it to BETA_GROUP, which must be
# one internal group, so testers outside the team never get it and nothing
# goes to Beta App Review. A group that already gets every build is left as is.
#
# Every release goes to all users the moment it is released, so prepare deletes
# any phased release and fails if one is still there afterwards.
#
# A version goes out the moment Apple approves it (releaseType AFTER_APPROVAL),
# unless MANUAL is true. Then prepare sets releaseType MANUAL, whether it
# creates the version, finds it or swaps one out, and reads it back; submit
# refuses to send a version that does not read MANUAL; and status reads it
# again after sending, because App Store Connect has gone back to
# AFTER_APPROVAL by itself before. Approved, such a version waits in Pending
# Developer Release until "release" sends it out, which is how a version goes
# to review before the website names it.
#
# With REVIEW_NOTES_FILE, prepare writes App Review's notes and its demo
# sign-in (REVIEW_ACCOUNT, required) before anything is sent. It checks the
# file and both secrets before it changes anything, sends the four contact
# fields back as they are (App Store Connect refuses the notes without them),
# carries them over from the newest earlier version when the version has no
# review details yet, and reads everything back. Neither secret, the notes nor
# a contact field is ever printed, not even in an error: only whether each part
# matches.
#
# When VER has no App Store version yet and an earlier version is still waiting
# for review, prepare swaps it, as fastlane's reject_if_possible does: it
# cancels that review submission, waits until the version can be edited again,
# and renames it to VER, so VER goes to review in its place. Only that one
# shape is swapped: exactly one earlier version not yet released, in
# WAITING_FOR_REVIEW, held alone by the one open review submission. If the
# earlier version is in review or later, prepare changes nothing and exits with
# DEFERRED_EXIT (3): the build is uploaded, and the submission waits until the
# earlier version is released. Anything else it does not expect stops the run
# before it changes anything.
#
# A swap does the whole release in prepare: cancel, rename, build, What's New,
# phased release, a new review submission and a read-back, so submit then has
# nothing left to send. Before the cancel it records the earlier version (name,
# build, releaseType, every localization's What's New, no phased release). If
# any step after the cancel is sent fails, it puts that version back as far as
# the swap got, resubmits it, reads it back, and exits 1 with "swap failed:
# <reason>; <version> resubmitted for review as it was". If putting it back
# fails too, it exits with ROLLBACK_FAILED_EXIT (4) and names the restore steps
# that were done and those that were not, for a person to finish.
#
# The token is signed here with PyJWT and cryptography (hash-pinned in
# packaging/asc-requirements.txt), so the key is only ever read from its file.
# Nothing printed names a person or a credential: this repository is public,
# and so are its CI logs.

import json
import os
import re
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

API = "https://api.appstoreconnect.apple.com"
APP = "6807810082"
# The listing is one record for the iPhone and the Mac (universal purchase);
# each has its own versions, builds and submissions. ASC_PLATFORM=MAC_OS takes
# the Mac App Store's copy through; unset, it is the iPhone's, as before.
PLATFORMS = ("IOS", "MAC_OS")
PLATFORM = os.environ.get("ASC_PLATFORM", "").strip() or "IOS"
if PLATFORM not in PLATFORMS:
    raise SystemExit(f"ASC_PLATFORM is {PLATFORM}; it can be {' or '.join(PLATFORMS)}")
TOKEN_LIFETIME = 20 * 60
TOKEN_REFRESH = 10 * 60
POLL_SECONDS = 60
WHATS_NEW_LIMIT = 4000
CANCEL_WAIT_SECONDS = 10 * 60
CANCEL_POLL_SECONDS = 15
BETA_GROUP = "Kapybara team"
DEFERRED_EXIT = 3
ROLLBACK_FAILED_EXIT = 4
NOT_PENDING_EXIT = 5
REVIEW_NOTES_LIMIT = 4000
REVIEW_ACCOUNT = "review@kapynotes.com"
PLACEHOLDERS = {"[password]": "STORE_REVIEW_PASSWORD", "[passphrase]": "STORE_REVIEW_PASSPHRASE"}
CONTACT_FIELDS = ("contactFirstName", "contactLastName", "contactPhone", "contactEmail")
SIGN_IN_FIELDS = ("demoAccountName", "demoAccountPassword", "demoAccountRequired")

# appStoreState and appVersionState values, by what they mean for a new version.
# A value in none of these stops the swap check.
STAGES = {
    "released": {"READY_FOR_SALE", "READY_FOR_DISTRIBUTION", "REPLACED_WITH_NEW_VERSION",
                 "REMOVED_FROM_SALE", "DEVELOPER_REMOVED_FROM_SALE"},
    "waiting": {"WAITING_FOR_REVIEW"},
    "editable": {"PREPARE_FOR_SUBMISSION", "DEVELOPER_REJECTED", "REJECTED", "METADATA_REJECTED",
                 "READY_FOR_REVIEW", "INVALID_BINARY", "WAITING_FOR_EXPORT_COMPLIANCE"},
    "in_review_or_later": {"IN_REVIEW", "PENDING_CONTRACT", "PENDING_APPLE_RELEASE",
                           "PENDING_DEVELOPER_RELEASE", "ACCEPTED", "PROCESSING_FOR_APP_STORE",
                           "PROCESSING_FOR_DISTRIBUTION"},
}
# A version approved and waiting for its release by hand, and what it passes
# through on its way out once released.
PENDING_RELEASE = {"PENDING_DEVELOPER_RELEASE"}
OUT = {"READY_FOR_SALE", "READY_FOR_DISTRIBUTION"}
RELEASING = {"PENDING_DEVELOPER_RELEASE", "PENDING_APPLE_RELEASE", "PROCESSING_FOR_APP_STORE",
             "PROCESSING_FOR_DISTRIBUTION"} | OUT
# What a cancelled version may show while the cancel lands, and once it has.
CANCELLING_VERSION = {"WAITING_FOR_REVIEW"}
CANCELLED_VERSION = {"DEVELOPER_REJECTED", "PREPARE_FOR_SUBMISSION"}
# Every review submission state except COMPLETE, which is done with.
OPEN_SUBMISSIONS = "READY_FOR_REVIEW,WAITING_FOR_REVIEW,IN_REVIEW,UNRESOLVED_ISSUES,CANCELING,COMPLETING"


def env(name):
    value = os.environ.get(name, "").strip()
    if not value:
        raise SystemExit(f"{name} is not set")
    return value


_token, _minted = None, 0


def token():
    global _token, _minted
    now = int(time.time())
    if _token is None or now - _minted > TOKEN_REFRESH:
        import jwt

        with open(env("ASC_KEY_PATH")) as handle:
            key = handle.read()
        _token = jwt.encode(
            {"iss": env("ASC_ISSUER_ID"), "iat": now, "exp": now + TOKEN_LIFETIME,
             "aud": "appstoreconnect-v1"},
            key,
            algorithm="ES256",
            headers={"kid": env("ASC_KEY_ID"), "typ": "JWT"},
        )
        _minted = now
    return _token


def call(method, path, body=None, missing_ok=False, quiet=False):
    """quiet: on an error, say only the status and Apple's error codes, for a
    request whose body or answer holds what must never be printed."""
    request = urllib.request.Request(
        API + path,
        method=method,
        data=json.dumps(body).encode() if body is not None else None,
        headers={"Authorization": "Bearer " + token(), "Content-Type": "application/json"},
    )
    try:
        with urllib.request.urlopen(request, timeout=120) as response:
            raw = response.read().decode()
            return json.loads(raw) if raw else {}
    except urllib.error.HTTPError as error:
        if missing_ok and error.code == 404:
            return None
        if quiet:
            try:
                codes = [item.get("code") for item in json.loads(error.read().decode()).get("errors", [])]
            except (ValueError, AttributeError):
                codes = []
            raise SystemExit(f"{method} {path.split('?')[0]} -> {error.code} {codes}")
        raise SystemExit(f"{method} {path.split('?')[0]} -> {error.code} {error.read().decode()[:800]}")


def optional(path):
    """A to-one relationship that does not exist answers 404 rather than null.

    Only a 404 means absent. Any other failure stops the run, so a check that
    could not be made never reads as "there is none".
    """
    found = call("GET", path, missing_ok=True)
    return found and found["data"]


def notes():
    with open(env("NOTES_FILE"), encoding="utf-8") as handle:
        text = handle.read().strip()
    if not text:
        raise SystemExit("NOTES_FILE is empty")
    if len(text) > WHATS_NEW_LIMIT:
        raise SystemExit(f"What's New is {len(text)} characters, over the limit of {WHATS_NEW_LIMIT}")
    return text


def holding():
    return os.environ.get("HOLD", "").strip() == "true"


def manual():
    return os.environ.get("MANUAL", "").strip() == "true"


def release_type():
    return "MANUAL" if manual() else "AFTER_APPROVAL"


def review_notes():
    """App Review's notes and sign-in from REVIEW_NOTES_FILE, or None.

    Checked in full before anything changes. Nothing read here is printed.
    """
    path = os.environ.get("REVIEW_NOTES_FILE", "").strip()
    if not path:
        return None
    secrets = {placeholder: os.environ.get(name, "") for placeholder, name in PLACEHOLDERS.items()}
    for placeholder, name in PLACEHOLDERS.items():
        if not secrets[placeholder].strip():
            raise SystemExit(f"{name} is empty on the store-release environment")
    with open(path, encoding="utf-8") as handle:
        text = handle.read().strip()
    if not text:
        raise SystemExit("REVIEW_NOTES_FILE is empty")
    for placeholder in PLACEHOLDERS:
        if placeholder not in text:
            raise SystemExit(f"REVIEW_NOTES_FILE has no {placeholder}")
    text = re.sub("|".join(re.escape(placeholder) for placeholder in PLACEHOLDERS),
                  lambda match: secrets[match.group(0)], text)
    left = [placeholder for placeholder in PLACEHOLDERS if placeholder in text]
    if left:
        raise SystemExit(f"a placeholder is left in the review notes: {left}")
    if len(text) > REVIEW_NOTES_LIMIT:
        raise SystemExit(f"the review notes are {len(text)} characters with the secrets in, over the limit "
                         f"of {REVIEW_NOTES_LIMIT}")
    return {"notes": text, "demoAccountName": REVIEW_ACCOUNT,
            "demoAccountPassword": secrets["[password]"], "demoAccountRequired": True}


def review_detail(version_id):
    return optional_quiet(f"/v1/appStoreVersions/{version_id}/appStoreReviewDetail")


def optional_quiet(path):
    found = call("GET", path, missing_ok=True, quiet=True)
    return found and found["data"]


def earlier_contacts(version_id):
    """The contact fields of the newest other version that has all four."""
    versions = every(f"/v1/apps/{APP}/appStoreVersions?filter[platform]={PLATFORM}&limit=200")
    for version in sorted(versions, key=lambda v: version_key(v["attributes"].get("versionString")),
                          reverse=True):
        if version["id"] == version_id:
            continue
        detail = review_detail(version["id"])
        if detail and all(detail["attributes"].get(field) for field in CONTACT_FIELDS):
            print(f"carrying App Review's contact fields over from {version['attributes']['versionString']}",
                  flush=True)
            return {field: detail["attributes"][field] for field in CONTACT_FIELDS}
    raise SystemExit("no earlier version has App Review contact details to carry over; stopping")


def write_review(version_id, review, label="App Review notes and sign-in"):
    """Write review (notes and sign-in fields) to the version's review details,
    with the contact fields as they are, and read it all back."""
    detail = review_detail(version_id)
    if detail:
        contacts = {field: detail["attributes"].get(field) for field in CONTACT_FIELDS}
        if not all(contacts.values()):
            raise SystemExit("App Review's contact fields are not all filled in, and App Store Connect refuses "
                             "the notes without them; fill them in once in App Store Connect")
        detail_id = detail["id"]
        call("PATCH", f"/v1/appStoreReviewDetails/{detail_id}", {"data": {
            "type": "appStoreReviewDetails", "id": detail_id, "attributes": {**contacts, **review},
        }}, quiet=True)
    else:
        contacts = earlier_contacts(version_id)
        detail_id = call("POST", "/v1/appStoreReviewDetails", {"data": {
            "type": "appStoreReviewDetails", "attributes": {**contacts, **review},
            "relationships": {"appStoreVersion": {"data": {"type": "appStoreVersions", "id": version_id}}},
        }}, quiet=True)["data"]["id"]
    found = call("GET", f"/v1/appStoreReviewDetails/{detail_id}", quiet=True)["data"]["attributes"]
    matches = {
        "notes_match": (found.get("notes") or "").strip() == review["notes"].strip(),
        "sign_in_matches": all(found.get(field) == review[field] for field in SIGN_IN_FIELDS),
        "contacts_unchanged": all(found.get(field) == contacts[field] for field in CONTACT_FIELDS),
    }
    print(f"{label} read back", json.dumps(matches), flush=True)
    if not all(matches.values()):
        raise SystemExit(f"{label} do not read back as written")


def set_release_type(version_id):
    """Make the version's releaseType this run's, and read it back."""
    attributes = call("GET", f"/v1/appStoreVersions/{version_id}")["data"]["attributes"]
    if attributes.get("releaseType") != release_type():
        call("PATCH", f"/v1/appStoreVersions/{version_id}", {"data": {
            "type": "appStoreVersions", "id": version_id, "attributes": {"releaseType": release_type()},
        }})
    check_release_type(version_id)


def check_release_type(version_id):
    found = call("GET", f"/v1/appStoreVersions/{version_id}")["data"]["attributes"].get("releaseType")
    print("releaseType", found, flush=True)
    if found != release_type():
        raise SystemExit(f"releaseType reads {found}, not {release_type()}")


def find_build():
    found = call(
        "GET",
        f"/v1/builds?filter[app]={APP}&filter[version]={env('BUILD')}"
        f"&filter[preReleaseVersion.version]={env('VER')}"
        f"&filter[preReleaseVersion.platform]={PLATFORM}&include=preReleaseVersion",
    )["data"]
    return found[0] if found else None


def find_version():
    found = call(
        "GET",
        f"/v1/apps/{APP}/appStoreVersions?filter[versionString]={env('VER')}&filter[platform]={PLATFORM}",
    )["data"]
    return found[0] if found else None


def phased_release(version_id):
    return optional(f"/v1/appStoreVersions/{version_id}/appStoreVersionPhasedRelease")


def every(path):
    """A list that fits in one page. A second page stops the run rather than
    leaving something unseen."""
    page = call("GET", path)
    if (page.get("links") or {}).get("next"):
        raise SystemExit(f"GET {path.split('?')[0]} has more than one page; stopping")
    return page["data"]


def states(version):
    attributes = version["attributes"]
    found = {attributes.get(name) for name in ("appStoreState", "appVersionState")} - {None}
    if not found:
        raise SystemExit(f"version {version['id']} reports no state; stopping")
    return found


def stage(version):
    found = states(version)
    stages = {name for name, members in STAGES.items() if found & members}
    known = set().union(*STAGES.values())
    if len(stages) != 1 or not found <= known:
        raise SystemExit(f"version {version['attributes'].get('versionString')} is in "
                         f"{sorted(found)}, which this script does not handle; stopping")
    return stages.pop()


def version_key(text):
    try:
        return tuple(int(part) for part in text.split("."))
    except (AttributeError, ValueError):
        raise SystemExit(f"cannot compare version string {text!r}; stopping")


def plan_new_version():
    """What to do when VER has no App Store version yet. Reads only.

    Returns None to create VER, or (version, submission) to swap. Exits with
    DEFERRED_EXIT when an earlier version is in review or later.
    """
    pending = [version for version in
               every(f"/v1/apps/{APP}/appStoreVersions?filter[platform]={PLATFORM}&limit=200")
               if stage(version) != "released"]
    if not pending:
        return None
    if len(pending) > 1:
        raise SystemExit("more than one unreleased version: "
                         f"{sorted(v['attributes'].get('versionString') or '?' for v in pending)}; stopping")
    old = pending[0]
    name = old["attributes"].get("versionString")
    if version_key(name) >= version_key(env("VER")):
        raise SystemExit(f"unreleased version {name} is not lower than {env('VER')}; stopping")
    if stage(old) == "in_review_or_later":
        print(f"version {name} is {sorted(states(old))}. Build {env('BUILD')} is uploaded, and "
              f"submitting {env('VER')} waits until {name} is released. Nothing was changed.", flush=True)
        raise SystemExit(DEFERRED_EXIT)
    if any(old["attributes"].get(field) != "WAITING_FOR_REVIEW"
           for field in ("appStoreState", "appVersionState")):
        raise SystemExit(f"version {name} is {sorted(states(old))}, not WAITING_FOR_REVIEW in both "
                         "appStoreState and appVersionState; stopping")

    submissions = every(f"/v1/reviewSubmissions?filter[app]={APP}&filter[platform]={PLATFORM}"
                        f"&filter[state]={OPEN_SUBMISSIONS}&limit=200")
    if len(submissions) != 1:
        raise SystemExit(f"{len(submissions)} open review submissions, not one; stopping")
    submission = submissions[0]
    if submission["attributes"].get("state") != "WAITING_FOR_REVIEW":
        raise SystemExit(f"the open review submission is {submission['attributes'].get('state')}, "
                         "not WAITING_FOR_REVIEW; stopping")
    items = every(f"/v1/reviewSubmissions/{submission['id']}/items?include=appStoreVersion&limit=50")
    held = [((item.get("relationships") or {}).get("appStoreVersion") or {}).get("data") for item in items]
    if len(items) != 1 or not held[0] or held[0].get("id") != old["id"]:
        raise SystemExit(f"the open review submission holds {len(items)} items, not only version {name}; "
                         "stopping")
    return old, submission


def wait_for_cancel(submission_id, version_id):
    """Poll until a cancelled submission is done and its version can be edited."""
    deadline = time.time() + CANCEL_WAIT_SECONDS
    while True:
        found = optional(f"/v1/reviewSubmissions/{submission_id}")
        submission_state = found["attributes"].get("state") if found else "GONE"
        version = call("GET", f"/v1/appStoreVersions/{version_id}")["data"]
        version_states = states(version)
        print(f"submission {submission_state}, version {sorted(version_states)}", flush=True)
        if submission_state not in ("WAITING_FOR_REVIEW", "CANCELING", "COMPLETE", "GONE"):
            raise SystemExit(f"the cancelled submission went to {submission_state}")
        if not version_states <= CANCELLING_VERSION | CANCELLED_VERSION:
            raise SystemExit(f"version {version['attributes'].get('versionString')} went to "
                             f"{sorted(version_states)} while cancelling")
        if submission_state in ("COMPLETE", "GONE") and version_states <= CANCELLED_VERSION:
            return
        if time.time() > deadline:
            raise SystemExit(f"the cancel did not finish within {CANCEL_WAIT_SECONDS // 60} minutes")
        time.sleep(CANCEL_POLL_SECONDS)


def cancel(submission_id, version_id):
    call("PATCH", f"/v1/reviewSubmissions/{submission_id}", {"data": {
        "type": "reviewSubmissions", "id": submission_id, "attributes": {"canceled": True},
    }})
    wait_for_cancel(submission_id, version_id)


def rename(version_id, version_string, release_type):
    call("PATCH", f"/v1/appStoreVersions/{version_id}", {"data": {
        "type": "appStoreVersions", "id": version_id,
        "attributes": {"versionString": version_string, "releaseType": release_type},
    }})
    renamed = call("GET", f"/v1/appStoreVersions/{version_id}")["data"]
    if renamed["attributes"].get("versionString") != version_string:
        raise SystemExit(f"the version still reads {renamed['attributes'].get('versionString')} "
                         f"after renaming it to {version_string}")
    return renamed


def attach_build(version_id, build_id):
    call("PATCH", f"/v1/appStoreVersions/{version_id}/relationships/build",
         {"data": {"type": "builds", "id": build_id}})


def set_whats_new(localization_id, text):
    call("PATCH", f"/v1/appStoreVersionLocalizations/{localization_id}", {"data": {
        "type": "appStoreVersionLocalizations", "id": localization_id, "attributes": {"whatsNew": text},
    }})


def localizations(version_id):
    return every(f"/v1/appStoreVersions/{version_id}/appStoreVersionLocalizations?limit=200")


def remove_phased_release(version_id):
    phased = phased_release(version_id)
    if phased:
        call("DELETE", f"/v1/appStoreVersionPhasedReleases/{phased['id']}")
        print("deleted phased release", phased["id"], phased["attributes"].get("phasedReleaseState"))
    if phased_release(version_id):
        raise SystemExit("a phased release is still attached to the version")
    print("phased none (100% on approval)")


def submission_items(submission_id):
    items = every(f"/v1/reviewSubmissions/{submission_id}/items?include=appStoreVersion&limit=50")
    return [((item.get("relationships") or {}).get("appStoreVersion") or {}).get("data") for item in items]


def unsent_submission(version_id):
    """The review submission an earlier attempt created and never sent, if any.

    Apple keeps one unsent submission per platform, so a submit that failed
    after creating it would otherwise stop every retry. It's reused only when
    it holds nothing or only this version.
    """
    unsent = [s for s in every(f"/v1/reviewSubmissions?filter[app]={APP}&filter[platform]={PLATFORM}"
                               f"&filter[state]=READY_FOR_REVIEW&limit=200")
              if s["attributes"].get("state") == "READY_FOR_REVIEW"]
    if not unsent:
        return None
    if len(unsent) > 1:
        raise SystemExit(f"{len(unsent)} unsent review submissions; stopping")
    submission_id = unsent[0]["id"]
    held = submission_items(submission_id)
    if any(not item or item.get("id") != version_id for item in held):
        raise SystemExit(f"unsent review submission {submission_id} holds something other than "
                         f"{env('VER')}; stopping")
    print(f"reusing unsent review submission {submission_id}, holding {len(held)} item(s)", flush=True)
    return submission_id


def send_for_review(version_id, progress, reuse=None):
    """Put the version in a review submission and submit it.

    The submission is new, or reuse: one this run created and never sent.
    progress records the submission and whether it was sent, for a rollback.
    """
    if reuse:
        submission_id = reuse
        held = submission_items(reuse)
        if any(not item or item.get("id") != version_id for item in held):
            raise SystemExit(f"review submission {reuse} holds something other than the version")
    else:
        submission_id = call("POST", "/v1/reviewSubmissions", {"data": {
            "type": "reviewSubmissions",
            "attributes": {"platform": PLATFORM},
            "relationships": {"app": {"data": {"type": "apps", "id": APP}}},
        }})["data"]["id"]
        held = []
    progress["submission"] = submission_id
    if not held:
        call("POST", "/v1/reviewSubmissionItems", {"data": {
            "type": "reviewSubmissionItems",
            "relationships": {
                "reviewSubmission": {"data": {"type": "reviewSubmissions", "id": submission_id}},
                "appStoreVersion": {"data": {"type": "appStoreVersions", "id": version_id}},
            },
        }})
    result = call("PATCH", f"/v1/reviewSubmissions/{submission_id}", {"data": {
        "type": "reviewSubmissions", "id": submission_id, "attributes": {"submitted": True},
    }})["data"]
    progress["sent"] = True
    print("submission", result["attributes"].get("state"))
    time.sleep(10)


def check_submitted(version_id, version_string, build_id, whats_new, wanted_release_type):
    """Read back: waiting for review, named version_string, with build_id,
    whats_new (localization id to text), wanted_release_type and no phased release."""
    attributes = call("GET", f"/v1/appStoreVersions/{version_id}")["data"]["attributes"]
    build = optional(f"/v1/appStoreVersions/{version_id}/build")
    found = {item["id"]: (item["attributes"].get("whatsNew") or "").strip() for item in localizations(version_id)}
    phased = phased_release(version_id)
    print("read back", json.dumps({
        "versionString": attributes.get("versionString"),
        "state": sorted({attributes.get("appStoreState"), attributes.get("appVersionState")} - {None}),
        "build": build and build["id"], "whatsNew_matches": found == whats_new, "phased": bool(phased),
        "releaseType": attributes.get("releaseType"),
    }), flush=True)
    if (attributes.get("appStoreState") != "WAITING_FOR_REVIEW"
            or attributes.get("appVersionState") != "WAITING_FOR_REVIEW"
            or attributes.get("versionString") != version_string
            or not build or build["id"] != build_id or found != whats_new or phased
            or attributes.get("releaseType") != wanted_release_type):
        raise SystemExit(f"read back does not match: version {version_string} is not waiting for review "
                         f"with its build, notes and releaseType {wanted_release_type}")


def snapshot(old):
    """What the earlier version looks like before the swap touches it."""
    version_id = old["id"]
    build = optional(f"/v1/appStoreVersions/{version_id}/build")
    if not build:
        raise SystemExit(f"version {old['attributes']['versionString']} has no build attached; stopping")
    if phased_release(version_id):
        raise SystemExit(f"version {old['attributes']['versionString']} has a phased release; stopping")
    saved = {
        "id": version_id,
        "versionString": old["attributes"]["versionString"],
        "releaseType": old["attributes"].get("releaseType"),
        "build": build["id"],
        "buildNumber": build["attributes"].get("version"),
        "whatsNew": {item["id"]: (item["attributes"].get("whatsNew") or "").strip()
                     for item in localizations(version_id)},
        "review": None,
    }
    if review_notes():
        detail = review_detail(version_id)
        if detail:
            saved["review"] = {"notes": detail["attributes"].get("notes") or "",
                               **{field: detail["attributes"].get(field) for field in SIGN_IN_FIELDS}}
    print(f"snapshot: version {saved['versionString']}, build {saved['buildNumber']}, releaseType "
          f"{saved['releaseType']}, {len(saved['whatsNew'])} localizations, no phased release", flush=True)
    return saved


def describe(failure):
    """One line, so it fits in a workflow annotation."""
    text = str(failure.code) if isinstance(failure, SystemExit) else f"{type(failure).__name__}: {failure}"
    return " ".join(text.split())


def rollback(saved, progress, reason):
    """Put the earlier version back the way the snapshot found it and resubmit it.

    Each step looks at what is there now, so it restores only what the swap
    got to. A version that cannot be edited is left alone: writing to it would
    fail, and resubmitting while a cancel may still land would race it.
    """
    name, version_id = saved["versionString"], saved["id"]
    print(f"::error title=Swap failed::{reason}. Putting {name} back as it was.", flush=True)

    def editable():
        found = states(call("GET", f"/v1/appStoreVersions/{version_id}")["data"])
        if not found <= CANCELLED_VERSION:
            raise SystemExit(f"version {name} is {sorted(found)}, which cannot be edited, so nothing was "
                             "restored. A cancel may still be landing: once the version is Developer "
                             f"Rejected, restore and resubmit {name} in App Store Connect")

    def name_back():
        attributes = call("GET", f"/v1/appStoreVersions/{version_id}")["data"]["attributes"]
        if (attributes.get("versionString"), attributes.get("releaseType")) != (name, saved["releaseType"]):
            rename(version_id, name, saved["releaseType"])

    def build_back():
        build = optional(f"/v1/appStoreVersions/{version_id}/build")
        if not build or build["id"] != saved["build"]:
            attach_build(version_id, saved["build"])

    def notes_back():
        found = {item["id"]: (item["attributes"].get("whatsNew") or "").strip() for item in localizations(version_id)}
        if found.keys() != saved["whatsNew"].keys():
            raise SystemExit("the localizations changed since the snapshot")
        for localization_id, text in saved["whatsNew"].items():
            if found[localization_id] != text:
                set_whats_new(localization_id, text)

    def review_back():
        if saved["review"] is not None:
            write_review(version_id, saved["review"], label=f"{name}'s App Review notes and sign-in")

    def resubmit():
        unsent = progress.get("submission") if not progress.get("sent") else None
        send_for_review(version_id, {}, reuse=unsent)

    steps = [
        ("withdraw the new submission", lambda: cancel(progress["submission"], version_id)),
    ] if progress.get("sent") else []
    steps += [
        (f"check {name} can be edited", editable),
        (f"rename back to {name}", name_back),
        (f"re-attach build {saved['buildNumber']}", build_back),
        ("restore What's New", notes_back),
    ]
    if progress.get("review"):
        steps += [("restore App Review notes and sign-in", review_back)]
    steps += [
        ("remove any phased release", lambda: remove_phased_release(version_id)),
        (f"resubmit {name}", resubmit),
        ("read back", lambda: check_submitted(version_id, name, saved["build"], saved["whatsNew"],
                                              saved["releaseType"])),
    ]
    for index, (label, step) in enumerate(steps):
        try:
            step()
        except (SystemExit, Exception) as failure:
            done = [done_label for done_label, _ in steps[:index]]
            left = [left_label for left_label, _ in steps[index + 1:]]
            print(f"::error title=App Store rollback incomplete::The swap failed ({reason}) and putting "
                  f"{name} back failed at '{label}': {describe(failure)}. Done: {', '.join(done) or 'nothing'}. "
                  f"Not done: {', '.join(left) or 'nothing'}. Finish this in App Store Connect: version {name}, "
                  f"build {saved['buildNumber']}, resubmitted for review.", flush=True)
            raise SystemExit(ROLLBACK_FAILED_EXIT)
        print(f"rollback: {label}: done", flush=True)
    raise SystemExit(f"swap failed: {reason}; {name} resubmitted for review as it was")


def swap(old, submission, build_id, whats_new, review):
    """Send VER to review in the earlier version's place, or put it back."""
    saved = snapshot(old)
    progress = {}
    print(f"swapping: cancelling the review of {saved['versionString']} to send {env('VER')} in its place",
          flush=True)
    try:
        cancel(submission["id"], old["id"])
        rename(old["id"], env("VER"), release_type())
        print(f"renamed {saved['versionString']} to {env('VER')}", flush=True)
        check_release_type(old["id"])
        fill(old["id"], build_id, whats_new)
        if review:
            progress["review"] = True
            write_review(old["id"], review)
        send_for_review(old["id"], progress)
        check_submitted(old["id"], env("VER"), build_id, {key: whats_new for key in saved["whatsNew"]},
                        release_type())
    except (SystemExit, Exception) as failure:
        rollback(saved, progress, describe(failure))


def fill(version_id, build_id, whats_new):
    """Attach the build, set What's New everywhere, and remove any phased release."""
    attach_build(version_id, build_id)
    for localization in localizations(version_id):
        set_whats_new(localization["id"], whats_new)
        sets = call("GET", f"/v1/appStoreVersionLocalizations/{localization['id']}"
                           "/appScreenshotSets?include=appScreenshots")["data"]
        print("locale", localization["attributes"]["locale"], "screenshot sets",
              [(s["attributes"]["screenshotDisplayType"],
                len(s["relationships"]["appScreenshots"]["data"] or [])) for s in sets])
    remove_phased_release(version_id)


def wait_for_build():
    deadline = time.time() + int(os.environ.get("BUILD_WAIT_MINUTES", "60")) * 60
    while True:
        found = find_build()
        state = found and found["attributes"]["processingState"]
        print(f"build {env('VER')} ({env('BUILD')}): {state or 'not listed yet'}", flush=True)
        if state == "VALID":
            print("usesNonExemptEncryption", found["attributes"].get("usesNonExemptEncryption"))
            return
        if state in ("FAILED", "INVALID"):
            raise SystemExit(f"App Store Connect marked the build {state}")
        if time.time() > deadline:
            raise SystemExit("gave up waiting for the build to finish processing")
        time.sleep(POLL_SECONDS)


def prepare():
    whats_new = notes()
    review = review_notes()
    build = find_build()
    if not build or build["attributes"]["processingState"] != "VALID":
        raise SystemExit("the build is not VALID yet; run 'build' first")

    version = find_version()
    swap_with = None if version else plan_new_version()
    if swap_with and holding():
        print(f"{swap_with[0]['attributes']['versionString']} is waiting for review, and a held run never "
              f"swaps it out; preparing {env('VER')} waits until it is released. Nothing was changed.", flush=True)
        raise SystemExit(DEFERRED_EXIT)
    if swap_with:
        swap(*swap_with, build["id"], whats_new, review)
        print(f"swapped: {env('VER')} is waiting for review in place of {swap_with[0]['attributes']['versionString']}")
        return
    if not version:
        version = call("POST", "/v1/appStoreVersions", {"data": {
            "type": "appStoreVersions",
            "attributes": {"platform": PLATFORM, "versionString": env("VER"),
                           "releaseType": release_type()},
            "relationships": {"app": {"data": {"type": "apps", "id": APP}}},
        }})["data"]
        print("created version", version["id"])
    version_id = version["id"]

    if manual():
        set_release_type(version_id)
    fill(version_id, build["id"], whats_new)
    if review:
        write_review(version_id, review)

    review = optional(f"/v1/appStoreVersions/{version_id}/appStoreReviewDetail")
    print("review detail set", review and {
        name: bool(value) for name, value in review["attributes"].items() if name != "notes"
    })
    attributes = call("GET", f"/v1/appStoreVersions/{version_id}")["data"]["attributes"]
    print("version", attributes.get("versionString"), attributes.get("appStoreState"),
          attributes.get("appVersionState"), attributes.get("releaseType"))
    if holding():
        print(f"held: {env('VER')} stays in Prepare for Submission; nothing was sent for review")


def submit():
    if holding():
        raise SystemExit("HOLD is set, so nothing is sent for review")
    version = find_version()
    if not version:
        raise SystemExit(f"no App Store version {env('VER')}; run 'prepare' first")
    if manual() and version["attributes"].get("releaseType") != "MANUAL":
        raise SystemExit(f"releaseType reads {version['attributes'].get('releaseType')}, not MANUAL, so "
                         "nothing is sent for review")
    if states(version) == {"WAITING_FOR_REVIEW"}:
        print(f"version {env('VER')} is already waiting for review (the swap in prepare sent it); nothing to submit")
        return
    version_id = version["id"]
    send_for_review(version_id, {}, reuse=unsent_submission(version_id))
    attributes = call("GET", f"/v1/appStoreVersions/{version_id}")["data"]["attributes"]
    print("version", attributes.get("versionString"), attributes.get("appStoreState"),
          attributes.get("appVersionState"))


def status():
    version = find_version()
    if not version:
        raise SystemExit(f"no App Store version {env('VER')}")
    version_id = version["id"]
    build = optional(f"/v1/appStoreVersions/{version_id}/build")
    localization = call("GET", f"/v1/appStoreVersions/{version_id}"
                               "/appStoreVersionLocalizations")["data"][0]["attributes"]
    phased = phased_release(version_id)
    report = {
        "state": sorted(states(version)),
        "build": build and build["attributes"]["version"],
        "whatsNew_matches": (localization.get("whatsNew") or "").strip() == notes(),
        "phased": "none (100% on approval)" if not phased else phased["attributes"]["phasedReleaseState"],
        "releaseType": version["attributes"]["releaseType"],
    }
    print(json.dumps(report))
    if (phased or not report["whatsNew_matches"] or report["build"] != env("BUILD")
            or report["state"] != (["PREPARE_FOR_SUBMISSION"] if holding() else ["WAITING_FOR_REVIEW"])
            or (manual() and report["releaseType"] != "MANUAL")):
        raise SystemExit("the version does not match this release")


def pending_release():
    """VER, approved and waiting for its release by hand, with BUILD attached.
    Exits NOT_PENDING_EXIT, naming the state, when it is anything else."""
    version = find_version()
    if not version:
        raise SystemExit(f"no App Store version {env('VER')}")
    found = states(version)
    if found != PENDING_RELEASE:
        print(f"::error title=Not released::version {env('VER')} is {sorted(found)}, not "
              "PENDING_DEVELOPER_RELEASE, so nothing was changed", flush=True)
        raise SystemExit(NOT_PENDING_EXIT)
    build = optional(f"/v1/appStoreVersions/{version['id']}/build")
    if not build or build["attributes"].get("version") != env("BUILD"):
        raise SystemExit(f"version {env('VER')} has build {build and build['attributes'].get('version')}, "
                         f"not {env('BUILD')}; nothing was changed")
    return version


def approved():
    pending_release()
    print(f"version {env('VER')} ({env('BUILD')}) is approved and waiting for its release")


def release():
    version_id = pending_release()["id"]
    call("POST", "/v1/appStoreVersionReleaseRequests", {"data": {
        "type": "appStoreVersionReleaseRequests",
        "relationships": {"appStoreVersion": {"data": {"type": "appStoreVersions", "id": version_id}}},
    }})
    print(f"asked Apple to release {env('VER')}", flush=True)
    deadline = time.time() + int(os.environ.get("RELEASE_WAIT_MINUTES", "60")) * 60
    while True:
        found = states(call("GET", f"/v1/appStoreVersions/{version_id}")["data"])
        print(f"version {env('VER')}: {sorted(found)}", flush=True)
        if found <= OUT:
            print(f"{env('VER')} is out")
            return
        if not found <= RELEASING:
            raise SystemExit(f"version {env('VER')} went to {sorted(found)} after the release request")
        if time.time() > deadline:
            raise SystemExit(f"the release was requested, but App Store Connect did not say {env('VER')} is out "
                             f"within {os.environ.get('RELEASE_WAIT_MINUTES', '60')} minutes")
        time.sleep(POLL_SECONDS)


def what_to_test():
    path = os.environ.get("WHAT_TO_TEST", "").strip()
    if not path:
        return None
    with open(path, encoding="utf-8") as handle:
        text = handle.read().strip()
    if not text:
        raise SystemExit("WHAT_TO_TEST is empty")
    if len(text) > WHATS_NEW_LIMIT:
        raise SystemExit(f"What to Test is {len(text)} characters, over the limit of {WHATS_NEW_LIMIT}")
    return text


def beta_group():
    found = every(f"/v1/betaGroups?filter[app]={APP}&filter[name]={urllib.parse.quote(BETA_GROUP)}")
    found = [group for group in found if group["attributes"].get("name") == BETA_GROUP]
    if len(found) != 1:
        raise SystemExit(f"expected one TestFlight group named {BETA_GROUP}, found {len(found)}")
    if not found[0]["attributes"].get("isInternalGroup"):
        raise SystemExit(f"{BETA_GROUP} is not an internal group; a beta goes only to the team")
    return found[0]


def set_what_to_test(build_id, text):
    existing = every(f"/v1/builds/{build_id}/betaBuildLocalizations")
    english = [item for item in existing if item["attributes"].get("locale") == "en-US"]
    if english:
        call("PATCH", f"/v1/betaBuildLocalizations/{english[0]['id']}", {"data": {
            "type": "betaBuildLocalizations", "id": english[0]["id"], "attributes": {"whatsNew": text}}})
    else:
        call("POST", "/v1/betaBuildLocalizations", {"data": {
            "type": "betaBuildLocalizations",
            "attributes": {"locale": "en-US", "whatsNew": text},
            "relationships": {"build": {"data": {"type": "builds", "id": build_id}}},
        }})
    print("What to Test set")


def testflight():
    text = what_to_test()
    build = find_build()
    if not build or build["attributes"]["processingState"] != "VALID":
        raise SystemExit("the build is not VALID yet; run 'build' first")
    group = beta_group()
    if text:
        set_what_to_test(build["id"], text)
    if group["attributes"].get("hasAccessToAllBuilds"):
        print(f"{BETA_GROUP} gets every build already; nothing to add")
    else:
        call("POST", f"/v1/betaGroups/{group['id']}/relationships/builds",
             {"data": [{"type": "builds", "id": build["id"]}]})
        if group["id"] not in {item["id"] for item in every(f"/v1/builds/{build['id']}/betaGroups")}:
            raise SystemExit(f"build {env('BUILD')} is not in {BETA_GROUP} after adding it")
    print(f"build {env('VER')} ({env('BUILD')}) is on TestFlight for {BETA_GROUP}")


MODES = {"build": wait_for_build, "prepare": prepare, "submit": submit, "status": status,
         "testflight": testflight, "approved": approved, "release": release}

if __name__ == "__main__":
    if len(sys.argv) != 2 or sys.argv[1] not in MODES:
        raise SystemExit(f"usage: packaging/asc_submit.py {'|'.join(MODES)}")
    MODES[sys.argv[1]]()
