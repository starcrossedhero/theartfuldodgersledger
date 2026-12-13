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

The WoW packager replaces the TOC's version placeholder with the tag when building the release ZIP. Unpackaged source checkouts display `development` in the chronicle.

The development TOC, startup guard, and development map template are excluded from release packages by `.pkgmeta`. Keep the shared file lists and interface versions in the production and development TOCs in sync.