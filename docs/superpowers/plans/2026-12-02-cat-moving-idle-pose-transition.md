# Cat Moving/Idle Pose Transition Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add a reversible 320ms geometric transition in both directions between the exact Walk/Run Cat paths and the exact tall rear-facing Idle path, without snapping the panel, glyph, paws, or other companions.

**Architecture:** A Cat-only pure state model maintains one `idleWeight` in `[0,1]`; `0` is the current moving pose and `1` is the Idle rear pose. During a state change, the moving endpoint compresses into the body while the rear endpoint expands from a centered, low-profile form; the two transformed endpoint silhouettes render as one union, so the transition is geometric rather than a flat crossfade. The scalar reverses from its exact current value on interruption, and the renderer uses the existing 8ms timer only while `active`.

**Tech Stack:** C++20, Objective-C++, AppKit `NSBezierPath`/`NSBitmapImageRep`, Qt 6.12 QTest, CMake/Ninja/CTest.

---

## File map

- `src/lib/gui/input/InputIndicatorGeometry.h`
  - Defines the reversible `InputIndicatorCatPoseTransitionState/Frame/Step`, duration constant, pure advance API, and endpoint transform API.
- `src/lib/gui/input/InputIndicatorGeometry.cpp`
  - Advances the 320ms `idleWeight`, captures the current moving frame, reverses interruption cleanly, and geometrically transforms exact moving/rear endpoint points.
- `src/lib/gui/input/MacInputIndicatorPanel.mm`
  - Owns transition state, chooses moving/rear artwork, renders their transformed union, computes an interpolated glyph center, suspends Idle look-back/tail motion during transition, and keeps panel position/size fixed.
- `src/unittests/gui/input/InputIndicatorGeometryTests.h`
  - Declares timeline, reversal, raster, glyph, panel, preview, and Reduced Motion slots.
- `src/unittests/gui/input/InputIndicatorGeometryTests.mm`
  - Supplies RED/GREEN point, raster, state, panel, and temporary visual-sequence coverage.

## Behavioral contract

The transition lasts exactly 320ms and uses `smoothstep01`. `idleWeight=0` is the exact current Walk/Run path; `idleWeight=1` is the exact Idle rear path. A moving target stores the moving state and gait phase continuously. A change to Idle freezes the latest moving frame, starts from the current weight, and completes at rear. A movement interruption starts a new 320ms transition from the exact current weight back toward moving. Reduced Motion is immediate and emits no active transition.

The moving endpoint turns by horizontal compression around the panel/body center and a bounded upper-body/haunch lowering. The rear endpoint starts compressed around the same center, expands vertically as it rises, and reaches the exact rear geometry at weight 1. Paws/body/panel remain bounded; the 0%, 25%, 50%, 75%, and 100% raster frames must be finite and visibly different.

### Task 1: Add failing transition-state tests

**Files:**
- Modify: `src/unittests/gui/input/InputIndicatorGeometryTests.h`
- Modify: `src/unittests/gui/input/InputIndicatorGeometryTests.mm`

- [ ] **Step 1: Declare the transition timeline slots**

```cpp
void catPoseTransitionReachesBothEndpoints();
void catPoseTransitionReversesWithoutJump();
void catPoseTransitionReducedAndIdleMotionReset();
```

- [ ] **Step 2: Add the exact endpoint test**

```cpp
auto state = inputIndicatorCatPoseTransitionInitialState();
state = inputIndicatorCatPoseTransitionAdvance(
    state, InputIndicatorMotionState::Walk, 0.25, 0, false
).state;
auto walking = inputIndicatorCatPoseTransitionAdvance(
    state, InputIndicatorMotionState::Walk, 0.25, 100, false
);
QVERIFY(!walking.frame.active);
QCOMPARE(walking.frame.idleWeight, 0.0);

auto sitting = inputIndicatorCatPoseTransitionAdvance(
    walking.state, InputIndicatorMotionState::Idle, 0, 100, false
);
QVERIFY(sitting.frame.active);
QCOMPARE(sitting.frame.idleWeight, 0.0);
sitting = inputIndicatorCatPoseTransitionAdvance(
    sitting.state, InputIndicatorMotionState::Idle, 0, 260, false
);
QCOMPARE(sitting.frame.idleWeight, 0.5);
sitting = inputIndicatorCatPoseTransitionAdvance(
    sitting.state, InputIndicatorMotionState::Idle, 0, 420, false
);
QVERIFY(!sitting.frame.active);
QCOMPARE(sitting.frame.idleWeight, 1.0);
```

- [ ] **Step 3: Add reversal and endpoint continuity**

```cpp
auto reversing = inputIndicatorCatPoseTransitionAdvance(
    seated.state, InputIndicatorMotionState::Run, 0.4, 500, false
);
QCOMPARE(reversing.frame.idleWeight, 1.0);
reversing = inputIndicatorCatPoseTransitionAdvance(
    reversing.state, InputIndicatorMotionState::Run, 0.55, 660, false
);
QCOMPARE(reversing.frame.idleWeight, 0.5);
reversing = inputIndicatorCatPoseTransitionAdvance(
    reversing.state, InputIndicatorMotionState::Idle, 0, 700, false
);
QCOMPARE(reversing.frame.idleWeight, 0.5);
```

Then complete and interrupt again, verifying every `idleWeight` stays finite in `[0,1]`, the target state never restarts from 0 or 1, and Walk→Run during the same moving endpoint updates `movingState`/`movingPhase` without restarting the geometric scalar.

- [ ] **Step 4: Add Reduced Motion/reset cases**

```cpp
const auto reduced = inputIndicatorCatPoseTransitionAdvance(
    state, InputIndicatorMotionState::Idle, 0, 1000, true
);
QVERIFY(!reduced.frame.active);
QCOMPARE(reduced.frame.idleWeight, 1.0);
```

Reset by default construction after hide/startle/companion change and verify the next call starts at the current endpoint with no stale active flag.

- [ ] **Step 5: Run RED**

Run:

```bash
Q=/Users/subeomlee/.copilot/session-state/86886aba-406b-4ad8-b821-40729a6c8539/files/release-build/qt/6.12.0/macos
B=/Users/subeomlee/.copilot/session-state/2d642c69-799f-4b94-8684-812747f7510e/files/release-v2.0.26-build
S=/Users/subeomlee/.copilot/session-state/2d642c69-799f-4b94-8684-812747f7510e/files/release-v2.0.26-scratch
PATH="$Q/bin:$PATH" cmake --build "$B" --config Release \
  --parallel 8 --target InputIndicatorGeometryTests
```

Expected: compile failure because the transition state/frame/API does not exist.

### Task 2: Add failing endpoint/raster/glyph tests

**Files:**
- Modify: `src/unittests/gui/input/InputIndicatorGeometryTests.h`
- Modify: `src/unittests/gui/input/InputIndicatorGeometryTests.mm`

- [ ] **Step 1: Declare the visual/geometry slots**

```cpp
void catPoseTransitionHasDistinctIntermediateFrames();
void catPoseTransitionKeepsGlyphInsideAndPanelAnchored();
```

- [ ] **Step 2: Test endpoint exactness**

For representative points on WalkReach and IdleNeutral:

```cpp
frame.idleWeight = 0.0;
QCOMPARE(inputIndicatorCatPoseTransitionPoint(point, frame, false), point);
frame.idleWeight = 1.0;
QCOMPARE(inputIndicatorCatPoseTransitionPoint(point, frame, true), point);
```

At weights `.25`, `.50`, and `.75`, verify:

1. Every coordinate is finite.
2. `moving` and `idle` endpoint points are different when source shape should turn.
3. The combined bounds width/height remain within 1pt of the union of exact endpoints, never outside the existing 49pt canvas at 1x/5x.
4. The moving endpoint collapses monotonically.
5. The rear endpoint expands monotonically.

- [ ] **Step 3: Test visible intermediate frames**

Build the exact endpoint bitmaps at weights `0`, `.25`, `.5`, `.75`, `1` for both directions and all three moving source poses (`WalkReach/Pass/Push` plus one Run) at 1x, 2x, and 5x.

```cpp
for (size_t index = 1; index < frames.size(); ++index) {
  QVERIFY(bitmapChangedPixels(frames[index - 1], frames[index]) > 0);
}
```

Require no frame to equal either endpoint image before 100%, and require at least one changed upper-body pixel and one changed lower/seat pixel by 50%.

- [ ] **Step 4: Test glyph and panel anchoring**

Render the body union and `A`/`한` at each weight, both facings, and 8 headings:

```cpp
QCOMPARE(glyphOutsidePixels, 0);
QCOMPARE(canvasOutsidePixels, 0);
```

Track the panel origin while the transition runs. Verify origin delta is `< 1.0pt`, the 7pt cursor gap remains, and idle growth scale 1..5 remains unchanged.

- [ ] **Step 5: Run RED**

Expected: compile failure before APIs exist, or exact endpoint/raster failures against the current hard-swap renderer.

### Task 3: Implement pure transition state

**Files:**
- Modify: `src/lib/gui/input/InputIndicatorGeometry.h`
- Modify: `src/lib/gui/input/InputIndicatorGeometry.cpp`

- [ ] **Step 1: Add the public contract**

```cpp
inline constexpr double
kInputIndicatorCatPoseTransitionDurationMilliseconds = 320;

struct InputIndicatorCatPoseTransitionState
{
  bool initialized = false;
  bool active = false;
  bool targetIdle = false;
  double idleWeight = 0;
  double startedIdleWeight = 0;
  double startedMilliseconds = 0;
  InputIndicatorMotionState movingState =
      InputIndicatorMotionState::Walk;
  double movingPhase = 0;
};

struct InputIndicatorCatPoseTransitionFrame
{
  bool active = false;
  double progress = 0;
  double idleWeight = 0;
  InputIndicatorMotionState movingState =
      InputIndicatorMotionState::Walk;
  double movingPhase = 0;
  bool targetIdle = false;
};

struct InputIndicatorCatPoseTransitionStep
{
  InputIndicatorCatPoseTransitionState state;
  InputIndicatorCatPoseTransitionFrame frame;
};
```

Add:

```cpp
InputIndicatorCatPoseTransitionState
inputIndicatorCatPoseTransitionInitialState();

InputIndicatorCatPoseTransitionStep
inputIndicatorCatPoseTransitionAdvance(
    const InputIndicatorCatPoseTransitionState &state,
    InputIndicatorMotionState targetState,
    double targetMotionPhase,
    double nowMilliseconds,
    bool reducedMotion
);

InputIndicatorPoint inputIndicatorCatPoseTransitionPoint(
    InputIndicatorPoint point,
    const InputIndicatorCatPoseTransitionFrame &frame,
    bool idleEndpoint
);
```

- [ ] **Step 2: Implement initialization and exact endpoints**

On the first call, initialize `idleWeight` to `1` for Idle and `0` for Walk/Run. Reduced Motion always returns an inactive endpoint frame immediately. Store `movingState` and `movingPhase` whenever the target is moving.

- [ ] **Step 3: Implement reversible timing**

When `targetIdle` changes, compute the current interpolated weight from the old state, set it as `startedIdleWeight`, update `startedMilliseconds`, and target the new endpoint. Use:

```cpp
const double progress =
    std::clamp(elapsed / duration, 0.0, 1.0);
const double eased =
    smoothstep01(progress);
const double targetWeight =
    state.targetIdle ? 1.0 : 0.0;
idleWeight =
    state.startedIdleWeight +
    (targetWeight -
     state.startedIdleWeight) *
        eased;
```

At progress 1, mark inactive and store the exact endpoint. When target stays moving but `Walk`↔`Run` changes, keep the same `idleWeight=0` and update only moving state/phase without restarting.

- [ ] **Step 4: Implement endpoint deformation**

```cpp
InputIndicatorPoint inputIndicatorCatPoseTransitionPoint(
    InputIndicatorPoint point,
    const InputIndicatorCatPoseTransitionFrame &frame,
    bool idleEndpoint
)
```

Use exact endpoints as early returns:

```cpp
if (!frame.active) {
  return point;
}
```

For `idleEndpoint`, compute appearance from `idleWeight`:

```cpp
const double scaleX = 0.20 + 0.80 * ease;
const double scaleY = 0.58 + 0.42 * ease;
point.x = 15.0 + (point.x - 15.0) * scaleX;
point.y = 4.0 + (point.y - 4.0) * scaleY;
```

For `movingEndpoint`, use `turn = smoothstep01(idleWeight)`:

```cpp
const double scaleX = 1.0 - 0.72 * turn;
const double scaleY = 1.0 - 0.16 * turn;
const double upper = smoothstep01((point.y - 8.0) / 8.0);
point.x = 15.0 + (point.x - 15.0) * scaleX;
point.y = 4.0 + (point.y - 4.0) * scaleY
    - 0.90 * turn * upper;
```

All invalid weights/points return `point`.

- [ ] **Step 5: Run timeline/point tests**

Expected: state, reversal, exact endpoint, and finite point tests pass before panel wiring.

### Task 4: Render geometric intermediate unions

**Files:**
- Modify: `src/lib/gui/input/MacInputIndicatorPanel.mm`

- [ ] **Step 1: Add optional transition endpoint to the path helper**

Extend `catArtworkPath`:

```cpp
NSBezierPath *catArtworkPath(
    const InputIndicatorCatPose &pose,
    std::span<const MacInputIndicatorCatPathCommand> commands,
    const InputIndicatorCatIdleTailFrame &tailFrame,
    const InputIndicatorCatStartleFrame &startleFrame,
    InputIndicatorCatArtworkPart part,
    bool facesRight,
    double facingScaleX,
    double bodyHeadingRadians,
    const InputIndicatorCatIdleLookBackFrame &lookBackFrame,
    const InputIndicatorCatPoseTransitionFrame *transitionFrame = nullptr,
    bool idleEndpoint = false
);
```

After `inputIndicatorCatArtworkPoint`, apply:

```cpp
return transitionFrame
    ? inputIndicatorCatPoseTransitionPoint(
          point, *transitionFrame, idleEndpoint
      )
    : point;
```

- [ ] **Step 2: Build moving and rear endpoint paths**

In `drawCat`, when `transitionFrame.active`:

1. Build `movingPose` from `transitionFrame.movingState`/phase.
2. Build `idlePose` from `IdleNeutral`.
3. Build moving/idle Far and Near paths.
4. Append both Far paths into one union and both Near paths into one union.
5. During transition, use fill-only (no internal outline strokes). At endpoints, keep the existing `fillSilhouette` exact path/stroke.

This produces shape interpolation frames and is not a full-canvas crossfade.

- [ ] **Step 3: Build the glyph clip union**

In `drawLanguageGlyph`, when transition is active:

1. Append moving and rear Near paths to one clip path.
2. Compute moving and rear glyph centers by transforming the respective `innerLanguageBounds` center through `inputIndicatorCatArtworkPoint`, then `inputIndicatorCatPoseTransitionPoint`.
3. Lerp centers by `idleWeight`.
4. Keep the 8x7 logical label rectangle and draw upright.

- [ ] **Step 4: Preserve exact endpoints**

When `!transitionFrame.active`, call the original single-pose logic unchanged. This guarantees Walk/Run point-equivalence and exact rear Idle rendering.

### Task 5: Wire reversible state into the panel

**Files:**
- Modify: `src/lib/gui/input/MacInputIndicatorPanel.mm`

- [ ] **Step 1: Add implementation state and view frame**

Add `InputIndicatorCatPoseTransitionState poseTransitionState` to `Impl`. Add view properties:

```objc
@property(nonatomic) BOOL catPoseTransitionActive;
@property(nonatomic) double catPoseTransitionProgress;
@property(nonatomic) double catPoseTransitionIdleWeight;
@property(nonatomic) NSInteger catPoseTransitionMovingState;
@property(nonatomic) double catPoseTransitionMovingPhase;
@property(nonatomic) BOOL catPoseTransitionTargetIdle;
```

- [ ] **Step 2: Advance after motion classification**

Immediately after `nextMotionState` is resolved:

```cpp
auto transitionStep =
    inputIndicatorCatPoseTransitionAdvance(
        m_impl->poseTransitionState,
        m_impl->motionState,
        motionPhase,
        animationMilliseconds,
        reducedMotion || startleSuspendsIdle
    );
```

If companion is not Cat, reset state and use an inactive frame.

- [ ] **Step 3: Suspend Idle-only motion during transition**

If `poseTransitionFrame.active` and `motionState == Idle`, pause/reset the old tail/look-back state just as startle suspension does. Resume look-back only after `active=false` and rear weight=1.

- [ ] **Step 4: Keep timer and panel fixed**

Add transition active to:

```cpp
animating =
    transitionProgress < 1.0 ||
    idleGrowthStep.animating ||
    followerDistance > kSettledDistance ||
    distance(m_impl->motion) > kSettledDistance ||
    startleStep.frame.active ||
    startleStep.state.pending ||
    facingPose.turning ||
    poseTransitionFrame.active;

frameInterval =
    transitionProgress < 1.0 ||
            startleAnimating ||
            facingPose.turning ||
            idleGrowthStep.shrinking ||
            poseTransitionFrame.active
        ? 8
        : inputIndicatorMotionFrameInterval(
              m_impl->motionState,
              reducedMotion
          );

viewNeedsDisplay =
    existingConditions ||
    static_cast<bool>(m_impl->view.catPoseTransitionActive) !=
        poseTransitionFrame.active ||
    std::abs(
        m_impl->view.catPoseTransitionProgress -
        poseTransitionFrame.progress
    ) > kRedrawTolerance ||
    std::abs(
        m_impl->view.catPoseTransitionIdleWeight -
        poseTransitionFrame.idleWeight
    ) > kRedrawTolerance;
```

Do not modify follower, panel origin, size, scale, gap, facing, or growth code.

- [ ] **Step 5: Reset safely**

Reset transition state on `hide`, companion change, startle suspension, source-change show that triggers startle, and Reduced Motion. After reset, the next frame is the exact target endpoint.

- [ ] **Step 6: Run focused panel tests**

Use deterministic fake clocks to verify 0/80/160/240/320ms, same window identity/origin/bounds, 8ms frame interval during transition, 75ms before/after Idle, reversal from 160ms, and exact endpoint completion.

### Task 6: Render and inspect transition previews

**Files:**
- Temporary test instrumentation: `src/unittests/gui/input/InputIndicatorGeometryTests.mm`
- Output: `session:cat-pose-transition-diagnostics/`

- [ ] **Step 1: Render both direction sequences**

Write at 5x:

```text
walk-to-rear-00.png
walk-to-rear-25.png
walk-to-rear-50.png
walk-to-rear-75.png
walk-to-rear-100.png
rear-to-walk-00.png
rear-to-walk-25.png
rear-to-walk-50.png
rear-to-walk-75.png
rear-to-walk-100.png
cat-pose-transition-sheet.png
```

Repeat the reverse row for Run at the peak moving pose if the first two rows pass visual inspection.

- [ ] **Step 2: Inspect the exact production raster**

Verify:

1. No direct endpoint swap.
2. Intermediate shapes are visibly different at each 25% step.
3. The body turns/settles; no whole-icon slide beyond the fixed panel frame.
4. Glyph stays inside and upright.
5. At 100% the moving/rear image equals its exact endpoint bitmap.
6. Reduced Motion has only exact endpoints.

- [ ] **Step 3: Publish and clean**

Publish the sheet and 50% frames. Save the permanent test diff, remove the temporary render slot, reapply the permanent test patch, and verify `git diff` contains no render-only code.

### Task 7: Run full gate and commit for next Mac release

**Files:**
- Modify: the six production/test files above and this plan

- [ ] **Step 1: Run focused Cat/Policy tests**

```bash
PATH="$Q/bin:$PATH" QT_QPA_PLATFORM=offscreen HOME="$S/home" \
  XDG_CACHE_HOME="$S/cache" XDG_CONFIG_HOME="$S/config" TMPDIR="$S/tmp" \
  "$B/src/unittests/gui/input/InputIndicatorGeometryTests" -o -,txt
PATH="$Q/bin:$PATH" QT_QPA_PLATFORM=offscreen HOME="$S/home" \
  XDG_CACHE_HOME="$S/cache" XDG_CONFIG_HOME="$S/config" TMPDIR="$S/tmp" \
  "$B/src/unittests/gui/input/InputIndicatorPolicyTests" -o -,txt
```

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

Expected: the complete geometry binary and policy binary pass, and the safe CTest count remains 158/158 unless a registered test executable count is intentionally added.

- [ ] **Step 3: Review and commit**

```bash
git diff --check
git status --short
git add docs/superpowers/plans/2026-12-02-cat-moving-idle-pose-transition.md \
  src/lib/gui/input/InputIndicatorGeometry.h \
  src/lib/gui/input/InputIndicatorGeometry.cpp \
  src/lib/gui/input/MacInputIndicatorPanel.mm \
  src/unittests/gui/input/InputIndicatorGeometryTests.h \
  src/unittests/gui/input/InputIndicatorGeometryTests.mm
git commit -m "feat(input): animate seated cat pose transitions" \
  -m "Add reversible 320ms geometric transitions between Walk/Run and the rear-facing Idle pose, with endpoint exactness, interruption, glyph containment, and reduced-motion handling." \
  -m "Co-authored-by: Copilot App <223556219+Copilot@users.noreply.github.com>"
```

Do not push, tag, release, package, or install. Keep v2.0.28 untouched; this branch is for the next even Mac release.
