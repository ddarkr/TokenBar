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

TokenBar ships only through this repository’s GitHub Releases. Users manually download `TokenBar-<version>.dmg` or `TokenBar.app.tar.gz`, quit the running app and install `TokenBar.app` in `/Applications`. Both artifacts contain the same signed and notarized app. The app does not check for or install updates.

> **授權邊界：** 計畫核准不代表可以發版。建立或推送 tag、觸發簽署、發布或修改 Release 與附件，都必須取得該次操作的明確授權。見 [`workflow.md`](workflow.md)。

## Application release

[The release workflow](../../.github/workflows/release.yml) runs on `v*` tag pushes. Use an annotated tag `v<version>` on the approved commit, with message `TokenBar <version>` matching the release title. Leave existing tags alone. A version containing a hyphen is marked as a prerelease.

1. **Gate.** [`check_ci_gate.sh`](../../scripts/check_ci_gate.sh) requires successful `main` push runs of both [`ci.yml`](../../.github/workflows/ci.yml) and [`ci-release.yml`](../../.github/workflows/ci-release.yml) at the tagged SHA. A PR run or manual dispatch cannot substitute. Re-run a failed push run before retrying the release. The gate catches mistakes; it cannot defend against a commit that removes the gate itself.
2. **Build.** The build job runs without signing material. It builds Rust and Swift, assembles the ad-hoc bundle with [`bundle.sh`](../../scripts/bundle.sh), and transfers `unsigned.tar` to the signing job.
3. **Sign.** The protected `release` Environment supplies the Developer ID Application identity, team and notary credentials. The signing job requires the material, signs and notarizes the app, builds both artifacts and verifies each before publication.
4. **Publish.** Only a release tag can publish. The job uses the current GitHub repository and `gh release create --generate-notes` to attach the DMG and tar archive. GitHub generates the notes from repository history.

**Dry run:** `workflow_dispatch` on `main` skips the tag gate, builds, signs, notarizes and verifies both artifacts, and retains them for one day without publishing. A dry run still uses signing credentials and Apple’s notary service.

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

Check the repository, tag SHA, release title, prerelease status and both downloadable assets. Verify the downloaded archive and mounted DMG against the expected team. Compare the generated notes with the actual release diff and [contributor-credit rules](communication.md#contributor-credit). A local preview is not evidence of the published body.

If publication stops partway, inspect the release before retrying. If it does not exist, retry the failed publishing job after correcting the cause. If it already exists, recover missing assets from the verified signed artifact with explicit authorization rather than moving the tag. Correct inaccurate release text without rebuilding. A bad binary requires a new signed version, not a silent replacement.
