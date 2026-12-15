#!/usr/bin/env bash
#
# release the version currently in package.json: npm, git tag, github release.
#
#   npm run release              # do it
#   npm run release -- --dry-run # print what it would do, touch nothing
#
# this repo has no release branch - `files` is just the committed `bin/`, so npm and
# github both publish the same source tree and the tag is a bare `vX.Y.Z` ( see
# context/shared/3.version-control.md, 方式 A ). that is also why it is a script here
# rather than `fedep publish -g`, which exists to maintain a second, built-out side.
#
# every step checks whether it is already done and skips if so, so a run that failed
# halfway can simply be repeated. that is the point: 2.3.46, 2.4.3 and 2.5.0 all went
# to npm with no tag and no github release, and nothing ever said so.

set -euo pipefail

DRY_RUN=false
[[ "${1:-}" == "--dry-run" ]] && DRY_RUN=true

say()  { printf '\033[36m==>\033[0m %s\n' "$*"; }
skip() { printf '\033[33m  - %s\033[0m\n' "$*"; }
ok()   { printf '\033[32m  + %s\033[0m\n' "$*"; }
die()  { printf '\033[31mERROR: %s\033[0m\n' "$*" >&2; exit 1; }
run()  { if $DRY_RUN; then printf '    [dry-run] %s\n' "$*"; else "$@"; fi; }

cd "$(dirname "$0")/.."

# ---- preflight ---------------------------------------------------------------

command -v gh  >/dev/null || die "gh CLI not found. brew install gh && gh auth login"
gh auth status >/dev/null 2>&1 || die "gh is not logged in. run: gh auth login"

VERSION=$(node -p "require('./package.json').version")
PKG=$(node -p "require('./package.json').name")
TAG="v$VERSION"

BRANCH=$(git rev-parse --abbrev-ref HEAD)
[[ "$BRANCH" == "master" ]] || die "on branch '$BRANCH', expected master"
[[ -z "$(git status --porcelain)" ]] || die "working tree is dirty. commit first"

git fetch -q --tags origin
LOCAL=$(git rev-parse @)
REMOTE=$(git rev-parse '@{u}')
[[ "$LOCAL" == "$REMOTE" ]] || die "master is not in sync with origin. push first"

# the changelog section doubles as the github release notes, so it has to exist and
# have something in it before anything is published.
NOTES=$(awk -v ver="## $TAG" '
  $0 == ver { inside = 1; next }
  inside && /^## v[0-9]/ { exit }
  inside { print }
' CHANGELOG.md | sed -e '/./,$!d' | sed -e ':a' -e '/^\s*$/{$d;N;ba' -e '}')

[[ -n "$NOTES" ]] || die "CHANGELOG.md has no '## $TAG' section with content.
  package.json says $VERSION - rename the '## master' section to '## $TAG', or bump it."

say "$PKG $VERSION"
echo "$NOTES" | sed 's/^/    /'
echo

# ---- npm ---------------------------------------------------------------------

say "npm"
if npm view "$PKG@$VERSION" version >/dev/null 2>&1; then
  skip "$PKG@$VERSION is already on npm"
else
  run npm publish
  ok "published $PKG@$VERSION"
fi

# ---- git tag -----------------------------------------------------------------

say "tag"
if git rev-parse -q --verify "refs/tags/$TAG" >/dev/null; then
  skip "$TAG already exists locally"
else
  run git tag "$TAG"
  ok "tagged $TAG"
fi

if git ls-remote --exit-code --tags origin "$TAG" >/dev/null 2>&1; then
  skip "$TAG already on origin"
else
  run git push origin "$TAG"
  ok "pushed $TAG"
fi

# ---- github release ----------------------------------------------------------

say "github release"
if gh release view "$TAG" >/dev/null 2>&1; then
  skip "release $TAG already exists"
else
  # --notes-file - keeps the notes exactly as the changelog has them; notes pasted
  # into the web form come back with \r\n line endings.
  if $DRY_RUN; then
    printf '    [dry-run] gh release create %s --title %s --notes-file -\n' "$TAG" "$VERSION"
  else
    printf '%s\n' "$NOTES" | gh release create "$TAG" --title "$VERSION" --notes-file -
  fi
  ok "created release $TAG"
fi

echo
say "done. https://github.com/zbryikt/template/releases/tag/$TAG"
