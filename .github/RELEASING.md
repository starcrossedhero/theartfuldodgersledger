# Releasing

For development setup and database migrations, see [DEVELOPMENT.md](DEVELOPMENT.md).

Merge the feature branch into `main` through a pull request before releasing.
Then update your local `main` and create an annotated version tag from it:

```bash
git switch main
git pull --ff-only origin main
git tag -a v1.0.4 -m "v1.0.4"
git push origin v1.0.4
```

Replace `v1.0.4` with the version being released. Do not tag an unmerged
feature branch: the tag triggers the release workflow.

## Publishing

The tag workflow builds the ZIP, creates the GitHub release, and then uploads that same ZIP to CurseForge. Nothing is uploaded to CurseForge if the build or GitHub release fails.

| Tag | CurseForge release type |
| --- | --- |
| contains `alpha`, e.g. `v1.2.0-alpha.2` | Alpha |
| contains `beta`, e.g. `v1.2.0-beta` | Beta |
| exactly `vX.Y.Z` | Release |

Any other tag fails the CurseForge upload rather than publishing it as a stable release.

On CurseForge the display name is the tag and the file is `TheArtfulDodgersLedger-<tag>.zip`. The changelog is the `CHANGELOG.md` the packager generates inside the ZIP. Game versions come from the `## Interface` line of the TOC; the upload fails if CurseForge does not list one of them.

The upload needs a repository secret named `CF_API_TOKEN`, created from a [CurseForge API token](https://authors.curseforge.com/#/settings/api-tokens):

```bash
gh secret set CF_API_TOKEN
```

Do not also enable CurseForge's automatic packaging webhook on GitHub, or a release may be published twice.

If the upload fails, fix the cause and use **Re-run failed jobs**. Check the CurseForge files page first in case the file was received. A re-run uses the workflow and script from the tagged commit, so a fix to either needs a new tag. Build artifacts are kept for 14 days.

## Packaging

The WoW packager replaces the TOC's version placeholder with the tag when building the release ZIP. Unpackaged source checkouts display `development` in the chronicle.

The development TOC, startup guard, and development map template are excluded from release packages by `.pkgmeta`. Keep the shared file lists and interface versions in the production and development TOCs in sync.