# Gemini generator (optional)

The Extras hub has an optional generator that makes square PNG icon candidates
with Google's Gemini API. It is opt-in and uses the user's own API key. The
app ships no key, makes no call on its own, and sends nothing before the user
accepts the consent dialog and taps Generate.

## What the user gets

- A key field (masked; the stored key is never shown). Add, replace, and remove.
- A consent dialog before the first request. It can be revoked later, in the
  same page.
- A prompt box with three presets (flat glyph, gradient badge, outline), an
  optional reference image (PNG, JPEG or WebP, up to 4 MB), and 1 to 4 candidates.
- Tapping a candidate offers "Send to Studio" (imported as a normal workspace
  item) or "Use as Pack icon" (a hand-made icon of a chosen Pack row, through the
  existing hand-edit flow).
- The note "AI-generated images: check the result for third-party logos or
  trademarks before using it publicly" on the page.
- A Developer section (visible only after the developer options are unlocked)
  with an editable model id and a reset button.

## Where the key lives

The key is encrypted on the device and never leaves it except inside a request.

- `android/.../GeminiKeyStore.kt`: AES-256-GCM key in the Android Keystore
  (alias `iconformatter_gemini_key`, not exportable). The ciphertext is one file,
  `gemini_key.bin`, in `Context.getNoBackupFilesDir()`.
- Why this choice: `noBackupFilesDir` is excluded from Android Auto Backup and
  from device-to-device transfer, so no backup path carries the file. The Keystore
  key is device-bound and not restored either, so a copy elsewhere would not decrypt.
  The `flutter_secure_storage` plugin (already a dependency, used by the
  background-removal code) was not reused for the key: its storage sits in the
  normal data folder, which Android backups can include, and this was not verified.
- Dart (`lib/services/gemini_key_store.dart`) reads the key only to build one
  request. It is never stored in Dart, never logged, and never in an exception
  message.
- Not in: `backupJson()` (the look/preset backup), the `.nip` project files,
  the diagnostics text, the automatic backup. Tests check the first and the last
  (`test/gemini_key_test.dart`); the `.nip` path was not tested.

The consent flag and the optional model id are in `gemini_settings.json` in the
app folder (`lib/services/gemini_settings.dart`). They are not the key and are
not part of the backup file.

## Request format

Checked on 2026-11-25 in the Google AI Studio docs:

- Docs: https://aistudio.google.com/docs/image-generation (the page moved from
  `ai.google.dev/gemini-api/docs/image-generation`, which redirects).
- API reference: https://aistudio.google.com/api-reference/interactions-api
- Endpoint: `POST https://generativelanguage.googleapis.com/v1beta/interactions`
- Headers: `x-goog-api-key: <key>` (the key is never in the URL),
  `Api-Revision: 2026-05-20`, `Content-Type: application/json`.
- Body: `{"model": "<id>", "input": [{"type": "text", "text": "..."}, optionally
  {"type": "image", "mime_type": "image/png|jpeg|webp", "data": "<base64>"}],
  "response_format": {"type": "image", "mime_type": "image/png", "aspect_ratio": "1:1"}}`
- Response: a `steps` array; the image is a content block with `type: "image"`
  and base64 `data`. The parser also accepts `output_image.data`. It takes the
  first PNG. Any other format is treated as a bad response.
- Model id (default): `gemini-3.1-flash-image`. The docs also list
  `gemini-nano-banana-2.1`, `gemini-3.1-flash-lite-image`, `gemini-3-pro-image`
  and `gemini-2.5-flash-image`. Change it in the Developer section or in
  `kGeminiDefaultModel` (`lib/services/gemini_client.dart`).

Caveat: the Interactions format and the response layout above come from the docs
as summarised on 2026-11-25. No real call was made while building this (no key
exists in the project), so the first run with a real key is the check. If Google
changes the format, the error text says "unrecognised answer", and the parser
(`geminiParseImage`) is the one place to change.

## Errors and limits

Errors are mapped to plain-language kinds (`GeminiErrorKind`): bad key, quota,
model unavailable, blocked content, no connection, timeout, cancelled, response
too large, service problem, unrecognised answer. The HTTP status and Google's
status word are used; the body is never shown.

- Timeout 90 s per request; response cap 12 MB; reference cap 4 MB.
- One request per candidate, sequential. No retries, so a failed call never
  spends quota twice. If a later candidate fails, the ones already made are kept.
- Cancel closes the connection at once.

## Privacy

- Nothing is sent before the consent dialog is accepted for the first Generate.
- Only the prompt, and the reference image when one is picked, are sent.
- No analytics, no background calls, no crash reports containing the key.

## Tests

- `test/gemini_client_test.dart`: a loopback fake server. Key in header only,
  request body, response parsing, error mapping, size cap, cancel, timeout,
  candidate counts, no retry after a failure.
- `test/gemini_key_test.dart`: channel round trip, masking, key absent from
  `backupJson()` and diagnostics, settings file without the key.
- `test/gemini_widgets_test.dart`: consent gate, key entry and masking, removal,
  revoke, generate with a fake client, layout at 360x780 with text scale 1.0 and
  1.3 in light and dark.

No test makes a network call to Google.

## Check on a device (not run here)

1. Open Extras, then Generator. Add a real key, Generate with consent, and check
   that candidates appear.
2. Revoke consent, then Generate again: the consent dialog must come back.
3. Remove the key: the page shows "No key saved", and Generate asks for a key.
4. Send a candidate to the Studio and to a Pack row; check both.
5. Put a wrong key in: the message must say the key is not valid. Turn off the
   network: the message must say there is no connection.
6. Make a backup and a `.nip` export and check they do not contain the key
   (a plain-text search of the files).


## Request format (final, 2026-11-26)

Source: the user's spec (not yet verified against the live API with a real key).
The official docs page read on the same day (aistudio.google.com/docs/image-generation)
documents an Interactions endpoint instead; the app follows the user's spec, so this
must be checked on a device before release.

- POST https://generativelanguage.googleapis.com/v1beta/models/<model>:generateContent
- Models: gemini-3.1-flash-image (default); on 404 one retry with gemini-2.5-flash-image.
- Key: header x-goog-api-key only. Never in the URL, never in the body.
- Body: contents[0].parts = [text prompt, optional inlineData reference {mimeType, data}],
  generationConfig = {responseModalities: ["IMAGE"], imageConfig: {aspectRatio: "1:1"}}.
  If the API refuses the IMAGE-only modality (400 mentioning modalities), one retry with ["TEXT", "IMAGE"].
- Reply: candidates[0].content.parts[] , the first inlineData (or inline_data) with base64 data
  is the image (PNG, JPEG or WebP by its first bytes). A reply with no image shows the model's
  text as the reason (detail).
- Candidates 1 to 4: one request each, run with Future.wait; keeps what succeeded.
- Errors: 429 quota, 403/401 key, 404 model, 5xx server, network, timeout, blocked content.
- Tests: test/gemini_client_test.dart (loopback server, no real call).
