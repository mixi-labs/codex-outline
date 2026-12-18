# Releasing Codex Outline

The source checkout uses `outline-local` for development. The release workflow creates a separate `mixi-labs` marketplace on `dist`. The two packages provide the same MCP server, so enable only one of them.

## Check a candidate on macOS

1. Set the same numeric version in the plugin manifest, the Swift server (including its panel URI), and the panel's `appInfo`. Update [the changelog](../CHANGELOG.md).
2. Run `./scripts/build-dist.sh v0.5.0` from the repository root, substituting the candidate tag. The script requires Swift, the macOS SDK, and Python 3. It builds for macOS 13 or later and replaces only the generated `.build/dist` directory after validation.
3. Run `node tests/panel-i18n.mjs` with Chrome and `playwright-core` available. This tests language fallback, live changes and navigation with a simulated host.
4. Run `./tests/marketplace.sh` with a Codex CLI that supports plugin marketplaces. It uses a temporary Git remote and an isolated Codex home. No GitHub credentials are needed.

[The package check](../tests/check-package.py) verifies both CPU slices, the signature, MCP initialization, tool discovery, and the embedded panel. It runs the host's native slice. For a desktop check, open a local conversation with headings, select a heading, scroll the answer, and switch turns. Check the right-hand panel after each action.

To diagnose refreshes, launch the local server with `OUTLINE_TRACE=1`. Its stderr reports the scan generation, elapsed milliseconds, validity and outcome. It omits question and heading text.

## Publish a version

Push the reviewed source to `main`. Once the build passes, tag the same commit and push the tag.

```sh
git tag v0.5.0
git push origin refs/tags/v0.5.0
```

The [workflow](../.github/workflows/marketplace.yml) checks pull requests and main with read-only repository access. A pushed version tag builds and tests the package, optionally notarizes it, then pushes a normal fast-forward commit to `dist` using the workflow token. Allow Actions to update that branch and restrict release tag creation to maintainers.

Only the license, marketplace catalog, plugin manifest, MCP configuration, panel, and universal executable ship on `dist`. A tag mismatch, a failed check, or an older version stops publication. A rerun of the current version leaves the existing package unchanged. For a fix or rollback, publish a higher version from the corrected source.

## Optional Developer ID signing

Without Apple credentials the executable is ad hoc signed. This provides no verified publisher identity or Apple notarization. To require both, set repository variable `APPLE_SIGNING` to `true` and configure these GitHub Actions secrets.

| Secret | Value |
| --- | --- |
| `APPLE_CERTIFICATE_BASE64` | Base64 of a password-protected Developer ID Application certificate and private key exported as a .p12 file |
| `APPLE_CERTIFICATE_PASSWORD` | Password for the .p12 file |
| `APPLE_API_KEY_BASE64` | Base64 of the App Store Connect team API key (.p8) |
| `APPLE_API_KEY_ID` | API key ID |
| `APPLE_API_ISSUER` | Team API issuer UUID |

The signing step uses a temporary keychain on a GitHub-hosted macOS runner. Missing credentials or a notarization status other than `Accepted` stop the release when signing is enabled. Never commit the credentials.
