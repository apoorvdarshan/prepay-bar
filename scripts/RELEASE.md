# Maintainer release

Runs on a Mac with the Developer ID certificate, Xcode, Node 22+, `gh` and npm signed in, and
[homebrew-tap](https://github.com/apoorvdarshan/homebrew-tap) checked out beside this repository.
Notarization reads `NOTARY_PROFILE`, or `ASC_KEY_PATH`, `ASC_KEY_ID` and `ASC_ISSUER_ID`.

1. Set `version` in `npm/package.json` (the app uses it too), commit, and write the release notes outside the checkout.
2. `node scripts/release.mjs --dry-run X.Y.Z` tests, builds and packs without uploading anything.
3. `node scripts/release.mjs --prepare X.Y.Z` notarizes and keeps the files in `dist/`. Commit the checksum it writes
   to `npm/package.json`, and push.
4. `node scripts/release.mjs --publish X.Y.Z NOTES_FILE` tags, publishes to GitHub and npm, and updates the Homebrew cask.
   If a channel is slow, run it again: finished steps are checked, not repeated.
5. `node scripts/release.mjs --verify X.Y.Z` checks everything that is public.
