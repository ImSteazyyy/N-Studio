# Third-party notices

N-Studio is distributed under the AGPL-3.0-only license (see `LICENSE`). It contains or uses the components listed below.

N-Studio is an independent, community-made open-source project and is not affiliated with, endorsed, or sponsored by Nothing Technology Limited.

| Component | License | Where |
|---|---|---|
| Inter (© 2020 The Inter Project Authors) | SIL Open Font License 1.1 | `icon_formatter/assets/fonts/Inter-Variable.ttf`, license in `assets/fonts/OFL.txt`. |
| Instrument Serif (© 2022 The Instrument Serif Project Authors) | SIL Open Font License 1.1 | `icon_formatter/assets/fonts/InstrumentSerif-Regular.ttf`, license in `assets/fonts/OFL.txt`. |
| Doto (Copyright 2024 The Doto Project Authors, https://github.com/oliverlalan/Doto) | SIL Open Font License 1.1 | `icon_formatter/assets/fonts/Doto-Variable.ttf`, license in `assets/fonts/Doto-OFL.txt`. |
| Cargokit (© Matej Knopp) | MIT or Apache-2.0 | `icon_formatter/rust_builder/cargokit/`, license in the same folder. |
| Gradle Wrapper | Apache-2.0 | `icon_formatter/iconpack_template/gradle/wrapper/`. |
| Dart packages | BSD, MIT, Apache-2.0; `dbus` is MPL-2.0 | Downloaded from pub.dev, not modified. The full list is on the Licences page of the app. |
| Rust crates | MIT, Apache-2.0, BSD, Zlib, Unlicense | Downloaded from crates.io, not modified. |
| qr_flutter 4.1.0 (© the qr_flutter authors) and its dependency qr 3.0.3 (© the Dart QR project authors) | BSD-3-Clause | Pinned in `icon_formatter/pubspec.yaml`. Draws the QR code of a shared style preset (Extras, QR share). |
| U²-Net-p model (`assets/models/u2netp.onnx`) | Apache-2.0 (weights, U-2-Net by Xuebin Qin et al.); MIT (ONNX export from rembg, (c) 2020 Daniel Gatis) | Bundled in the app. Licence texts: `assets/models/U2NET-LICENSE.txt`, also shown on the Licenses page. |

## Optional online service: Google Gemini API

The Extras hub has an optional image generator. It calls the Google Gemini API (generativelanguage.googleapis.com) with the user's own API key, only after the user accepts a consent dialog and taps Generate. No Google code or model is bundled, and the app ships no key. See icon_formatter/docs/GEMINI.md. Use of the service is subject to Google's terms; generated images may need a check for third-party logos or trademarks.
