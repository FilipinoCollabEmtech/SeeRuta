# Seeruta — Audit findings & fix tracker

Source: 6 subagent audits (vulnerability, error, risk, storage, performance, Whisper) + GPS follow-up.
Status legend: `[ ]` open, `[~]` partial, `[x]` fixed, `[-]` deferred by operator.

## Fixed (this commit)
- [x] Two native MapLibre engines alive at once — Home map gated by `homeActive`
- [x] Researcher rebuilds full polyline per GPS fix — incremental GeoJsonSource + cumulative distance
- [x] MBTiles 1,063,924-row view — replaced with indexed 6,812-row table
- [x] Barangay bounds recomputed per feature per rebuild — cached on `Barangay` and `RoutePlan`
- [x] "Seen" tap triggers two rebuilds — removed duplicate call
- [x] All comments stripped from `lib/` (48 files) — analyzer clean
- [x] Undeclared assets `landmarks.csv` + `jeepney_routes.json` — declared in `pubspec.yaml`
- [x] Unawaited `setSeen` future in barangay list
- [x] `http.post` with no timeout — 15 s timeout added
- [x] `setState` after await without `mounted` — guards in `code_scan_page.dart`, `researcher_page.dart`
- [x] `TextEditingController` leak in `_promptNote` — disposed via `whenComplete`
- [x] Search spinner spins forever on no-match — synchronous search, spinner removed
- [x] Admin "barangay labels" toggle inert — wired to symbol creation + change listener
- [x] Possible double controller disposal — removed forced `_controller.dispose()`
- [x] Displayed version drift — single `kAppVersion` constant in `main.dart`

## Deferred by operator
- [-] Zoom clamps on Barangays/Researcher — operator wants freedom to zoom

## Out of scope (teammate owns voice/TTS)
- Voice assistant VAD auto-stop race (`home_page.dart:269-298`)
- Assistant decode timeout on slow hardware
- Whisper model / KWS / TTS changes
- GPS accuracy & lifecycle

## Security (vulnerability-scanner — detailed report lost to ECONNRESET)
- [ ] HIGH: debug signing fallback
- [ ] MEDIUM: backup exposure
- [ ] MEDIUM: plaintext transcript/note storage
- Need to re-run this audit; only headline findings survived.

## Errors & logic (error-auditor) — remaining
- [ ] Admin "polygons" and "route line" toggles inert (`barangay_route_page.dart:22-24`) — declared but never read
- [ ] `_rideLeg` ignores `from`/`to` (`route_planner.dart:139-144`) — needs polyline slicing; no UI caller yet
- [ ] Dropdown `initialValue` null at build (`researcher_page.dart:342`)
- [ ] Confidence margin only for rank 0 — needs decision (`route_matcher.dart:206-213`)

## Risk / future problems (risk-forecaster) — remaining
- [ ] Three version schemes (MBTiles constant / glyph copy-if-absent / DB user_version) + style.json rewritten each launch
- [ ] `maxzoom: 14` hardcoded in 5 places
- [ ] Dead flutter_map stack beside MapLibre; unused deps in pubspec
- [ ] First-run memory pressure (JSON on UI isolate, whole MBTiles into memory, Whisper kept loaded)
- [ ] Barangay GeoJSON (1,203 features) reparsed on every tab revisit
- [ ] Annotation churn on every waypoint; tap ray-casts 1,203 polygons
- [ ] Silent route-source fallback (`route_database.dart:72-79`)
- [ ] `home_page.dart:683` version literal still separate from `kAppVersion` (separate library)
- [ ] Apps Script upload is a stub (`admin_page.dart:76-80,428-446`)
- [ ] OCR engine not persisted (`ocr_settings.dart:22-23`)
- [ ] Engine-switch race in scanner (`code_scan_page.dart:115-130,203-320`)
- [ ] `RoutePlanner` O(n²) once UI wires it in

## Storage (storage-optimizer) — remaining
- [ ] Root dev artifacts ~779 KB unreferenced — confirm before delete
- [ ] `logs.zip` + `logs_clean.zip` near-duplicates (121 KB) — inspect before delete
- [ ] Whisper model copy no hash/version check — stale 32 MB after replacement
- [ ] MBTiles version bump strands ~39 MB — no cleanup path
- [ ] `routes.db` temp copy on every fallback launch

## Performance (performance-optimizer) — remaining
- [ ] Tap hit-testing scans every barangay ring (`barangay_route_page.dart:417-438`)
- [ ] Every camera frame rebuilds Flutter overlays (`cebu_map_view.dart:156-171`)
- [ ] Cold start sync JSON decode + fixed 3 s splash (`main.dart:65,105-138`)
- [ ] Scanner frame work on UI isolate (`code_scan_page.dart:203-230,524-603`)
- [ ] RouteDatabase full temp copy + N+1 stop queries
- [ ] 288² PNG encode at style load (`cebu_map_view.dart:218,466-488`)
- [ ] Per-layer awaited visibility calls (`cebu_map_view.dart:255-283`)
- [ ] Per-keystroke whole-page `setState` (`home_page.dart:436-459`)
- [ ] Dead flutter_map files mislead profiling

## Verification
- `flutter analyze` — No issues found.
- Single squashed commit at the end.
