# cicd-templates — reusable GitHub Actions workflows

Security-hardened, reusable GitHub Actions workflow templates. One place to
maintain CI instead of a copy per repo.

Every template is [zizmor](https://docs.zizmor.sh)-clean by construction:

- all actions **pinned to full commit SHAs** (with `# vX` comments)
- `persist-credentials: false` on every checkout
- `permissions: {}` at the top, least-privilege grants per job
- no `${{ }}` interpolation inside `run:` blocks (no template injection)
- `timeout-minutes` on every job
- no toolchain caches in release workflows (cache-poisoning)

## Templates

| Workflow | Purpose |
|---|---|
| [`node-ci.yml`](.github/workflows/node-ci.yml) | Node/pnpm/npm: install → setup → check → build → typecheck → test |
| [`go-ci.yml`](.github/workflows/go-ci.yml) | Go: golangci-lint, test, build (parallel jobs) |
| [`go-release.yml`](.github/workflows/go-release.yml) | GoReleaser on tag push; optional cosign, syft, GHCR login |
| [`docker-publish.yml`](.github/workflows/docker-publish.yml) | buildx → GHCR; multi-arch, GHA cache, full tag ladder, build-only on PRs |
| [`helm-ci.yml`](.github/workflows/helm-ci.yml) | `helm lint` + template render passes |
| [`helm-publish.yml`](.github/workflows/helm-publish.yml) | Publish a chart to OCI with an optional GitHub release on an existing tag |
| [`security-scan.yml`](.github/workflows/security-scan.yml) | syft SBOM → grype CVE scan → grant license check; source tree or image |
| [`pr-evidence.yml`](.github/workflows/pr-evidence.yml) | Fail a PR that changes UI without a screenshot or a `No visible change: <why>` line |
| [`zizmor.yml`](.github/workflows/zizmor.yml) | Workflow security audit — add to every repo |

Callers reference them as:

```yaml
jobs:
  ci:
    uses: unbasical/cicd-templates/.github/workflows/node-ci.yml@FULL_COMMIT_SHA
    with: ...
    permissions:
      contents: read
```

Replace `FULL_COMMIT_SHA` with the full 40-character SHA of a reviewed commit in
this repository that contains the workflow you want. Each template documents
its inputs. See [`examples/`](examples/) for caller workflows.

## Publishing Helm charts

Start with [the Helm caller](examples/helm-chart.yml). Use the same reviewed
template commit for both jobs. The original `v1` predates verified Helm publishing.
Protect the caller's default branch with review requirements and restrict tag
creation, updates and deletion to trusted maintainers.

1. Bump `version` in `Chart.yaml` and merge the reviewed change into the default branch.
2. Have a maintainer push a lightweight or annotated tag on that commit. For
   version `1.2.3` the default tag is `helm-1.2.3`. If you change `tag-prefix`,
   adjust the caller's tag filter too. The workflow never creates or moves tags.
3. The tag push publishes to `oci://ghcr.io/<owner>/charts` and creates a GitHub
   release with the chart archive. A default-branch dispatch or push can also
   publish when the expected tag points to the exact event commit. Pull requests
   only run lint in the example.

For **OCI only**, set `create-github-release: false`. To publish on merges,
replace the caller's `push.tags` filter with `push.branches: [main]` (use your
default branch) and allow that branch in the publish job's `if`. Default-branch
pushes and dispatches then need no Git tag. Tag pushes still require the exact
chart tag. Only GHCR receives the GitHub token for registry login.

Retry a failed run on the same commit. The workflow skips existing OCI versions
and completed releases. Before filling in a missing artifact, it checks that the
published chart files match the verified source. Resolve conflicting contents
or draft releases manually. Runs for the same chart directory are serialized
within a repository. Use a single publisher for each OCI chart because registry
lookups and pushes are separate operations.

## Security scanning defaults

`security-scan.yml` fails on **fixable** vulnerabilities ≥ high (grype)
and on any dependency license outside a permissive allow-list — MIT, BSD,
Apache, ISC, MPL, … (grant; everything else, including GPL/AGPL, is
denied). Repos needing an exception commit a
[grant config](https://github.com/anchore/grant#configuration) and pass it
via `grant-config`. grant itself is installed as a checksum-pinned release
binary; bump `grant-version` and `grant-checksum` together.

## Maintenance

- **Versioning:** keep existing tags immutable. Publish new versions under
  new tags and update caller pins after reviewing the changes.
- **Updating action pins:** bump the SHA and the `# vX` comment together.
  Dependabot/Renovate understand SHA pins with version comments — enable
  them here so only this repo needs the update PRs.
- **Self-check:** `self-check.yml` runs the zizmor template against the
  templates themselves on every push/PR.
  It also runs the tests of `pr-evidence.yml`.
- Local audit: `uvx zizmor .github/workflows/`
- Run `bash tests/helm-publish.sh` with Bash 4+, Git, Helm, jq, Mike Farah's
  yq v4 and Python 3 to test Helm publishing offline.
