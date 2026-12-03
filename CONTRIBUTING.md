# Contributing to N-Studio

Thank you for your interest in contributing! Contributions to **documentation, translations (l10n), and tests** are especially welcome. The core app code in `lib/`, `native/`, `rust/`, and `android/` is managed closely by the main author; please open an issue first before working on substantial changes there.

---

## Prerequisites

| Tool | Version / notes |
|------|----------------|
| Flutter | **3.47.9** (stable channel) — matches the CI version |
| Rust | **stable** toolchain via `rustup` |
| Android targets | `aarch64-linux-android`, `armv7-linux-androideabi`, `x86_64-linux-android`, `i686-linux-android` |
| Android SDK | Required for integration tests; an emulator or physical device running Android 7.0+ (minSdk 24) |

Install Android targets after installing Rust:

```bash
rustup target add aarch64-linux-android armv7-linux-androideabi x86_64-linux-android i686-linux-android
```

---

## Building

```bash
cd icon_formatter
flutter pub get
flutter build apk --debug
```

---

## Running tests

All commands below are run from the `icon_formatter/` directory unless stated otherwise.

### Unit tests

```bash
flutter test test
```

Covers models, packs, l10n, the calendar, and other pure-logic code.

### Rust unit tests

Run from `icon_formatter/native/icon_core/`:

```bash
cargo test --release --lib
```

### Integration tests (app flows)

Requires an Android device or emulator. Replace `emulator-5554` with your device ID (`flutter devices`).

```bash
export MSYS_NO_PATHCONV=1
flutter test integration_test/app_flow_test.dart -d emulator-5554
```

Other integration tests:

```bash
# Pack edit flow
flutter test integration_test/pack_edit_flow_test.dart -d emulator-5554

# Rust/FFI bridge
flutter test integration_test/ffi_test.dart -d emulator-5554
```

### Stress test (5,000 icons)

```bash
flutter test integration_test/stress_5000_test.dart -d emulator-5554 \
  --dart-define=STRESS=true \
  --dart-define=STRESS_N=5000 \
  --dart-define=STRESS_BUDGET_MB=1536
```

For a quick run, use `--dart-define=STRESS_N=500`. Without `STRESS=true` the test is skipped.

Results are printed to the console (prefix `E2E_STRESS`) and saved to `<app cache>/IconFormatterCache/stress_results.txt`.

See [`icon_formatter/docs/TESTING.md`](icon_formatter/docs/TESTING.md) for full details.

---

## Translations (l10n)

### Check existing translations

```bash
python3 icon_formatter/tool/l10n_gen.py --check
```

This reports missing or unknown keys for each locale. Nine keys are intentionally identical across locales (brand names, units) and may appear as "missing" — that is expected.

### Adding or updating a translation

1. Find the ARB files in `icon_formatter/lib/l10n/`.
2. Edit or create the file for your locale (e.g. `app_fr.arb` for French).
3. Run `--check` again and fix any reported problems.
4. Open a PR — translation PRs are very welcome!

---

## Code style

```bash
# From icon_formatter/
flutter analyze --no-fatal-infos

# From icon_formatter/native/icon_core/ or icon_formatter/rust/
cargo clippy
```

CI enforces `flutter analyze --no-fatal-infos`; warnings that are not infos will block the build.

---

## Submitting a change

1. **Fork** the repository and create a branch from `main`.
2. Make your changes (and add or update tests if relevant).
3. Ensure all test commands above pass locally.
4. Open a **Pull Request** using the provided template and fill in every section.

For non-trivial changes, please open an issue first so we can discuss the approach before you invest time coding.

---

## What's in scope for community contributions

| Area | Welcome? |
|------|----------|
| Documentation | ✅ Yes |
| Translations (l10n) | ✅ Yes |
| Tests (unit & integration) | ✅ Yes |
| Bug fixes (with a linked issue) | ✅ Yes, please discuss first |
| New features / core app changes | ⚠️ Please open an issue first |
| `lib/`, `native/`, `rust/`, `android/` refactors | ⚠️ Please open an issue first |
