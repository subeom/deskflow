/*
 * SPDX-FileCopyrightText: (C) 2026 Deskflow Developers
 * SPDX-License-Identifier: GPL-2.0-only WITH LicenseRef-OpenSSL-Exception
 */

#include "WindowsInputIndicatorGeometryTests.h"

#include "gui/input/InputIndicatorGeometry.h"
#include "gui/input/MacInputIndicatorPanel.h"

#include <QTest>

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
        {.x = 4088, .y = -500},
        {.width = style.canvasWidth, .height = style.canvasHeight},
        {.x = style.canvasOffsetX, .y = style.canvasOffsetY},
        screens[1], style.screenMargin
    );
    QVERIFY(clamped);
    QVERIFY(clamped->x - style.canvasOffsetX >= screens[1].x + style.screenMargin);
    QVERIFY(
        clamped->x - style.canvasOffsetX + style.canvasWidth <=
        screens[1].x + screens[1].width - style.screenMargin
    );
    QVERIFY(clamped->y - style.canvasOffsetY >= screens[1].y + style.screenMargin);
    QVERIFY(
        clamped->y - style.canvasOffsetY + style.canvasHeight <=
        screens[1].y + screens[1].height - style.screenMargin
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

QTEST_MAIN(WindowsInputIndicatorGeometryTests)
