# Final whole-branch review: Phase 2a "Grundriss-Optik"

Range: `238b937..f4af9dc` (6 commits, 20 files, +2452/−35), branch `claude/project-thread-u4vwo1`.
Reviewer: one pass over the whole diff plus the current source of every touched file. The 82-test suite was not re-run; it was reported green. Rendered PNGs in the scratchpad were checked by eye.

## Strengths

- **Clean layering.** The pure logic (`PlanGeometry`, `OpeningPlanner`, `Furniture`, `OpeningEditing`) has no SwiftUI dependency and is deterministic: rooms are sorted by key, and ties in `wallOrder` and furniture placement are stable. One `ArchitecturalRenderer` serves both the preview and the editor, as the plan asked.
- **The SwiftData change is additive and safe.** It adds a new `Opening` entity with defaults on every attribute, an optional cascade relationship `Variant.openings: [Opening]? = []`, and `openingsGenerated: Bool = false`. No renames and no non-optional attributes without defaults. Existing stores get a lightweight migration, and old variants have their openings created on first open. `Opening.self` is registered in the app container and in both test containers.
- **Variant lifecycle is handled throughout.** `duplicate` copies the openings (including floor and flag), `apply` deletes them and resets the flag, `regenerateOpenings` replaces rather than appends (tested), deleting a variant cascades, and `makeVariant` generates openings.
- **The planner terminates.** Every loop iteration either adds a door that grows the reachable set or breaks, so `while reachable.count < rooms.count` cannot spin. This holds even with duplicate keys.
- **Review Focus 1–5 are covered by tests**: gap tolerance, inner WC without a window, unreachable room, moved room leading to detached openings, and a tiny room. The rendered reference plan looks like a real architectural drawing.
- **Editing helpers are tested**: snap, clamp, the tap-to-add rules and the hint texts are in `OpeningEditingTests`.

## Issues

### Critical (must fix)

None.

### Important (should fix before merge)

**I1. Enclosed voids get walled and fitted with windows as if they were façades (walkthrough W2, functional, not just visual).**
- Code: `HausPlaner/Logic/Architecture/PlanGeometry.swift:88-98`. Every part of an edge that is not within 0.15 m of another room becomes `.exterior` with an outward normal. That includes edges facing a room 0.2–1.0 m away across a gap the engine left.
- Effect:
  - The renderer (`ArchitecturalRenderer.swift:49-56`) draws 0.30 m walls on both sides. For gaps up to about 0.3 m they merge into a solid black box; wider gaps leave a white sliver, because voids have no floor fill.
  - `OpeningPlanner.plan` (`OpeningPlanner.swift:72`, `exterior`) treats these walls as façades. It can put **windows into a 0.3–1 m shaft** (`:130`), and `pickEntranceRoom`/`entrance` (`:78-81`, `:190-205`) can even put the **front door** there if it is the hallway's longest "exterior" wall.
  - The "Ohne Fenster" hint is suppressed because a window was "found".
- Fix:
  1. In `WallBuilder.walls`, run a second pass over each exterior remainder with a larger search distance, for example `static let voidDepth: CGFloat = 1.0`. Reuse `overlap(e, side:, with:)` with a tolerance parameter. Split off the parts that face another room's opposite edge within `(tolerance, voidDepth]`, and mark them with a new field `var facesVoid: Bool = false` on `WallSegment` (a default keeps the memberwise init and the tests compiling).
  2. In `OpeningPlanner.plan:72`, use `let exterior = walls.filter { $0.kind == .exterior && !$0.facesVoid }`. That one line covers windows, the entrance and `pickEntranceRoom`.
  3. In the renderer, draw `facesVoid` walls at `interiorThickness` and fill the void (wall segment extruded along the normal up to the facing room) with a light grey or 45° hatch "Schacht". It then reads as intentional instead of a defect.

**I2. "KI-Entwurf" applied to the open variant leaves it without doors or windows until the editor is reopened.**
- Code: `VariantEditorView.swift:122-127` generates only in `.onAppear`. `AIExchangeView.adopt` → `Variant.apply` (`Models.swift:132-136`) deletes all openings and sets `openingsGenerated = false`. Then `dismiss()` closes a *sheet*, so the editor's `onAppear` does not fire again.
- Effect: the user sees a plan with no doors or windows and no hint (detached = 0). The planner hints (unreachable, ohne Fenster) are still computed fresh, so they appear without any visible cause.
- Fix: use `.sheet(isPresented: $showAI, onDismiss: generateOpeningsIfNeeded) { … }` at `VariantEditorView.swift:152`. Factor the onAppear check into `generateOpeningsIfNeeded()` (`if !(variant.rooms ?? []).isEmpty && !variant.openingsGenerated { regenerateOpenings() }`) and call it from both places.

**I3. The inspector can widen an opening past its wall, which makes it vanish and leaves it uneditable.**
- Code: `OpeningInspector.swift:18-20`. The Stepper range is a fixed 0.5–4.0. `setWidth` (`:61-69`) → `OpeningEditing.clampedAlong` (`OpeningEditing.swift:51`) centres the opening when `width > wall.length`, so it overhangs both wall ends.
- Effect: `detachedOpenings` now counts it, so `FloorPlanCanvas` drops it from `attached`. It is no longer drawn and has no handle, so it cannot be tapped, narrowed or deleted. The only remedy is "Neu setzen", which discards all of the user's edits.
- Fix: compute `let wall = OpeningEditing.wall(for: opening.spec, in: walls)` once in the inspector. Use the Stepper upper bound `min(OpeningEditing.maxWidth, (wall?.length ?? maxWidth))`, snapped down to the 0.05 grid, and apply the same clamp in `setWidth`. (Ledger minor "inspector width unbounded by wall", promoted.)

**I4. A front door is generated on the upper floor.**
- Code: `PlanDrawing.swift:56-59` calls `OpeningPlanner.plan` once per floor. The planner always adds an `.entrance` (`OpeningPlanner.swift:78-81`).
- Effect: every OG with rooms gets a "Haustür" on an outside wall, which a user sees as a door into thin air.
- Fix: add `includeEntrance: Bool = true` to `OpeningPlanner.plan`. Keep `entranceRoom` as the reachability start, but skip appending the entrance spec when it is false. Call it with `includeEntrance: floor == 0` from `regenerateOpenings` and from `openingHints`.

**I5. Preview labels are clipped in narrow rooms (walkthrough W1).**
- Code: `ArchitecturalRenderer.swift:199-208`. `fit()` clamps to a minimum of 8 pt. In a narrow room *both* the horizontal and the vertical size end up at exactly 8. The rotate condition `vertical > horizontal * 1.15` (`:208`) is then never true, which is exactly the case that needs rotation.
- Effect: the name is measured with unbounded width (`:219-220`) and drawn centred in a wall-inset clip (`:226`), so both ends are cut off.
- Arithmetic for the iPhone preview: about 28 pt/m, so the 1.5 m Speisekammer has ~27 pt available. "Speisekammer" in 8 pt semibold is ~55 pt wide, which produces "peisekamme".
- Fix:
  - Rotate when `nameWidth(8) > avail.width && avail.height > avail.width && nameWidth(vertical) <= avail.height` (or simply when the rotated box is wider).
  - If the name still does not fit, measure with a bounded width, `lines[0].measure(in: CGSize(width: boxW, height: .greatestFiniteMagnitude))`, and draw into a `boxW`-wide rect so `ResolvedText` wraps. Optionally allow a 6 pt floor for the area line.
  - Add a test that renders a 1.5 × 4 m "Speisekammer" at 28 pt/m and checks the chosen size and rotation. Extract the decision into a pure `labelLayout(name:avail:)` function so it can be tested without drawing.

**I6. The editor opens with the top of the plan cut off (walkthrough W4).**
- Code: `VariantEditorView.swift:49-72` and `FloorPlanCanvas.swift:98-108`. Two contributing causes; confirm which one in the simulator (about one minute).
  - (a) **Initial and resize anchoring.** The `OpeningHintBar` is filled in `onAppear` (`updateHints`), after the first layout. That shrinks the ScrollView viewport from the top after the initial offset is set. No `defaultScrollAnchor` is given.
    Fix: on the ScrollView, add `.defaultScrollAnchor(.topLeading, for: .initialOffset)` and `.defaultScrollAnchor(.topLeading, for: .sizeChanges)`. Both are available on iOS 18, the deployment target. Better: wrap the ScrollView in `ScrollViewReader`, put an invisible `Color.clear.frame(houseBounds × ppm).offset(…).id("house")` into `FloorPlanCanvas`, and call `proxy.scrollTo("house", anchor: .topLeading)` in `onAppear`.
  - (b) **Clipping at the plot edge.** `Project.envelopeX/Y` default to 0 and the engine places rooms at the envelope origin. The top and left exterior walls are centred on y = 0 / x = 0, so half of each wall (0.15 m) lies outside the `architecture()` Canvas frame, which starts at 0,0. Check whether the Canvas clips it.
    Fix: give that Canvas an outset of, say, 0.5 m. Use `.frame(width: size.width + 2*o*ppm, height: size.height + 2*o*ppm).offset(x: -o*ppm, y: -o*ppm)`, and prepend `CGAffineTransform(translationX: o*ppm, y: o*ppm)` to the scale transform. The 24 pt padding around the canvas keeps it visible.

### Minor

**M1. W5: opening drag inside the 2-axis ScrollView.** `FloorPlanCanvas.swift:228-250`.
- From the code, `OpeningHandle` uses the same pattern as the room drag (`PlanElement`, `:189-201`): `.onTapGesture` followed by `.gesture(DragGesture(minimumDistance: 4))` inside the same `ScrollView([.horizontal,.vertical])`. The room drag works on device in earlier phases. On iOS 18+, a child `.gesture` drag wins over the ScrollView pan when the touch starts on the child.
- So the walkthrough failure is most likely a simulator artefact: synthetic touches with too few intermediate move events register as a tap. The drag logic is sound:
  - start spec and wall are latched on the first change;
  - the translation is read in the named coordinate space, so it stays stable while the handle moves;
  - the position is clamped to the wall.
- Still worth hardening, cheap and robust:
  1. Replace both gestures with one `.highPriorityGesture(DragGesture(minimumDistance: 0, coordinateSpace: .named(FloorPlanCanvas.space)))`. In `onEnded`, treat translation under 4 pt as a tap (`onTap()`), otherwise end the drag. This removes the tap-versus-drag arbitration and makes the handle win over the scroll view's pan. Handles are at least 30 pt, so scrolling still works everywhere else.
  2. Optionally add `@State var draggingOpening` and `.scrollDisabled(draggingOpening)` on the ScrollView, passed down through a binding.
  3. Add a "Lage" stepper (±0.05 m along the wall, via `OpeningEditing.moved`) to `OpeningInspector`. It gives VoiceOver users and UI tests a deterministic way to move an opening.
- Verify with the simulator tool's `touch_path` (hold about 150 ms, then 15 or more samples at 16 ms), or on the iPhone (Task 6 Step 3).

**M2. A session-specific host path is committed in the tests.** `ArchitectureTests.swift:~520` writes to `/private/tmp/claude-501/s/318610125547/scratchpad/render`. Gate it behind `ProcessInfo.processInfo.environment["HAUSPLANER_RENDER_DIR"]` or remove it. Trivial, but it should not be merged.

**M3. W3: the "Zum Projekt" alert button only dismisses.** This bug predates the branch: `CandidatesView.swift:71-73` and `ProgramView.swift:40-45` are not changed in this range. The navigation pop is issued from inside the alert's own dismissal transaction and gets dropped.
- Fix: in the button, set `@State var returnRequested = true`. Then add `.onChange(of: adopted) { _, shown in if !shown && returnRequested { returnRequested = false; onAdopted() } }`, which runs after the alert is gone.
- Longer term: drive ProjectList → Project → Program → Candidates with a `NavigationPath` and pop by truncating it, instead of mixing view-based `NavigationLink` with `navigationDestination(isPresented:)` and `dismiss()`.

**M4. Tapping to add an opening can overlap an existing one.** `OpeningEditing.swift:98-102` checks only whether the tap point falls inside an existing opening. A tap 0.7 m from a 1.2 m window's centre adds a second window overlapping it by 0.5 m. Check interval overlap of the *resulting* spec instead. In the same function, the new door ignores the "wall ≥ width + 0.30" rule (`:112`).

**M5. A short hallway wall gives an entrance that is detached at once.** `OpeningPlanner.swift:197-205`: on a hallway whose longest exterior wall is shorter than 1.01 m, the 1.01 m entrance overhangs the wall. It is detached immediately and "Neu setzen" cannot fix it. Fall back to the next candidate room or wall that is at least 1.01 + 0.1 m long.

**M6. Hints go stale.** `VariantEditorView.swift:131-134, 159-162`: hints are recomputed only when position, size, programID or floor change, not when a room is renamed or its **type** changes. A type change alters the window need and the entrance room. Add a separate `.onChange(of: hintFingerprint)` that includes `name` and `type.rawValue`. Do not put them in `roomFingerprint`, which also clears the check result.

**M7. Heavy recompute on every drag tick.** Each room or opening drag tick re-runs `WallBuilder` (twice), `detachedOpenings` (twice: editor and canvas) and the full furniture layout. `placeDiningSet` builds and sorts up to about 6,500 shifts per dining room, and `offsets(.start)` returns duplicate offsets. Fine for now; memoise `PlanDrawing` on a geometry fingerprint if a large dining room causes lag.

**M8. Deleting an opening leaves it in the relationship.** `OpeningInspector.swift:36`: `context.delete(opening)` without `variant.openings?.removeAll { $0 === opening }`. This matches the existing room and area delete pattern and SwiftData reconciles it on save. Removing it explicitly also takes the handle away immediately.

**M9. Flagged rooms get two red outlines** in the editor: the 4 pt `PlanElement` stroke plus the renderer's inner outline. Drop one of them, for example `stroke: .clear` in `FloorPlanCanvas.swift:64`.

**M10. Silent no-op on a wall tap.** When nothing is added (too far, wall too short, occupied), there is no feedback. Add `UINotificationFeedbackGenerator().notificationOccurred(.warning)` or a short toast.

**M11. `Axis` shadows `SwiftUI.Axis`.** The module-level `Axis` in `PlanGeometry.swift:12` hides SwiftUI's. It compiles today, but any future explicit `Axis.Set` in a SwiftUI file will fail confusingly. Consider renaming it to `WallAxis` later.

**M12. Floating-point edge at the 0.15 m tolerance.** `PlanGeometry.swift:61`: `abs(o.coord - e.coord) <= tolerance` misses gaps of exactly 0.15 (for example 4.15 − 4.0 = 0.15000000000000036). Use `<= tolerance + 1e-6`. This only matters for typed values; the editor snaps to 0.1.

## Ledger minors: triage

| # | Minor (task) | Decision | Reason |
|---|---|---|---|
| 1 | ε at the 0.15 boundary (T1) | defer (M12) | only typed values hit it; one-character fix whenever PlanGeometry is next touched |
| 2 | Overlapping interior walls not deduped (T1) | defer | needs three mutually overlapping rooms; at worst a double-drawn wall |
| 3 | More edge tests (T1) | defer | core cases are covered |
| 4 | Entrance on a wall < 1.31 m (T2) | defer (M5) | only < 1.01 m actually breaks; rare for hallways |
| 5 | Partial window target not reported ("zu wenig Fenster") (T2) | defer | new hint feature; not in the plan's hint list |
| 6 | `hingeAtStart` meaningless for passages and windows (T2) | defer | harmless stored value |
| 7 | Missing tests: entrance offset, short open link, 0.6 windows (T2) | defer | logic read and correct |
| 8 | Armchair placed before the coffee table (T3) | defer | the order differs from the plan text, but the result is better (table stays in front of the sofa) |
| 9 | Vacuous wardrobe / tiny-bath assertions (T3) | defer | test-strength only; behaviour verified in the render |
| 10 | Vertical door / passage / kitchen-window furniture tests (T3) | defer | test gap only |
| 11 | Duplicate offsets in `offsets(.start)` (T3) | defer (M7) | performance only |
| 12 | `room-<index>` keys depend on order (T4) | defer | keys are never persisted; recomputed consistently per call |
| 13 | Detach tolerance 0.05 vs 0.15 (T4) | defer | openings sit on the mid-axis of the same walls, so they are consistent |
| 14 | Duplicated test container helper (T4) | defer | test hygiene |
| 15 | Hard-coded scratchpad path in the test (T5) | **must fix** (M2) | session path committed to the repo |
| 16 | Weak render assertion (T5) | defer | the PNG was checked by eye; a pixel-sample assertion is nice to have |
| 17 | Dashed hull painted over (T5) | defer | cosmetic; the hull sits under the walls by design |
| 18 | Vertical label untested (T5) | **must fix** together with I5 | the rotation path is exactly what fails in W1 |
| 19 | Deleted opening not removed from the relationship (T6) | defer (M8) | matches the existing pattern; SwiftData reconciles on save |
| 20 | Occupied check ignores width overlap (T6) | defer (M4) | visual overlap only; the user can delete it |
| 21 | New door ignores the width + 0.30 rule (T6) | defer (M4) | user-initiated; the door still fits the wall |
| 22 | Inspector width not bounded by the wall (T6) | **must fix** (I3) | the opening becomes invisible and uneditable; recovery wipes all edits |
| 23 | Hints stale after rename (T6) | defer (M6) | stale until the next geometry change; type change is the more relevant case |
| 24 | Double red outline (T6) | defer (M9) | cosmetic |
| 25 | Silent no-op when adding (T6) | defer (M10) | UX polish |
| 26 | Heavy recompute per drag tick (T6) | defer (M7) | no lag observed |
| 27 | Controller: "Wohnen/Essen" has no dining set | defer | the room type is `living`; a combined living/dining layout is a feature |
| 28 | Controller: wall stub pillars near T-junctions | defer | cosmetic (end extension of interior walls) |
| 29 | Controller: inspector "+" registered once out of two taps | defer | simulator tap timing; the Stepper code is standard |

## Walkthrough findings: triage

| ID | Decision | Location | Fix (summary, details above) |
|---|---|---|---|
| W1 label clipping | **must fix** (I5) | `ArchitecturalRenderer.swift:199-208, 219-234` | rotate when only the vertical fits; wrap with bounded measure; test |
| W2 void as a black box | **must fix** (I1) | `PlanGeometry.swift:88-98`, `OpeningPlanner.swift:72`, `ArchitecturalRenderer.swift:49-56` | `facesVoid` walls: no windows or entrance, thin walls, hatched void |
| W3 "Zum Projekt" | defer (M3) | `CandidatesView.swift:71-73`, `ProgramView.swift:40-45` | predates the branch; pop after the alert dismisses via `onChange(of: adopted)` |
| W4 top cut off | **must fix** (I6) | `VariantEditorView.swift:49-72`, `FloorPlanCanvas.swift:98-108` | `defaultScrollAnchor(.topLeading, for: .initialOffset/.sizeChanges)` or scroll to the house; outset the architecture canvas |
| W5 opening drag | **must verify** before merge (M1); code change optional | `FloorPlanCanvas.swift:228-250` | verify with a slow `touch_path` or on device; hardening: single `highPriorityGesture` drag (min 0, tap when translation < 4 pt) plus a "Lage" stepper |

## Recommendations

- Extract label layout (I5) and void detection (I1) as pure functions with unit tests, following the `OpeningEditing` pattern.
- After I1, add a test: two rooms with a 0.5 m gap → no window and no entrance on the facing edges, and the hallway entrance on its real façade.
- After I2, add an integration-style test: `apply` followed by the editor's `generateOpeningsIfNeeded()` produces openings. Alternatively, move "regenerate when not generated" into a model helper `Variant.ensureOpenings(project:context:)` and test that.

## Declined to judge

- **LayoutPreview now draws the ground floor only** (it used to overlay all storeys): the plan prescribes `storey == 0`.
- **Planner hints come from a fresh `OpeningPlanner.plan`, not from the stored, user-edited openings.** Deleting the only door does not produce "Nicht erreichbar". The plan specifies "Werte aus OpeningPlanner.plan"; worth a follow-up.
- **The server check ignores doors and windows**: this is a global constraint.
- **Mode bar and furniture toggle sit above the plan instead of in the toolbar; there is a "Mehr" menu; the detached hint uses singular wording**: deviations the controller already accepted in the Task 6 review.
- **Furniture style and exact symbol details**: judged by the controller from the PNG.
- **No `VersionedSchema` / `SchemaMigrationPlan`**: the codebase has never used one, and the change is purely additive.

## Assessment

**Ready to merge? With fixes.**

**Reasoning:** The architecture, persistence and migration are sound, and the core planner and renderer are well tested. Six Important issues, all with small, local fixes, affect what users see:
- windows and the front door placed into voids,
- a variant with no openings after "KI-Entwurf",
- openings that vanish when widened in the inspector,
- a front door on the upper floor,
- clipped preview labels,
- the editor opening with the top of the plan cut off.

Also needed before merge: removing the committed scratchpad path and verifying the opening drag (W5) on a real touch path.

### Must fix before merge
1. I1 / W2: walls facing an enclosed gap are treated as façades. No windows or entrance there; draw thin walls and a hatched void instead of a black box.
2. I2: generate openings after the KI-Entwurf sheet closes (`onDismiss`), when `openingsGenerated == false`.
3. I3: limit the inspector width to the wall length, so an opening cannot become detached and uneditable.
4. I4: no front door on floors other than the ground floor.
5. I5 / W1: rotate or wrap preview labels in narrow rooms; add a test for the vertical-label path.
6. I6 / W4: anchor the editor ScrollView top-leading (initial offset and size changes) and stop the architecture canvas clipping walls at the plot edge.
7. M2: remove or gate the hard-coded scratchpad path in `ArchitectureTests`.
8. W5: verify the opening drag on device or with a slow `touch_path`; if it fails, switch to the single `highPriorityGesture` drag.
