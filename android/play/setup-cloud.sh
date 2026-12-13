#!/usr/bin/env bash
# Owner-run bootstrap for a dedicated Google Cloud project. No downloaded account key.
set -euo pipefail

project="${1:?Usage: bash android/play/setup-cloud.sh GOOGLE_CLOUD_PROJECT_ID}"
[[ "$project" =~ ^[a-z][a-z0-9-]{4,28}[a-z0-9]$ ]] || exit 2
pool=multi-parcels-play
provider=github
account="multi-parcels-ci@$project.iam.gserviceaccount.com"
repo=miho120/My-Multi-Parcels
repo_id=1488945696
owner_id=4667951
number="$(gcloud projects describe "$project" --format='value(projectNumber)')"
gcloud services enable --project="$project" androidpublisher.googleapis.com \
  iam.googleapis.com iamcredentials.googleapis.com sts.googleapis.com
if ! gcloud iam service-accounts describe "$account" --project="$project" >/dev/null 2>&1; then
  gcloud iam service-accounts create multi-parcels-ci --project="$project" \
    --display-name='Multi Parcels Play CI'
fi
location=(--project="$project" --location=global)
if ! gcloud iam workload-identity-pools describe "$pool" "${location[@]}" >/dev/null 2>&1; then
  gcloud iam workload-identity-pools create "$pool" "${location[@]}" --display-name='Multi Parcels Play'
fi

# Check repository IDs in addition to the name. The reusable workflow runs under android.yml.
origin="$repo/.github/workflows"
condition="assertion.repository_id == '$repo_id' && assertion.repository_owner_id == '$owner_id'"
condition+=" && assertion.ref == 'refs/heads/main' && assertion.event_name in ['push','workflow_dispatch','schedule']"
condition+=" && (assertion.workflow_ref == '$origin/android-publish.yml@refs/heads/main'"
condition+=" || (assertion.workflow_ref == '$origin/android.yml@refs/heads/main'"
condition+=" && assertion.job_workflow_ref.startsWith('$origin/android-publish.yml@')))"
location+=(--workload-identity-pool="$pool")
providers="$(gcloud iam workload-identity-pools providers list "${location[@]}" --format='value(name)')"
if [ -z "$providers" ]; then
  gcloud iam workload-identity-pools providers create-oidc "$provider" "${location[@]}" \
    --issuer-uri=https://token.actions.githubusercontent.com \
    --attribute-mapping='google.subject=assertion.sub,attribute.repository_id=assertion.repository_id' \
    --attribute-condition="$condition"
elif [[ "$providers" != "projects/$number/locations/global/workloadIdentityPools/$pool/providers/$provider" ]] ||
     [[ "$(gcloud iam workload-identity-pools providers describe "$provider" "${location[@]}" --format='value(attributeCondition)')" != "$condition" ]] ||
     [[ "$(gcloud iam workload-identity-pools providers describe "$provider" "${location[@]}" --format='value(oidc.issuerUri)')" != https://token.actions.githubusercontent.com ]]; then
  echo 'Unexpected existing provider. Use a dedicated project and pool.' >&2
  exit 1
fi

identity="projects/$number/locations/global/workloadIdentityPools/$pool"
gcloud iam service-accounts add-iam-policy-binding "$account" --project="$project" \
  --role=roles/iam.workloadIdentityUser \
  --member="principalSet://iam.googleapis.com/$identity/attribute.repository_id/$repo_id" >/dev/null
echo "PLAY_SERVICE_ACCOUNT=$account"
echo "PLAY_IDENTITY_PROVIDER=$identity/providers/$provider"
