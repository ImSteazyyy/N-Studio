# .nip project format (version 2)
A `.nip` file saves an N-Studio project: the shared settings, the presets and one
transparent master per app. It is a ZIP archive. Implementation: `lib/services/nip_zip.dart`
(archive) and `lib/services/nip_service.dart` (project rules). The constants below
live in `nip_service.dart`; keep both in step. Version 1 files are still read (see the
end of this document).

## Archive
- ZIP with stored (0) or deflate (8) entries, UTF-8 names. No zip64, no encryption,
  no multi-disk archives, no directory entries. Other methods are refused.
- Entries allowed by the reader (version 2):
  - `manifest.json` (required): metadata and the whole project state
  - `foregrounds/<key>.png` (one per app): the transparent cut-out master, the source of
    every new plate. `<key>` is the package name (file-system safe, see `foregroundKey`)
  - `icons/<key>.png` (optional, one per app): the composited icon, a preview only
- Never written: `drawable-*dpi` folders, density copies, night variants. Those belong to
  the APK build, not to a project.
- Version 1 names (`state.json`, `assets/`, `thumbnails/`) are still accepted by the reader.
- Any other entry name is refused. A name is refused when it is absolute, contains
  `\`, `:` or a NUL byte, has an empty, `.` or `..` segment, or is longer than 200
  characters. The reader rejects these before it writes anything.

## manifest.json (version 2)
```json
{
  "format": "nstudio-project",
  "formatVersion": 2,
  "appVersion": "1.0.0+9",
  "createdAt": "2026-01-02T03:04:05.000Z",
  "name": "N-Studio project",
  "state": {
    "presets": [], "activePresetId": "...",
    "appearance": {"accent": 4286341604, "style": "...", "glyphGlow": true},
    "sources": [{"name": "com.example.app", "asset": "foregrounds/com.example.app.png"}]
  }
}
```
- `format` must be `nstudio-project`, otherwise the file is "not an N-Studio project".
- `formatVersion` must be an integer of at least 1. A value above the reader's version
  is refused with a version message ("needs a newer version of the app").
- `appVersion`, `createdAt` and `name` are optional strings.
- `state` (version 2) holds what version 1 kept in `state.json`: the shared settings
  listed below, plus `sources`, one entry per app: `{ "name": <key>, "asset": "foregrounds/<key>.png" }`.
  Two apps with identical master bytes point to the same `foregrounds/` entry.

### Settings kept in `state` (same rules in v1 `state.json`)
- `presets`, `activePresetId`
- `scaleMul`, `offsetX`, `offsetY`, `segment`, `packSegment`,
  `useBaseCalibrationForTranslucent`
- `packCorrections`, `packProfiles`
- `appearance`: only `accent`, `style`, `themeChoice`, `dotMatrix`, `glyphGlow`, `compact`

Never written: device paths (the base icons), the automatic backup folder, the language,
the pack change log and caches (`packLog`, `packExportSnapshot`, `packFingerprints`),
the setup flag, Shizuku state, and any secret. Unknown keys are ignored on import.
Known limit: when pack corrections are kept in the pack database (`pack.db`), they are
not in the state, so they are not exported.

## foregrounds/ and icons/ (version 2)
- Only images the user added to the Studio, or the transparent masters of processed
  apps. Icons of other icon packs are never included.
- One master per app key. Two entries with the same bytes are stored once.
- Import places every master on the plate without segmenting it again: a master is already cut out.
- Export skips a source file that cannot be read.

## Version 1 (read only)
Files written before version 2 have `state.json` next to `manifest.json` (its content is
the state above, with `sources` pointing to `assets/<sha256>.<ext>`), and `assets/<name>`
for the images. The reader still accepts them: `formatVersion` 1 reads `state.json` and
`assets/`. Nothing new is written in this format.

## Limits

| Limit | Value |
| --- | --- |
| Whole file, on write and on read | 200 MB |
| Total uncompressed size of all entries | 512 MB |
| Entries | 2000 |

The reader checks the declared sizes first, then stops inflating an entry as soon as it
passes its declared size. The CRC of every entry is verified.

## Import

1. The file is checked (size, archive, names, manifest, version, state). Assets are
   written only into a temporary folder; nothing in the app changes yet.
2. The user chooses **Merge** or **Replace**. Replace deletes the current presets and
   settings; the dialog says so and the choice is never made for the user.
   - Merge keeps the current settings and adds the project's presets. A preset whose
     id is already present is the same preset and is skipped. A clashing name gets
     `(2)`, `(3)` and so on.
   - Replace takes the project's values. Keys the project does not carry keep their
     current value.
3. Images are copied into the app's `project_images` folder. A file already there (same
   hash) is kept.
4. The state is restored through the normal backup restore, then the temporary folder
   is deleted. A refused file never reaches step 3.

Errors shown to the user: too large, not an N-Studio project, needs a newer version,
damaged or incomplete, unsafe paths, cannot read.

## Android

Saving: `saveProjectFile` writes `project.nip` to a temporary folder, then the system
create-document dialog (`MainActivity.createDocument`, MIME `application/octet-stream`)
asks where to keep it. The name is passed as is. Do not use a file picker `saveFile` with
a custom type: it sniffs the bytes (a ZIP) and saves `project.nip (2).zip`.

Opening from another app: `AndroidManifest.xml` declares a VIEW filter for
`application/x-nstudio-project`, `application/octet-stream` with `pathPattern=".*\\.nip"`,
and `file:` URIs ending in `.nip`. `MainActivity` (singleTop) keeps the `data` URI of the
VIEW intent (`captureOpened`), turns the intent into a plain launch, and Dart takes a copy
with `takeOpenedFile` (`ShareIntake.copyFileToCache`, limited to 200 MB). A cold start
takes it on the first frame; a running app is told by an `openedFile` call from
`onNewIntent`, and also takes it on resume. A file that cannot be copied is reported as an
error, not ignored. The merge or replace dialog then opens.

Limits:
- `file://` URIs are denied by MediaProvider on Android 11 and later, so the app does not
  rely on them. Open the file from the file manager, which sends a `content://` URI.
- A file manager that sends `application/octet-stream` for a `content://` URI may not
  match the `pathPattern`, because content URIs carry no file name in their path. The
  `application/x-nstudio-project` MIME type always matches.
- The Open picker in Settings accepts `.nip` and `.zip`. A renamed `.zip` with a valid
  manifest is imported; the content is checked, not the name.

## Sync (design only, not implemented)

No network code and no new dependencies are part of version 1. A future sync would use
the file itself as the unit of exchange:

- **WebDAV**: the user gives a server URL and a path. The app uploads the `.nip` with
  `PUT` and reads it with `GET`, using `dart:io` `HttpClient` (HTTPS only, certificate
  checks on). It keeps the `ETag` of the last file it saw; an upload whose `If-Match`
  fails means the server copy changed, so the app shows the merge/replace choice
  instead of overwriting.
- **Git**: one repository per project. The app writes `state.json` pretty-printed with
  sorted keys, so diffs stay readable, plus the assets. Each save is one commit. A
  conflict is resolved with the same merge rule as the import.
- Credentials stay in the platform secure storage (as the API keys already are), never
  in the `.nip` file. Nothing is sent without the user switching sync on.
