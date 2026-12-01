# Upright Idle Cat Look-Back Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace the crouched rear Idle Cat with a taller upright seated back view and add a subtle deterministic head/upper-body look-back cycle, without changing Walk/Run, panel movement, growth, input behavior, or other companions.

**Architecture:** `MacInputIndicatorCatArtwork.h` owns one tall rear near/far silhouette shared by the three Idle frames. A pure Cat-only `InputIndicatorCatIdleLookBackState` in the geometry layer produces a 5.45s cycle, and `inputIndicatorCatArtworkPoint` applies its bounded frame to upper-head/shoulder points before the existing torso, tail, startle, facing, and lean transforms. `MacInputIndicatorPanel` owns the state, exposes only redraw values to its `NSView`, and continues using the existing 75ms Idle cadence.

**Tech Stack:** C++20, Objective-C++, AppKit `NSBezierPath`/`NSBitmapImageRep`, Qt 6.12 QTest, CMake/Ninja/CTest.

---

## File map

- `src/lib/gui/input/InputIndicatorGeometry.h`
  - Defines Cat-only look-back state/frame/step types, timing constants, and pure geometry APIs.
- `src/lib/gui/input/InputIndicatorGeometry.cpp`
  - Advances the look-back timeline and deforms only Idle rear upper-head/shoulder points.
- `src/lib/gui/input/MacInputIndicatorCatArtwork.h`
  - Replaces the squat rear commands with a tall seated rear body, head, two ears, tail, and rear paws.
- `src/lib/gui/input/MacInputIndicatorPanel.mm`
  - Owns look-back state, passes the current frame through render paths, resets on movement/startle/hide/reduced motion, and invalidates only when values change.
- `src/unittests/gui/input/InputIndicatorGeometryTests.h`
  - Declares timeline, geometry, raster, panel, and visual-sequence slots.
- `src/unittests/gui/input/InputIndicatorGeometryTests.mm`
  - Drives RED/GREEN tests and temporary preview rendering through the same production path.

## Timing contract

The Cat remains rear-facing for 4,000ms, turns for 450ms, holds the glance for 500ms, and returns for 500ms. The total cycle is 5,450ms. A completed cycle alternates the glance direction; a canceled, reduced-motion, hidden, or startle-suspended cycle restarts with a fresh rear hold on the next Idle frame.

### Task 1: Add failing look-back timeline tests

**Files:**
- Modify: `src/unittests/gui/input/InputIndicatorGeometryTests.h`
- Modify: `src/unittests/gui/input/InputIndicatorGeometryTests.mm`

- [ ] **Step 1: Declare the timeline slot**

```cpp
void catIdleLookBackTimelineHoldsTurnsAndReturns();
```

- [ ] **Step 2: Add the exact cycle assertions**

```cpp
auto state = inputIndicatorCatIdleLookBackInitialState();
auto step = inputIndicatorCatIdleLookBackAdvance(
    state, InputIndicatorMotionState::Idle, 1000, false
);
QCOMPARE(step.frame.phase,
         InputIndicatorCatIdleLookBackPhase::RearHold);
QCOMPARE(step.frame.amount, 0.0);
QVERIFY(step.frame.directionRight);

step = inputIndicatorCatIdleLookBackAdvance(
    step.state, InputIndicatorMotionState::Idle, 5225, false
);
QCOMPARE(step.frame.phase,
         InputIndicatorCatIdleLookBackPhase::Turning);
QCOMPARE(step.frame.amount, 0.5);

step = inputIndicatorCatIdleLookBackAdvance(
    step.state, InputIndicatorMotionState::Idle, 5450, false
);
QCOMPARE(step.frame.phase,
         InputIndicatorCatIdleLookBackPhase::GlanceHold);
QCOMPARE(step.frame.amount, 1.0);

step = inputIndicatorCatIdleLookBackAdvance(
    step.state, InputIndicatorMotionState::Idle, 6450, false
);
QCOMPARE(step.frame.phase,
         InputIndicatorCatIdleLookBackPhase::RearHold);
QCOMPARE(step.frame.amount, 0.0);
QVERIFY(!step.frame.directionRight);
```

The test also advances halfway through return and verifies `amount == 0.5`, checks the next hold at `t=7000`, and checks a 6-cycle loop toggles predictably without skipping the hold.

- [ ] **Step 3: Add cancellation and reduced-motion assertions**

```cpp
const auto cancelled = inputIndicatorCatIdleLookBackAdvance(
    glance.state, InputIndicatorMotionState::Walk, 5500, false
);
QVERIFY(!cancelled.state.running);
QCOMPARE(cancelled.frame.amount, 0.0);

const auto reentered = inputIndicatorCatIdleLookBackAdvance(
    cancelled.state, InputIndicatorMotionState::Idle, 6000, false
);
QCOMPARE(reentered.frame.phase,
         InputIndicatorCatIdleLookBackPhase::RearHold);
QCOMPARE(reentered.state.startedMilliseconds, 6000.0);

const auto reduced = inputIndicatorCatIdleLookBackAdvance(
    initial, InputIndicatorMotionState::Idle, 10000, true
);
QVERIFY(!reduced.state.running);
QCOMPARE(reduced.frame.amount, 0.0);
```

- [ ] **Step 4: Run RED**

Run:

```bash
Q=/Users/subeomlee/.copilot/session-state/86886aba-406b-4ad8-b821-40729a6c8539/files/release-build/qt/6.12.0/macos
B=/Users/subeomlee/.copilot/session-state/2d642c69-799f-4b94-8684-812747f7510e/files/release-v2.0.26-build
S=/Users/subeomlee/.copilot/session-state/2d642c69-799f-4b94-8684-812747f7510e/files/release-v2.0.26-scratch
PATH="$Q/bin:$PATH" cmake --build "$B" --config Release \
  --parallel 8 --target InputIndicatorGeometryTests
```

Expected: compile failure because the look-back types/functions do not exist. This is the TDD RED gate.

### Task 2: Add failing tall rear and deformation tests

**Files:**
- Modify: `src/unittests/gui/input/InputIndicatorGeometryTests.h`
- Modify: `src/unittests/gui/input/InputIndicatorGeometryTests.mm`

- [ ] **Step 1: Declare focused slots**

```cpp
void catIdleLookBackDeformsOnlyUpperHead();
void catIdleRearIsTallAndLookBackStaysContained();
void catPanelLookBackKeepsFrameAndPawsStable();
```

- [ ] **Step 2: Test point anchoring**

For all three Idle frames and both directions:

```cpp
const auto rest = inputIndicatorCatIdleLookBackPoint(
    pose, point, {});
QCOMPARE(rest.x, point.x);
QCOMPARE(rest.y, point.y);

const auto paw = inputIndicatorCatIdleLookBackPoint(
    pose, {.x = 10.8, .y = 4.2}, peak);
QCOMPARE(paw.x, 10.8);
QCOMPARE(paw.y, 4.2);

const auto tail = inputIndicatorCatIdleLookBackPoint(
    pose, {.x = 4.0, .y = 7.0}, peak);
QCOMPARE(tail.x, 4.0);
QCOMPARE(tail.y, 7.0);
```

Upper-head points must move, the total displacement must stay within 2.8 logical points, and the opposite direction must move the centroid to the opposite side.

- [ ] **Step 3: Test tall/raster invariants**

At 1x and 5x:

1. `rear body height >= 17.0` logical points.
2. `upper body height >= 9.0` logical points while haunch width narrows relative to shoulders.
3. Two upper-ear lobes remain separated by at least 2.0 logical points.
4. Rightward peak frontal reveal is 0.8..2.4 logical points.
5. Leftward peak reveal is 0.8..2.4 logical points.
6. Rest rightmost head extent stays below `22.0`; no permanent side muzzle.
7. All `A`/`한` glyph pixels remain inside the Near body at 5 strengths (`0`, `.25`, `.5`, `.75`, `1`), both directions, both facings, and 8 headings.
8. The body remains within the existing 49pt canvas at 1x and 5x.
9. Pixels below logical y `7.5` differ by 0 between rear hold and peak; tail/paws are anchored.

- [ ] **Step 4: Test panel ownership and cadence**

Use a deterministic fake clock and fixed target:

```cpp
MacInputIndicatorPanel panel({}, fixedTarget, [&now] { return now; });
panel.show(options);
const auto origin = visibleOrigin();
advance to 4.0s, then 4.225s, then 4.45s
QCOMPARE(panel.move(options.position).frameIntervalMilliseconds, 75);
QCOMPARE(visibleOrigin(), origin);
QCOMPARE(view.catIdleLookBackAmount, expected);
```

Move the target far enough to enter Walk/Run and verify the look-back amount becomes zero immediately. Return the target to Idle, verify the first frame is rear hold, and verify panel/window identity is unchanged.

- [ ] **Step 5: Run RED**

Run the three new test slots. Expected: compile failure before types exist, or behavioral failures against the squat rear model.

### Task 3: Implement the look-back state model

**Files:**
- Modify: `src/lib/gui/input/InputIndicatorGeometry.h`
- Modify: `src/lib/gui/input/InputIndicatorGeometry.cpp`

- [ ] **Step 1: Define public constants and types**

Add:

```cpp
inline constexpr double kInputIndicatorCatIdleLookBackHoldMilliseconds = 4000;
inline constexpr double kInputIndicatorCatIdleLookBackTurnMilliseconds = 450;
inline constexpr double kInputIndicatorCatIdleLookBackGlanceMilliseconds = 500;
inline constexpr double kInputIndicatorCatIdleLookBackReturnMilliseconds = 500;
inline constexpr double kInputIndicatorCatIdleLookBackCycleMilliseconds = 5450;

enum class InputIndicatorCatIdleLookBackPhase : unsigned char
{
  RearHold,
  Turning,
  GlanceHold,
  Returning
};

struct InputIndicatorCatIdleLookBackState
{
  bool running = false;
  bool directionRight = true;
  double startedMilliseconds = 0;
};

struct InputIndicatorCatIdleLookBackFrame
{
  InputIndicatorCatIdleLookBackPhase phase =
      InputIndicatorCatIdleLookBackPhase::RearHold;
  double progress = 0;
  double amount = 0;
  bool directionRight = true;
  bool active = false;
};
```

Add:

```cpp
InputIndicatorCatIdleLookBackState
inputIndicatorCatIdleLookBackInitialState();

InputIndicatorCatIdleLookBackStep
inputIndicatorCatIdleLookBackAdvance(
    const InputIndicatorCatIdleLookBackState &state,
    InputIndicatorMotionState motionState,
    double nowMilliseconds,
    bool reducedMotion
);

InputIndicatorPoint inputIndicatorCatIdleLookBackPoint(
    const InputIndicatorCatPose &pose,
    InputIndicatorPoint point,
    const InputIndicatorCatIdleLookBackFrame &frame
);
```

- [ ] **Step 2: Implement exact cycle advancement**

Use `smoothstep01` for turn and return. A first Idle call sets `startedMilliseconds = now`, returns rear hold. Completed cycles alternate direction and advance by the exact 5,450ms duration. Nonfinite/negative time is clamped to zero. Non-Idle or Reduced Motion resets `running=false` and returns an inactive rear frame.

- [ ] **Step 3: Implement the upper-region deformation**

Only Idle frames participate. Use a vertical head weight with a zero region below logical y `8.0`:

```cpp
const double shoulderWeight =
    smoothstep01((point.y - 8.0) / 8.0);
const double headWeight =
    smoothstep01((point.y - 12.0) / 7.5);
const double sideSign =
    frame.directionRight ? 1.0 : -1.0;
```

Apply:

1. `x` compression around `x=15.0`: `scale = 1 - 0.22 * headWeight * amount`.
2. Center shift: `1.45 * headWeight + 0.35 * shoulderWeight`, signed by direction.
3. Turning-side cheek reveal: `0.75 * max(sideSign * normalizedX, 0)^2 * headWeight`.
4. Leading-ear lowering: `0.45 * max(sideSign * normalizedX, 0) * headWeight`.

Clamp amount to 0..1. Invalid points return unchanged. Points below the zero region remain bit-for-bit unchanged.

- [ ] **Step 4: Run timeline-only tests**

Expected: timeline and direct deformation tests pass while production drawing still uses the static rear pose.

### Task 4: Create the taller seated rear artwork

**Files:**
- Modify: `src/lib/gui/input/MacInputIndicatorCatArtwork.h`

- [ ] **Step 1: Replace `kCatIdleRearNearCommands`**

Use a 29-command path:

```cpp
inline constexpr std::array<MacInputIndicatorCatPathCommand, 29>
kCatIdleRearNearCommands{{
  {Move,  10.0f,  5.3f, 0.0f, 0.0f, 0.0f, 0.0f},
  {Cubic, 8.5f,  4.4f, 4.2f, 4.3f, 3.3f, 6.3f},
  {Cubic, 2.7f,  7.3f, 3.2f, 8.2f, 3.8f, 7.9f},
  {Cubic, 4.4f,  7.4f, 4.4f, 6.7f, 5.8f, 6.1f},
  {Cubic, 7.0f,  5.6f, 8.7f, 5.4f, 10.0f, 5.3f},
  {Close, 0.0f,  0.0f, 0.0f, 0.0f, 0.0f, 0.0f},
  {Move,  11.0f, 5.0f, 0.0f, 0.0f, 0.0f, 0.0f},
  {Cubic, 8.8f,  4.5f, 7.5f, 6.0f, 7.8f, 8.6f},
  {Cubic, 8.0f, 10.6f, 9.2f, 12.5f, 10.2f, 14.2f},
  {Cubic, 9.8f, 15.5f, 10.0f, 17.2f, 11.0f, 18.0f},
  {Cubic, 10.4f, 18.8f, 10.2f, 20.8f, 11.5f, 21.0f},
  {Cubic, 12.3f, 21.2f, 13.1f, 19.9f, 14.0f, 19.6f},
  {Cubic, 14.8f, 19.3f, 15.5f, 19.3f, 16.3f, 19.6f},
  {Cubic, 17.2f, 19.9f, 18.0f, 21.2f, 18.8f, 21.0f},
  {Cubic, 20.0f, 20.8f, 19.8f, 18.8f, 19.2f, 18.0f},
  {Cubic, 20.2f, 17.2f, 20.5f, 15.5f, 20.1f, 14.2f},
  {Cubic, 21.1f, 12.5f, 22.1f, 10.6f, 22.2f, 8.6f},
  {Cubic, 22.5f, 6.0f, 21.2f, 4.5f, 19.0f, 5.0f},
  {Cubic, 17.8f, 4.1f, 16.7f, 4.3f, 15.2f, 5.1f},
  {Cubic, 13.7f, 4.2f, 12.4f, 4.2f, 11.0f, 5.0f},
  {Close, 0.0f,  0.0f, 0.0f, 0.0f, 0.0f, 0.0f},
  {Move,  11.0f, 5.1f, 0.0f, 0.0f, 0.0f, 0.0f},
  {Cubic, 10.2f, 4.4f, 10.8f, 3.8f, 12.0f, 3.9f},
  {Cubic, 13.2f, 4.0f, 13.5f, 4.7f, 12.4f, 5.2f},
  {Close, 0.0f,  0.0f, 0.0f, 0.0f, 0.0f, 0.0f},
  {Move,  18.2f, 5.1f, 0.0f, 0.0f, 0.0f, 0.0f},
  {Cubic, 17.3f, 4.3f, 18.0f, 3.8f, 19.2f, 3.9f},
  {Cubic, 20.4f, 4.0f, 20.8f, 4.7f, 19.6f, 5.2f},
  {Close, 0.0f,  0.0f, 0.0f, 0.0f, 0.0f, 0.0f},
}};
```

The actual bounds reach approximately y `21.0`, keep haunch/paw points below y `7.5`, keep the main body at x `7.5..22.5`, and put each ear on a separate rounded cubic tip with a shallow crown dip between them.

- [ ] **Step 2: Keep the tail and paws distinct**

Use:

```cpp
inline constexpr std::array<MacInputIndicatorCatPathCommand, 8>
kCatIdleRearFarCommands{{
  {Move, 11.0f, 5.3f, 0.0f, 0.0f, 0.0f, 0.0f},
  {Cubic, 9.9f, 4.4f, 10.5f, 3.6f, 12.1f, 3.8f},
  {Cubic, 13.7f, 4.0f, 14.0f, 4.8f, 12.6f, 5.3f},
  {Close, 0.0f, 0.0f, 0.0f, 0.0f, 0.0f, 0.0f},
  {Move, 18.2f, 5.3f, 0.0f, 0.0f, 0.0f, 0.0f},
  {Cubic, 17.2f, 4.3f, 17.8f, 3.6f, 19.4f, 3.8f},
  {Cubic, 21.0f, 4.0f, 21.3f, 4.8f, 19.9f, 5.3f},
  {Close, 0.0f, 0.0f, 0.0f, 0.0f, 0.0f, 0.0f},
}};
```

All Far points stay at or below logical y `7.5`; this path shades only rear support and cannot create a head or muzzle.

- [ ] **Step 3: Update artwork bounds**

For all three Idle frames:

```cpp
.silhouetteBounds = {
  .x = 2.7, .y = 3.8, .width = 19.8, .height = 17.4
},
.languageBounds = {
  .x = 10.5, .y = 7.0, .width = 9.0, .height = 8.0
},
```

Adjust only after the exact path render confirms these are exact outer bounds. The final `innerLanguageBounds` remains centered at x `15.0`, y `11.0`.

- [ ] **Step 4: Render and inspect the static rear**

Use the production-equivalent test renderer and verify 1x/5x:

1. Upright body, not crouched.
2. Head elevated above the glyph.
3. Two readable ears.
4. Tail on one side.
5. No side muzzle at rest.

### Task 5: Wire look-back into production rendering

**Files:**
- Modify: `src/lib/gui/input/InputIndicatorGeometry.cpp`
- Modify: `src/lib/gui/input/MacInputIndicatorPanel.mm`

- [ ] **Step 1: Add the frame parameter through the path seam**

Add a trailing defaulted frame argument to:

```cpp
InputIndicatorPoint inputIndicatorCatArtworkPoint(
    const InputIndicatorCatPose &pose,
    InputIndicatorPoint point,
    const InputIndicatorCatIdleTailFrame &tailFrame,
    const InputIndicatorCatStartleFrame &startleFrame,
    InputIndicatorCatArtworkPart part,
    bool facesRight,
    double facingScaleX,
    double bodyHeadingRadians,
    const InputIndicatorCatIdleLookBackFrame &lookBackFrame = {}
);
```

After `facePoint` but before torso/startle transformations:

```cpp
const auto lookBackPoint =
    inputIndicatorCatIdleLookBackPoint(
        pose, facePoint, lookBackFrame
    );
```

Use `lookBackPoint` for Near and Far.

- [ ] **Step 2: Pass the frame through production paths**

Add `lookBackFrame` to `catArtworkPath`, `drawCat`, and `drawLanguageGlyph`. The glyph path clips against the momentary silhouette, while the glyph center stays on its existing upright body coordinates.

- [ ] **Step 3: Add panel state and view values**

In `MacInputIndicatorPanel::Impl` add:

```cpp
InputIndicatorCatIdleLookBackState idleLookBackState;
```

On `DeskflowInputIndicatorView` add:

```objc
@property(nonatomic) BOOL catIdleLookBackActive;
@property(nonatomic) double catIdleLookBackAmount;
@property(nonatomic) double catIdleLookBackProgress;
@property(nonatomic) BOOL catIdleLookBackDirectionRight;
@property(nonatomic) NSInteger catIdleLookBackPhase;
```

- [ ] **Step 4: Advance/reset safely**

In `move`:

```cpp
InputIndicatorCatIdleLookBackFrame lookBackFrame;
if (startleSuspendsIdle) {
  m_impl->idleLookBackState = {};
} else {
  const auto step =
      inputIndicatorCatIdleLookBackAdvance(
          m_impl->idleLookBackState,
          m_impl->motionState,
          animationMilliseconds,
          reducedMotion
      );
  m_impl->idleLookBackState = step.state;
  lookBackFrame = step.frame;
}
```

Reset look-back state in `hide`, companion changes, and Reduced Motion transitions. `show` initializes the view to rear hold.

- [ ] **Step 5: Preserve cadence and panel ownership**

Include look-back values in `viewNeedsDisplay`. Do not change `frameInterval`; Idle remains 75ms. Do not alter panel origin, content size, growth, follower, or facing state.

- [ ] **Step 6: Run the focused production path tests**

Expected: timeline, direct deformation, raster, panel reset, glyph containment, and Walk/Run equivalence all pass.

### Task 6: Add sequence previews and inspect

**Files:**
- Temporary test instrumentation: `src/unittests/gui/input/InputIndicatorGeometryTests.mm`
- Output: `session:cat-idle-lookback-diagnostics/`

- [ ] **Step 1: Render five exact frames**

Write:

```text
idle-cat-lookback-00-rear.png
idle-cat-lookback-25-turning.png
idle-cat-lookback-50-glance.png
idle-cat-lookback-75-returning.png
idle-cat-lookback-100-rear.png
idle-cat-lookback-sequence-sheet.png
```

Use frame amounts `0`, `0.5`, `1`, `0.5`, `0`, with the last amount carrying the completed-cycle direction but rear visibility. Render at 5x with the production body color and glyph.

- [ ] **Step 2: Render static comparison**

Also write:

```text
idle-cat-tall-rear-1x.png
idle-cat-tall-rear-5x.png
idle-cat-lookback-face-crop.png
idle-cat-previous-squat-5x.png
```

- [ ] **Step 3: Inspect the sequence**

Verify:

1. 00 and 100 are visually identical except any allowed alternating tail direction.
2. 25 and 75 are symmetric transition frames.
3. 50 shows only a partial upper-head turn, not a full muzzle/profile.
4. Paws and tail coordinates do not move.
5. The glyph remains upright and inside the body.
6. No panel zoom or icon-level translation occurs.

- [ ] **Step 4: Hand artifacts to the parent**

Publish the sequence sheet and the 5x peak frame, then send exact `session:` paths to the coordinator. Do not release or install.

### Task 7: Run full verification and commit

**Files:**
- Modify: `src/lib/gui/input/InputIndicatorGeometry.h`
- Modify: `src/lib/gui/input/InputIndicatorGeometry.cpp`
- Modify: `src/lib/gui/input/MacInputIndicatorCatArtwork.h`
- Modify: `src/lib/gui/input/MacInputIndicatorPanel.mm`
- Modify: `src/unittests/gui/input/InputIndicatorGeometryTests.h`
- Modify: `src/unittests/gui/input/InputIndicatorGeometryTests.mm`

- [ ] **Step 1: Run focused Cat matrix**

Run the complete `InputIndicatorGeometryTests` executable. Expected: all existing geometry tests plus the new look-back slots pass.

- [ ] **Step 2: Run Release Werror and safe CTest**

```bash
PATH="$Q/bin:$PATH" HOME="$S/home" XDG_CACHE_HOME="$S/cache" \
  XDG_CONFIG_HOME="$S/config" TMPDIR="$S/tmp" \
  cmake --build "$B" --config Release --parallel 8
PATH="$Q/bin:$PATH" QT_QPA_PLATFORM=offscreen HOME="$S/home" \
  XDG_CACHE_HOME="$S/cache" XDG_CONFIG_HOME="$S/config" TMPDIR="$S/tmp" \
  ctest --test-dir "$B/src/unittests" -C Release --output-on-failure \
    -E 'OSXClipboardTests|OSXKeyStateTests'
```

Expected: Release build passes and 158/158 safe CTests pass, or the current registered safe count if new executables are added.

- [ ] **Step 3: Clean generated translation drift**

```bash
git restore --worktree -- \
  translations/deskflow_es.ts \
  translations/deskflow_it.ts \
  translations/deskflow_ja.ts \
  translations/deskflow_ru.ts \
  translations/deskflow_zh_CN.ts
git diff --check
git status --short
```

- [ ] **Step 4: Commit source-only result**

```bash
git add docs/superpowers/plans/2026-12-02-upright-idle-cat-lookback.md \
  src/lib/gui/input/InputIndicatorGeometry.h \
  src/lib/gui/input/InputIndicatorGeometry.cpp \
  src/lib/gui/input/MacInputIndicatorCatArtwork.h \
  src/lib/gui/input/MacInputIndicatorPanel.mm \
  src/unittests/gui/input/InputIndicatorGeometryTests.h \
  src/unittests/gui/input/InputIndicatorGeometryTests.mm
git commit -m "feat(input): animate seated cat lookback" \
  -m "Make Idle Cat tall and rear-facing, then add a bounded alternating upper-body glance while preserving moving poses, panel anchoring, and reduced-motion behavior." \
  -m "Co-authored-by: Copilot App <223556219+Copilot@users.noreply.github.com>"
```

Do not push, tag, release, package, or install.
