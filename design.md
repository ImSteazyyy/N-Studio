# N-Studio (Icon Formatter) — Design Specification (`design.md`)

> Comprehensive UI/UX specification and design system reference for **N-Studio**, a Nothing OS–inspired icon pack creator, batch icon editor, and home-screen widget builder for Android and Windows.

---

## 1. Visual Identity & Design Philosophy

- **Aesthetic Direction**: Industrial-minimalist **Nothing OS** style — flat layered surfaces, crisp contrast, generous negative space, tactile pill controls, zero decorative clutter, and a single restrained brand accent.
- **Surface Hierarchy**: No heavy drop shadows on standard cards; depth is communicated through surface luminance steps (`page` -> `card` -> `raised` -> `control`) and frosted translucent floating bars (`NavPill`).
- **Dark-First AMOLED**: Pure `#000000` canvas in Dark Mode with `#141414` cards; crisp `#F2F2F2` canvas in Light Mode with `#FCFCFC` cards.

---

## 2. Design Tokens

Source of truth in code: `icon_formatter/lib/app/design_tokens.dart`.

### 2.1 Color Palette

| Token | Dark Mode (AMOLED) | Light Mode | Role |
|---|---|---|---|
| `page` | `#000000` | `#F2F2F2` | Main screen background |
| `card` | `#141414` | `#FCFCFC` | Cards, sheets, tiles, inputs, chips |
| `raised` | `#1C1C1C` | `#E9E9E9` | Raised controls, snack bars, menus |
| `control` | `#292929` | `#E3E3E3` | Darker control surface / glass pills |
| `tertiary` | `#323232` | `#C8C8C8` | Active filter / done step fill |
| `overlay` | `#1C1C1F` | `#F7F7F9` | Dialogs, sheets, and menu tint base |
| `navPill` | `rgba(46,46,46,0.55)` | `rgba(255,255,255,0.60)` | Floating translucent bottom nav bar |
| `text` | `#F2F2F2` | `#1C1C1C` | Primary text |
| `text2` | `#C8C8C8` | `#484848` | Secondary text |
| `text3` | `#929292` | `#6E6E6E` | Tertiary text / hints / section labels |
| `fg` / `onFg` | `#FFFFFF` / `#111114` | `#111114` / `#FFFFFF` | Foreground icons and inverse labels |
| `on` / `onOn` | `#F2F2F2` / `#000000` | `#1C1C1C` / `#FFFFFF` | Active pill / switch track & label |
| `accentRed` | `#D71921` | `#D71921` | **Single brand accent** (Nothing Red) |
| `ok` | `#8FB07A` | `#3E7A2B` | Success / confident match |
| `warn` | `#D6B25E` | `#8C6A10` | Warning / review needed |
| `danger` | `#D07A6A` | `#B23A2B` | Error / destructive action |
| `info` | `#6FA8FF` | `#2B63C4` | Informational status |

### 2.2 Typography (`AppType` & `UiText`)

- **Display Page Headers (`32px`)**: `InstrumentSerif` (regular, `-0.3` letter spacing, `1.05` line height), or optional **`Doto`** dot-matrix display font when enabled in Appearance settings.
- **Page Title Fallback (`30px`)**: Bold (`w800`, `-0.9` letter spacing).
- **Sheet / Section Title (`22px`)**: `w700`.
- **Body Large (`15px`) / Body (`14px`)**: Clean sans-serif (`Inter`), `1.45` line height for dialogs.
- **Label (`12px`)**: `w500`, `0.4` letter spacing for section headers (`text3`).
- **Caption (`11px`)**: Compact metadata and badges.

### 2.3 Spacing, Radii & Motion

- **Spacing (`AppSpace`)**: `xxs: 2`, `xs: 4`, `sm: 8`, `md: 12`, `lg: 16`, `xl: 24`, `xxl: 32` (dp).
- **Corner Radii (`AppRadius`)**: `xs: 6`, `sm: 10`, `md: 14`, `lg: 20`, `card: 24` (cards, tiles, settings groups, step cards, pack rows), `xl: 28` (modals).
- **Motion (`AppMotion`)**: `fast: 150ms`, `medium: 250ms`, `slow: 400ms`.
- **Glyph Glow (`AppGlow`)**: Optional subtle accent glow behind icons (`alpha: 0.28`, `blur: 22`, `spread: 2`).

---

## 3. Global Navigation Shell (`Shell`)

- **Floating Bottom Navigation (`NavPill`)**: Frosted-glass floating pill anchored at the bottom (`stackH`), slightly compacting when scrolling past `24px`. Content scrolls underneath it.
- **5 Top-Level Tabs** (horizontally swipeable via `PageView` on Android):
  1. **Studio** (`studio`) — Icon Workspace & Editor
  2. **Icons** (`builder`) — Unified Pack Builder & App Matcher
  3. **Widgets** (`widget`) — Custom Home-Screen Widget Hub & Editor
  4. **Extras** (`extras`) — Creative & Diagnostic Tools Hub
  5. **Settings** (`settings`) — Nested Preferences & System

---

## 4. Screen-by-Screen UI Architecture

### 4.1 Studio (`StudioScreen` / `WorkspaceView`)
Purpose: Import icons (installed phone apps, APK/ZIP icon packs, PNG/SVG files, or `.nip` projects), apply rendering modes (`Original Composition`, `Translucent / iOS 27 Glass`, `Presets` including `Plate Replace`), adjust geometry/cutouts, and send to Pack or export.

- **Header**: Large display title + compact action cluster (Import `+`, Undo/Redo, `.nip` Project menu, Help guide).
- **Top Control Zone**: Active style/preset selector pill + instant Dark/Light preview toggle + "Send to Pack" CTA.
- **Icon Grid (`WorkTile`)**: Responsive tile grid over a subtle checkerboard (`checkA`/`checkB`) displaying live processed previews, multi-select checkboxes when active, and clean status tooltips.
- **Empty State**: Guided drop-card inviting users to pick installed apps, import an existing icon pack, or load image files.
- **Inspector / Adjustment Sheet**: Grouped controls for Plate Shape, Glass/Opacity sliders, Scale & Padding, Background Removal (local U²-Net AI + manual mask editor), and Color/Tone adjustments.

### 4.2 Icons / Pack Builder (`PackBuilderScreen`)
Purpose: Match installed Android apps against themed icons, review match confidence, fill missing icons, preview on a simulated launcher home screen, and build/install the icon pack APK (including direct apply via Shizuku on Nothing OS).

- **Header**: `LargeHeader` + Guide button (`pb-header-guide`) + collapsible `SlimProgressCard` during batch runs.
- **Guided 3-Step Flow (`StepCard`)**:
  - **Step 1 — Catalog & Coverage**: Displays installed app coverage pill (`N / M` matched) with a one-tap filter for "Missing apps only".
  - **Step 2 — Style & Matching**: Shows active pack style/preset and triggers matching/generation.
  - **Step 3 — Build & Apply**: Primary CTA to export APK/ZIP or apply directly via Shizuku, alongside a "Home Preview" launcher mockup button.
- **Search & State Filters**: Search by app name or package, plus status pills for *Review*, *Doubtful*, *Confident*, *Missing*, and *Excluded*.
- **App Rows & Multi-Select**: Before/after icon pairs with confidence state, quick actions (swap, manual cutout edit, exclude), and batch selection toolbar.

### 4.3 Widgets (`CwHomePage` / `CwEditorPage`)
Purpose: Create, customize, and pin custom home-screen widgets in Nothing OS style.

- **Hub View**: `LargeHeader` + `+ New Widget` action; sections for *My Widgets* (live preview cards), *Built-in Widgets* (Pack Status, Quick Apps), and *Starter Templates*.
- **Editor View**: Top interactive widget canvas with grid snapping; bottom tabbed inspector dock (Layers, Position/Size, Typography, Colors, Data bindings).

### 4.4 Extras (`ExtrasHubScreen`)
Purpose: Secondary creative, diagnostic, and sharing utilities grouped into 3 sections (`_HubCard` with monochrome + `#D71921` vector art):
- **Create**:
  - *Wallpaper Generator* (`kNothingWallpaperPalette`: black, red `#D71921`, charcoal `#121214`, white, dark/light grey)
  - *AI Icon Generator* (optional, gated by user-supplied Gemini API key)
- **Tools**:
  - *Smart Dock* previewer (Pro)
  - *Pack Inspector* (diagnostics)
  - *App Suggester*
  - *Shape Studio* (custom squircle/polygon/star/flower plate geometry editor)
- **Share**:
  - *QR Code Pack Share* (Pro)

### 4.5 Settings (`SettingsScreen`)
Purpose: Nested navigator keeping the bottom `NavPill` visible, starting with a Profile / Pro banner and a **2-column category grid**:
1. **Appearance**: Theme (Dark/Light/System), Doto dot-matrix titles, Animations, Glyph Glow, Nav Pill size.
2. **Processing**: Cutout engine, U²-Net local AI toggle, processing options.
3. **Base Icons**: Manage base icon templates.
4. **Pack Cleanup**: Cache, ignored apps, calendar icon refresh.
5. **Export**: APK signing, dual Light/Dark pack variants, `.nip` project backup.
6. **System**: Developer mode, Shizuku diagnostics, What's New, Legal.

---

## 5. UX Modernization Priorities

1. **Progressive Disclosure**: Reduce top-bar density in Studio and Pack Builder by surfacing only primary actions and moving fine-grained sliders into clean, scannable sheets.
2. **Clear Studio -> Icons Mental Model**: Visually link *Studio* (crafting/editing icons) with *Icons* (assembling & applying the phone's icon pack).
3. **Bento & Pill Consistency**: Unify card padding (`16–24px`), `24px` radii, and `#D71921` red accents across all 5 tabs so every screen feels part of one cohesive Nothing OS–native product.
