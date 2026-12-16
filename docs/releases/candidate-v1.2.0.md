# City-State Founder 1.2.0 candidate · 2026-12-16

Development branch `feature/csfnative-1.2.0`. Restored the 1.1.7 gameplay baseline at e00bebe. Integration d01ceb59ac9171e56c905b0ad70b4c75cf2c6bb5 was pushed to origin and read back. No main-branch change, release tag or Workshop update.

Use `python -B tools/package_ccbnative.py ../torelease/NEW_DIRECTORY` from the repository. Requires the central fleet-5 build, its pinned public CCBNative source revision and the upstream 1.5.5 SDK. This replaces the legacy WINMM packaging path for this version. Keep the original GUID and Expansion2 registration. The CSF and CCBNative binaries must match the classic bundle. The ABI check at runtime verifies CCBNative and Loader digests and the required CSF functions. The founder binary digest is checked at packaging, not measured by Lua.

## Evidence

* Offline registration and gameplay suite 410/410, panel 21/21. Independent Lua states used the game scripts for room votes and UI retries. Coverage includes missing components, stale epochs, disconnect, incompatible versions, reload, duplicate reports and a lost dispatch.
* CSF120b has 49 files. Workshop validator passed with both languages and a byte-identical staging copy. Tests use a private GUID in the modinfo and PackageId to avoid activating the subscription twice.
* Windows XP2 26595377, separate single-player runs. csf120-c0ad9d69 verified 42 native signatures, both plugins loaded, seat 24 created at (26,2), envoy consumed, success read from UI. csf120-b7008b1c disabled GameCore plugins, both contexts reported no_c6fw. Both clients exited normally with no Lua runtime errors. The tests used a preinstalled private Loader.
* Network acceptance remains open. In qa-20261216-232945-0f0b41 the lobby callback succeeded but the pending connection failed. In qa-20261216-235127-3051e4 the host never opened the guest slot. The same failure occurred without CSF in qa-20261216-234157-7cdbab. Neither network gameplay nor rejoin is certified. Do not publish based on these lobby results.

After the LAN environment is working, run the Civ6LowLoad LAN preflight with --plugin --loader 1.5.5. Run `python -B tools/lan_csf_check.py ../torelease/CSF120b found` and repeat with `missing`. Require matching gameplay receipts and clean exits. Confirm reconnection separately. Check the upgrade from the old installed runtime separately from fresh private sessions.
