#!/usr/bin/env bash
# Whether the key in GH_TOKEN (the secret DOWNLOADS_TOKEN) can still publish
# on the public downloads repository: makes a draft release, which nobody
# else sees, and deletes it again.
set -euo pipefail
repo=centiox2/sa-hub-downloads
if [ -z "${GH_TOKEN:-}" ]; then
  echo "::error::The secret DOWNLOADS_TOKEN is missing (README, Updates)."
  exit 1
fi
id=$(gh api -X POST "repos/$repo/releases" -f tag_name=key-check \
  -f name='Key check' -F draft=true -q .id) || {
  echo "::error::DOWNLOADS_TOKEN can't publish on $repo: it may have run out (README, Updates)."
  exit 1
}
gh api -X DELETE "repos/$repo/releases/$id"
echo "The key can publish on $repo."
