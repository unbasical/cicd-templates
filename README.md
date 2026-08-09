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
| [`helm-publish.yml`](.github/workflows/helm-publish.yml) | Version-guarded chart publish to `oci://ghcr.io/<owner>/charts` + GitHub release |
| [`security-scan.yml`](.github/workflows/security-scan.yml) | syft SBOM → grype CVE scan → grant license check; source tree or image |
| [`zizmor.yml`](.github/workflows/zizmor.yml) | Workflow security audit — add to every repo |

Callers reference them as:

```yaml
jobs:
  ci:
    uses: containerpope/cicd-templates/.github/workflows/node-ci.yml@v1
    with: ...
    permissions:
      contents: read
```

Each template documents its inputs in the file header; [`examples/`](examples/)
has complete caller workflows per repo shape.

## Security scanning defaults

`security-scan.yml` fails on **fixable** vulnerabilities ≥ high (grype)
and on any dependency license outside a permissive allow-list — MIT, BSD,
Apache, ISC, MPL, … (grant; everything else, including GPL/AGPL, is
denied). Repos needing an exception commit a
[grant config](https://github.com/anchore/grant#configuration) and pass it
via `grant-config`. grant itself is installed as a checksum-pinned release
binary; bump `grant-version` and `grant-checksum` together.

## Maintenance

- **Versioning:** callers use the `v1` tag. Cut a new tag when templates
  change; move `v1` forward (`git tag -f v1 && git push -f origin v1`) for
  compatible changes, cut `v2` for breaking ones. Security-sensitive repos
  can pin the full SHA of this repo instead.
- **Updating action pins:** bump the SHA and the `# vX` comment together.
  Dependabot/Renovate understand SHA pins with version comments — enable
  them here so only this repo needs the update PRs.
- **Self-check:** `self-check.yml` runs the zizmor template against the
  templates themselves on every push/PR.
- Local audit: `uvx zizmor .github/workflows/`
