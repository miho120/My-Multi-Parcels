"""Fill a *blank* Data safety export by ID. This local file is for owner review only."""

import argparse
import csv
from pathlib import Path

# Conservative draft. Review each flow against the current SDK disclosures and Play definitions.
# The same action can send data off-device and to another party.
USES = {
    # Optional document sync can send plain-text configuration to a user-selected cloud provider.
    "PSL_NAME": ("PSL_APP_FUNCTIONALITY",),
    "PSL_USER_GENERATED_CONTENT": ("PSL_APP_FUNCTIONALITY",),
    "PSL_FILES_AND_DOCS": ("PSL_APP_FUNCTIONALITY",),
    "PSL_EMAIL": ("PSL_APP_FUNCTIONALITY", "PSL_ACCOUNT_MANAGEMENT"),
    "PSL_USER_ACCOUNT": ("PSL_APP_FUNCTIONALITY", "PSL_ACCOUNT_MANAGEMENT"),
    "PSL_ADDRESS": ("PSL_APP_FUNCTIONALITY",),
    "PSL_PHONE": ("PSL_APP_FUNCTIONALITY", "PSL_ACCOUNT_MANAGEMENT"),
    "PSL_OTHER_PERSONAL": ("PSL_APP_FUNCTIONALITY",),
    "PSL_PRECISE_LOCATION": ("PSL_APP_FUNCTIONALITY",),
    "PSL_DEVICE_ID": ("PSL_APP_FUNCTIONALITY", "PSL_FRAUD_PREVENTION_SECURITY"),
    "PSL_PURCHASE_HISTORY": ("PSL_APP_FUNCTIONALITY",),
}


def suggestion(question, option):
    # The owner must assess transport security, including third-party document providers.
    if question == "PSL_DATA_COLLECTION_COLLECTS_PERSONAL_DATA":
        return "TRUE"
    if question.startswith("PSL_DATA_TYPES_") and option in USES:
        return "TRUE"
    if not question.startswith("PSL_DATA_USAGE_RESPONSES:"):
        return ""
    _, item, key = question.split(":", maxsplit=2)
    if item not in USES:
        return ""
    shared = item != "PSL_PURCHASE_HISTORY"
    if key == "PSL_DATA_USAGE_COLLECTION_AND_SHARING":
        if option == "PSL_DATA_USAGE_ONLY_COLLECTED" or (shared and option == "PSL_DATA_USAGE_ONLY_SHARED"):
            return "TRUE"
    elif key == "PSL_DATA_USAGE_EPHEMERAL":
        return "FALSE"
    elif key == "DATA_USAGE_USER_CONTROL" and option == "PSL_DATA_USAGE_USER_CONTROL_OPTIONAL":
        return "TRUE"
    elif key in ("DATA_USAGE_COLLECTION_PURPOSE", "DATA_USAGE_SHARING_PURPOSE"):
        if (key == "DATA_USAGE_COLLECTION_PURPOSE" or shared) and option in USES[item]:
            return "TRUE"
    return ""


def prepare(template, output):
    with template.open(encoding="utf-8-sig", newline="") as src:
        rows = list(csv.reader(src))
    if not rows or len(rows[0]) < 3 or not rows[0][0].startswith("Question ID") or rows[0][2] != "Response value":
        raise ValueError("Export a blank Google Play Data safety form in English.")
    matched = set()
    for row in rows[1:]:
        if row[2]:
            raise ValueError("Expected a blank export. Keep the existing declaration separate.")
        row[2] = suggestion(row[0], row[1])
        if row[0].startswith("PSL_DATA_TYPES_") and row[2] == "TRUE":
            matched.add(row[1])
    if matched != set(USES):
        raise ValueError(f"Unrecognized data categories. Review the current template: {set(USES) - matched}")
    with output.open("x", encoding="utf-8", newline="") as dst:
        csv.writer(dst).writerows(rows)
    print(f"Draft in {output}. Review in Play Console before saving. No submission was made.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("template", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    prepare(args.template, args.output)
