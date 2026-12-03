# Import flow (Studio)

How a picked source becomes Studio items. Code: `lib/screens/studio_screen.dart`
(`_reviewImport`), `lib/services/import_service.dart`,
`lib/services/installed_icons.dart`, `lib/widgets/import_sheet.dart`,
`lib/workspace/workspace_controller.dart` (`addPaths`).

## Steps

1. The picker gives paths (images, folders, ZIP or APK). `ImportService.readable`
   keeps the ones this import can read.
2. `ImportService.expand` returns the flat image list (Rust `collect_images`).
3. Calendar days and clock apps of the packs are found on their own
   (`calendarIn`, `clockIn`) and filtered to the apps installed on the phone.
4. `ImportService.installedIconsIn` reads the appfilter items of each source
   (Rust `open_pack`, `appfilterItems`) and matches them with the launcher apps
   (`PlatformService.listApps`). The result maps a drawable name to the installed
   app. It returns null when the feature does not apply: a plain image, or a
   folder or ZIP without an appfilter, is picked.
5. `showImportReview` shows the counts. When step 4 gives a map, the toggle
   "Only apps installed on this phone" is offered, on by default when at least one
   icon matches. The count row reads "Importing N of M icons". With no match, a
   message says so and every icon is imported.
6. `applyImportChoice` adds the images (only the matched ones when the toggle is
   on), the calendar days and the clock.
7. `addPaths` gives each image its installed app's label, package and activity
   (the existing `WorkItem` fields). The Studio shows the label through
   `cleanAppName`, and the Pack matches the item by package.

## Matching rules (`installed_icons.dart`)

- Pure Dart, built on `parseAppFilter` and `importMappingsDetailed`
  (`pack_mapping_import.dart`).
- Exact component first (`pkg/activity`), then package. An activity that does not
  match still matches the package.
- A label-only match is never used, so an app that only shares a name with an
  icon is not imported.
- Several entries of one app give one icon. Two apps sharing a drawable keep the
  first one.
- The toggle choice is kept for the session only (`_installedOnlyThisSession`),
  not saved.

## Scope

- Studio import only. The Pack screen (`pb_screen.dart`) keeps its own flow
  (`placeOnlyOffered: false`, no installed filter).
- Calendar and clock modes keep their meaning. They do not depend on the toggle.
