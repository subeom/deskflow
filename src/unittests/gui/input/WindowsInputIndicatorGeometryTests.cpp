/*
 * SPDX-FileCopyrightText: (C) 2026 Deskflow Developers
 * SPDX-License-Identifier: GPL-2.0-only WITH LicenseRef-OpenSSL-Exception
 */

#include "WindowsInputIndicatorGeometryTests.h"

#include "gui/input/InputIndicatorGeometry.h"
#include "gui/input/MacInputIndicatorPanel.h"

#include <QTest>

#include <array>
#include <cmath>
#include <limits>
#include <set>

namespace {

std::vector<deskflow::gui::input::InputIndicatorRect> windowsScreen()
{
  return {{
      .x = 0,
      .y = -1080,
      .width = 1920,
      .height = 1080,
  }};
}

deskflow::gui::input::InputIndicatorPoint legacyCatArtworkPoint(
    const deskflow::gui::input::InputIndicatorCatPose &pose, deskflow::gui::input::InputIndicatorPoint point,
    const deskflow::gui::input::InputIndicatorCatIdleTailFrame &tailFrame, bool nearPart,
    const deskflow::gui::input::InputIndicatorCatStartleFrame &startleFrame, bool facesRight = true,
    double bodyHeadingRadians = 0
)
{
  using namespace deskflow::gui::input;
  if (!nearPart) {
    return inputIndicatorCatBodyPoint(
        inputIndicatorCatStartlePoint(point, startleFrame, false), facesRight, 1, bodyHeadingRadians
    );
  }
  const auto facePoint = inputIndicatorCatRoundedFacePoint(point, pose.headBounds, pose.innerLanguageBounds);
  const auto torsoPoint = inputIndicatorCatTorsoPoint(pose, facePoint);
  const auto tailPoint = inputIndicatorCatIdleTailPoint(torsoPoint, tailFrame);
  return inputIndicatorCatBodyPoint(
      inputIndicatorCatStartlePoint(tailPoint, startleFrame, true), facesRight, 1, bodyHeadingRadians
  );
}

deskflow::gui::input::InputIndicatorCatPoseTransitionStep transitionStepAtSample(
    double progress, bool movingToIdle = true,
    deskflow::gui::input::InputIndicatorMotionState movingState =
        deskflow::gui::input::InputIndicatorMotionState::Walk,
    double movingPhase = 0.25
)
{
  using namespace deskflow::gui::input;
  const auto initial = inputIndicatorCatPoseTransitionAdvance(
      inputIndicatorCatPoseTransitionInitialState(), movingToIdle ? movingState : InputIndicatorMotionState::Idle,
      movingToIdle ? movingPhase : 0, 0, false
  );
  const auto started = inputIndicatorCatPoseTransitionAdvance(
      initial.state, movingToIdle ? InputIndicatorMotionState::Idle : movingState, movingToIdle ? 0 : movingPhase, 0,
      false
  );
  return inputIndicatorCatPoseTransitionAdvance(
      started.state, movingToIdle ? InputIndicatorMotionState::Idle : movingState, movingToIdle ? 0 : movingPhase,
      progress * kInputIndicatorCatPoseTransitionDurationMilliseconds, false
  );
}

} // namespace

void WindowsInputIndicatorGeometryTests::windowsCoordinatesClampAtEveryScreenEdge()
{
  using Position = deskflow::gui::input::InputIndicatorPosition;
  const deskflow::gui::input::InputIndicatorSize badge{.width = 49, .height = 49};
  for (const auto position :
       {Position::CursorBottomRight, Position::CursorBottomLeft, Position::CursorTopRight, Position::CursorTopLeft}) {
    const auto topLeft =
        deskflow::gui::input::positionInputIndicator({.x = 0, .y = 0}, badge, windowsScreen(), position, 7, 7);
    const auto bottomRight =
        deskflow::gui::input::positionInputIndicator({.x = 1920, .y = -1080}, badge, windowsScreen(), position, 7, 7);
    QVERIFY(topLeft);
    QVERIFY(bottomRight);
    QVERIFY(topLeft->x >= 7);
    QVERIFY(topLeft->x + badge.width <= 1913);
    QVERIFY(topLeft->y >= -1073);
    QVERIFY(topLeft->y + badge.height <= -7);
    QVERIFY(bottomRight->x >= 7);
    QVERIFY(bottomRight->x + badge.width <= 1913);
    QVERIFY(bottomRight->y >= -1073);
    QVERIFY(bottomRight->y + badge.height <= -7);
  }
}

void WindowsInputIndicatorGeometryTests::virtualScreensChooseTheCursorMonitor()
{
  using namespace deskflow::gui::input;
  const std::vector<InputIndicatorRect> screens{
      {.x = -1366, .y = -768, .width = 1366, .height = 768},
      {.x = 0, .y = -1080, .width = 1920, .height = 1080},
  };
  const auto onLeft = positionInputIndicator(
      {.x = -400, .y = -300}, {.width = 49, .height = 49}, screens, InputIndicatorPosition::CursorBottomRight, 7, 7
  );
  const auto onRight = positionInputIndicator(
      {.x = 500, .y = -400}, {.width = 49, .height = 49}, screens, InputIndicatorPosition::CursorBottomRight, 7, 7
  );

  QVERIFY(onLeft);
  QVERIFY(onRight);
  QVERIFY(onLeft->x < 0);
  QVERIFY(onRight->x > 0);
}

void WindowsInputIndicatorGeometryTests::monitorSeamSwitchesAndClampsWholeCanvas()
{
  using namespace deskflow::gui::input;
  const std::vector<InputIndicatorRect> screens{
      {.x = 0, .y = -1728, .width = 4096, .height = 1728},
      {.x = 4096, .y = -2498, .width = 1728, .height = 3072},
  };
  const auto left = inputIndicatorContainingScreen({.x = 4095.999, .y = -500}, screens);
  const auto seam = inputIndicatorContainingScreen({.x = 4096, .y = -500}, screens);
  const auto right = inputIndicatorContainingScreen({.x = 4096.001, .y = -500}, screens);
  QCOMPARE(left, std::optional<std::size_t>{0});
  QCOMPARE(seam, std::optional<std::size_t>{1});
  QCOMPARE(right, std::optional<std::size_t>{1});

  for (const int scalePercent : {50, 100, 150, 250}) {
    const auto style = macInputIndicatorPanelStyle(InputIndicatorCompanion::Cat, 1, scalePercent);
    const auto clamped = inputIndicatorClampFollowerCanvas(
        {.x = 4088, .y = -500}, {.width = style.canvasWidth, .height = style.canvasHeight},
        {.x = style.canvasOffsetX, .y = style.canvasOffsetY}, screens[1], style.screenMargin
    );
    QVERIFY(clamped);
    QVERIFY(clamped->x - style.canvasOffsetX >= screens[1].x + style.screenMargin);
    QVERIFY(
        clamped->x - style.canvasOffsetX + style.canvasWidth <= screens[1].x + screens[1].width - style.screenMargin
    );
    QVERIFY(clamped->y - style.canvasOffsetY >= screens[1].y + style.screenMargin);
    QVERIFY(
        clamped->y - style.canvasOffsetY + style.canvasHeight <= screens[1].y + screens[1].height - style.screenMargin
    );
  }
}

void WindowsInputIndicatorGeometryTests::followApproachUsesWindowsYUpProjection()
{
  using namespace deskflow::gui::input;
  const auto positioned = positionInputIndicator(
      {.x = 500, .y = -500}, {.width = 49, .height = 49}, windowsScreen(), InputIndicatorPosition::CursorFollowApproach,
      7, 7, -M_PI / 2.0
  );

  QVERIFY(positioned);
  QVERIFY(positioned->y > -500);
}

void WindowsInputIndicatorGeometryTests::baseScaleAndCursorDistanceComposeAcrossPositions()
{
  using namespace deskflow::gui::input;
  const auto normal = macInputIndicatorPanelStyle(InputIndicatorCompanion::Cat, 1, 100);
  const auto enlarged = macInputIndicatorPanelStyle(InputIndicatorCompanion::Cat, 1, 150);
  const auto grown = macInputIndicatorPanelStyle(InputIndicatorCompanion::Cat, 2, 150);
  QCOMPARE(enlarged.width, normal.width * 1.5);
  QCOMPARE(enlarged.canvasHeight, normal.canvasHeight * 1.5);
  QCOMPARE(enlarged.visualScale, normal.visualScale * 1.5);
  QCOMPARE(grown.visualScale, normal.visualScale * 3.0);

  const InputIndicatorPoint cursor{.x = 700, .y = -400};
  const InputIndicatorSize badge{.width = enlarged.width, .height = enlarged.height};
  for (const auto position :
       {InputIndicatorPosition::CursorBottomRight, InputIndicatorPosition::CursorBottomLeft,
        InputIndicatorPosition::CursorTopRight, InputIndicatorPosition::CursorTopLeft,
        InputIndicatorPosition::CursorFollowApproach}) {
    const auto near = positionInputIndicator(
        cursor, badge, windowsScreen(), position, 7, enlarged.screenMargin,
        position == InputIndicatorPosition::CursorFollowApproach ? std::optional<double>{0.0} : std::nullopt
    );
    const auto far = positionInputIndicator(
        cursor, badge, windowsScreen(), position, 47, enlarged.screenMargin,
        position == InputIndicatorPosition::CursorFollowApproach ? std::optional<double>{0.0} : std::nullopt
    );
    QVERIFY(near);
    QVERIFY(far);
    QVERIFY(std::hypot(far->x - near->x, far->y - near->y) >= 39.0);
  }

  const auto displayed = macInputIndicatorDisplayRect({.x = 1, .y = 2, .width = 3, .height = 4}, 2, 150);
  QCOMPARE(displayed.width, 3 * normal.visualScale * 3.0);
  QCOMPARE(displayed.height, 4 * normal.visualScale * 3.0);
}

void WindowsInputIndicatorGeometryTests::catIdleLookBackTimelineHoldsTurnsAndReturns()
{
  using namespace deskflow::gui::input;
  const auto initial = inputIndicatorCatIdleLookBackInitialState();
  auto step = inputIndicatorCatIdleLookBackAdvance(initial, InputIndicatorMotionState::Idle, 1000, false);
  QCOMPARE(step.frame.phase, InputIndicatorCatIdleLookBackPhase::RearHold);
  QCOMPARE(step.frame.amount, 0.0);
  QVERIFY(step.frame.directionRight);
  QVERIFY(!step.frame.active);
  QVERIFY(step.frame.tailActive);
  QVERIFY(step.state.running);

  step = inputIndicatorCatIdleLookBackAdvance(step.state, InputIndicatorMotionState::Idle, 4999, false);
  QCOMPARE(step.frame.phase, InputIndicatorCatIdleLookBackPhase::RearHold);
  QCOMPARE(step.frame.amount, 0.0);

  step = inputIndicatorCatIdleLookBackAdvance(step.state, InputIndicatorMotionState::Idle, 5100, false);
  QCOMPARE(step.frame.phase, InputIndicatorCatIdleLookBackPhase::HeadTiltLeft);
  QCOMPARE(step.frame.headTilt, -1.0);
  QCOMPARE(step.frame.amount, 0.0);
  QVERIFY(step.frame.active);

  step = inputIndicatorCatIdleLookBackAdvance(step.state, InputIndicatorMotionState::Idle, 5450, false);
  QCOMPARE(step.frame.phase, InputIndicatorCatIdleLookBackPhase::HeadTiltRight);
  QCOMPARE(step.frame.headTilt, 1.0);
  QCOMPARE(step.frame.amount, 0.0);
  QVERIFY(step.frame.active);

  step = inputIndicatorCatIdleLookBackAdvance(step.state, InputIndicatorMotionState::Idle, 5975, false);
  QCOMPARE(step.frame.phase, InputIndicatorCatIdleLookBackPhase::Turning);
  QCOMPARE(step.frame.amount, 0.5);
  QVERIFY(step.frame.active);

  step = inputIndicatorCatIdleLookBackAdvance(step.state, InputIndicatorMotionState::Idle, 6200, false);
  QCOMPARE(step.frame.phase, InputIndicatorCatIdleLookBackPhase::GlanceHold);
  QCOMPARE(step.frame.amount, 1.0);

  step = inputIndicatorCatIdleLookBackAdvance(step.state, InputIndicatorMotionState::Idle, 6700, false);
  QCOMPARE(step.frame.phase, InputIndicatorCatIdleLookBackPhase::Returning);
  QCOMPARE(step.frame.amount, 1.0);

  step = inputIndicatorCatIdleLookBackAdvance(step.state, InputIndicatorMotionState::Idle, 6950, false);
  QCOMPARE(step.frame.phase, InputIndicatorCatIdleLookBackPhase::Returning);
  QCOMPARE(step.frame.amount, 0.5);

  step = inputIndicatorCatIdleLookBackAdvance(step.state, InputIndicatorMotionState::Idle, 7200, false);
  QCOMPARE(step.frame.phase, InputIndicatorCatIdleLookBackPhase::RearHold);
  QCOMPARE(step.frame.amount, 0.0);
  QVERIFY(!step.frame.active);
  QVERIFY(!step.frame.directionRight);

  const auto laterHold = inputIndicatorCatIdleLookBackAdvance(step.state, InputIndicatorMotionState::Idle, 8000, false);
  QCOMPARE(laterHold.frame.phase, InputIndicatorCatIdleLookBackPhase::RearHold);
  QCOMPARE(laterHold.frame.amount, 0.0);

  const auto cancelled = inputIndicatorCatIdleLookBackAdvance(step.state, InputIndicatorMotionState::Walk, 6500, false);
  QVERIFY(!cancelled.state.running);
  QVERIFY(!cancelled.frame.active);
  QCOMPARE(cancelled.frame.amount, 0.0);
  QVERIFY(!cancelled.frame.tailActive);

  const auto reentered =
      inputIndicatorCatIdleLookBackAdvance(cancelled.state, InputIndicatorMotionState::Idle, 8000, false);
  QCOMPARE(reentered.frame.phase, InputIndicatorCatIdleLookBackPhase::RearHold);
  QCOMPARE(reentered.frame.amount, 0.0);
  QCOMPARE(reentered.state.startedMilliseconds, 8000.0);
  QVERIFY(reentered.frame.tailActive);
  QCOMPARE(reentered.frame.tailSway, 0.0);

  const auto reduced = inputIndicatorCatIdleLookBackAdvance(initial, InputIndicatorMotionState::Idle, 10000, true);
  QVERIFY(!reduced.state.running);
  QVERIFY(!reduced.frame.active);
  QCOMPARE(reduced.frame.amount, 0.0);
  QVERIFY(!reduced.frame.tailActive);
  QCOMPARE(reduced.frame.tailSway, 0.0);

  const auto tailStart = inputIndicatorCatIdleLookBackAdvance(initial, InputIndicatorMotionState::Idle, 1000, false);
  const auto quarterTail =
      inputIndicatorCatIdleLookBackAdvance(tailStart.state, InputIndicatorMotionState::Idle, 2800, false);
  const auto oppositeTail =
      inputIndicatorCatIdleLookBackAdvance(quarterTail.state, InputIndicatorMotionState::Idle, 6400, false);
  QVERIFY(quarterTail.frame.tailSway > 0.95);
  QVERIFY(oppositeTail.frame.tailSway < -0.95);
}

void WindowsInputIndicatorGeometryTests::catIdleLookBackDeformsOnlyUpperHead()
{
  using namespace deskflow::gui::input;
  const auto pose = inputIndicatorCatPose(InputIndicatorMotionState::Idle, 0, false);
  const InputIndicatorPoint paw{.x = 11.0, .y = 4.2};
  const InputIndicatorPoint tail{.x = 3.3, .y = 6.3};
  const InputIndicatorPoint shoulder{.x = 18.5, .y = 14.0};
  const InputIndicatorPoint ear{.x = 18.0, .y = 20.0};
  const InputIndicatorCatIdleLookBackFrame rightPeak{
      .phase = InputIndicatorCatIdleLookBackPhase::GlanceHold,
      .progress = 1,
      .amount = 1,
      .directionRight = true,
      .active = true,
  };
  const InputIndicatorCatIdleLookBackFrame leftPeak{
      .phase = InputIndicatorCatIdleLookBackPhase::GlanceHold,
      .progress = 1,
      .amount = 1,
      .directionRight = false,
      .active = true,
  };

  const auto restShoulder = inputIndicatorCatIdleLookBackPoint(pose, shoulder, {});
  QCOMPARE(restShoulder.x, shoulder.x);
  QCOMPARE(restShoulder.y, shoulder.y);
  const auto rightPaw = inputIndicatorCatIdleLookBackPoint(pose, paw, rightPeak);
  const auto leftTail = inputIndicatorCatIdleLookBackPoint(pose, tail, leftPeak);
  QCOMPARE(rightPaw.x, paw.x);
  QCOMPARE(rightPaw.y, paw.y);
  QCOMPARE(leftTail.x, tail.x);
  QCOMPARE(leftTail.y, tail.y);

  const InputIndicatorCatIdleLookBackFrame tailLeftPeak{
      .tailSway = -1,
      .tailActive = true,
  };
  const auto swayedTail = inputIndicatorCatIdleRearTailPoint(pose, tail, tailLeftPeak);
  const auto fixedPaw = inputIndicatorCatIdleRearTailPoint(pose, paw, tailLeftPeak);
  QVERIFY(std::hypot(swayedTail.x - tail.x, swayedTail.y - tail.y) >= 0.65);
  QVERIFY(std::hypot(swayedTail.x - tail.x, swayedTail.y - tail.y) <= 1.0);
  QCOMPARE(fixedPaw.x, paw.x);
  QCOMPARE(fixedPaw.y, paw.y);

  const auto rightShoulder = inputIndicatorCatIdleLookBackPoint(pose, shoulder, rightPeak);
  const auto leftShoulder = inputIndicatorCatIdleLookBackPoint(pose, shoulder, leftPeak);
  const auto rightEar = inputIndicatorCatIdleLookBackPoint(pose, ear, rightPeak);
  QVERIFY(rightShoulder.x > shoulder.x + 0.6);
  QVERIFY(leftShoulder.x < shoulder.x - 0.6);
  QVERIFY(std::hypot(rightEar.x - ear.x, rightEar.y - ear.y) > 0.8);
  QVERIFY(std::hypot(rightEar.x - ear.x, rightEar.y - ear.y) <= 2.8);

  const InputIndicatorCatIdleLookBackFrame leftTick{
      .phase = InputIndicatorCatIdleLookBackPhase::HeadTiltLeft,
      .progress = 0.5,
      .headTilt = -1,
      .directionRight = true,
      .active = true,
  };
  const InputIndicatorCatIdleLookBackFrame rightTick{
      .phase = InputIndicatorCatIdleLookBackPhase::HeadTiltRight,
      .progress = 0.5,
      .headTilt = 1,
      .directionRight = true,
      .active = true,
  };
  const auto leftTickEar = inputIndicatorCatIdleLookBackPoint(pose, ear, leftTick);
  const auto rightTickEar = inputIndicatorCatIdleLookBackPoint(pose, ear, rightTick);
  QVERIFY(leftTickEar.x < ear.x);
  QVERIFY(rightTickEar.x > ear.x);
  const double leftTickDistance = std::hypot(leftTickEar.x - ear.x, leftTickEar.y - ear.y);
  const double rightTickDistance = std::hypot(rightTickEar.x - ear.x, rightTickEar.y - ear.y);
  QVERIFY(leftTickDistance > 0.05);
  QVERIFY(rightTickDistance > 0.05);
  QVERIFY(leftTickDistance <= 1.2);
  QVERIFY(rightTickDistance <= 1.2);
}

void WindowsInputIndicatorGeometryTests::catIdleRearIsTallAndLookBackStaysContained()
{
  using namespace deskflow::gui::input;
  const auto pose = inputIndicatorCatPose(InputIndicatorMotionState::Idle, 0, false);
  const auto artwork = macInputIndicatorCatArtwork(pose.artworkFrame);
  double bodyMinX = std::numeric_limits<double>::infinity();
  double bodyMaxX = -std::numeric_limits<double>::infinity();
  double bodyMinY = std::numeric_limits<double>::infinity();
  double bodyMaxY = -std::numeric_limits<double>::infinity();
  double rearHeadMaxX = -std::numeric_limits<double>::infinity();
  double peekHeadMaxX = -std::numeric_limits<double>::infinity();
  bool leftEar = false;
  bool rightEar = false;
  for (const auto &command : artwork.near) {
    const std::array points{
        InputIndicatorPoint{.x = command.x1, .y = command.y1},
        InputIndicatorPoint{.x = command.x2, .y = command.y2},
        InputIndicatorPoint{.x = command.x3, .y = command.y3},
    };
    const int count = command.type == MacInputIndicatorCatPathCommandType::Cubic ? 3 : 1;
    for (int index = 0; index < count; ++index) {
      const auto point = points[static_cast<std::size_t>(index)];
      if (point.x < 7.5) {
        continue;
      }
      bodyMinX = std::min(bodyMinX, point.x);
      bodyMaxX = std::max(bodyMaxX, point.x);
      bodyMinY = std::min(bodyMinY, point.y);
      bodyMaxY = std::max(bodyMaxY, point.y);
      leftEar |= point.y >= 19.0 && point.x <= 14.0;
      rightEar |= point.y >= 19.0 && point.x >= 16.0;
      if (point.y >= 14.0) {
        rearHeadMaxX = std::max(rearHeadMaxX, point.x);
        const auto peekPoint = inputIndicatorCatIdleLookBackPoint(
            pose, point,
            {
                .phase = InputIndicatorCatIdleLookBackPhase::GlanceHold,
                .progress = 1,
                .amount = 1,
                .directionRight = true,
                .active = true,
            }
        );
        peekHeadMaxX = std::max(peekHeadMaxX, peekPoint.x);
      }
    }
  }
  QVERIFY(bodyMaxY - bodyMinY >= 17.0);
  QVERIFY(bodyMaxX - bodyMinX <= 15.5);
  QVERIFY(leftEar);
  QVERIFY(rightEar);
  QVERIFY(bodyMaxY >= 20.0);
  const double headReveal = peekHeadMaxX - rearHeadMaxX;
  QVERIFY(headReveal >= 0.8 && headReveal <= 2.4);
}

void WindowsInputIndicatorGeometryTests::catFaceRoundingPreservesIdleRearAndSoftensMovingPoses()
{
  using namespace deskflow::gui::input;
  const struct
  {
    InputIndicatorMotionState state;
    double phase;
    InputIndicatorCatArtworkFrame frame;
  } poses[] = {
      {InputIndicatorMotionState::Idle, 0.0, InputIndicatorCatArtworkFrame::IdleNeutral},
      {InputIndicatorMotionState::Idle, 0.25, InputIndicatorCatArtworkFrame::IdleRise},
      {InputIndicatorMotionState::Idle, 0.75, InputIndicatorCatArtworkFrame::IdleFall},
      {InputIndicatorMotionState::Walk, 0.0, InputIndicatorCatArtworkFrame::WalkReach},
      {InputIndicatorMotionState::Walk, 0.34, InputIndicatorCatArtworkFrame::WalkPass},
      {InputIndicatorMotionState::Walk, 0.67, InputIndicatorCatArtworkFrame::WalkPush},
      {InputIndicatorMotionState::Run, 0.0, InputIndicatorCatArtworkFrame::RunCoil},
      {InputIndicatorMotionState::Run, 0.34, InputIndicatorCatArtworkFrame::RunAir},
      {InputIndicatorMotionState::Run, 0.67, InputIndicatorCatArtworkFrame::RunLand},
  };

  for (const auto &testPose : poses) {
    const auto pose = inputIndicatorCatPose(testPose.state, testPose.phase, false);
    QCOMPARE(pose.artworkFrame, testPose.frame);
    const auto artwork = macInputIndicatorCatArtwork(pose.artworkFrame);
    double rawMaximumX = -1;
    double roundedMaximumX = -1;
    const auto visit = [&](InputIndicatorPoint point) {
      if (point.x < pose.headBounds.x || point.y < pose.headBounds.y ||
          point.y > pose.headBounds.y + pose.headBounds.height) {
        return;
      }
      rawMaximumX = std::max(rawMaximumX, point.x);
      const auto rounded = inputIndicatorCatRoundedFacePoint(point, pose);
      roundedMaximumX = std::max(roundedMaximumX, rounded.x);
      QVERIFY(rounded.x <= point.x + 1e-9);
    };
    for (const auto &command : artwork.near) {
      visit({.x = command.x1, .y = command.y1});
      if (command.type == MacInputIndicatorCatPathCommandType::Cubic) {
        visit({.x = command.x2, .y = command.y2});
        visit({.x = command.x3, .y = command.y3});
      }
    }
    QVERIFY(rawMaximumX > pose.headBounds.x);
    if (testPose.state == InputIndicatorMotionState::Idle) {
      QVERIFY(std::abs(rawMaximumX - roundedMaximumX) <= 1e-9);
    } else {
      QVERIFY(rawMaximumX - roundedMaximumX >= 0.25);
    }

    const InputIndicatorPoint body{
        .x = pose.torsoBounds.x,
        .y = pose.torsoBounds.y + pose.torsoBounds.height / 2.0,
    };
    const auto roundedBody = inputIndicatorCatRoundedFacePoint(body, pose);
    QCOMPARE(roundedBody.x, body.x);
    QCOMPARE(roundedBody.y, body.y);
    const InputIndicatorPoint labelCenter{
        .x = pose.innerLanguageBounds.x + pose.innerLanguageBounds.width / 2.0,
        .y = pose.innerLanguageBounds.y + pose.innerLanguageBounds.height / 2.0,
    };
    const auto roundedLabel = inputIndicatorCatRoundedFacePoint(labelCenter, pose);
    QCOMPARE(roundedLabel.x, labelCenter.x);
    QCOMPARE(roundedLabel.y, labelCenter.y);
  }
}

void WindowsInputIndicatorGeometryTests::catMovingFacePathsStayPointEquivalent()
{
  using namespace deskflow::gui::input;
  const struct
  {
    InputIndicatorMotionState state;
    double phase;
    InputIndicatorCatArtworkFrame frame;
  } poses[] = {
      {InputIndicatorMotionState::Walk, 0.0, InputIndicatorCatArtworkFrame::WalkReach},
      {InputIndicatorMotionState::Walk, 0.34, InputIndicatorCatArtworkFrame::WalkPass},
      {InputIndicatorMotionState::Walk, 0.67, InputIndicatorCatArtworkFrame::WalkPush},
      {InputIndicatorMotionState::Run, 0.0, InputIndicatorCatArtworkFrame::RunCoil},
      {InputIndicatorMotionState::Run, 0.34, InputIndicatorCatArtworkFrame::RunAir},
      {InputIndicatorMotionState::Run, 0.67, InputIndicatorCatArtworkFrame::RunLand},
  };
  const InputIndicatorCatIdleTailFrame tail{
      .motion = InputIndicatorCatIdleTailMotion::RelaxedSway,
      .progress = 0.6,
      .active = true,
  };
  const InputIndicatorCatStartleFrame startle{
      .active = true,
      .progress = 0.42,
      .recoilOffsetX = -0.2,
      .horizontalScale = 0.96,
      .dorsalLift = 0.7,
      .haloScale = 1.04,
      .haloAlpha = 0.08,
  };
  const double headings[] = {
      0, M_PI / 4, M_PI / 2, 3 * M_PI / 4, M_PI, 5 * M_PI / 4, 3 * M_PI / 2, 7 * M_PI / 4,
  };

  for (const auto &testPose : poses) {
    const auto pose = inputIndicatorCatPose(testPose.state, testPose.phase, false);
    QCOMPARE(pose.artworkFrame, testPose.frame);
    const auto artwork = macInputIndicatorCatArtwork(testPose.frame);
    for (const bool facesRight : {true, false}) {
      for (const auto heading : headings) {
        for (const auto part : {InputIndicatorCatArtworkPart::Near, InputIndicatorCatArtworkPart::Far}) {
          const auto &commands = part == InputIndicatorCatArtworkPart::Near ? artwork.near : artwork.far;
          for (const auto &command : commands) {
            if (command.type == MacInputIndicatorCatPathCommandType::Close) {
              continue;
            }
            const std::array points{
                InputIndicatorPoint{.x = command.x1, .y = command.y1},
                InputIndicatorPoint{.x = command.x2, .y = command.y2},
                InputIndicatorPoint{.x = command.x3, .y = command.y3},
            };
            const auto count = command.type == MacInputIndicatorCatPathCommandType::Cubic ? 3 : 1;
            for (int index = 0; index < count; ++index) {
              const auto point = points[static_cast<std::size_t>(index)];
              const auto legacy = legacyCatArtworkPoint(
                  pose, point, tail, part == InputIndicatorCatArtworkPart::Near, startle, facesRight, heading
              );
              const auto current =
                  inputIndicatorCatArtworkPoint(pose, point, tail, startle, part, facesRight, 1, heading);
              QVERIFY(std::abs(current.x - legacy.x) <= 1e-12);
              QVERIFY(std::abs(current.y - legacy.y) <= 1e-12);
            }
          }
        }
      }
    }
  }
}

void WindowsInputIndicatorGeometryTests::catPoseTransitionReachesBothEndpoints()
{
  using namespace deskflow::gui::input;
  const auto state = inputIndicatorCatPoseTransitionInitialState();
  auto walking = inputIndicatorCatPoseTransitionAdvance(state, InputIndicatorMotionState::Walk, 0.25, 0, false);
  QVERIFY(!walking.frame.active);
  QCOMPARE(walking.frame.idleWeight, 0.0);
  QCOMPARE(walking.frame.movingState, InputIndicatorMotionState::Walk);

  auto sitting = inputIndicatorCatPoseTransitionAdvance(walking.state, InputIndicatorMotionState::Idle, 0, 100, false);
  QVERIFY(sitting.frame.active);
  QVERIFY(sitting.frame.targetIdle);
  QCOMPARE(sitting.frame.idleWeight, 0.0);
  sitting = inputIndicatorCatPoseTransitionAdvance(sitting.state, InputIndicatorMotionState::Idle, 0, 260, false);
  QCOMPARE(sitting.frame.idleWeight, 0.5);
  sitting = inputIndicatorCatPoseTransitionAdvance(sitting.state, InputIndicatorMotionState::Idle, 0, 420, false);
  QVERIFY(!sitting.frame.active);
  QVERIFY(sitting.frame.targetIdle);
  QCOMPARE(sitting.frame.idleWeight, 1.0);

  auto running = inputIndicatorCatPoseTransitionAdvance(sitting.state, InputIndicatorMotionState::Run, 0.4, 500, false);
  QVERIFY(running.frame.active);
  QVERIFY(!running.frame.targetIdle);
  QCOMPARE(running.frame.idleWeight, 1.0);
  running = inputIndicatorCatPoseTransitionAdvance(running.state, InputIndicatorMotionState::Run, 0.55, 660, false);
  QCOMPARE(running.frame.idleWeight, 0.5);
  QCOMPARE(running.frame.movingState, InputIndicatorMotionState::Run);
  QCOMPARE(running.frame.movingPhase, 0.55);
  running = inputIndicatorCatPoseTransitionAdvance(running.state, InputIndicatorMotionState::Run, 0.8, 820, false);
  QVERIFY(!running.frame.active);
  QCOMPARE(running.frame.idleWeight, 0.0);
}

void WindowsInputIndicatorGeometryTests::catPoseTransitionReversesWithoutJump()
{
  using namespace deskflow::gui::input;
  auto moving = inputIndicatorCatPoseTransitionAdvance(
      inputIndicatorCatPoseTransitionInitialState(), InputIndicatorMotionState::Walk, 0.2, 0, false
  );
  auto sitting = inputIndicatorCatPoseTransitionAdvance(moving.state, InputIndicatorMotionState::Idle, 0, 1000, false);
  sitting = inputIndicatorCatPoseTransitionAdvance(sitting.state, InputIndicatorMotionState::Idle, 0, 1080, false);
  const double interruptedWeight = sitting.frame.idleWeight;
  QVERIFY(interruptedWeight > 0 && interruptedWeight < 1);

  auto reversing =
      inputIndicatorCatPoseTransitionAdvance(sitting.state, InputIndicatorMotionState::Walk, 0.35, 1080, false);
  QVERIFY(reversing.frame.active);
  QCOMPARE(reversing.frame.idleWeight, interruptedWeight);
  reversing =
      inputIndicatorCatPoseTransitionAdvance(reversing.state, InputIndicatorMotionState::Walk, 0.4, 1120, false);
  QVERIFY(reversing.frame.idleWeight < interruptedWeight);

  auto reversingAgain =
      inputIndicatorCatPoseTransitionAdvance(reversing.state, InputIndicatorMotionState::Idle, 0, 1120, false);
  QCOMPARE(reversingAgain.frame.idleWeight, reversing.frame.idleWeight);
  reversingAgain =
      inputIndicatorCatPoseTransitionAdvance(reversingAgain.state, InputIndicatorMotionState::Idle, 0, 1280, false);
  QVERIFY(reversingAgain.frame.idleWeight > reversing.frame.idleWeight);

  const auto runChange =
      inputIndicatorCatPoseTransitionAdvance(moving.state, InputIndicatorMotionState::Run, 0.55, 50, false);
  QVERIFY(!runChange.frame.active);
  QCOMPARE(runChange.frame.movingState, InputIndicatorMotionState::Run);
  QCOMPARE(runChange.frame.movingPhase, 0.55);
}

void WindowsInputIndicatorGeometryTests::catPoseTransitionReducedAndIdleMotionReset()
{
  using namespace deskflow::gui::input;
  auto state = inputIndicatorCatPoseTransitionInitialState();
  const auto walking = inputIndicatorCatPoseTransitionAdvance(
      state, InputIndicatorMotionState::Walk, std::numeric_limits<double>::quiet_NaN(), 100, false
  );
  QVERIFY(std::isfinite(walking.frame.movingPhase));

  const auto reducedIdle =
      inputIndicatorCatPoseTransitionAdvance(walking.state, InputIndicatorMotionState::Idle, 0, 200, true);
  QVERIFY(!reducedIdle.frame.active);
  QCOMPARE(reducedIdle.frame.idleWeight, 1.0);

  const auto reducedMoving =
      inputIndicatorCatPoseTransitionAdvance(reducedIdle.state, InputIndicatorMotionState::Run, 0.5, 250, true);
  QVERIFY(!reducedMoving.frame.active);
  QCOMPARE(reducedMoving.frame.idleWeight, 0.0);
  QCOMPARE(reducedMoving.frame.movingState, InputIndicatorMotionState::Run);

  state = inputIndicatorCatPoseTransitionInitialState();
  const auto freshIdle = inputIndicatorCatPoseTransitionAdvance(state, InputIndicatorMotionState::Idle, 0, 300, false);
  QVERIFY(!freshIdle.frame.active);
  QCOMPARE(freshIdle.frame.idleWeight, 1.0);
}

void WindowsInputIndicatorGeometryTests::catPoseTransitionMicroMotionsCoverEveryQuarter()
{
  using namespace deskflow::gui::input;
  constexpr std::array<double, 14> samples{
      0.0, 0.0625, 0.125, 0.1875, 0.25, 0.3125, 0.375, 0.4375, 0.5, 0.5625, 0.625, 0.6875, 0.75, 1.0,
  };
  std::set<unsigned int> phaseIds;
  std::set<unsigned int> reversePhaseIds;
  for (const double sample : samples) {
    const auto frame = transitionStepAtSample(sample, true).frame;
    const auto reverseFrame = transitionStepAtSample(sample, false, InputIndicatorMotionState::Run, 0.5).frame;
    for (const auto &micro : {frame.micro, reverseFrame.micro}) {
      QVERIFY(std::isfinite(micro.canonicalProgress));
      QVERIFY(std::isfinite(micro.localProgress));
      QVERIFY(std::isfinite(micro.pawHaunch));
      QVERIFY(std::isfinite(micro.upperTurn));
      QVERIFY(std::isfinite(micro.headAlign));
      QVERIFY(std::abs(micro.canonicalProgress - sample) < 1e-9);
    }

    const bool peakSample = sample > 0 && sample < 0.75 && sample != 0.25 && sample != 0.5;
    if (peakSample) {
      QVERIFY(frame.micro.active);
      QVERIFY(reverseFrame.micro.active);
      phaseIds.insert(static_cast<unsigned int>(frame.micro.quarter * 3 + frame.micro.subphase));
      reversePhaseIds.insert(
          static_cast<unsigned int>(reverseFrame.micro.quarter * 3 + reverseFrame.micro.subphase)
      );
    } else {
      QVERIFY(!frame.micro.active);
      QVERIFY(!reverseFrame.micro.active);
      QCOMPARE(frame.micro.pawHaunch, 0.0);
      QCOMPARE(frame.micro.upperTurn, 0.0);
      QCOMPARE(frame.micro.headAlign, 0.0);
    }
  }
  QCOMPARE(phaseIds.size(), 9U);
  QCOMPARE(reversePhaseIds.size(), 9U);

  for (const double quarterStart : {0.0, 0.25, 0.5}) {
    const auto paw = transitionStepAtSample(quarterStart + 0.0625).frame.micro;
    const auto turn = transitionStepAtSample(quarterStart + 0.125).frame.micro;
    const auto head = transitionStepAtSample(quarterStart + 0.1875).frame.micro;
    QVERIFY(std::abs(paw.pawHaunch) > 0.20);
    QCOMPARE(paw.upperTurn, 0.0);
    QCOMPARE(paw.headAlign, 0.0);
    QCOMPARE(turn.pawHaunch, 0.0);
    QVERIFY(std::abs(turn.upperTurn) > 0.20);
    QCOMPARE(turn.headAlign, 0.0);
    QCOMPARE(head.pawHaunch, 0.0);
    QCOMPARE(head.upperTurn, 0.0);
    QVERIFY(std::abs(head.headAlign) > 0.20);
  }

  const auto interrupted = transitionStepAtSample(0.375);
  const auto reverse = inputIndicatorCatPoseTransitionAdvance(
                           interrupted.state, InputIndicatorMotionState::Walk, 0.25,
                           0.375 * kInputIndicatorCatPoseTransitionDurationMilliseconds, false
  )
                           .frame;
  QCOMPARE(reverse.idleWeight, interrupted.frame.idleWeight);
  QCOMPARE(reverse.micro.canonicalProgress, interrupted.frame.micro.canonicalProgress);
  QCOMPARE(reverse.micro.pawHaunch, interrupted.frame.micro.pawHaunch);
  QCOMPARE(reverse.micro.upperTurn, interrupted.frame.micro.upperTurn);
  QCOMPARE(reverse.micro.headAlign, interrupted.frame.micro.headAlign);
}

void WindowsInputIndicatorGeometryTests::catPoseTransitionMicroMotionsWarpApprovedRegionsOnly()
{
  using namespace deskflow::gui::input;
  const auto movingPose = inputIndicatorCatPose(InputIndicatorMotionState::Walk, 0.25, false);
  const auto idlePose = inputIndicatorCatPose(InputIndicatorMotionState::Idle, 0, false);
  const InputIndicatorPoint frontPaw{
      .x = 19.0,
      .y = 4.0,
  };
  const InputIndicatorPoint upperBody{
      .x = 15.0,
      .y = 11.0,
  };
  const InputIndicatorPoint head{
      .x = 18.5,
      .y = 15.0,
  };
  for (const auto *pose : {&movingPose, &idlePose}) {
    const bool idleEndpoint = pose == &idlePose;
    const auto pawOffset = inputIndicatorCatPoseTransitionMicroOffset(
        *pose, frontPaw, transitionStepAtSample(0.0625).frame.micro, idleEndpoint
    );
    const auto upperOffset = inputIndicatorCatPoseTransitionMicroOffset(
        *pose, upperBody, transitionStepAtSample(0.125).frame.micro, idleEndpoint
    );
    const auto headOffset = inputIndicatorCatPoseTransitionMicroOffset(
        *pose, head, transitionStepAtSample(0.1875).frame.micro, idleEndpoint
    );
    QVERIFY(std::hypot(pawOffset.x, pawOffset.y) > 0.08);
    QVERIFY(std::hypot(upperOffset.x, upperOffset.y) > 0.10);
    QVERIFY(std::hypot(headOffset.x, headOffset.y) > 0.08);
    QVERIFY(std::abs(pawOffset.x) <= 0.70);
    QVERIFY(std::abs(pawOffset.y) <= 0.70);
    QVERIFY(std::abs(upperOffset.x) <= 0.55);
    QVERIFY(std::abs(upperOffset.y) <= 0.55);
    QVERIFY(std::abs(headOffset.x) <= 0.45);
    QVERIFY(std::abs(headOffset.y) <= 0.45);
  }

  for (const double progress : {0.0, 0.25, 0.5, 0.75, 1.0}) {
    const auto frame = transitionStepAtSample(progress).frame.micro;
    for (const auto &pose : {movingPose, idlePose}) {
      for (const auto &point : {frontPaw, upperBody, head}) {
        const auto offset = inputIndicatorCatPoseTransitionMicroOffset(pose, point, frame, false);
        QCOMPARE(offset.x, 0.0);
        QCOMPARE(offset.y, 0.0);
      }
    }
  }
}

void WindowsInputIndicatorGeometryTests::catPoseTransitionHasDistinctIntermediateFrames()
{
  using namespace deskflow::gui::input;
  const InputIndicatorPoint movingHead{.x = 23.0, .y = 14.0};
  const InputIndicatorPoint movingHaunch{.x = 15.5, .y = 8.0};
  const InputIndicatorPoint rearEar{.x = 19.0, .y = 20.5};
  InputIndicatorCatPoseTransitionFrame frame{
      .active = true,
      .idleWeight = 0,
      .movingState = InputIndicatorMotionState::Walk,
      .movingPhase = 0.25,
      .targetIdle = true,
  };
  const auto exactMoving = inputIndicatorCatPoseTransitionPoint(movingHead, frame, false);
  QCOMPARE(exactMoving.x, movingHead.x);
  QCOMPARE(exactMoving.y, movingHead.y);

  frame.idleWeight = 1;
  const auto exactRear = inputIndicatorCatPoseTransitionPoint(rearEar, frame, true);
  QCOMPARE(exactRear.x, rearEar.x);
  QCOMPARE(exactRear.y, rearEar.y);

  frame.idleWeight = 0;
  const auto movingLabel =
      macInputIndicatorCatPoseTransitionLabelPreference(deskflow::input::InputIndicatorSource::Korean2Set, frame);
  QCOMPARE(movingLabel.pointSize, 6.4);
  QCOMPARE(movingLabel.minimumPointSize, 6.0);
  frame.idleWeight = 0.5;
  const auto middleLabel =
      macInputIndicatorCatPoseTransitionLabelPreference(deskflow::input::InputIndicatorSource::Korean2Set, frame);
  QCOMPARE(middleLabel.pointSize, 6.6);
  QCOMPARE(middleLabel.minimumPointSize, 6.15);
  frame.idleWeight = 1;
  const auto idleLabel =
      macInputIndicatorCatPoseTransitionLabelPreference(deskflow::input::InputIndicatorSource::Korean2Set, frame);
  QCOMPARE(idleLabel.pointSize, 6.8);
  QCOMPARE(idleLabel.minimumPointSize, 6.3);

  frame.idleWeight = std::numeric_limits<double>::quiet_NaN();
  const auto invalidWeight = inputIndicatorCatPoseTransitionPoint(rearEar, frame, true);
  QCOMPARE(invalidWeight.x, rearEar.x);
  QCOMPARE(invalidWeight.y, rearEar.y);
  frame.idleWeight = 0.5;
  const auto invalidPoint = inputIndicatorCatPoseTransitionPoint(
      {.x = std::numeric_limits<double>::quiet_NaN(), .y = rearEar.y}, frame, true
  );
  QVERIFY(std::isnan(invalidPoint.x));
  QCOMPARE(invalidPoint.y, rearEar.y);

  const double weights[] = {0.25, 0.5, 0.75};
  double previousMovingDistance = 0;
  double previousRearExpansion = 0;
  for (const double weight : weights) {
    frame.idleWeight = weight;
    const auto moved = inputIndicatorCatPoseTransitionPoint(movingHead, frame, false);
    const auto seated = inputIndicatorCatPoseTransitionPoint(rearEar, frame, true);
    QVERIFY(std::isfinite(moved.x));
    QVERIFY(std::isfinite(moved.y));
    QVERIFY(std::isfinite(seated.x));
    QVERIFY(std::isfinite(seated.y));
    const double movingDistance = std::abs(moved.x - movingHead.x);
    const double rearExpansion = std::abs(seated.x - rearEar.x) + std::abs(seated.y - rearEar.y);
    QVERIFY(movingDistance >= previousMovingDistance - 1e-9);
    QVERIFY(rearExpansion <= previousRearExpansion + 100.0);
    previousMovingDistance = movingDistance;
    if (weight == 0.25) {
      previousRearExpansion = rearExpansion;
    } else {
      QVERIFY(rearExpansion <= previousRearExpansion + 1e-9);
      previousRearExpansion = rearExpansion;
    }
  }

  frame.idleWeight = 0.5;
  const auto paw = inputIndicatorCatPoseTransitionPoint(movingHaunch, frame, false);
  QVERIFY(std::hypot(paw.x - movingHaunch.x, paw.y - movingHaunch.y) <= 2.0);
}

QTEST_MAIN(WindowsInputIndicatorGeometryTests)
