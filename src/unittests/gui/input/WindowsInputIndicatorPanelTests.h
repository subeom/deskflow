/*
 * SPDX-FileCopyrightText: (C) 2026 Deskflow Developers
 * SPDX-License-Identifier: GPL-2.0-only WITH LicenseRef-OpenSSL-Exception
 */

#pragma once

#include <QObject>

class WindowsInputIndicatorPanelTests : public QObject
{
  Q_OBJECT

private Q_SLOTS:
  void showsEveryCompanionOnTheLocalScreen();
  void hidesForUnknownSource();
  void appliesBaseScaleAndCursorDistance();
  void rendersCapturableNonTransparentArtwork();
  void languageGlyphScalesWithCompanion();
  void languageGlyphScalesWithIdleGrowth();
  void monitorCrossingKeepsSingleOverlay();
  void monitorPositionsRetainSingleOverlay();
  void catPoseTransitionKeepsCanvasAnchored();
  void liveDualMonitorCrossingWhenRequested();
};
