# Releasing

Create and push an annotated version tag from the commit to release:

```bash
git tag -a v1.0.2 -m "v1.0.2"
git push origin v1.0.2
```

The WoW packager replaces the TOC's version placeholder with the tag when building the release ZIP. Unpackaged source checkouts display `development` in the chronicle.

The development TOC, startup guard, and development map template are excluded from release packages by `.pkgmeta`. Keep the shared file lists and interface versions in the production and development TOCs in sync.