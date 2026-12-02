# Cat Transition Micro-Motions

**Date:** 2026-12-02
**Status:** Approved for implementation
**Revision base:** `659f46017c51e478c6f5fe531959d6b758bbe186`

## Goal

Add nine clearly identified intermediate motions to the Cat's existing
320 ms Walk/Run-to-rear-Idle transition without changing the total duration or
the existing 75-100% endpoint settlement.

The nine new states are sampled at:

| Main interval | Subphase samples |
| --- | --- |
| 0-25% | 6.25%, 12.5%, 18.75% |
| 25-50% | 31.25%, 37.5%, 43.75% |
| 50-75% | 56.25%, 62.5%, 68.75% |

Together with the established quarters, the complete review sequence is:

```text
0, 6.25, 12.5, 18.75, 25,
31.25, 37.5, 43.75, 50,
56.25, 62.5, 68.75, 75, 100
```

Idle-to-Walk/Run traverses the same canonical pose states in reverse. The
feature itself adds no user setting. After the source branch passes the
documented build, test, raster, review, and clean-tree gates, the user has
separately authorized the release/install workflow for the resulting Mac-only
even version.

## Existing Contracts

Preserve:

- the exact 320 ms `idleWeight` timeline and smoothstep endpoint transition;
- exact Walk/Run and rear-Idle artwork at 0% and 100%;
- the current 75-100% path transform, silhouette, stroke, glyph, bridge, and
  timing;
- the endpoint Cat edge opacity and 0.55 pt outline thickness at every
  intermediate frame;
- exact transition endpoints for both facings and all body headings;
- 49 pt canvas, 7 pt cursor gap, 1.10 visual scale, and fixed panel size/origin;
- upright, contained `A`/`한` glyphs and the existing source preference blend;
- 8 ms active cadence and 75 ms settled Idle cadence;
- reversal/interruption from the exact current weight;
- startle, hide, companion-change, and Reduced Motion reset behavior;
- the existing idle look-back, head tick, and tail sway after the transition;
- Dog/Turtle rendering and timing.

## Decision

Keep the existing `idleWeight` as the canonical endpoint interpolation. Add a
pure completed micro-motion frame to
`InputIndicatorCatPoseTransitionFrame`:

```cpp
struct InputIndicatorCatPoseTransitionMicroFrame
{
  double canonicalProgress = 0;
  double localProgress = 0;
  double pawHaunch = 0;
  double upperTurn = 0;
  double headAlign = 0;
  unsigned char quarter = 0;
  unsigned char subphase = 0;
  bool active = false;
};
```

The transition frame owns one micro frame. The transition state owns the
outgoing micro frame captured when the target direction changes. No
micro-motion scheduler is added to the panel, and no random timing or
wall-clock reads are introduced.

`pawHaunch`, `upperTurn`, and `headAlign` are normalized `[-1, 1]` or `[0, 1]`
bounded curves as appropriate. `canonicalProgress` is always finite in
`[0, 1]`; `quarter` is in `[0, 2]` only while the micro-motion is active;
`subphase` identifies boundary or one of the three peak motions.

## Directional Timing with Reversal Carry

The existing transition computes `idleWeight = smoothstep(progress)` from a
stored start weight to the selected endpoint. The dense micro schedule uses
the current direction's linear `frame.progress`, clamped to `[0, 1]`.

This places the paw/upper/head peaks at the requested elapsed positions in both
directions, including the first 80 ms of Idle-to-Walk/Run:

- forward and reverse each reach 6.25%, 12.5%, and 18.75% in the same 320 ms
  quarter;
- 25%, 50%, and 75% remain exact zero-channel boundaries;
- 75-100% uses the existing endpoint settlement with no micro schedule.

When the target changes, the state captures the exact outgoing micro frame at
that timestamp as `startedMicro`. During the next direction's first 6.25%, the
captured channels ease to zero while the new paw/haunch pulse rises. The
completed micro frame at progress zero is therefore exactly equal to the
outgoing frame. From 6.25% onward, only the new direction's scheduled frame is
present.

## Three Motions per Quarter

For `canonicalProgress < 0.75`, map the canonical progress to one of the first
three quarter intervals. Inside each quarter, map four equal time slices to:

```text
boundary -> paw/haunch peak -> upper-turn peak -> head-align peak -> boundary
```

Each peak uses a finite smooth bump with zero value and zero first derivative
at both ends of its own slice. Neighboring pulses meet with their exact zero
values at slice boundaries. Every quarter therefore contains:

1. a paw/haunch lift and settle;
2. a bounded upper-body turn and return;
3. a bounded head-alignment turn and return.

The three channels have deliberately different spatial roles and quarter
weights:

| Quarter | Main emphasis | Secondary emphasis |
| --- | --- | --- |
| 0-25% | paw/haunch step | small upper/head preparation |
| 25-50% | haunch seat + upper-body turn | smaller paw/head support |
| 50-75% | head alignment | smaller seat/upper support |

This gives all nine requested samples distinct geometry while preserving the
same end-to-end path topology.

At canonical progress 0, 0.25, 0.5, 0.75, and 1, all three amplitudes are
exactly zero. For every canonical progress in `[0.75, 1]`, the micro frame is
inactive and all amplitudes are zero. The existing 75-100% render is therefore
unchanged.

## Regional Point Deformation

The completed micro frame is authored in right-facing source coordinates. The
existing endpoint point remains on the released transform path, while the
small micro offset is transformed through the same facing/lean operation and
added to that point. The point path remains:

```text
face / torso / tail / startle
    -> existing facing + visual lean
    -> existing endpoint transition
    -> same-transform micro offset
```

The micro deformation is blended from existing Cat bounds:

- `frontPawBounds` and `rearPawBounds` receive smooth x/y paw motion;
- lower torso/haunch points receive seat compression/shift;
- upper torso points receive a small vertical-axis turn represented by bounded
  x/y offsets, not a whole-panel rotation;
- `headBounds` receives a small alignment offset while the language target
  center remains protected.

Points in the language rectangle and the existing bridge path are not given a
separate raw glyph deformation. Instead, the glyph center uses the same shared
point helper on each endpoint language center and retains the existing
`idleWeight` blend and temporary rounded-rect bridge. This keeps the glyph
upright while the silhouette moves.

Initial conservative logical bounds:

- paw/haunch displacement: at most 0.70 pt per axis;
- upper-body turn: at most 0.55 pt per axis;
- head alignment: at most 0.45 pt per axis;
- combined endpoint point displacement after region blending: at most 1.0 pt
  per axis at all 14 samples.

Tests may lower these amplitudes if they cannot meet glyph/canvas containment.
Tests must not raise them beyond these bounds without revising this spec.

Far and Near contours use the same shared point helper. This preserves one
union shape, avoids detached paws/head primitives, and does not introduce a
second animation layer.

## Continuous Outer Silhouette

The existing intermediate renderer currently fills the moving, rear, and
bridge pieces without a stroke. The denser motion must not inherit that
temporary loss of contour.

For every active transition frame:

1. build the complete Far/Near union and bridge at the current micro geometry;
2. draw one logical combined silhouette edge pass with `opaqueEdge`, the
   existing 0.55 pt width, and round joins; the same path may be composited
   repeatedly in the same layer when needed to recover endpoint antialias
   opacity at 1x without widening the contour;
3. paint the endpoint pieces/bridge into the same transparency layer over the
   edge pass.

The order covers internal overlap edges with the union fills while leaving the
outer boundary at endpoint-equivalent or stronger opacity and equivalent
thickness. It does not stroke the moving and rear silhouettes independently
or expand the path geometry. `opaqueEdge` is not multiplied by transition
progress, idle weight, or source alpha before the body layer is composited; the
only opacity remains the existing final body-layer alpha.

Endpoint frames keep their existing `fillSilhouette` path. At active
intermediate frames, the combined outline and union fill are painted as one
visual contour so no transparent joint appears between the moving endpoint,
rear endpoint, and bridge.

## Reversal and Lifecycle

On a target reversal at the same timestamp, the exact current micro frame is
copied into `startedMicro`. The next transition starts by displaying that
frame at progress zero and smoothly releases it over the first 6.25%, while
the new direction's first paw/haunch phase rises. The endpoint `idleWeight`
continues the existing scalar reversal without restart. Walk-to-Run
state/phase changes continue to update only the existing moving endpoint.

Reduced Motion forces the existing exact target endpoint and a zero micro
frame. Hide, source startle, and companion change continue to reset the
transition state; there is no separate micro-state queue or afterimage.

## Alternatives Considered

1. **Fourteen explicit keyframes.** Easy to visualize, but requires explicit
   per-keyframe artwork and interpolation state captured on reversal. It adds
   topology maintenance and risks a jump when a target changes at a
   non-keyframe. Rejected.
2. **New intermediate Bézier topologies.** Could create exaggerated poses, but
   the moving and rear contours have different command layouts and the
   existing union/bridge invariants would be weakened. Rejected.
3. **Canonical micro frame with smooth regional pulses.** Keeps exact endpoint
   interpolation, derives reversal-safe motion from one scalar, and is directly
   testable as pure geometry. Selected.

## Test Contract

Pure geometry tests cover:

- exact 320 ms duration and unchanged endpoint timeline;
- all 14 listed samples, with canonical progress and micro-subphase values;
- exactly three distinct nonzero motions in each of the first three quarters;
- exact zero micro values at 0%, 25%, 50%, 75%, and 100%;
- value and derivative continuity across 25%, 50%, and 75% boundaries;
- finite bounded channel values for invalid progress/weights;
- exact micro-frame equality at the instant a reversal starts;
- the same nine phase IDs and progress samples in both directions;
- exact endpoint point equality and 75-100% point equality to the current
  transform;
- Reduced Motion and reset returning an exact endpoint with zero micro values.

Raster/panel tests cover:

- all 14 progress points for Walk-to-Idle and Idle-to-Walk, plus one Run source;
- each adjacent frame in the 14-point sequence differs at 1x and 5x;
- each of the nine new states changes visible paw/lower-body, upper-body, or
  head-region pixels, not only the existing global endpoint union;
- `A` and `한` glyph containment for both facings and eight headings;
- outer-edge alpha and effective thickness at or above the 0% and 100%
  endpoint reference at all 14 progress points, in both directions, at 1x
  and 5x;
- a single connected near-body union with no transparent gap at the moving
  body/bridge/rear join and no internal doubled outline;
- 49 pt canvas containment and no panel origin/size/scale change;
- 8 ms active cadence and existing 75 ms settled Idle cadence;
- interruption, source startle, hide reset, and Reduced Motion;
- Dog/Turtle output remains bit-equivalent at the same inputs.

## Preview Deliverable

After permanent tests pass, a temporary diagnostics renderer will produce:

- a five-times raster sheet labeled at the 14 progress points;
- a close-up of the 0-75% region with the nine new microstates clearly labeled;
- both directions if the primary Walk-to-Idle sheet is visually acceptable.

Preview code and generated images do not enter the committed source. The PNGs
are published from session storage for parent/user review.

## Files and Scope

Expected production/test files:

- `src/lib/gui/input/InputIndicatorGeometry.h`
- `src/lib/gui/input/InputIndicatorGeometry.cpp`
- `src/lib/gui/input/MacInputIndicatorPanel.mm`
- `src/unittests/gui/input/InputIndicatorGeometryTests.h`
- `src/unittests/gui/input/InputIndicatorGeometryTests.mm`

Expected workflow files:

- this design spec;
- `docs/superpowers/plans/2026-12-02-cat-transition-micro-motions.md`.

In scope: pure micro-motion frame/geometry, Cat-only paint integration, tests,
temporary preview generation, and a source commit.

Out of the rendering implementation: other companions, new artwork sets,
settings, cursor behavior, panel/follower changes, Windows work, and physical
display observation.

Post-completion workflow: once all source gates pass, push the exact clean
commit by fast-forward only, select the next currently-safe even Mac version,
publish that version's Mac ARM64 DMG and checksum only, and install it with a
rollback-ready backup. No release/install action may occur before the source
gate, preview review, and code review pass.
