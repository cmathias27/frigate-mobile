# Outils du direct dans la chronologie — plan (PR 2)

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** la chronologie gagne tout ce que fait le plein écran (photo du direct, son, Parler, PTZ, qualité, glisser, zoom, plein écran) ; la grille ouvre encore l'ancien plein écran.

**Architecture:** la logique de direct de `CameraFullScreen` (images, vidéo, flux, repli, Parler, PTZ, photo) passe dans un `LiveController` (`ChangeNotifier`) partagé. `CameraFullScreen` et `LivePane` deviennent des vues de ce contrôleur : leurs tests existants (`test/features/live_test.dart`, `ptz_test.dart`) prouvent l'extraction sans rien changer. La chronologie crée son propre contrôleur en direct et ajoute une barre d'outils.

**Tech Stack:** Flutter, `flutter_test`.

**Spec:** `docs/superpowers/specs/2026-12-22-vue-camera-ds-cam-design.md` (§ 3 à 6, PR 2).

## Global Constraints

- Décision 0002 : chaque bouton suit les capacités (`camera.talk`, `camera.ptz`, `liveStreams.length`, `video.hasAudio`) et les réglages (`talkAllowed`, `liveMode`, `LiveQuality`).
- Aucun texte en dur ; réutiliser `livePhoto`, `liveSound*`, `liveTalk*`, `liveQuality`, `liveStream*`, `ptz*`, `liveFullScreen`, `timelineClip`, `timelinePhoto`, `timelineSpeed`. Nouvelle clé seulement si un texte manque (fr + en).
- Rien ne déborde à 360 dp de large.
- Son coupé à l'ouverture (`LiveDefaults`), micro ouvert seulement en touchant Parler.
- `./tool/check.sh` avant push ; commits `git commit -s`.

## Review Focus

- Changer de caméra (menu, glisser, préc./suiv.) pendant Parler : micro fermé, pavé PTZ fermé, nouvelle caméra sans Parler.
- Passer du direct à un enregistrement (glisser la bande, préc.) : contrôleur du direct fermé (aucune connexion WebRTC restante), pavé PTZ fermé.
- Application en arrière-plan pendant le direct : images et vidéo arrêtées, reprises au retour.
- Plein écran puis retour (⛶ ou rotation) : un seul contrôleur, flux changé seulement en qualité `auto`, jamais pendant Parler ni après un choix manuel.
- Caméra sans flux go2rtc (`liveStreams` vide) : images seulement, ni son, ni Parler, ni Qualité.

---

### Task 1: `LiveController`

**Files:**
- Create: `app/lib/features/live/live_controller.dart`
- Modify: `app/lib/features/live/live_pane.dart` (`LiveSource` + `LivePane` devient une vue du contrôleur)
- Modify: `app/lib/features/live/camera_full_screen.dart` (garde son écran, délègue au contrôleur)
- Test: `app/test/features/live_controller_test.dart` ; `live_test.dart` et `ptz_test.dart` inchangés et verts

**Interfaces (produites) :**
- `LiveSource` gagne `final bool Function(String camera)? talkAllowed;` et `final PtzSource? ptz;` (défaut `null`).
- `class LiveController extends ChangeNotifier`
  - `LiveController({required CameraCapabilities camera, required LiveSource source, required bool lightStreamFirst, Duration interval = LiveDefaults.fullScreenInterval})`
  - `CameraCapabilities get camera`, `CameraFeed? get feed`, `LiveVideo? get video`, `int get stream`, `bool get playing`, `bool get videoOnly`, `bool get talkShown`, `bool get talking`, `bool get talkBusy`, `bool get manualStream`, `PtzInfo? get ptzInfo`
  - `void open()`, `void close()` (le propriétaire les appelle, y compris au cycle de vie de l'application)
  - `void retryVideo()`, `void selectStream(int index)` (choix manuel → `manualStream = true`), `void toggleTalk()`
  - `void preferLight(bool light)` : passe au flux léger (dernier) ou principal (0) seulement si `!manualStream && !talking && !video.withTalk`
  - `Future<Uint8List> capture()` : image vidéo, sinon `source.fetch(camera)`
  - `ValueChanged<LiveTalkProblem>? onTalkProblem` (`enum LiveTalkProblem { microphone, refused }`), dit une fois par vidéo
  - `VoidCallback? onPtzFailed` relayé au pavé
- Comportements repris tels quels de `CameraFullScreen` : repli de flux une fois chacun (`tryOtherStreams`), images tant que la vidéo ne joue pas sauf `videoOnly`, Parler rouvre sur `talkStream`, changement de flux coupe Parler, info PTZ lue une fois par contrôleur (échec → pas de PTZ).

- [ ] **Step 1 : tests du contrôleur qui échouent** (`_FakeVideo` et `_pixel` déplacés de `live_test.dart` vers `app/test/support/fake_live.dart`, partagés par les trois fichiers) :
  - `opens on the light stream when asked, the main one otherwise`
  - `a failed stream hands over to the next one once, then images`
  - `talk reopens the talk stream with the microphone; another stream stops it`
  - `preferLight switches streams, but not after a manual choice nor while talking`
  - `capture takes the video frame, otherwise the latest image`
  - `a refused microphone is told once per video`
- [ ] **Step 2 :** `cd app && flutter test test/features/live_controller_test.dart` → échec (fichier absent).
- [ ] **Step 3 :** écrire `LiveController` en déplaçant le code de `_CameraFullScreenState` ; `CameraFullScreen` crée un contrôleur par caméra affichée et écoute ; `LivePane` reçoit `LiveController controller` au lieu de `camera` + `source` et ne fait plus qu'afficher (vidéo, images, `VideoWaiting`).
- [ ] **Step 4 :** `flutter test test/features/live_controller_test.dart test/features/live_test.dart test/features/ptz_test.dart test/features/timeline_test.dart` → vert (adapter seulement l'appel `LivePane(...)` des tests).
- [ ] **Step 5 :** commit `refactor(live): one live controller for the full screen and the timeline`.

### Task 2: barre d'outils sous la vidéo

**Files:**
- Create: `app/lib/features/timeline/camera_toolbar.dart`
- Modify: `app/lib/features/timeline/timeline_screen.dart`, `app/lib/app/home_shell.dart`
- Test: `app/test/features/timeline_test.dart`

**Interfaces :**
- Consomme : `LiveController` (Task 1).
- `TimelineScreen` gagne `final PhotoActions photoActions;` (défaut `DevicePhotoActions()`, comme `CameraFullScreen`), `final LiveQuality quality;` (défaut `LiveQuality.auto`) ; `LiveSource.lightStreamFirst` n'est plus lu par la chronologie (le contrôleur reçoit `quality != LiveQuality.high` dans la vue).
- `class CameraToolbar extends StatelessWidget` : `CameraToolbar({required List<Widget> children})`, rangée défilante horizontale si trop large ; `class ToolbarButton` : `ToolbarButton({required IconData icon, required String tooltip, bool active = false, bool busy = false, VoidCallback? onPressed})`.
- Le direct de la chronologie utilise un `LiveController` créé par l'écran à l'entrée en direct, fermé à la sortie, rouvert au retour au premier plan.

- [ ] **Step 1 : tests qui échouent** (pompés à 360 × 800) :
  - `live toolbar: photo, sound, talk, quality, full screen` (caméra `talk: true`, 2 flux, vidéo avec son) → infobulles `Photo`, `Activer le son`, `Parler`, `Qualité`, `Plein écran` présentes ; pas `Extrait`.
  - `recording toolbar: photo, clip, speed, full screen` → `Photo`, `Extrait`, `Vitesse` présents ; ni `Parler` ni `Qualité` ; plus de `OutlinedButton` Extrait / Photo en bas.
  - `no talk nor quality without the capability or the setting`.
  - `talk from the timeline opens the microphone` (le `_FakeVideo` reçoit `talk: true`).
  - `nothing overflows at 360 dp` (aucune exception de débordement, `tester.takeException()` nul).
- [ ] **Step 2 :** lancer ces tests → échec.
- [ ] **Step 3 :** barre sous la vidéo (avant `_cameraRow`) ; vitesse = `PopupMenuButton` dans la barre ; suppression des boutons Extrait / Photo du bas et du menu de vitesse de la rangée de zoom ; avertissements Parler et PTZ en `SnackBar` (textes existants) ; `home_shell.dart` passe `talkAllowed`, `ptz` et `quality` à la chronologie.
- [ ] **Step 4 :** fichier de tests entier → vert.
- [ ] **Step 5 :** commit `feat(timeline): toolbar under the video, live tools included`.

### Task 3: PTZ à la place des bandes

**Files:** `timeline_screen.dart` ; test `timeline_test.dart`.

- [ ] **Step 1 : tests qui échouent :** `the PTZ pad replaces the bands until closed` (bouton PTZ → `PtzPad` présent, `TimelineBands` absent ; second appui → l'inverse) ; `going to a recording closes the PTZ pad`.
- [ ] **Step 2 :** échec constaté.
- [ ] **Step 3 :** bouton PTZ dans la barre quand `controller.ptzInfo?.any == true` ; pavé à la place des bandes et des boutons de lecture ; fermé par `_stopLive` et au changement de caméra.
- [ ] **Step 4 :** vert. **Step 5 :** commit `feat(timeline): pan, tilt and zoom from the timeline`.

### Task 4: glisser d'une caméra à l'autre, zoom

**Files:** `timeline_screen.dart` ; test `timeline_test.dart`.

- [ ] **Step 1 : tests qui échouent :**
  - `swiping the video live opens the next camera live` (glisser −300 px sur la vidéo → `_camera` suivant, toujours en direct).
  - `swiping a recording opens the next camera at the same time` (`player.opened.last` = caméra suivante, même heure).
  - `dragging the bands does not change camera`.
- [ ] **Step 2 :** échec constaté.
- [ ] **Step 3 :** `PageView` sur la zone vidéo seulement, page = index de `widget.cameras` ; `InteractiveViewer` (zoom 1–4, glisser rendu au `PageView` à l'échelle 1, comme `CameraFullScreen`) ; changement de page → `_selectCamera(c, at: _live ? null : _playhead)` en gardant le direct.
- [ ] **Step 4 :** vert. **Step 5 :** commit `feat(timeline): swipe to the next camera, pinch to zoom`.

### Task 5: plein écran

**Files:** `timeline_screen.dart`, `home_shell.dart` ; test `timeline_test.dart`.

**Interfaces :** `TimelineScreen` gagne `final ValueChanged<bool>? onFullScreen;` ; `HomeShell` masque sa barre du haut et sa barre d'onglets tant qu'il reçoit `true`.

- [ ] **Step 1 : tests qui échouent :**
  - `full screen button: video only, a tap shows the controls` (⛶ → `TimelineBands` absent ; toucher la vidéo → barre d'outils, boutons de lecture et bande visibles par-dessus ; `onFullScreen(true)` reçu).
  - `phone turned: full screen, back upright: not` (`debugDefaultTargetPlatformOverride = TargetPlatform.android`, surface 800 × 360 puis 360 × 800).
  - `tablet or Windows turned: no automatic full screen` (1280 × 800 Android ; 800 × 360 Windows).
  - `auto quality: light stream in the view, main one in full screen, kept while talking`.
- [ ] **Step 2 :** échec constaté.
- [ ] **Step 3 :** état `_fullScreen` ; bascule à chaque changement d'orientation seulement si Android et `MediaQuery.sizeOf(context).shortestSide < 600` ; `SystemUiMode.immersiveSticky` en plein écran, `edgeToEdge` à la sortie et au `dispose` ; en qualité `auto`, `controller.preferLight(!_fullScreen)`.
- [ ] **Step 4 :** vert. **Step 5 :** commit `feat(timeline): full screen, by button or by turning the phone`.

### Task 6: finition et PR

- [ ] `docs/ROADBOOK.md` : rien à cocher ici (la vue d'une caméra sera cochée en PR 3).
- [ ] `./tool/check.sh` vert ; relecture par un agent `opus` du diff `main...` avant fusion ; push, PR vers `main`, fusion dès CI verte ; pas d'étiquette.
