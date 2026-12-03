# ML Kit subject segmentation: status and decision

Status: not added. The experiment is not in the app.

## What was checked
- Maven metadata for `com.google.android.gms:play-services-mlkit-subject-segmentation`
  lists one version, `16.0.0-beta1`, as both latest and release. It is a beta.
- The audit (PHASE1_AUDIT.md, section 5) notes that the model is downloaded by Play
  services on first use, so the first run needs network. Behaviour without Google Play
  services is not documented.
- The APK delta was not measured. The gate in the brief was a baseline build, then a
  build that references the dependency. The second build was not run in this pass.

## Implications
- AGPL project: the SDK is a proprietary Google binary under Google's terms. The exact
  ML Kit terms were not read in this pass.
- F-Droid / IzzyOnDroid: a non-free dependency usually gets the NonFreeDep anti-feature
  or is refused. Check the current policy before adding it.
- Privacy: inference is on device, but Play services itself is a Google service and
  downloads the model.
- Quality: the model targets photos. Flat icons are expected to be a weak fit. Not
  measured here.

## Decision
Do not add the dependency until a measured APK delta (under 1 MB) and an on-device
quality check on real icons exist. The current cut-out path (flood fill, then the local
U2-Net-p model) covers the same cases without a Google dependency.
