# RustyFiles weekly builds

[Weekly jobs](https://github.com/throb/rustyfiles/actions/workflows/weekly.yml) · [Releases](https://github.com/throb/rustyfiles/releases) · [Tested source](https://github.com/throb/rustyfiles/tree/throb/stable)

The Sunday job starts at 08:17 UTC. The installers check at 05:15 local time on Sunday and retry daily. A login or missed schedule can delay an update. Reopen the app after installation. The two machines share a release and keep independent preferences.

## Branches

* `main` mirrors gelenmedya/rustyfiles. The weekly job only fast-forwards it.
* `throb/testing` holds the combined changes. Develop here or merge feature branches into it. Resolve a failed upstream merge here and rerun **Weekly desktop**.
* `throb/stable` advances after the tests and builds pass. A release contains Windows x64 and ARM64 packages, a universal Mac app and a SHA-256 manifest. Installers check the release tag against stable before installing.
* `throb/weekly` is the default branch for scheduled Actions. It controls building and installation. Its source snapshot can lag testing. Update this branch deliberately when changing the workflow or updater scripts. Existing machines need a fresh installer registration for changes to the updater itself.
* The three upstream PR branches are independent. When an upstream change supersedes a customization, reconcile that feature and its tests in testing before resuming promotion.

Only publish from the weekly job. Conflicts, failed tests and unexpected tags require investigation. If a workflow permission blocks an upstream sync, fast-forward the mirror as the fork owner, merge that exact revision into testing, and rerun. Check the schedule after extended inactivity. The automatic installer trusts the release publisher and the upstream code merged by this fork. Build checks and hashes do not constitute a security review.

## Windows

Run `powershell.exe -NoProfile -File .\weekly\Install-Windows.ps1 -Register` as the current user. Run the same script with no options for the first install or with `-CheckOnly` to validate the package. The scheduled task is **RustyFiles Weekly**. It uses the existing per-user installation under `%LOCALAPPDATA%\Programs\rustyfiles`. An open window defers installation. No processes are killed. Background helpers may keep using old code until the next sign-in.

Logs, previous binaries and the registered script are in `%LOCALAPPDATA%\RustyFilesWeekly`. To roll back, disable the task in Task Scheduler and run the installed script with `-Rollback`. The test script uses simulated releases and a temporary installation.

## macOS 26 or later

Download [Install-Mac.command](https://raw.githubusercontent.com/throb/rustyfiles/throb/weekly/weekly/Install-Mac.command) and run `bash ~/Downloads/Install-Mac.command` in Terminal once. The user LaunchAgent runs on login and at 05:15. Open **RustyFiles Weekly** in your home Applications folder. This bundle is ad-hoc signed. It has no Developer ID notarization. Follow macOS security prompts and verify the source before opening.

The log and updater are under `~/Library/Application Support/RustyFilesWeekly`. To stop updates and restore the last version, run

```sh
launchctl bootout "gui/$(id -u)/io.github.throb.rustyfiles.weekly"
rm "$HOME/Library/LaunchAgents/io.github.throb.rustyfiles.weekly.plist"
bash "$HOME/Library/Application Support/RustyFilesWeekly/update.sh" --rollback
```

## Feature checks

Turn on **Group Image Sequences** in View on each computer. The row refers to the first real frame. Disable grouping for operations on individual frames. Inspect full names and ranges, play a sequence, drag the transport and check for gaps. Preview meshes with Space. Drag to rotate and scroll to zoom. Blender files use embedded thumbnails. In Columns, move sideways through the path and drag a divider. Double-click the divider to restore automatic sizing.

The weekly workflow runs Windows workspace tests, x64 and ARM64 builds, Linux tests, Mac Rust tests, a universal Swift build, signature and architecture checks, and the bundled app self-test on one Mac architecture. The manual **Native Mac check** can test either architecture independently. Test important media on the target hardware before relying on it for production.
