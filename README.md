![Threadline: Never lose your thread.](./images/banner.svg)

A native macOS menu bar timer for Jira work and manual Salesforce timesheets.
Switch tasks, leave a note for later, and see your week by project.

**Personal project.** Threadline is built for my own daily use and is not a
general-purpose Jira or Salesforce integration. Use it only if your setup
meets these requirements:

- A self-hosted Jira Server/Data Center instance reachable over HTTPS, with a
  personal access token.
- Jira issues that carry Salesforce record links (the app opens and maps
  those links; it does not call the Salesforce API).

Deeper Salesforce integration may be added later if API access becomes
available.

## Features

- Pomodoro and freestyle timers, with pause and resume.
- Jira issues, local items, comment-only quick timers, and configurable quick-start items.
- Weekly reports with notes, Salesforce links, and CSV or A4 PDF export.
- Customizable global keyboard shortcuts and break reminders.
- Local storage; Jira access is read-only. No Salesforce API integration or
  automatic timesheet submission.

## Get started

Requires macOS 14 or later. No third-party dependencies.

Download `Threadline.dmg` from [Releases](https://github.com/ricardoleal/threadline/releases),
open it, and drag Threadline to Applications. The app is not notarized; macOS
may require approval under System Settings > Privacy & Security before opening it.

To build from source, install Xcode:

1. Open `Threadline.xcodeproj` in Xcode and run the Threadline scheme on My Mac.
2. Open Threadline from the menu bar and choose Settings > Jira.
3. Enter your Jira Server/Data Center HTTPS URL, Salesforce custom field ID,
   and personal access token. Save the token and test the connection.
4. Open Start Work and refresh issues, or create a local item. For work with no
   Jira issue or project, type a comment under Quick timer in the menu bar and
   press Return; repeated comments reuse the same item.

Jira synchronization uses the configured JQL. Salesforce project-record URLs
identify projects by record ID; name them under Settings > Projects. Other
Salesforce links can be opened, but need a manually assigned project.

Launching from Xcode seeds demo items into an empty store. Outside Xcode,
only default quick items are created. To seed demo items explicitly on an
empty store, launch with `--demo-data` or `THREADLINE_DEMO_DATA=1`. Demo
items already in a store are not automatically removed.

## Reports and shortcuts

Reports cover Monday through Sunday. Choose hours/minutes or decimal hours,
edit entries, and export CSV or PDF. Exporting PDF opens a preview of the
generated timesheet with Save and Cancel before the save dialog. Optional name
and email from Settings > Profile appear in the PDF first-page header. Breaks
count toward projects by default;
change this in Reports or Settings > Timer. Segments under five seconds are
not recorded. Time with no project gets its own row named after the item
(for example, the comment of a comment-only quick timer, with "(no project)"
appended). Only entries without any item use the Unassigned (no project) row.

Default global shortcuts (customizable in Settings > Shortcuts):

| Shortcut | Action                    |
| -------- | ------------------------- |
| `⌃⌥⌘T`   | Start, pause, or resume   |
| `⌃⌥⌘S`   | Stop                      |
| `⌃⌥⌘L`   | Open or close the popover |

## Privacy and backups

Projects, items, and time entries stay in the local SwiftData store at
`~/Library/Application Support/Threadline.store`. The Jira token is stored in
Keychain. Jira requests go to the server you configure; Threadline does not
write Jira worklogs.

Earlier builds used SwiftData's default `~/Library/Application Support/default.store`.
On first launch this build moves that store, along with its `-wal` and `-shm`
files, to `Threadline.store`; if the move cannot complete, it keeps using
`default.store` rather than starting with an empty database.

Quit Threadline before backing up the store, including `Threadline.store-wal`
and `Threadline.store-shm` if present. Before upgrading an older build, keep a
backup: returning to that build may require restoring it, losing changes made
since the backup. Do not run old and new builds together.

## Releases

Pushing a `v1.2.3`-style tag builds a universal signed app and publishes a
DMG to GitHub Releases. Configure these repository secrets first:

- `DEV_SIGN_CERT`: base64-encoded, password-protected signing certificate
  and private key in PKCS#12 format.
- `DEV_SIGN_PW`: password for that PKCS#12 file.

The workflow reads the signing identity and team identifier from the imported
certificate, so no separate team or identity settings are needed. To republish
a release for an existing tag without moving it, run the workflow manually
with that tag as input.

The workflow signs the app but does not notarize it. An existing GitHub secret
cannot be read back; use the original certificate and private key when setting
up another repository.

For a local, ad-hoc signed test package:

```bash
mkdir -p build
CODE_SIGN_IDENTITY=- .scripts/build.sh "$PWD/build/Threadline.xcarchive" 1.0.0
.scripts/package_dmg.sh "$PWD/build/Threadline.xcarchive/Products/Applications/Threadline.app" \
  "$PWD/build/Threadline.dmg" "$PWD/build/dmg-staging"
```

The scripts do not overwrite existing outputs. Ad-hoc signing is for local
testing, not a Developer ID release.

## License

[MIT](./LICENSE)
