#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")"

# A renamed .gitmodules entry alone does not move a Git index gitlink.
# Refuse an incomplete migration instead of keeping both GUI submodules.
if [[ "$(git ls-files --stage -- AOWIS-SERVER-GUI)" == '160000 '* ]]; then
    printf 'Obsolete GUI gitlink still present. Migrate it to AOWIS-GUI before continuing.\n' >&2
    exit 1
fi
if [[ "$(git ls-files --stage -- AOWIS-GUI)" != '160000 '* ]]; then
    printf 'Missing AOWIS-GUI gitlink. Register it with git submodule add -b main https://github.com/aowis-org/AOWIS-GUI.git AOWIS-GUI\n' >&2
    exit 1
fi

# If this was installed from a ZIP patch, register DVMDB's gitlink first.
if [[ "$(git ls-files --stage -- AOWIS-SERVER-DVMDB)" != '160000 '* ]]; then
    ./git_submodule_init.sh
fi

git submodule sync -- AOWIS-GUI AOWIS-SERVER-MAP AOWIS-SERVER-DVMDB
# Advance just the Standalone top-level submodules, not DVMDB's nested Model.
git submodule update --init --remote --jobs 8 -- \
    AOWIS-GUI AOWIS-SERVER-MAP AOWIS-SERVER-DVMDB

(
    cd AOWIS-GUI
    ./git_submodule_init.sh
)

# GUI's init script checked out its pinned CONFIG; MAP reuses that target
# during Standalone CMake configuration.

git submodule status
printf '\nReview and commit updated Standalone gitlinks, then configure/build.\n'
printf 'DVMDB reuses GUI\047s pinned Model; the codec check will reject incompatible revisions.\n'
