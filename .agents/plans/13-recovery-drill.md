---
status: ready-to-run
progress:
  - "[ ] Recovery Kit restore onto a clean install"
  - "[ ] Encrypted backup file restore"
  - "[ ] Sparkle EdDSA key backed up"
  - "[ ] Other secrets backed up"
  - "[ ] Lost-device drill"
---

# Recovery drill (owner runs; ~45 minutes, do it once before relying on Deadbolt)

Rule being tested (AGENTS.md): access survives with EITHER one working device + master password/biometrics, OR a backup file + Recovery Kit.
Use a throwaway vault where you can, or do it on a spare Mac user account. Never test by erasing your only copy.

## 1. Recovery Kit restore (24 words)
1. On a Mac user account (or a spare phone) with no Deadbolt data, install the app.
2. Choose "Restore" and enter the 24 words from the printed Recovery Kit (not from the app).
3. Pass if: your logins, codes, cards and notes are all there, you can set a new master password, and Face/Touch ID works after that.
4. Write down anything that surprised you (wrong word hints, unclear screen).

## 2. Backup file restore
1. Settings › Backups: confirm the folder is set and the newest file is under a week old (or press Back up now).
2. On the clean account, restore from that file with the 24 words.
3. Pass if: item counts match the original (All / Websites / Codes / Cards / Notes), and a passkey still signs in at deadbolt.osborne.vc/lab/passkeys.html.
4. Damage test: copy the file, change one byte, try to restore it. It must refuse with a clear message and change nothing.

## 3. Back up the keys that can't be recreated
- Sparkle update key (if lost, installed Macs can never update): `build/sparkle-tools/bin/generate_keys --account deadbolt -x FILE`; store FILE in a password manager (not Deadbolt only, not a repo).
- App Store Connect API key (.p8), APNs key `AuthKey_89N83BZQFJ.p8`, Cloudflare account recovery, Apple Developer account recovery contact.
- The Recovery Kit itself: two paper copies in two places.

## 4. Lost-device drill (with two devices linked)
1. Pretend the iPhone is lost: on the Mac, Devices › iPhone › Remove (needs the master password).
2. Pass if: Mac shows "New vault key in use", the iPhone (opened afterwards) erases itself and says why, and the Mac still syncs after you re-link the iPhone.
3. Variant (tests the new resumable rotation): switch Wi-Fi off just before pressing Remove. Expect "New key saved on this device". Switch it on: within about 20 seconds the other device must adopt the new key (Sync status turns up to date). If the Mac was quit during step, reopening needs the master password once.

## 5. iPhone AutoFill memory check (needs the iPhone 11)
1. Install the new iOS build, Lock Deadbolt, open a login page in Safari, trigger AutoFill, and on the sheet choose the master password (not Face ID) to unlock.
2. Open Deadbolt › Settings › AutoFill. A line "AutoFill password unlock: OK (N MB to spare)" means it fits. A red line means close or killed; tell Claude the number.
3. Repeat once after the phone has been busy (several apps open), since headroom changes.
