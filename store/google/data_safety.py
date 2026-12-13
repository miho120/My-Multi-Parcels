"""Fill a blank Play Data safety export by ID and submit only the reviewed CSV."""

import argparse
import csv
import hashlib
import io
from pathlib import Path

# Review these whenever the active Android versions or SDKs change.
FORM = Path(__file__).with_name("data-safety-draft.csv")
ANSWERS = {
    "PSL_DATA_COLLECTION_COLLECTS_PERSONAL_DATA": "TRUE",
    # HTTPS-only carrier transport and WebViews. Google encrypts data in transit.
    # The user selects their own document provider (Google Play Help 10787469).
    "PSL_DATA_COLLECTION_ENCRYPTED_IN_TRANSIT": "TRUE",
    # Users can link existing accounts. Home Labs does not register users.
    "PSL_HAS_OUTSIDE_APP_ACCOUNTS": "TRUE",
    "PSL_OUTSIDE_APP_ACCOUNT_TYPE_SPECIFY": (
        "Users register directly on carriers' or shopping services' websites or apps and link existing accounts."
    ),
    "PSL_DATA_DELETION_URL": "https://multiparcels.home-labs.pl/android/privacy.html#usuwanie",
}
CHOICES = {
    "PSL_SUPPORTED_ACCOUNT_CREATION_METHODS": "PSL_ACM_NONE",
    "PSL_SUPPORT_DATA_DELETION_BY_USER": "DATA_DELETION_YES",
    "PSL_OUTSIDE_APP_ACCOUNT_TYPES": "PSL_OUTSIDE_APP_ACCOUNT_TYPE_OTHER",
}
USES = {
    # Optional document sync can send plain-text configuration to a user-selected cloud provider.
    "PSL_NAME": ("PSL_APP_FUNCTIONALITY",),
    "PSL_USER_GENERATED_CONTENT": ("PSL_APP_FUNCTIONALITY",),
    "PSL_OTHER_APP_ACTIVITY": ("PSL_APP_FUNCTIONALITY",),  # synced view preferences
    "PSL_FILES_AND_DOCS": ("PSL_APP_FUNCTIONALITY",),
    "PSL_EMAIL": ("PSL_APP_FUNCTIONALITY", "PSL_ACCOUNT_MANAGEMENT"),
    "PSL_USER_ACCOUNT": ("PSL_APP_FUNCTIONALITY", "PSL_ACCOUNT_MANAGEMENT"),
    "PSL_ADDRESS": ("PSL_APP_FUNCTIONALITY",),
    "PSL_IN_APP_SEARCH_HISTORY": ("PSL_APP_FUNCTIONALITY",),  # address geocoding
    "PSL_PHONE": ("PSL_APP_FUNCTIONALITY", "PSL_ACCOUNT_MANAGEMENT"),
    "PSL_OTHER_PERSONAL": ("PSL_APP_FUNCTIONALITY",),
    "PSL_PRECISE_LOCATION": ("PSL_APP_FUNCTIONALITY",),
    "PSL_DEVICE_ID": ("PSL_APP_FUNCTIONALITY", "PSL_FRAUD_PREVENTION_SECURITY"),
    "PSL_PURCHASE_HISTORY": ("PSL_APP_FUNCTIONALITY",),
    # Play Billing 8.3.0 sends diagnostics via Data Transport even for entitlement checks.
    "PSL_PERFORMANCE_DIAGNOSTICS": ("PSL_ANALYTICS",),
}
REQUIRED = {"PSL_PERFORMANCE_DIAGNOSTICS"}
COLLECTED_ONLY = {
    "PSL_PURCHASE_HISTORY", "PSL_PERFORMANCE_DIAGNOSTICS",
    # Service providers, user-directed file sync and explicit sharing actions.
    "PSL_NAME", "PSL_USER_GENERATED_CONTENT", "PSL_FILES_AND_DOCS",
    "PSL_OTHER_APP_ACTIVITY", "PSL_IN_APP_SEARCH_HISTORY",
}


def suggestion(question, option):
    if question in ANSWERS and not option:
        return ANSWERS[question]
    if question in CHOICES and option == CHOICES[question]:
        return "TRUE"
    if question.startswith("PSL_DATA_TYPES_") and option in USES:
        return "TRUE"
    if not question.startswith("PSL_DATA_USAGE_RESPONSES:"):
        return ""
    _, item, key = question.split(":", maxsplit=2)
    if item not in USES:
        return ""
    shared = item not in COLLECTED_ONLY
    if key == "PSL_DATA_USAGE_COLLECTION_AND_SHARING":
        if option == "PSL_DATA_USAGE_ONLY_COLLECTED" or (shared and option == "PSL_DATA_USAGE_ONLY_SHARED"):
            return "TRUE"
    elif key == "PSL_DATA_USAGE_EPHEMERAL":
        return "FALSE"
    elif key == "DATA_USAGE_USER_CONTROL":
        control = "REQUIRED" if item in REQUIRED else "OPTIONAL"
        if option == f"PSL_DATA_USAGE_USER_CONTROL_{control}":
            return "TRUE"
    elif key in ("DATA_USAGE_COLLECTION_PURPOSE", "DATA_USAGE_SHARING_PURPOSE"):
        if (key == "DATA_USAGE_COLLECTION_PURPOSE" or shared) and option in USES[item]:
            return "TRUE"
    return ""


def validate(rows):
    if not rows or len(rows[0]) != 5 or not rows[0][0].startswith("Question ID") or rows[0][2] != "Response value":
        raise ValueError("Export a blank Google Play Data safety form in English.")
    keys = set()
    for row in rows[1:]:
        if len(row) != 5 or tuple(row[:2]) in keys:
            raise ValueError("Invalid or duplicate Data safety field")
        keys.add(tuple(row[:2]))
    # The old sample from Google Help omits mandatory account and deletion questions.
    # Check machine IDs only, so translations, labels and row order do not affect the check.
    schema = "\n".join(sorted(f"{q},{opt}" for q, opt in keys))
    if hashlib.sha256(schema.encode()).hexdigest() != "c32993edab47c0f9a2fce768db31e948be23c14d6ca888fdab0b8455db2715e6":
        raise ValueError("Use the current Play Console export with account creation and data deletion fields")
    selected = {option for question, option in keys if question.startswith("PSL_DATA_TYPES_") and option in USES}
    if selected != set(USES):
        raise ValueError(f"Unrecognized data categories: {set(USES) - selected}")


def prepare(template, output):
    with template.open(encoding="utf-8-sig", newline="") as src:
        rows = list(csv.reader(src))
    validate(rows)
    for row in rows[1:]:
        if row[2]:
            raise ValueError("Expected a blank export. Keep the existing declaration separate.")
        row[2] = suggestion(row[0], row[1])
    with output.open("x", encoding="utf-8", newline="") as dst:
        csv.writer(dst, lineterminator="\n").writerows(rows)
    print(f"Draft in {output}. Review in Play Console before saving. No submission was made.")


def submit(call, expected_sha256):
    # applications.dataSafety replaces the declaration outside the edit/commit API.
    raw = FORM.read_bytes()
    if hashlib.sha256(raw).hexdigest() != expected_sha256:
        raise ValueError("Supply the SHA-256 of the reviewed Data safety CSV")
    labels = raw.decode("utf-8")
    rows = list(csv.reader(io.StringIO(labels, newline="")))
    validate(rows)
    for question, option, answer, _, _ in rows[1:]:
        if answer != suggestion(question, option):
            raise ValueError(f"Unexpected Data safety response for {question} {option}")
    call("POST", "dataSafety", {"safetyLabels": labels})
    print(f"Google Play accepted Data safety CSV {expected_sha256}. Check account questions in Play Console.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("template", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    prepare(args.template, args.output)
