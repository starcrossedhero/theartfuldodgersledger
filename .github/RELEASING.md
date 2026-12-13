# Releasing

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