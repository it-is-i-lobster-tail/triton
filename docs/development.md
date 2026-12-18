# Running Triton alongside Triton Dev

Open the Triton scheme. Run, Test, Profile and local Release builds use **Triton Dev**. Look for the orange DEV icon. The App Store build keeps the original Triton name and icon.

| Build | Bundle identifier | SwiftData file | First launch |
| --- | --- | --- | --- |
| Debug and Release | `com.brendonstanley.Triton.dev` | `Development.store` | Fictional household in November 2026 |
| Distribution archive | `com.brendonstanley.Triton` | `Personal.store` | Default categories, a manual account and zero amounts |

Each file lives in its app’s sandbox under Application Support. Neither app imports the old local build’s store or defaults snapshot. Leave those files alone. Stop using older development builds that share the production identifier.

Choose **Developer → Reset Sample Household…** to replace Dev’s budget with its original sample data. Cancel keeps your edits. Reset leaves appearance and layout preferences alone. Automated tests use disposable budgets and a separate preferences suite.

## Boundaries for future changes

Keep cloud sync off in Dev unless it has a dedicated development container. Reserve the Dev bundle identifier for its own Keychain service and access group. Never grant Dev the personal app’s Keychain, App Group or iCloud entitlements. Reset must remain local to the Dev store.

## Release checks

1. Run the TritonTests suite, including HouseholdStoreTests. Verify Profile builds Triton Dev.
2. Archive through the shared scheme. Inspect the app identifier, signing team and sandbox entitlements. An ad hoc archive is only a local build check. App Store distribution requires the registered identifier and distribution signing.
3. In an isolated macOS account, install the signed production build alongside Dev. Use fictional data throughout. Check that only Dev offers the reset command. Give each app different records and preferences.
4. Quit and reopen both apps. Profile Dev, cancel reset, then confirm reset. Verify only Dev’s budget changes. Update production and check its records and preferences again.

## Testing before public release

For a local rehearsal, use a separate macOS login with no personal Triton data. In Xcode choose **Product → Archive**. In Organizer, reveal the archive in Finder, choose **Show Package Contents**, and open `Products/Applications/Triton.app` on the build Mac. Run the shared scheme from Xcode to open Triton Dev alongside it. Never use an ad hoc archive with a real budget.

For the signed rehearsal, configure distribution signing, upload the archive to App Store Connect and [add an internal TestFlight tester](https://developer.apple.com/help/app-store-connect/test-a-beta-version/add-internal-testers/). Install Triton through TestFlight on the test Mac and run Triton Dev from Xcode. This tests both identities before public release.

Use a purchase named **Personal check** for $12.34 in Triton and **Dev check** for $56.78 in Dev. Verify each appears only in its own app after relaunch. Cancel the Dev reset and check both purchases remain. Confirm the reset and check only **Dev check** disappears. Install a second TestFlight build with a higher build number and confirm **Personal check** survives.
