# Notifications: audit and rules

The in-app notice (`ToastHost` in `lib/widgets/toasts.dart`, called with `showMsg` or `showErr` in `lib/widgets/common.dart`) is one compact pill. It sits 12 dp above the bottom bars, centred, at most 85% of the screen wide. Its line is one line of text. Errors carry a short reason, and the exception text sits behind a "Details" button.

## Rules applied

1. A confirmation of something the user just did, that is not already on screen, stays as a short notice (up to four words, plus an optional number).
2. A notice that repeats what the screen already shows is removed (progress done, a list that just grew, a selection, a toggle that visibly changed).
3. An error is a red-exclamation notice for 5 s. The short reason is the text. The exception itself goes behind "Details" in a small dialog.
4. Long explanatory sentences are shortened in all six languages. Version numbers and technical noise are dropped; the pack version stays in the pack details.

## Audit table

Old text is the text before this change. Decision: Keep (text unchanged), Shorten, Remove (see the next table), Error (short reason plus Details), Convert (a SnackBar became a notice).

| File | Line | Key | Old text | Decision | New text |
|---|---|---|---|---|---|
| `lib/app/shell.dart` | 145 | extra2BkAutoFallito | Il backup automatico non è riuscito. Riprova dopo altre modifiche. | Shorten | Backup automatico non riuscito |
| `lib/extras/extras_hub.dart` | 229 | xtSugDone | Icona assegnata | Convert: SnackBar to notice | Icona assegnata |
| `lib/extras/gemini_page.dart` | 177 | gemKeySavedMsg | Chiave salvata | Keep | Chiave salvata |
| `lib/extras/gemini_page.dart` | 296 | gemReferenceTooBig | Immagine troppo grande (massimo 4 MB) | Keep | Immagine troppo grande (massimo 4 MB) |
| `lib/extras/gemini_page.dart` | 302 | gemReferenceBad | Formato non supportato: usa PNG, JPG o WebP | Shorten | Formato non supportato |
| `lib/extras/gemini_page.dart` | 309 | gemErrUnknown | Errore inatteso. | Keep | Errore inatteso. |
| `lib/extras/gemini_page.dart` | 334 | gemNeedPrompt | Scrivi una descrizione | Keep | Scrivi una descrizione |
| `lib/extras/gemini_page.dart` | 338 | gemNeedKey | Aggiungi prima la tua chiave API | Keep | Aggiungi prima la tua chiave API |
| `lib/extras/gemini_page.dart` | 406 | gemSentStudio | Inviata allo Studio: la trovi nella scheda Studio | Shorten | Inviata allo Studio |
| `lib/extras/gemini_page.dart` | 408 | gemErrUnknown | Errore inatteso. | Keep | Errore inatteso. |
| `lib/extras/gemini_page.dart` | 430 | gemPickRowEmpty | Nessuna app nel Pack | Keep | Nessuna app nel Pack |
| `lib/extras/gemini_page.dart` | 480 | gemSentPack | Icona del Pack impostata | Shorten | Impostata nel Pack |
| `lib/extras/gemini_page.dart` | 482 | gemErrUnknown | Errore inatteso. | Keep | Errore inatteso. |
| `lib/extras/inspector_view.dart` | 226 | xtInspErr | Pacchetto non leggibile | Keep | Pacchetto non leggibile |
| `lib/extras/qr_view.dart` | 37 | xtQrImported | Importati $n preset | Keep | Importati $n preset |
| `lib/extras/qr_view.dart` | 39 | xtQrBad | Codice non valido | Keep | Codice non valido |
| `lib/extras/qr_view.dart` | 100 | xtQrCopied | Codice copiato | Keep | Codice copiato |
| `lib/extras/wallpaper_view.dart` | 53 | wallSetDone | Sfondo impostato | Keep | Sfondo impostato |
| `lib/extras/wallpaper_view.dart` | 55 | wallSetFailed | Impossibile impostare lo sfondo | Keep | Impossibile impostare lo sfondo |
| `lib/extras/wallpaper_view.dart` | 57 | wallSetFailed | Impossibile impostare lo sfondo | Keep | Impossibile impostare lo sfondo |
| `lib/extras/wallpaper_view.dart` | 66 | (dynamic) | runtime text | Keep | runtime text, unchanged |
| `lib/screens/bases_screen.dart` | 40 | importazioneNonRiuscita | Importazione non riuscita: $a | Error: short reason, exception in Details | Importazione non riuscita |
| `lib/screens/bases_screen.dart` | 56 | (exception) | Errore: <eccezione> | Error: short reason, exception in Details | Operazione non riuscita |
| `lib/screens/bases_screen.dart` | 274 | (exception) | Errore: <eccezione> | Error: short reason, exception in Details | Operazione non riuscita |
| `lib/screens/pack/pb_cards.dart` | 44 | (exception) | Errore: <eccezione> | Error: short reason, exception in Details | Operazione non riuscita |
| `lib/screens/pack/pb_cards.dart` | 65 | (exception) | Errore: <eccezione> | Error: short reason, exception in Details | Operazione non riuscita |
| `lib/screens/pack/pb_cards.dart` | 84 | (dynamic) | runtime text | Keep | runtime text, unchanged |
| `lib/screens/pack/pb_cards.dart` | 91 | (exception) | Errore: <eccezione> | Error: short reason, exception in Details | Operazione non riuscita |
| `lib/screens/pack/pb_cards.dart` | 311 | (dynamic) | runtime text | Keep | runtime text, unchanged |
| `lib/screens/pack/pb_cards.dart` | 390 | dpRimossoRipristinato | Il pack è stato disinstallato: il launcher è tornato alle icone di prima. | Keep | Il pack è stato disinstallato: il launcher è tornato alle icone di prima. |
| `lib/screens/pack/pb_cards.dart` | 401 | (dynamic) | runtime text | Keep | runtime text, unchanged |
| `lib/screens/pack/pb_cards.dart` | 403 | (exception) | Errore: <eccezione> | Error: short reason, exception in Details | Operazione non riuscita |
| `lib/screens/pack/pb_screen.dart` | 212 | ux1bGenBanner | $n icone generate, controllale | Convert: SnackBar to notice, action kept | $n icone generate, controllale |
| `lib/screens/pack/pb_screen.dart` | 227 | (exception) | Errore: <eccezione> | Error: short reason, exception in Details | Operazione non riuscita |
| `lib/screens/pack/pb_screen_details.dart` | 369 | pack3ConflittiOk | Nessun conflitto tra le icone. | Keep | Nessun conflitto tra le icone. |
| `lib/screens/pack/pb_screen_details.dart` | 466 | pack3NessunSuggerimento | Nessuna icona adatta tra quelle libere. | Keep | Nessuna icona adatta tra quelle libere. |
| `lib/screens/pack/pb_screen_details.dart` | 529 | (exception) | Errore: <eccezione> | Error: short reason, exception in Details | Operazione non riuscita |
| `lib/screens/pack/pb_screen_details.dart` | 534 | pack3ImportaNessuno | Nessun abbinamento per le app senza icona. | Shorten | Nessun abbinamento trovato |
| `lib/screens/pack/pb_screen_details.dart` | 595 | pack3AbbinamentiApplicati | $n icone assegnate. | Keep | $n icone assegnate. |
| `lib/screens/pack/pb_screen_details.dart` | 705 | pack2VariantiMax | Massimo tre icone per app. | Keep | Massimo tre icone per app. |
| `lib/screens/pack/pb_screen_rows.dart` | 216 | (dynamic) | runtime text | Keep | runtime text, unchanged |
| `lib/screens/pack/pb_screen_rows.dart` | 218 | (exception) | Errore: <eccezione> | Error: short reason, exception in Details | Operazione non riuscita |
| `lib/screens/pack/pb_screen_select.dart` | 60 | ux3uPickFirst | Scegli almeno un\ | Keep | Scegli almeno un\ |
| `lib/screens/pack/pb_screen_select.dart` | 69 | ux3uPickFirst | Scegli almeno un\ | Keep | Scegli almeno un\ |
| `lib/screens/pack/pb_screen_select.dart` | 146 | elaborazione | Elaborazione… | Keep | Elaborazione… |
| `lib/screens/pack/pb_screen_sheets.dart` | 74 | pack2AnteprimaVuota | Nessuna icona generata da mostrare. | Shorten | Nessuna icona da mostrare |
| `lib/screens/pack/pb_screen_sheets.dart` | 163 | packNessunaModificata | Nessuna icona modificata da esportare | Keep | Nessuna icona modificata da esportare |
| `lib/screens/pack/pb_screen_sheets.dart` | 169 | (exception) | Errore: <eccezione> | Error: short reason, exception in Details | Operazione non riuscita |
| `lib/screens/pack/pb_screen_sheets.dart` | 178 | packQualitaOk | Nessun problema trovato nelle icone | Keep | Nessun problema trovato nelle icone |
| `lib/screens/pack/pb_screen_sheets.dart` | 369 | packRegistroCopiato | Registro copiato negli appunti | Shorten | Registro copiato |
| `lib/screens/pack/pb_screen_sheets.dart` | 465 | packSalvato | Pack salvato come $name | Keep | Pack salvato come $name |
| `lib/screens/pack_screen.dart` | 86 | impossibileAprirePack | Non riesco ad aprire il pack: $a | Error: short reason, exception in Details | Impossibile aprire il pack |
| `lib/screens/pack_screen.dart` | 102 | ux1bNoReview | Nessuna icona da controllare | Keep | Nessuna icona da controllare |
| `lib/screens/pack_screen.dart` | 138 | (dynamic) | runtime text | Keep | runtime text, unchanged |
| `lib/screens/pack_screen.dart` | 140 | esportazioneNonRiuscita | Esportazione non riuscita: $a | Error: short reason, exception in Details | Esportazione non riuscita |
| `lib/screens/settings_extras.dart` | 35 | extra2BkAutoNonScrivibile | Non posso scrivere in questa cartella. Su Android scegline una dove l app può salvare, per esempio Download. | Shorten | Cartella non scrivibile |
| `lib/screens/settings_extras.dart` | 178 | wireCartellaNonLeggibile | Cartella non leggibile da qui | Keep | Cartella non leggibile da qui |
| `lib/screens/settings_extras.dart` | 455 | devCacheCleared | Cache dei ritagli svuotata. | Keep | Cache dei ritagli svuotata. |
| `lib/screens/settings_extras.dart` | 467 | devOnboardingReset | Introduzione reimpostata. | Keep | Introduzione reimpostata. |
| `lib/screens/settings_screen.dart` | 249 | devUnlocked | Opzioni sviluppatore attivate. | Keep | Opzioni sviluppatore attivate. |
| `lib/screens/settings_screen.dart` | 251 | devTapsLeft | Ancora $n tocchi per le opzioni sviluppatore. | Shorten | Ancora $n tocchi |
| `lib/screens/settings_screen.dart` | 1048 | bkSalvato | Backup salvato | Keep | Backup salvato |
| `lib/screens/settings_screen.dart` | 1080 | bkRipristinato | Impostazioni ripristinate | Keep | Impostazioni ripristinate |
| `lib/screens/settings_screen.dart` | 1082 | bkNonValido | Il file non è un backup valido | Keep | Il file non è un backup valido |
| `lib/screens/settings_screen.dart` | 1084 | (exception) | Errore: <eccezione> | Error: short reason, exception in Details | Operazione non riuscita |
| `lib/screens/studio_screen.dart` | 150 | (dynamic) | runtime text | Keep | runtime text, unchanged |
| `lib/screens/studio_screen.dart` | 190 | importazioneNonRiuscita | Importazione non riuscita: $a | Error: short reason, exception in Details | Importazione non riuscita |
| `lib/screens/studio_screen.dart` | 258 | nessunaIconaElaborataEsportare | Nessuna icona elaborata da esportare | Keep | Nessuna icona elaborata da esportare |
| `lib/screens/studio_screen.dart` | 276 | esportazioneNonRiuscita | Esportazione non riuscita: $a | Error: short reason, exception in Details | Esportazione non riuscita |
| `lib/screens/studio_screen.dart` | 285 | nessunaIconaElaborataEsportare | Nessuna icona elaborata da esportare | Keep | Nessuna icona elaborata da esportare |
| `lib/screens/studio_screen.dart` | 301 | mandateAlPack | $n icone mandate al Pack | Keep | $n icone mandate al Pack |
| `lib/screens/studio_screen.dart` | 320 | studioAppuntiVuoti | Negli appunti non ci sono immagini o file immagine. | Shorten | Negli appunti non ci sono immagini |
| `lib/screens/studio_screen.dart` | 369 | studioDuplicatiEsclusi | Duplicati esclusi: $n | Keep | Duplicati esclusi: $n |
| `lib/screens/studio_screen.dart` | 428 | ux3iUnsupportedFile | File non supportato: scegli immagini, uno ZIP o un APK | Shorten | File non supportato |
| `lib/screens/studio_screen.dart` | 448 | ux3iNothingFound | Nessuna icona da importare da questa sorgente | Shorten | Nessuna icona trovata |
| `lib/screens/studio_screen.dart` | 471 | importazioneNonRiuscita | Importazione non riuscita: $a | Error: short reason, exception in Details | Importazione non riuscita |
| `lib/screens/studio_screen.dart` | 616 | (dynamic) | runtime text | Keep | runtime text, unchanged |
| `lib/widgets/nip_dialogs.dart` | 62 | nipSaved | Progetto salvato | Keep | Progetto salvato |
| `lib/widgets/nip_dialogs.dart` | 64 | (dynamic) | runtime text | Keep | runtime text, unchanged |
| `lib/widgets/nip_dialogs.dart` | 75 | nipImported | Progetto importato | Keep | Progetto importato |
| `lib/widgets/nip_dialogs.dart` | 77 | (dynamic) | runtime text | Keep | runtime text, unchanged |
| `lib/workspace/adjust_panel.dart` | 335 | presetCondividiSalvato | Preset salvato | Keep | Preset salvato |
| `lib/workspace/adjust_panel.dart` | 338 | (exception) | Errore: <eccezione> | Error: short reason, exception in Details | Operazione non riuscita |
| `lib/workspace/adjust_panel.dart` | 359 | presetCondividiImportati | Preset importati: $n | Keep | Preset importati: $n |
| `lib/workspace/adjust_panel.dart` | 362 | presetCondividiNonValido | File non valido: non contiene preset di N-Studio. | Shorten | File non valido |
| `lib/workspace/adjust_panel.dart` | 364 | (exception) | Errore: <eccezione> | Error: short reason, exception in Details | Operazione non riuscita |
| `lib/workspace/adjust_panel.dart` | 826 | lucentInfo | Piatto traslucido scuro o chiaro sulla forma dell'icona originale. Il simbolo resta quello originale, con i suoi colori. | Shorten, neutral line | Piatto traslucido dietro al simbolo |
| `lib/workspace/shape_studio.dart` | 211 | shpSaved | Forma salvata | Keep | Forma salvata |
| `lib/workspace/studio_top_zone.dart` | 91 | (dynamic) | runtime text | Keep | runtime text, unchanged |
| `lib/workspace/workspace_view.dart` | 268 | (dynamic) | runtime text | Keep | runtime text, unchanged |
| `lib/workspace/workspace_view.dart` | 349 | applicaATutteFatto | Correzioni applicate: $n | Keep | Correzioni applicate: $n |
| `lib/workspace/workspace_view.dart` | 453 | (dynamic) | runtime text | Keep | runtime text, unchanged |
| `lib/workspace/workspace_view.dart` | 637 | completateRimanentiErrori | $a · $b di $c pronte · $d rimaste · $e errori | Keep | $a · $b di $c pronte · $d rimaste · $e errori |
| `lib/workspace/workspace_view.dart` | 983 | studioNessunaCorrezione | Nessuna correzione da copiare: correggi prima l'icona in anteprima | Keep | Nessuna correzione da copiare: correggi prima l'icona in anteprima |
| `lib/workspace/workspace_view.dart` | 1042 | studioNessunaCorrezione | Nessuna correzione da copiare: correggi prima l'icona in anteprima | Keep | Nessuna correzione da copiare: correggi prima l'icona in anteprima |
| `lib/workspace/workspace_view.dart` | 1327 | (dynamic) | runtime text | Keep | runtime text, unchanged |

Dynamic texts (`res.message`, `plateMatchMessage`, `nipErrorText`, export results) come from the services. They were kept as they are; their builders are the place to shorten them.

Notices added by parallel work (`lib/workspace/studio_top_zone.dart`, `lib/workspace/workspace_view.dart`: `completateRimanentiErrori`, `studioNessunaCorrezione`) appear with their current text and were not reworded here.

## Removed notices

| File | Key | Old text | Why it goes |
|---|---|---|---|
| `lib/extras/gemini_page.dart` | gemKeyRemoved | Chiave rimossa | the key field is empty |
| `lib/extras/gemini_page.dart` | gemConsentRevoked | Consenso revocato | the switch shows it off |
| `lib/extras/gemini_page.dart` | gemModelSaved | Modello salvato | the picker shows the model |
| `lib/screens/bases_screen.dart` | baseImportatoCalibraloCirca20 | Icona base importata (W x H). Calibrala con una ventina di icone di esempio. | the base appears in the list |
| `lib/screens/pack/pb_screen_rows.dart` | pbIconaRipristinata | Icona precedente di $a ripristinata | the row shows the restored icon |
| `lib/screens/pack/pb_screen_rows.dart` | pbIconaAggiornata (toast only) | Icona di $a aggiornata nel pack | the row shows the new icon |
| `lib/screens/studio_screen.dart` | iconeImportate | $a icone importate | the Studio list grows |
| `lib/screens/pack/pb_screen_sheets.dart` | pbPackAperto | $n icone del pack aperte: modificale e premi Installa e applica per aggiornarlo | the builder shows the icons |
| `lib/workspace/shape_studio.dart` | shpApplied | Forma applicata | the sheet closes and the preview shows the shape |

The string keys stay in `source_it.dart` for the status lines that use them (`pbIconaAggiornata` is also a status line). The test `test/notifications_test.dart` fails if a removed key is passed to `showMsg` again.

## Android notifications

| Notification | Before | After |
|---|---|---|
| Batch finished (`Notifier.batchDone`) | title "N of M icons done" | title `N-Studio` (`notif_app_title`), text "N icons ready"; cancelled and failed keep a short line |
| Pack ready (`Notifier.packReady`) | "Pack ready to apply" + one sentence | "Pack ready" + "Tap to apply" |
| Auto-sync (`AutoSync.notifyChanges`) | "%d apps installed, updated or with a new icon" | "%d apps updated" |
| Processing progress (`ProcessingService`) | "Processing icons n/m", ongoing | unchanged: it is the only feedback while a batch runs |

The small icon `R.drawable.ic_stat_n` is unchanged.

## Tests

- `test/notifications_test.dart`: position and size at 360x780 and 411x900, text scale 1.0 and 1.3, light and dark. Checks: centred, narrower than 85%, no border, bottom at least 8 dp above the nav top, with and without the action bar; one line that shrinks to 80% then ellipsis; a new notice replaces the old; auto-dismiss at 2.2 s; animations off; live region; error lasts 5 s with Details only when there is a detail; a source scan that every notice key is at most 40 characters with no version number or the word "build"; removed keys are not passed to `showMsg`.
- `test/toasts_test.dart`: one notice at a time, timings, swipe, route change clears the notice.
