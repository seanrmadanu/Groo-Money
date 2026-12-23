# Saving to iCloud

The app keeps each person's ledger, receipts and photos in their own private iCloud, and brings
them back on a new or reset iPhone. The person doesn't set anything up. The iPhone needs to be
signed in to iCloud, and the person signs in to the same app account.

## What is saved

- Saved: the ledger (`ledger.json` content), receipts, the profile photo and other attachments.
- Never saved: bank logins and tokens, Gmail access, app sign-in, AI connection codes. Connected Gmail
  addresses, waiting assistant requests and unfinished imports stay on each phone too.
- After a restore on a new iPhone, the bank needs to be connected again. Its past activity is there.

It uses CloudKit's private database, with one zone per app account (`ledger-<digest>`). The app's
developer can't read it, and two app accounts never share a copy. The copy that AI Connections uses
is separate and works as before.

## Which copy wins

The iPhone's ledger is always the working copy. iCloud never blocks opening or editing it.

| What happened | What the app does |
| --- | --- |
| Nothing in iCloud yet | Saves this iPhone's data. |
| New or reset iPhone | Brings back the iCloud copy, even if a bank was connected first. |
| Different changes on two phones | Keeps both. |
| The same detail changed on two phones | Asks which to use. Everything else from both is kept. |
| Both have unrelated data | Asks which to use. |
| No internet, iCloud full or signed out | Keeps working on the iPhone, says why, and catches up later. |
| The copy was deleted or started over elsewhere | Asks. Nothing on this iPhone changes. |
| A different iCloud account is signed in | Asks before saving there. |
| That iCloud already holds another app account's data | Asks before saving there. |
| A newer app version saved the copy | Asks for an app update and leaves the copy alone. |
| The copy can't be read | Leaves it alone and says so. |
| The iPhone's own ledger can't be opened | Offers to bring back the iCloud copy. Never saves an empty one over it. |

Before any choice replaces data, the version that wasn't picked is kept on the iPhone under Settings >
iCloud & Backup > Earlier Copies. A save goes through only if iCloud still has the copy the phone last
saw, so two phones can't overwrite each other.

Deleting all data or resetting the app asks whether to keep the iCloud copy. "Delete Everywhere"
removes the iCloud copy of the signed-in account first, and stops if iCloud can't be reached.

## Setup

`ICLOUD_CONTAINER` in `AppName.xcconfig` names the container, `iCloud.com.sean.groomoney`. It was created on
December 22, 2026 and **can't be deleted or renamed**. It doesn't match the app identifier, `com.sean.tender`,
which has to stay the same for updates to reach people who already have the app.

- Both build configurations use automatic signing, so Xcode makes profiles that include iCloud. Profiles
  from before December 22, 2026 don't. On the command line, pass `-allowProvisioningUpdates`.
- With `ICLOUD_CONTAINER` and `ICLOUD_ENTITLEMENTS` both empty, a build has no iCloud and the screens hide it.
- `icloud-schema.ckdb` describes the record types. In CloudKit Console, import it into Development, then
  deploy the schema to Production. TestFlight and App Store builds use Production and **can't save until this
  is done**. Production record types and fields can't be removed later. This was
  done on December 23, 2026; repeat it only when the schema file changes.

Development and Production keep separate data, so a copy saved by a build from Xcode won't appear
in a TestFlight build.

## Testing

- `Tests/ICloudLedgerMergeTests.swift`: rules for combining two phones.
- `ServiceTests/ICloudSyncTests.swift`: two made-up phones sharing one made-up iCloud.
- The **Test Accounts** scheme uses a made-up iCloud in the simulator. See `docs/test-accounts.md`.

None of these contact Apple. Before release, check on real iPhones: a first save, a restore on a second or
reset iPhone, airplane mode, and signing out of iCloud.
