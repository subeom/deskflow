/*
 * SPDX-FileCopyrightText: (C) 2026 Deskflow Developers
 * SPDX-License-Identifier: GPL-2.0-only WITH LicenseRef-OpenSSL-Exception
 */

#pragma once

#include <QObject>

class WindowsInputIndicatorGeometryTests : public QObject
{
  Q_OBJECT

private Q_SLOTS:
  void windowsCoordinatesClampAtEveryScreenEdge();
  void virtualScreensChooseTheCursorMonitor();
  void monitorSeamSwitchesAndClampsWholeCanvas();
  void followApproachUsesWindowsYUpProjection();
  void baseScaleAndCursorDistanceComposeAcrossPositions();
  void catIdleLookBackTimelineHoldsTurnsAndReturns();
  void catIdleLookBackDeformsOnlyUpperHead();
  void catIdleRearIsTallAndLookBackStaysContained();
  void catFaceRoundingPreservesIdleRearAndSoftensMovingPoses();
  void catMovingFacePathsStayPointEquivalent();
  void catPoseTransitionReachesBothEndpoints();
  void catPoseTransitionReversesWithoutJump();
  void catPoseTransitionReducedAndIdleMotionReset();
  void catPoseTransitionMicroMotionsCoverEveryQuarter();
  void catPoseTransitionMicroMotionsWarpApprovedRegionsOnly();
  void catPoseTransitionHasDistinctIntermediateFrames();
};
