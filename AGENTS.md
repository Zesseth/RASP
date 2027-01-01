# AGENTS.md

Guidance for AI coding agents (GitHub Copilot CLI and similar) working in this repository.

## Project classification

**Henkilökohtainen projekti.** Sijaitsee polussa `C:\Repos\Omat\RASP`, ei Zuren työprojekti. Zuren default-käytäntöjä (Zure-group org, AI-development-defaults wiki, asiakas-NDA) ei sovelleta.

- GitHub-org: `Zesseth` (käyttäjän henkilökohtainen)
- Lisenssi: ks. `LICENSE` (public repo)
- Kieli: kaikki koodi, kommentit, commitit, issuet, PR:t ja dokumentaatio **englanniksi** (public repo). Tämä AGENTS.md on poikkeus — agent-ohjeet suomeksi.

## Project Overview

RASP (Reaper Archiving System Project) is a Lua ReaScript plugin for the Reaper DAW. It provides automatic project versioning and local archiving. No build step — Lua is interpreted directly by Reaper.

**Installation**: Copy the `RASP/` folder to Reaper's `Scripts/` directory, then load `RASP.lua` via Reaper's Actions menu.

## Architecture

```
RASP.lua                    # Entry point: loads modules, runs reaper.defer() main loop
modules/
  config.lua                # Settings persistence via Reaper's ExtState API
  gui.lua                   # Dockable UI using Reaper's gfx rendering API
  versioning.lua            # Version number parsing, next-version calculation, file copying
  file_operations.lua       # File/directory ops for Linux (cp, rm via os.execute)
  archiving.lua             # Find/move old versioned folders to archive destination
```

**Data flow**: `RASP.lua` polls GUI state each defer cycle → dispatches to versioning or archiving modules → those call `file_operations` for disk work → `config` is read/written at any point.

**Settings persistence**: All user settings are stored in Reaper's ExtState under section `"RASP"`. There are no config files on disk.

## Key Design Patterns

- **Main loop**: Reaper plugins use `reaper.defer()` for a non-blocking event loop. The loop is in `RASP.lua` and re-registers itself each cycle.
- **File ops (Linux only)**: `file_operations.lua` provides a unified API using `cp -rL` (dereferences symlinks so archives stay self-contained) and `rm -rf` via `os.execute`. Windows is not supported — archiving requires shell commands unavailable on Windows. Always go through this module for file/directory operations.
- **Two versioning modes**:
  - *Native*: Opens Reaper's built-in Save As dialog (user controls the path).
  - *Auto*: Fully automated — pre-creates the version folder and calls `reaper.Main_SaveProjectEx(proj, path, 8)`. Option `&8` = "save the full project and set it as the new project filename" (a true Save As). The `&1`/`&2`/`&4` options are track-template flags (`&1` = save selected tracks as a track template, `&2` = include media with the template, `&4` = include envelopes) — passing `3` saved a track template to the `.rpp` path instead of a project (found in Copilot review, PR #21). No ReaScript option copies media into the project directory, so Auto mode saves the project file only and media references keep pointing at their current locations; use Native mode with "Copy all media into project directory" for self-contained version folders. The save is verified via file existence, mtime change, and the `<REAPER_PROJECT` header (track templates start with `<REAPER_TRACK_TEMPLATE`).
- **Safety**: Auto mode verifies the `.rpp` exists, changed, and starts with the `<REAPER_PROJECT` header after saving. Archiving never touches the currently open version or any folder containing a project open in another REAPER tab, skips source folders referenced by retained/open projects' `.rpp` files, keeps sources whose archived copy still references source paths, and materializes symlinks when copying. Destructive operations always show a confirmation dialog.
- **Version folder naming**: Projects are versioned by suffix on the folder name using a configurable prefix (default `_v`), digit count (default 3), and start number (default 1), e.g. `MyProject_v001/`.

## Reaper API Conventions

- `reaper.*` — core Reaper API functions
- `gfx.*` — immediate-mode graphics for the UI (gui.lua)
- `reaper.GetExtState` / `reaper.SetExtState` — persistent key-value storage
- `reaper.ShowMessageBox` — confirmation dialogs
- `reaper.GetProjectPath` / `reaper.GetProjectName` — current open project info

## Platform

- **Tuettu:** Linux (Debian), testattu Reaper v7.x:llä. Vaatii Reaper v6.0+.
- **Ei tuettu:** Windows — archiving käyttää `cp`/`rm` shell-komentoja joita ei ole Windowsissa.

## Current Development State

- **`master`** — stable release.
- **`V0.1_features`** — active branch, PR #21. Toteuttaa sekä v0.1- että v0.2-roadmap-featuret (UI, auto-versioning, increment, archiving, native/auto-tila, conflict handling). Issue #29 toteaa featurejen olevan tiedostetusti sekaisin samassa branchissa — molemmat mergetään masteriin yhdessä v0.2:na.
- **`V0.3_features`** — Backblaze B2 cloud archiving, ei aloitettu.

## Agent workflow säännöt

- **Git:**
  - `git add` (staging) ok automaattisesti.
  - `git commit` vasta käyttäjän eksplisiittisen vahvistuksen jälkeen — odota että käyttäjä on katsonut `git diff --staged`.
  - `git push` vain eksplisiittisestä pyynnöstä.
- **Ei AI-tekijyysmerkintöjä** commit-viesteihin, PR-kuvauksiin tai tuotettuun sisältöön. Kiellettyjä: `Co-authored-by: Copilot`, `Generated with ...`, `🤖 Generated with ...` ja vastaavat. Jos commit-pohja ehdottaa niitä, poista ennen commitia.
- **Destruktiiviset operaatiot** (poisto, force-push, hard reset remoteen menossa, salaisuuksien paljastaminen) vaativat aina eksplisiittisen luvan.
- **Konfliktit:** kun mergetään masteria, tarkista että roadmap ja dokumentaatio ovat linjassa toteutettujen featurejen kanssa.
- **PR:t ovat AINA draft-tilassa.** Luo PR komennolla `gh pr create --draft ...`.
  ÄLÄ KOSKAAN merkitse PR:ää "Ready for review" -tilaan ilman käyttäjän
  nimenomaista, PR-kohtaista lupaa. Syy: GitHub Copilot katselmoi automaattisesti
  kaikki ei-draft PR:t, ja käyttäjä haluaa itse hallita sen vaiheen. Draft-PR:itä
  Copilot ei käsittele. Jos käyttäjä pyytää merkitsemään PR:n valmiiksi,
  varmista ensin: "Tämä käynnistää Copilotin automaattisen katselmoinnin — varmistatko?"

### READY-PR:hen EI pieniä pusheja (Review new pushes on päällä)

Jokainen push **ready**-PR:ään laukaisee UUDEN Copilot-review'n ja kuluttaa
AI creditejä (ruleseteissä review_on_push=true). Työnkulku:

1. **Feature-branchit ja draft-PR:t:** pushaa vapaasti pienissä erissä — niistä
   EI tule review'ta (review_draft_pull_requests=false).
2. **Ready-PR:t (review-vaiheessa):** ODOTA että Copilot-review valmistuu,
   kerää KAIKKI korjaukset ja pushaa ne YHTENÄ koostettuna eränä. Älä pushaa
   korjaus kerrallaan ready-PR:ään.
3. **Jos pieniä muutoksia on pakko tehdä ready-PR:ään:** pyydä käyttäjää
   palauttamaan PR draft-tilaan työn ajaksi — draftissa pushit eivät laukaise
   review'ta. Huom: draft→ready-siirtymä itse laukaisee uuden review'n, joten
   kierto maksaa yhden review'n — käytä harkiten.
