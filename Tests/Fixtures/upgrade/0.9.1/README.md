# Upgrade fixture: Open Orbital 0.9.1

What an installation of release 0.9.1 (2026-12-21) stores for its user. 0.9.1 changed no format and no stored setting, so
this is the fixture of 0.9.0 (see `../0.9.0/README.md` for each file, and for how it was made: by hand, invented values),
with one key more: `debugKeys`, which 0.9.1's new Key log switch (Settings › General › Troubleshooting) writes. That key
is this Mac's own and never goes in a backup (`StoredKeys.notStored`). The log files are not settings and are not here.

`UpgradeFixtureTests.upgradeFrom09KeepsEverything` runs on both folders.
