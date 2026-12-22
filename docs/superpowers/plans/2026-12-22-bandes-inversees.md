# Bandes inversées — plan (PR 1)

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** dans la chronologie, bande de la caméra en haut, bande « toutes les caméras » en dessous.

**Architecture:** seul `TimelineBands` change : positions peintes et zones de toucher. Le comportement suit la bande, pas la position.

**Tech Stack:** Flutter, `flutter_test`.

**Spec:** `docs/superpowers/specs/2026-12-22-vue-camera-ds-cam-design.md` (§ 2, PR 1).

## Global Constraints

- Hauteurs inchangées : `cameraHeight = 54`, `gap = 6`, `allHeight = 34`, `ticksHeight = 18` ; `height` inchangé.
- Aucun texte nouveau (bilingue déjà couvert).
- `./tool/check.sh` avant push ; commit `git commit -s`, Conventional Commits.

## Review Focus

- Toucher l'espace entre les deux bandes : doit viser une heure, comme aujourd'hui.
- Toucher la bande générale loin de tout passage : doit viser cette heure (repli existant).
- Toucher les graduations : rien.

---

### Task 1: Inverser les bandes

**Files:**
- Modify: `app/lib/features/timeline/timeline_bands.dart` (doc de classe, `onTapUp`, `_BandsPainter.paint`)
- Test: `app/test/features/timeline_test.dart` (nouveau groupe `TimelineBands`)

**Interfaces:** aucune nouvelle ; constantes publiques inchangées. Nouvelle constante `static const allTop = cameraHeight + gap;` utilisée par la peinture et le toucher.

- [ ] **Step 1 : tests qui échouent** — groupe `TimelineBands`, données chargées (`TimelineData` + `_FakeRecordings`, un passage sur `cam_b` à `_now − 30 min`, `ensure` puis attente), largeur 328, `span` 1 h, `playhead` = `_now − 30 min` :
  - `tapping the top band picks the time, not a passage` : toucher (x centre, y = `cameraHeight / 2`) → `onTime` appelé, `onPassage` non.
  - `tapping the lower band picks the nearest passage` : toucher (x du passage, y = `allTop + allHeight / 2`) → `onPassage` avec la caméra `cam_b`.
  - `the lower band away from passages and the gap pick a time` : y = `allTop + allHeight / 2` à x loin du passage → `onTime` ; y = `cameraHeight + gap / 2` → `onTime`.
  - `the ticks do nothing` : y = `height − ticksHeight / 2` → ni l'un ni l'autre.
- [ ] **Step 2 :** `cd app && flutter test test/features/timeline_test.dart --name TimelineBands` → échec (positions inversées).
- [ ] **Step 3 :** peinture : bande caméra à 0, bande générale à `allTop`, graduations à `allTop + allHeight`. Toucher : si `y` dans [`allTop`, `allTop + allHeight`] → passage le plus proche, sinon repli heure ; heure pour tout `y < allTop + allHeight`. Doc de classe mise à jour.
- [ ] **Step 4 :** tests du fichier entiers → verts.
- [ ] **Step 5 :** commit `feat(timeline): camera band on top, every camera below`.

### Task 2: Documentation et PR

- [ ] Note dans `docs/maquettes.html` ? Non : l'écran 4 sera revu en PR 3 avec la décision 0006. Ici seulement le spec et ce plan dans la PR.
- [ ] `./tool/check.sh` vert, push, PR vers `main`, fusion dès CI verte (pas d'étiquette : PR 3 publiera la version).
