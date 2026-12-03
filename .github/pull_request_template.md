# What this PR does

<!-- Describe the change clearly and concisely. Link any related issues with "Closes #…". -->

## How to test it

<!-- Explain the steps a reviewer should follow to verify the change works correctly.
     Include the device/emulator you tested on and the commands you ran. -->

## Checklist

- [ ] `flutter analyze --no-fatal-infos` passes (run from `icon_formatter/`)
- [ ] `flutter test` passes (run from `icon_formatter/`)
- [ ] `cargo test --release --lib` passes (run from `icon_formatter/native/icon_core/`)
- [ ] l10n check passes: `python3 icon_formatter/tool/l10n_gen.py --check`
- [ ] No third-party icon artwork is included (only synthetic / original assets)
- [ ] No personal data, credentials, or device-specific paths are introduced
