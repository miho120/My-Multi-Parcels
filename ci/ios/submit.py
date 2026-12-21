#!/usr/bin/env python3
"""Kontrola przygotowanego wydania iOS. Tylko --apply włącza automatyczne wydanie i wysyła do oceny."""

import argparse
from dataclasses import dataclass
import os
from pathlib import Path
import re
import time

import asc
import release
from store_api import StoreAPI, StoreError, ref, review_issues
from subscriptions import path


APP_ID = "6844902234"
BUNDLE = "com.miho120.MyMultiParcels"
READY = "READY_FOR_REVIEW"
AUTOMATIC = "AFTER_APPROVAL"
SUBMITTED = {"WAITING_FOR_REVIEW", "IN_REVIEW", "COMPLETING"}
APPROVED = {"PENDING_APPLE_RELEASE", "PROCESSING_FOR_DISTRIBUTION", "READY_FOR_DISTRIBUTION"}


@dataclass(frozen=True)
class Selection:
    version: dict
    build_id: str
    submission: dict | None
    item_id: str | None

    @property
    def automatic(self):
        return self.version["attributes"]["releaseType"] == AUTOMATIC

    @property
    def state(self):
        return self.version["attributes"]["appVersionState"]

    @property
    def sent(self):
        if not self.automatic:
            return False
        if not self.submission:
            return self.state in APPROVED
        attrs = self.submission["attributes"]
        return (attrs["state"] in SUBMITTED and bool(attrs.get("submittedDate"))
                and self.state in APPROVED | {"WAITING_FOR_REVIEW", "IN_REVIEW", "ACCEPTED", "WAITING_FOR_EXPORT_COMPLIANCE"})

    def require_draft(self):
        attrs = self.submission["attributes"] if self.submission else {}
        if self.state != READY or attrs.get("state") != READY or attrs.get("submittedDate"):
            raise StoreError(f"Brak gotowego, niewysłanego szkicu iOS. Stan wersji {self.state}.")


def target_version(api, app, number, *, previous_version=None):
    versions = api.list(path(app) + "/appStoreVersions", {"filter[platform]": "IOS"})
    allowed = {number, previous_version} if previous_version else {number}
    matches = [v for v in versions if v["attributes"]["versionString"] in allowed]
    if len(matches) != 1 or any(v["attributes"]["appVersionState"] not in
                               {"READY_FOR_DISTRIBUTION", "REPLACED_WITH_NEW_VERSION"}
                               for v in versions if v not in matches):
        raise StoreError("Nie można jednoznacznie wskazać wydania iOS.")
    version = matches[0]
    attrs = version["attributes"]
    if (version["type"] != "appStoreVersions" or attrs["platform"] != "IOS"
            or attrs.get("reviewType") not in {None, "APP_STORE"}
            or attrs.get("releaseType") not in {"MANUAL", AUTOMATIC} or attrs.get("earliestReleaseDate")):
        raise StoreError("Nieoczekiwany rodzaj lub harmonogram wydania iOS.")
    if release.related(api, version, "appStoreVersionPhasedRelease"):
        raise StoreError("Wersja ma skonfigurowane wydawanie etapami.")
    return version, [v for v in versions if v != version and
                     v["attributes"]["appVersionState"] == "READY_FOR_DISTRIBUTION"]


def active_submission(api, app):
    reviews = api.list(path(app) + "/reviewSubmissions", {"filter[platform]": "IOS", "limit": 200})
    active = [r for r in reviews if r["attributes"]["state"] != "COMPLETE"]
    if len(active) > 1 or any(r["type"] != "reviewSubmissions" or r["attributes"]["platform"] != "IOS"
                              for r in active):
        raise StoreError("Nie potwierdzono pojedynczego zgłoszenia iOS.")
    return active[0] if active else None


def submission_item(api, submission, version, *, allow_empty=False):
    items = api.list(path(submission) + "/items", {"include": "appStoreVersion", "limit": 200})
    items = [i for i in items if i["attributes"]["state"] != "REMOVED"]
    if allow_empty and not items:
        return None
    if len(items) != 1 or items[0]["type"] != "reviewSubmissionItems":
        raise StoreError("Zgłoszenie powinno zawierać tylko wersję aplikacji.")
    item = items[0]
    linked = {k: v["data"] for k, v in item["relationships"].items() if v.get("data")}
    states = {READY} if submission["attributes"]["state"] == READY else {READY, "ACCEPTED", "APPROVED"}
    if linked != {"appStoreVersion": ref(version)} or item["attributes"]["state"] not in states:
        raise StoreError("Pozycja zgłoszenia nie odpowiada przygotowanej wersji iOS.")
    return item["id"]


def selection(api, app, number, build, expected=None):
    """Zawsze czytaj bieżące powiązania. Nie wybieraj innego buildu ani nie twórz zgłoszenia."""
    version, _ = target_version(api, app, number)
    submission = active_submission(api, app)
    if not submission and version["attributes"]["appVersionState"] not in APPROVED:
        raise StoreError("Nie potwierdzono pojedynczego zgłoszenia iOS.")
    if submission and submission["attributes"]["state"] not in SUBMITTED | {READY}:
        raise StoreError(f"Nieobsługiwane zgłoszenie iOS. Stan {submission['attributes']['state']}.")
    item_id = submission_item(api, submission, version) if submission else None
    selected = release.related(api, version, "build")
    data = (selected or {}).get("attributes") or {}
    if (not selected or selected["type"] != "builds" or data.get("version") != build or data.get("expired") is not False
            or data.get("processingState") != "VALID" or data.get("buildAudienceType") not in {None, "APP_STORE_ELIGIBLE"}):
        raise StoreError(f"Nie potwierdzono prawidłowej kompilacji {build} dla iOS {number}.")
    if expected and (ref(version) != ref(expected.version) or selected["id"] != expected.build_id
                     or (submission and (ref(submission) != ref(expected.submission) or item_id != expected.item_id))):
        raise StoreError("Podczas operacji zmieniło się wydanie, zgłoszenie lub kompilacja.")
    return Selection(version, selected["id"], submission, item_id)


def checked_app(api, number, build):
    if (not re.fullmatch(r"[0-9]+", build) or number != release.release_history.installed_versions(Path(asc.ROOT))["ios"]
            or asc.identifiers(os.environ)[0] != BUNDLE):
        raise StoreError("Sprawdź wersję projektu iOS, numer kompilacji i identyfikator aplikacji.")
    app = api.app(BUNDLE)
    if ref(app) != {"type": "apps", "id": APP_ID} or app["attributes"]["bundleId"] != BUNDLE:
        raise StoreError("Niewłaściwa aplikacja w App Store Connect.")
    territories = {t["id"] for t in api.list("/v1/territories", {"limit": 200})}
    if "POL" not in territories or release.availability(api, app) != territories:
        raise StoreError("Nie potwierdzono włączenia pobierania na wszystkich rynkach Apple.")
    return app


def wait_for_draft(api, app, number, build, expected, *, automatic=False):
    # Zdarza się, że Apple pokazuje już gotową pozycję, a stan wersji wciąż jest sprzed jej dodania.
    for attempt in range(12):
        if attempt:
            time.sleep(5)
        current = selection(api, app, number, build, expected)
        expected = current
        if current.sent:
            return current
        attrs = current.submission["attributes"] if current.submission else {}
        if (attrs.get("state") == READY and not attrs.get("submittedDate")
                and current.state in {"PREPARE_FOR_SUBMISSION", "DEVELOPER_REJECTED", READY}):
            if current.state != READY or (automatic and not current.automatic):
                continue
        current.require_draft()
        return current
    raise StoreError("Apple nie potwierdziło gotowości szkicu lub automatycznego wydania.")


def submit(api, report, number, build, *, apply=False, expected=None):
    app = checked_app(api, number, build)
    current = wait_for_draft(api, app, number, build, expected)
    title = f"iOS {number} ({build})"
    report.info(f"{title} — {current.state}, {current.version['attributes']['releaseType']}, bez etapów.")
    if not current.sent:
        if not apply:
            report.notice(f"{title} — potwierdzono szkic. Tryb odczytu.")
            return
        if not current.automatic:
            api.patch(current.version, {"releaseType": AUTOMATIC})
        # Również przy powtórzeniu zadania sprawdź wersję i całą zawartość zgłoszenia tuż przed wysłaniem.
        current = wait_for_draft(api, app, number, build, current, automatic=True)
        if not current.sent:
            try:
                api.patch(current.submission, {"submitted": True})
            except StoreError as exc:
                if exc.status not in (0, 409, 429) and (exc.status or 0) < 500:
                    raise StoreError(f"Apple odrzuciło wysyłkę (HTTP {exc.status}) — {review_issues(str(exc))}.") from None
                report.info(f"Brak potwierdzenia wysyłki ({exc.status}) — {review_issues(str(exc))}. "
                            "Sprawdzam stan bez ponownego zapisu.")
            for attempt in range(12):
                if attempt:
                    time.sleep(5)
                saved = selection(api, app, number, build, current)
                if saved.sent:
                    current = saved
                    break
            else:
                raise StoreError("Apple nie potwierdziło wysyłki do recenzji z automatycznym wydaniem.")
    report.notice(f"{title} — {current.state}, AFTER_APPROVAL. Zgłoszenie potwierdzone przez Apple.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--version", required=True)
    parser.add_argument("--build", required=True)
    parser.add_argument("--apply", action="store_true", help="Wydaj automatycznie po zatwierdzeniu przez Apple.")
    args = parser.parse_args()
    report = asc.Report()
    try:
        submit(StoreAPI.from_env(), report, args.version, args.build, apply=args.apply)
    except (OSError, ValueError, StoreError) as error:
        report.error(str(error))
        raise SystemExit(1)
