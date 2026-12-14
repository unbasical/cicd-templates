#!/usr/bin/env bash
# Run the reusable workflow's actual scripts with local Git history, real Helm
# packaging and fake network commands. No remote, Git tags or tokens needed.
set -euo pipefail
workflow=.github/workflows/helm-publish.yml
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
yq -er '.jobs.publish.steps[] | select(.id == "chart").run' "$workflow" > "$tmp/verify"
yq -er '.jobs.publish.steps[] | select(.name == "Publish missing artifacts").run' "$workflow" > "$tmp/publish"
yq -e '.jobs.publish.if | contains("!github.event.deleted")' "$workflow" >/dev/null

cd "$tmp"
export GITHUB_OUTPUT="$tmp/outputs" GITHUB_REPOSITORY=Example/project GITHUB_REPOSITORY_OWNER=Example
export GITHUB_ACTOR=test GH_TOKEN=fake DEFAULT_BRANCH=trunk CHART_DIR=chart
export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@example.org
export GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@example.org
git init -q
mkdir chart
printf 'apiVersion: v2\nname: demo\nversion: 1.2.3+build\n' > chart/Chart.yaml
git add chart
git -c commit.gpgsign=false commit -qm reviewed
GITHUB_SHA=$(git rev-parse HEAD)
tip=$(command git commit-tree 'HEAD^{tree}' -p HEAD -m later)
other=$(command git commit-tree 'HEAD^{tree}' -m unrelated)
export GITHUB_SHA tip other
command helm package chart >/dev/null

# Only tag and remote lookups are simulated. Exercise real ancestry checks.
git() {
  case "$1 $2" in
    'show-ref --verify')
      case "$4" in
        refs/remotes/origin/trunk) echo "${HISTORY:-$tip}" ;;
        refs/tags/"$TAG_PREFIX"1.2.3+build)
          [[ ${LOCAL_TAG:-} != missing ]] || return 1
          echo "${LOCAL_TAG:-$GITHUB_SHA}" ;;
        *) return 1 ;;
      esac ;;
    '-c credential.helper=')
      [[ "$5 $6 $7 $8" == 'ls-remote --tags --exit-code origin' ]]
      [[ "$9" == "refs/tags/${TAG_PREFIX}1.2.3+build" && "${10}" == "$9^{}" ]]
      case "${REMOTE:-lightweight}" in
        missing) return 2 ;;
        moved) echo "$other $9" ;;
        suffix) echo "$GITHUB_SHA refs/tags/other/$9" ;;
        annotated) printf '%s %s\n%s %s^{}\n' "$other" "$9" "$GITHUB_SHA" "$9" ;;
        race) if [[ -s writes ]]; then echo "$other $9"; else echo "$GITHUB_SHA $9"; fi ;;
        lightweight) echo "$GITHUB_SHA $9" ;;
      esac ;;
    *) command git "$@" ;;
  esac
}

gh() {
  case "$1 $2" in
    'api --paginate')
      [[ "$CREATE_RELEASE" == true && "$3" == --slurp ]]
      case "${RELEASE:-missing}" in
        missing) echo '[[]]' ;;
        complete) echo "[[],[{\"tag_name\":\"$TAG\",\"assets\":[{\"name\":\"demo-1.2.3+build.tgz\",\"state\":\"uploaded\"}]}]]" ;;
        starter) echo "[[{\"tag_name\":\"$TAG\",\"assets\":[{\"name\":\"demo-1.2.3+build.tgz\",\"state\":\"starter\"}]}]]" ;;
        empty) echo "[[{\"tag_name\":\"$TAG\",\"assets\":[]}]]" ;;
        draft) echo "[[{\"tag_name\":\"$TAG\",\"draft\":true}]]" ;;
        error) return 1 ;;
      esac ;;
    'release download') cp "$7" "$9/" ;;
    'release create')
      [[ "$3" == "$TAG" && -f "$4" && " $* " == *' --verify-tag '* ]]
      echo create >> writes ;;
    'release upload')
      [[ "$3" == "$TAG" && -f "$4" && "$*" != *--clobber* ]]
      echo upload >> writes ;;
    *) exit 2 ;;
  esac
}

helm() {
  local destination=${OCI_REPO:-oci://ghcr.io/example/charts}
  destination=${destination%/}
  case "$1" in
    package) command helm "$@" ;;
    registry)
      local password
      read -r password
      [[ "$3" == ghcr.io && "$destination" == oci://ghcr.io/* && "$password" == fake ]] ;;
    pull)
      [[ "$2" == "$destination/demo" && "$4" == 1.2.3+build ]] || exit 2
      case "${OCI:-missing}" in
        missing) echo "Error: failed to perform \"FetchReference\" on source: ${destination#oci://}/demo:1.2.3_build: not found" >&2; return 1 ;;
        exists) cp demo-1.2.3+build.tgz "$6/" ;;
        conflict) echo 'different: true' > chart/values.yaml; command helm package chart -d "$6" ;;
        error) echo 'Error: unauthorized' >&2; return 1 ;;
        ambiguous) echo "Error: blob: ${destination#oci://}/demo:1.2.3_build: not found" >&2; return 1 ;;
      esac ;;
    push) [[ -f "$2" && "$3" == "$destination" ]]; echo push >> writes ;;
    *) exit 2 ;;
  esac
}
export -f git gh helm
cat > run <<'BASH'
set -euo pipefail
bash verify
while IFS="=" read -r key value; do export "${key^^}=$value"; done < outputs
bash publish
BASH

check() {
  local scenario=$1 expected=$2 result
  shift 2
  : > writes
  : > outputs
  rm -f chart/values.yaml
  if env GITHUB_EVENT_NAME=push GITHUB_REF=refs/tags/helm-1.2.3+build TAG_PREFIX=helm- \
    CREATE_RELEASE=true OCI_REPO='' "$@" bash run > log 2>&1; then
    result=ok
  else
    result=error
  fi
  result="$result$(sed 's/^/ /' writes | tr -d '\n')"
  if [[ "$result" != "$expected" ]]; then
    cat log
    echo "$scenario expected [$expected], got [$result]" >&2
    exit 1
  fi
  echo "ok - $scenario"
}

branch=GITHUB_REF=refs/heads/trunk
check 'reviewed tag on an older commit' 'ok push create'
check 'annotated tag and custom prefix' 'ok push create' REMOTE=annotated TAG_PREFIX=chart/v GITHUB_REF=refs/tags/chart/v1.2.3+build
check 'default branch push' 'ok push create' "$branch"
check 'default branch dispatch' 'ok push create' "$branch" GITHUB_EVENT_NAME=workflow_dispatch
check 'PR' error GITHUB_EVENT_NAME=pull_request GITHUB_REF=refs/pull/42/merge
check 'PR target' error GITHUB_EVENT_NAME=pull_request_target "$branch"
check 'tag dispatch' error GITHUB_EVENT_NAME=workflow_dispatch
check 'wrong case' error GITHUB_REF=refs/heads/Trunk
check 'feature branch' error GITHUB_REF=refs/heads/topic CREATE_RELEASE=false
check 'wrong tag' error GITHUB_REF=refs/tags/helm-1.2.4
check 'checkout differs from event' error GITHUB_SHA="$tip"
check 'unreviewed commit' error HISTORY="$other"
check 'missing tag' error "$branch" LOCAL_TAG=missing
check 'wrong target' error "$branch" LOCAL_TAG="$other"
check 'deleted remote tag' error REMOTE=missing
check 'moved tag' error REMOTE=moved
check 'suffix collision' error REMOTE=suffix
check 'tag moved after OCI push' 'error push' REMOTE=race
check 'OCI only without tag' 'ok push' "$branch" CREATE_RELEASE=false LOCAL_TAG=missing REMOTE=missing
check 'OCI only dispatch' 'ok push' "$branch" GITHUB_EVENT_NAME=workflow_dispatch CREATE_RELEASE=false LOCAL_TAG=missing REMOTE=missing
check 'OCI only still verifies tag pushes' error CREATE_RELEASE=false REMOTE=moved
check 'custom registry without GitHub login' 'ok push' "$branch" CREATE_RELEASE=false OCI_REPO=oci://example.org/charts/
check 'completed retry' ok RELEASE=complete OCI=exists
check 'OCI only retry' ok "$branch" CREATE_RELEASE=false OCI=exists
check 'resume after OCI push' 'ok create' OCI=exists
check 'resume after release' 'ok push' RELEASE=complete
check 'missing asset' 'ok upload' OCI=exists RELEASE=empty
check 'conflicting OCI chart' error OCI=conflict
check 'draft release' error RELEASE=draft
check 'incomplete upload' error RELEASE=starter
check 'release lookup failed' error RELEASE=error
check 'registry denied' error OCI=error
check 'missing blob is not a missing version' error OCI=ambiguous
