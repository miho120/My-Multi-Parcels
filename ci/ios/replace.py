#!/usr/bin/env python3
"""Sprawdź wymianę jednej kompilacji iOS. Tylko --apply wycofuje poprzednie zgłoszenie i wysyła nowe."""

import argparse
import re
import time

import asc
import release
import submit
from store_api import StoreAPI, StoreError, ref


WITHDRAWABLE = {"WAITING_FOR_REVIEW", "IN_REVIEW"}
EDITABLE = {"PREPARE_FOR_SUBMISSION", submit.READY, "DEVELOPER_REJECTED"}


def candidate(api, app, number, build):
    params = {"filter[app]": app["id"], "filter[version]": build,
              "filter[preReleaseVersion.platform]": "IOS", "filter[preReleaseVersion.version]": number,
              "include": "app,preReleaseVersion", "fields[apps]": "bundleId",
              "fields[preReleaseVersions]": "platform,version"}
    pages = list(api.pages("/v1/builds", params))
    builds = [b for page in pages for b in page["data"]]
    if len(builds) != 1:
        raise StoreError(f"Nie potwierdzono jednej kompilacji iOS {number} ({build}).")
    target = builds[0]
    attrs = target["attributes"]
    links = target.get("relationships") or {}
    train = links.get("preReleaseVersion", {}).get("data")
    versions = [v["attributes"] for page in pages for v in page.get("included", [])
                if v["type"] == "preReleaseVersions" and ref(v) == train]
    if (target["type"] != "builds" or not target.get("id") or links.get("app", {}).get("data") != ref(app)
            or len(versions) != 1 or versions[0].get("platform") != "IOS" or versions[0].get("version") != number
            or attrs.get("version") != build or attrs.get("processingState") != "VALID"
            or attrs.get("buildAudienceType") != "APP_STORE_ELIGIBLE" or attrs.get("expired") is not False):
        raise StoreError(f"Nie potwierdzono gotowości kompilacji iOS {number} ({build}) do App Store.")
    return target


def editable(api, app, version, target, previous_build, *, withdrawn=None):
    selected = release.related(api, version, "build")
    if not selected:
        # Apple może odpiąć build przy wycofaniu. Pustej wersji zastanej na starcie nigdy nie przejmuj.
        if (not withdrawn or ref(withdrawn.version) != ref(version)
                or version["attributes"]["appVersionState"] != "DEVELOPER_REJECTED"):
            raise StoreError("Nie potwierdzono przypisania poprzedniej kompilacji.")
    elif selected["type"] != "builds" or not (
            (selected["attributes"].get("version") == previous_build
             and (not withdrawn or selected["id"] == withdrawn.build_id)) or
            (ref(selected) == ref(target) and selected["attributes"].get("version") == target["attributes"]["version"])):
        raise StoreError("Wersja ma inną kompilację niż wskazana do wymiany.")
    review = submit.active_submission(api, app)
    if review:
        attrs = review["attributes"]
        if attrs["state"] != submit.READY or attrs.get("submittedDate"):
            raise StoreError("Wersja nadal ma aktywne zgłoszenie.")
        submit.submission_item(api, review, version, allow_empty=True)


def wait_for_edit(api, app, current):
    for attempt in range(60):
        if attempt:
            time.sleep(5)
        version, _ = submit.target_version(api, app, current.version["attributes"]["versionString"])
        state = version["attributes"]["appVersionState"]
        review = submit.active_submission(api, app)
        if ref(version) != ref(current.version) or state not in EDITABLE | WITHDRAWABLE:
            raise StoreError("Podczas wycofywania zmienił się stan lub identyfikator wersji.")
        if not review or review["attributes"]["state"] == submit.READY:
            if state in EDITABLE:
                return
        elif ref(review) != ref(current.submission) or review["attributes"]["state"] not in WITHDRAWABLE | {"CANCELING"}:
            raise StoreError("Podczas wycofywania zmieniło się zgłoszenie.")
    raise StoreError("Apple nie potwierdziło możliwości edycji. Nie podmieniono kompilacji.")


def replace(api, report, number, build, previous_build, *, previous_version=None, apply=False):
    if not all(re.fullmatch(r"[0-9]+", b) for b in (previous_build, build)) or int(build) <= int(previous_build):
        raise StoreError("Wskaż numer poprzedniej i nowszej kompilacji iOS.")
    previous_version = previous_version or number
    advancing = previous_version != number
    if advancing and release.release_history.number(previous_version) >= release.release_history.number(number):
        raise StoreError("Nowa wersja iOS musi być wyższa od zastępowanej.")
    app = submit.checked_app(api, number, build)
    target = candidate(api, app, number, build)
    version, live = submit.target_version(api, app, number, previous_version=previous_version)
    source = version["attributes"]["versionString"]
    state = version["attributes"]["appVersionState"]
    selected = release.related(api, version, "build")
    report.info(f"iOS {source} — {state}. Potwierdzono kompilację {number} ({build}) w App Store Connect.")
    if advancing:
        if version["attributes"]["releaseType"] != submit.AUTOMATIC:
            raise StoreError("Zmiana numeru wersji nie może zmienić trybu publikacji.")
        if source == number and ref(selected) != ref(target):
            raise StoreError("Wersja i przypisana kompilacja nie odpowiadają wskazanej wymianie.")
        if source != number and ref(selected) == ref(target):
            raise StoreError("Nowa kompilacja jest przypisana do poprzedniego numeru wersji.")
        if source != number and state not in {"WAITING_FOR_REVIEW", "DEVELOPER_REJECTED"}:
            raise StoreError("Zmieniono stan oczekującej wersji iOS.")
    if state not in EDITABLE and ref(selected) == ref(target):
        # Wznowienie po wysłaniu. Nigdy nie wycofuj nowej kompilacji.
        return submit.submit(api, report, number, build)
    if (len(live) != 1 or release.release_history.number(previous_version) <=
            release.release_history.number(live[0]["attributes"]["versionString"])):
        raise StoreError("Nie potwierdzono aktualizacji jednej publicznej wersji iOS.")
    notes = release.update_notes(number)
    replaced_notes = release.catalog_notes(previous_version) if advancing else None
    replaced_version = previous_version if advancing else None
    release.check_notes(api, version, live[0], notes, replaced_notes=replaced_notes,
                        replaced_version=replaced_version)
    active = submit.active_submission(api, app)
    current = None
    canceling = active and active["attributes"]["state"] == "CANCELING"
    if canceling and state in WITHDRAWABLE | EDITABLE:
        if not selected or selected["type"] != "builds" or selected["attributes"]["version"] != previous_build:
            raise StoreError("Nie potwierdzono wycofywanej kompilacji.")
        item = submit.submission_item(api, active, version, allow_empty=True)
        current = submit.Selection(version, selected["id"], active, item)
    elif state in EDITABLE:
        editable(api, app, version, target, previous_build)
    elif state in WITHDRAWABLE:
        current = submit.selection(api, app, source, previous_build)
        if advancing and (not current.automatic or current.state != "WAITING_FOR_REVIEW" or
                          not current.submission or current.submission["attributes"]["state"] != "WAITING_FOR_REVIEW"):
            raise StoreError("Zmieniło się oczekujące zgłoszenie iOS.")
        if (ref(current.version) != ref(version) or not selected or current.build_id != selected["id"]
                or ref(current.submission) != ref(active)
                or current.state not in WITHDRAWABLE or not current.submission
                or current.submission["attributes"]["state"] not in WITHDRAWABLE
                or not current.submission["attributes"].get("submittedDate")):
            raise StoreError("Nie potwierdzono wskazanego poprzedniego zgłoszenia.")
    else:
        raise StoreError(f"Nie można wymienić zgłoszenia w stanie {state}.")
    if not apply:
        report.notice(f"Potwierdzono możliwość wymiany iOS {previous_version} ({previous_build}) "
                      f"→ {number} ({build}). Tryb odczytu.")
        return
    if current and not canceling:
        report.info(f"Wycofuję zgłoszenie iOS {source} ({previous_build}).")
        try:
            api.patch(current.submission, {"canceled": True})
        except StoreError as exc:
            if exc.status not in (0, 409, 429) and (exc.status or 0) < 500:
                raise
            report.info(f"Brak potwierdzenia wycofania ({exc.status}). Sprawdzam stan bez ponownego zapisu.")
    if current:
        wait_for_edit(api, app, current)
    # Po wycofaniu lub wznowieniu wymagaj tej samej wersji i gotowej kompilacji.
    saved, _ = submit.target_version(api, app, source)
    if (ref(saved) != ref(version) or saved["attributes"]["appVersionState"] not in EDITABLE
            or ref(candidate(api, app, number, build)) != ref(target)):
        raise StoreError("Wersja lub nowa kompilacja zmieniła się przed przypisaniem.")
    editable(api, app, saved, target, previous_build, withdrawn=current if not canceling else None)
    if source != number:
        if saved["attributes"]["releaseType"] != submit.AUTOMATIC:
            raise StoreError("Tryb publikacji zmienił się po wycofaniu.")
        release.check_notes(api, saved, live[0], notes, replaced_notes=replaced_notes,
                            replaced_version=replaced_version)
        # Zmień wersję i build razem na tym samym rekordzie, bez usuwania wersji lub kompilacji.
        api.patch(saved, {"versionString": number}, build=target)
        updated, _ = submit.target_version(api, app, number)
        if (ref(updated) != ref(saved) or updated["attributes"]["appVersionState"] not in EDITABLE
                or updated["attributes"]["releaseType"] != submit.AUTOMATIC
                or ref(release.related(api, updated, "build")) != ref(target)):
            raise StoreError("Apple nie potwierdziło nowej wersji i kompilacji.")
        report.notice(f"Potwierdzono zmianę numeru wydania iOS z {source} na {number} ({build}).")
    if release.prepare_update(api, app, number, build, report, replaced_notes=replaced_notes,
                              replaced_version=replaced_version) != 0:
        raise StoreError("Nie udało się przygotować aktualizacji. Nie wysłano zgłoszenia.")
    prepared = submit.selection(api, app, number, build)
    if ref(prepared.version) != ref(version) or prepared.build_id != target["id"]:
        raise StoreError("Zmieniono kompilację lub wersję przed wysłaniem.")
    submit.submit(api, report, number, build, apply=True, expected=prepared)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--version", required=True)
    parser.add_argument("--build", required=True)
    parser.add_argument("--previous-build", required=True)
    parser.add_argument("--previous-version", help="Numer zastępowanego wydania, jeśli ma się też zmienić wersja.")
    parser.add_argument("--apply", action="store_true", help="Wymień zgłoszenie i wydaj po zatwierdzeniu przez Apple.")
    args = parser.parse_args()
    report = asc.Report()
    try:
        replace(StoreAPI.from_env(), report, args.version, args.build, args.previous_build,
                previous_version=args.previous_version, apply=args.apply)
    except (OSError, ValueError, StoreError) as error:
        report.error(str(error))
        raise SystemExit(1)
