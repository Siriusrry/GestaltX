# Facet v0.2.5 (Wallet-Hardened Cloud Build)

This branch builds an unsigned, Wallet-only hardened IPA from pinned upstream [huami1314/Facet](https://github.com/huami1314/Facet) `v0.2.5` (`23469ab727bcbc90cb26ef9a5544cfecbcab447f`, Git tree `adaa76e4dabd4b3ede6457771c3298d7effe96cd`).

## Hardening Summary (`patches/facet-v0.2.5-wallet-hardening.patch`)

- **Scope restriction**: Restricts `Hotd0g` / `Hotd0gShim` file access to `/private/var/mobile/Library/Passes`, removes transferable sandbox-token issuance/import (`SandboxTokenView`, `hd_issue_token`, `hd_consume_token`), removes `PhotosFileProvider` container/media traversal, and removes `chflags` locking.
- **Wallet-only build**: Removes `FacetWidgets.appex` and all non-Wallet modules (AI Home Organizer, Custom App Icons, App Badges, Status Bar, Camera/System Tweaks, Call Recording Tones, NeoSpring/WebKit) from the compiled app target; removes `NSAllowsArbitraryLoads` and disables `UIFileSharingEnabled`.
- **No unprompted startup scan or release self-tests**: Removes `CARDFACE_SELFTEST` / `FACET_SELFTEST` / `FACET_RESPRING` release triggers and requires explicit user action to scan Wallet or load backups.
- **Backup & iOS 27.3 reliability fixes**:
  - Fixes `BackupsView` infinite reload / sandbox-extension exhaustion loop on iOS 27.3 (removes `.id(refreshTick)`).
  - Always preserves the earliest (original) backup during backup pruning.
  - Refuses to delete legacy backups unless destination copies succeed.
  - Adds automatic rollback from the pre-write backup if skin writing or readback verification fails midway.
  - Redacts `.pkpass` IDs, backup IDs, Team IDs, and App IDs from logs.
