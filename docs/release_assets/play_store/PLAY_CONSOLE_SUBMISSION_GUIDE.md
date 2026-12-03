# Google Play Console Submission Guide — N-Studio 1.0.0

Checklist e testi pronti per pubblicare **N-Studio (`com.nstudio.app`) v1.0.0** su Google Play Console.

---

## 1. File pronti in questa cartella (`docs/release_assets/play_store/`)

| File | Uso su Play Console | Specifiche verificate |
|---|---|---|
| `N-Studio-1.0.0-release.aab` | App Bundle firmato (Release) | `com.nstudio.app`, `1.0.0+1`, 117.8 MB |
| `app-icon-512.png` | Icona app (Store Listing) | `512x512` PNG 32-bit, senza angoli pre-arrotondati |
| `feature-graphic-1024x500.png` | Immagine in primo piano (obbligatoria) | `1024x500` PNG 24-bit RGB (senza alpha) |
| `screenshots/01..06-*.png` | 6 Screenshot Telefono (9:16) | `1080x1920` PNG 24-bit RGB (senza alpha) |
| `nstudio-1.0-trailer-9x16.mp4` | Video promo 9:16 (da caricare su YouTube se usato nello store) | `1080x1920`, 30 fps, 16s |
| `PLAY_STORE_LISTING.md` | Titolo, descrizione breve e completa (EN + IT) | Rispetta i limiti 30 / 80 / 4000 caratteri |
| `../../legal/PRIVACY_POLICY.md` | Privacy Policy (anche integrata in-app) | Da pubblicare via HTTPS (es. GitHub Pages) |
| `../../legal/TERMS_OF_SERVICE.md` | Termini di Servizio (anche integrati in-app) | Da pubblicare via HTTPS (es. GitHub Pages) |

---

## 2. Regola Account Personale (Closed Testing obbligatorio)
Per i nuovi account sviluppatore personali su Google Play Console:
1. Carica `N-Studio-1.0.0-release.aab` prima su **Testing > Closed testing** (non direttamente su Production).
2. Aggiungi almeno **12 tester** con opt-in attivo per **14 giorni consecutivi**.
3. Al termine dei 14 giorni, richiedi l'accesso a **Production** dalla dashboard.

---

## 3. Configurazione Pagamento In-App (`N-Studio Pro`)
Nell'app l'acquisto Pro usa Google Play Billing con ID prodotto esatto **`nstudio_pro`**:
1. Vai su **Monetize with Play > Products > In-app products > Create product**.
2. **Product ID**: `nstudio_pro` *(non modificarlo)*.
3. **Name**: `N-Studio Pro`
4. **Description**: `Unlock Shape Studio, .nip project export/import, Smart Dock, Pro wallpaper styles and Custom Widget Studio.`
5. **Price**: imposta il prezzo una tantum desiderato (es. `€4.99` o `€3.99`) e clicca **Save** + **Activate**.
*(Nota: finché il prodotto non è attivo in Play Console e testato su traccia Closed/Internal con account tester di licenza, il pulsante di acquisto mostra lo stato di non disponibilità store).*

---

## 4. App Content & Dichiarazioni Obbligatorie

### A. Privacy Policy
- URL pubblico già attivo su GitHub Pages: `https://imsteazyyy.github.io/n-studio-legal/privacy.html`
- Termini di Servizio: `https://imsteazyyy.github.io/n-studio-legal/terms.html`

### B. App Access
- Seleziona **"All functionality in my app is available without any access restrictions"** (nessun login richiesto).

### C. Ads
- Seleziona **"No, my app does not contain ads"**.

### D. Content Rating (IARC)
- Categoria: **Utility, Productivity, Communication, or Other**
- Rispondi **No** a violenza, contenuti sessuali, gioco d'azzardo, linguaggio volgare, condivisione dati utente pubblici.
- Risultato atteso: **PEGI 3 / Everyone**.

### E. Target Audience
- Seleziona fascia **13–15, 16–17, 18 and over** (app di personalizzazione non rivolta a bambini).

### F. Data Safety (`Sicurezza dei dati`)
- **Does your app collect or share any of the required user data types?** -> **No**
  - Motivo: elaborazione icone, ritagli U²-Net, generazione pack APK e wallpaper avvengono **100% in locale sul dispositivo**.
  - L'eventuale generazione IA usa una chiave Gemini personale inserita dall'utente (cifrata localmente nel Keystore Android) inviando la sola richiesta testuale direttamente a Google Gemini.
  - I pagamenti Pro sono gestiti direttamente da Google Play Billing senza server proprietari né creazione account.
- **Account deletion**: Non applicabile (nessun account utente).

### G. Permessi sensibili (`QUERY_ALL_PACKAGES`)
In **App content > Sensitive permissions / Query All Packages**, usa questa motivazione in inglese:
> *N-Studio is an on-device icon studio and icon pack builder for Android and Nothing OS. It requests `QUERY_ALL_PACKAGES` solely to list installed launcher applications locally on the user's device so the user can match icons, customize their appearance, and build a local icon pack APK. The list of installed packages is processed exclusively on-device and is never transmitted to any server or third party.*
