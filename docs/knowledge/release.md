---
status: active
id: kb-release
kind: canonical
scope: repository
read_when: changing GitHub Releases, signing, notarization, installer artifacts, packaged Info.plist, or migration behavior
last_verified: 2026-12-27
sources: [".github/workflows/release.yml", "scripts/check_ci_gate.sh", ".github/workflows/ci.yml", ".github/workflows/ci-release.yml", "scripts/bundle.sh", "scripts/codesign_app.sh", "scripts/notarize_app.sh", "scripts/verify_signed_app.sh", "scripts/make_dmg.sh", "scripts/verify_signed_dmg.sh", "Makefile", "Sources/TokenBar/SelfTest.swift", "Sources/TokenBar/BetaMigration.swift", "Sources/TokenBar/BundleRename.swift", "Sources/TokenBar/DockPinRepair.swift", "Sources/TokenBar/SnapshotStore.swift", "docs/knowledge/plans/provider-quota-pace.md"]
---

# Release and delivery

Install `TokenBar.app` in `/Applications` from this repository’s GitHub Releases. Quit any previous copy before replacing it from `TokenBar-<version>.dmg` or `TokenBar.app.tar.gz`. Both contain the same app. Versions without Sparkle need one manual upgrade. Ad-hoc builds are not notarized: Gatekeeper may block first launch. Only use **System Settings → Privacy & Security → Open Anyway** for a trusted download.

By default, Sparkle checks GitHub daily for stable releases, downloads updates and installs them when TokenBar quits. **Settings → About** shows the last check and controls automatic checks and installation. Turning off checks disables automatic installation but still allows **Check for Updates…**.

> **授權邊界：** 計畫核准不代表可以發版。建立或推送 tag、觸發簽署、發布或修改 Release 與附件，都必須取得該次操作的明確授權。見 [`workflow.md`](workflow.md)。

[Application release](#application-release) · [Sparkle setup](#sparkle-setup) · [Developer ID signing and notarization](#developer-id-signing-and-notarization) · [Local network usage description](#local-network-usage-description) · [Migration principle](#migration-principle) · [Post-release verification](#post-release-verification)

## Application release

[The release workflow](../../.github/workflows/release.yml) runs on `v*` tag pushes. Use an annotated tag `v<version>` on the approved commit, with message `TokenBar <version>` matching the release title. Leave existing tags alone. A version containing a hyphen is marked as a prerelease.

1. **Gate.** [`check_ci_gate.sh`](../../scripts/check_ci_gate.sh) requires successful `main` push runs of both [`ci.yml`](../../.github/workflows/ci.yml) and [`ci-release.yml`](../../.github/workflows/ci-release.yml) at the tagged SHA. A PR run or manual dispatch cannot substitute. Re-run a failed push run before retrying the release. The gate catches mistakes; it cannot defend against a commit that removes the gate itself.
2. **Build.** The build job has no private signing material. It embeds the required repository variable `SPARKLE_PUBLIC_KEY` and `https://github.com/${GITHUB_REPOSITORY}/releases/latest/download/appcast.xml` in the ad-hoc bundle, including for prereleases. It transfers `unsigned.tar` to the signing job.
3. **Sign and verify.** Before signing, check the transferred bundle’s `com.nyanako.tokenbar` identifier, version, build, public key, feed URL and daily automatic check and install defaults. Require a signed feed bound to that identifier with no expiry of the signature requirement, archive verification before extraction and package updates disabled. Unset `RELEASE_SIGNING` or `developer-id` requires the [Apple gates](#developer-id-signing-and-notarization). Only the repository variable `RELEASE_SIGNING=adhoc` selects free distribution without an Apple certificate. Verify the ad-hoc app, nested code, extracted archive and ad-hoc signed DMG including the mounted app. This mode provides neither Apple notarization nor proof of Gatekeeper acceptance. Invalid modes or missing required credentials stop the release; there is no fallback.
4. **Sign the update.** For stable versions, [sign the final DMG and appcast](../../scripts/sparkle_appcast.sh) with Sparkle Ed25519. Verify the Latest appcast and preserve its stable entries. Start a new feed only for the first stable release or when no published stable release has an `appcast.xml` asset. If Latest lacks the asset but an earlier stable release has one, stop and recover the missing feed before retrying. API, download and verification failures also stop publication. Serialize feed generation with publication.
5. **Publish.** Only a release tag can publish. `gh release create --generate-notes` attaches the DMG, tar archive and stable appcast together. Prereleases omit the appcast and must not become Latest.

**Dry run:** `workflow_dispatch` on `main` skips the tag gate and exercises the selected signing mode, artifact verification and update signing without a prior feed. It retains artifacts for one day without publishing. Developer ID mode still contacts Apple’s notary service.

## Sparkle setup

Use Sparkle 2.11.1’s [`generate_keys`](https://github.com/sparkle-project/Sparkle/blob/2.11.1/generate_keys/main.swift) on a trusted Mac. Protect the `release` Environment with required reviewers before uploading any secret. Confirm the target repository and obtain authorization before changing its configuration.

1. Choose a unique Keychain account for this distribution. Run `generate_keys --account "$account"` once and store only the public `SUPublicEDKey` value from `generate_keys --account "$account" -p` in the repository variable `SPARKLE_PUBLIC_KEY`.
2. Back up the same key securely offline in encrypted storage. Keep it across releases: installed apps trust the embedded public key. Losing the signing key can force a manual reinstall.
3. Export the base64 seed to a private temporary directory outside the checkout and supply it to the protected `release` Environment via standard input. Set `repo` to the intended `owner/repository` and `account` to the account above. Never print the seed, put it in command arguments, commit it or expose it to the build job.

```sh
(
  set -eu
  umask 077
  tmp=$(mktemp -d)
  trap 'rm -f "$tmp/seed"; rmdir "$tmp"' EXIT
  generate_keys --account "${account:?}" -x "$tmp/seed"
  gh secret set SPARKLE_PRIVATE_KEY --repo "${repo:?}" --env release < "$tmp/seed"
)
```

For local builds, [`bundle.sh`](../../scripts/bundle.sh) accepts `SPARKLE_PUBLIC_KEY` and `SPARKLE_FEED_URL` together. Supplying only one is an error. Omit both for manual updates without an active updater. Never bundle the private key.

## Developer ID signing and notarization

Keep signing material in the reviewer-protected `release` Environment, not in the build job or repository. Restrict release refs to `v*` tags and `main`, and restrict tag creation, movement and deletion to authorized maintainers. The signing job uses a temporary keychain and removes it on cleanup. Local bundles remain ad-hoc unless `SIGN_IDENTITY` is supplied.

| Artifact | Required evidence |
|---|---|
| `TokenBar.app.tar.gz` | [`codesign_app.sh`](../../scripts/codesign_app.sh) signs the app; [`notarize_app.sh`](../../scripts/notarize_app.sh) checks the notary verdict and staples the ticket. [`verify_signed_app.sh`](../../scripts/verify_signed_app.sh) checks the extracted app for the expected Developer ID team, hardened runtime, no entitlements, staple and Gatekeeper acceptance. |
| `TokenBar-<version>.dmg` | [`make_dmg.sh`](../../scripts/make_dmg.sh) packages the signed app. Sign, notarize and staple the disk image separately. [`verify_signed_dmg.sh`](../../scripts/verify_signed_dmg.sh) checks the image and verifies the app inside the mounted volume. |

Separating jobs keeps signing keys out of the build but does not prove the build output is trustworthy. A compromised dependency could still supply a modified app. Maintain pinned actions, review the build inputs and keep entitlements a separate maintainer decision. Revoke compromised notary credentials in App Store Connect or a compromised Developer ID certificate through Apple Developer; consult Apple’s current revocation guidance for already-notarized builds.

## Local network usage description

`scripts/bundle.sh` writes `NSLocalNetworkUsageDescription` into the packaged `Info.plist`. TokenBar contacts providers for quota information. macOS may request local network access when a VPN routes traffic through a local network; this does not mean every VPN prompts or all traffic stays on the machine.

When run inside an `.app`, `SelfTest.run` checks `Bundle.main` for a nonempty string, independently of the bundle identifier. A bare SwiftPM executable has no app `Info.plist`; use `make selftest-bundled` for this gate. This checks packaged metadata, not a live network prompt.

## Migration principle

Preserve existing state without manual intervention where possible. Keep `com.nyanako.tokenbar`, `tokenbar.*` preferences and the durable usage root unchanged. [`BetaMigration`](../../Sources/TokenBar/BetaMigration.swift) imports missing preferences once from `com.nyanako.tokenbar.beta` before settings are read. It does not overwrite stable values, install software or migrate the shared quota history.

[`BundleRename`](../../Sources/TokenBar/BundleRename.swift) handles an eligible new binary launched under the old `Syrtis.app` filename. Respect destination conflicts and rollback guards. A normal launch from `TokenBar.app` must not move or uninstall a separate old copy. [`DockPinRepair`](../../Sources/TokenBar/DockPinRepair.swift) handles matching legacy Dock entries. The dashboard restart snapshot is a disposable display cache, not the [durable usage store](architecture.md#compact-usage-store).

Developer ID signing does not authorize changing local secret storage. The account-scope installation key remains an exact 32-byte owner-only file (directory `0700`, file `0600`). A separately approved migration must import and verify those same bytes before switching authority; generating a replacement would break existing `accountScope` and quota history. Leave existing development Keychain items untouched.

## Post-release verification

Check the repository, tag SHA, release title, prerelease status and downloadable assets. Verify the downloaded archive and mounted DMG against the selected signing mode and, for Developer ID, the expected team. For stable releases, fetch the Latest appcast, check the version and download URL, and verify the downloaded DMG’s Ed25519 signature against the previous app’s public key. For prereleases, confirm Latest did not change. Compare the generated notes with the actual release diff and [contributor-credit rules](communication.md#contributor-credit). A local preview is not evidence of the published body.

If publication stops partway, inspect the release before retrying. If it does not exist, retry the failed publishing job after correcting the cause. If it already exists, recover missing assets from the verified signed artifact with explicit authorization rather than moving the tag. Correct inaccurate release text without rebuilding. A bad binary requires a new signed version, not a silent replacement.
