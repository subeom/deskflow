/*
 * SPDX-FileCopyrightText: (C) 2026 Deskflow Developers
 * SPDX-License-Identifier: GPL-2.0-only WITH LicenseRef-OpenSSL-Exception
 */

#include "WindowsInputIndicatorPanelTests.h"

#include "gui/input/WindowsInputIndicatorPanel.h"

#include <QApplication>
#include <QGuiApplication>
#include <QImage>
#include <QScopeGuard>
#include <QScreen>
#include <QTest>
#include <QWidget>

#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include <Windows.h>

#include <algorithm>
#include <chrono>
#include <vector>

namespace {

deskflow::gui::input::InputIndicatorTarget localTarget()
{
  const auto geometry = QGuiApplication::primaryScreen()->geometry();
  const auto center = geometry.center();
  return {
      .point =
          {
              .x = static_cast<double>(center.x()),
              .y = -static_cast<double>(center.y()),
          },
      .kind = deskflow::gui::input::InputIndicatorTargetKind::Pointer,
  };
}

QWidget *indicatorView()
{
  for (auto *widget : QApplication::topLevelWidgets()) {
    if (widget->windowTitle() == QStringLiteral("Deskflow input indicator")) {
      return qobject_cast<QWidget *>(widget);
    }
  }
  return nullptr;
}

int visibleIndicatorViews()
{
  int count = 0;
  for (auto *widget : QApplication::topLevelWidgets()) {
    if (widget->windowTitle() == QStringLiteral("Deskflow input indicator") && widget->isVisible()) {
      ++count;
    }
  }
  return count;
}

BOOL CALLBACK collectMonitor(HMONITOR monitor, HDC, LPRECT, LPARAM parameter)
{
  auto *screens = reinterpret_cast<std::vector<deskflow::gui::input::InputIndicatorRect> *>(parameter);
  MONITORINFO info{sizeof(MONITORINFO)};
  if (GetMonitorInfoW(monitor, &info)) {
    screens->push_back({
        .x = static_cast<double>(info.rcMonitor.left),
        .y = -static_cast<double>(info.rcMonitor.bottom),
        .width = static_cast<double>(info.rcMonitor.right - info.rcMonitor.left),
        .height = static_cast<double>(info.rcMonitor.bottom - info.rcMonitor.top),
    });
  }
  return TRUE;
}

std::vector<deskflow::gui::input::InputIndicatorRect> desktopMonitors()
{
  std::vector<deskflow::gui::input::InputIndicatorRect> screens;
  EnumDisplayMonitors(nullptr, nullptr, collectMonitor, reinterpret_cast<LPARAM>(&screens));
  if (screens.size() < 2) {
    screens.clear();
    DISPLAY_DEVICEW device{sizeof(DISPLAY_DEVICEW)};
    for (DWORD index = 0; EnumDisplayDevicesW(nullptr, index, &device, 0); ++index) {
      if ((device.StateFlags & DISPLAY_DEVICE_ACTIVE) == 0) {
        continue;
      }
      DEVMODEW mode{sizeof(DEVMODEW)};
      mode.dmSize = sizeof(DEVMODEW);
      if (!EnumDisplaySettingsExW(device.DeviceName, ENUM_CURRENT_SETTINGS, &mode, 0) || mode.dmPelsWidth == 0 ||
          mode.dmPelsHeight == 0) {
        continue;
      }
      screens.push_back({
          .x = static_cast<double>(mode.dmPosition.x),
          .y = -static_cast<double>(mode.dmPosition.y + mode.dmPelsHeight),
          .width = static_cast<double>(mode.dmPelsWidth),
          .height = static_cast<double>(mode.dmPelsHeight),
      });
    }
  }
  std::sort(screens.begin(), screens.end(), [](const auto &left, const auto &right) { return left.x < right.x; });
  return screens;
}

struct GlyphInk
{
  QRect bounds;
  QSize canvas;
  int width = 0;
  int height = 0;
  int pixels = 0;
};

class VisibilityCounter : public QObject
{
public:
  bool eventFilter(QObject *, QEvent *event) override
  {
    if (event->type() == QEvent::Hide) {
      ++hideEvents;
    } else if (event->type() == QEvent::Show) {
      ++showEvents;
    }
    return false;
  }

  int hideEvents = 0;
  int showEvents = 0;
};

GlyphInk renderGlyphInkFromView(
    QWidget *view, deskflow::gui::input::InputIndicatorCompanion companion, deskflow::input::InputIndicatorSource source
)
{
  using namespace deskflow::gui::input;
  if (!view) {
    return {};
  }
  QCoreApplication::processEvents();
  QImage image(view->size(), QImage::Format_ARGB32_Premultiplied);
  image.fill(Qt::transparent);
  view->render(&image);

  const auto expected = macInputIndicatorGlyphColor(source, InputIndicatorTone::Dark);
  const auto body = macInputIndicatorBodyColor(source, InputIndicatorTone::Dark);
  const auto edge = macInputIndicatorColorModel(InputIndicatorTone::Dark).edge;
  const auto colorDistance = [](const QColor &color, MacInputIndicatorRgb target) {
    const auto red = color.redF() - target.red;
    const auto green = color.greenF() - target.green;
    const auto blue = color.blueF() - target.blue;
    return red * red + green * green + blue * blue;
  };
  int minimumX = image.width();
  int minimumY = image.height();
  int maximumX = -1;
  int maximumY = -1;
  int pixels = 0;
  for (int y = 0; y < image.height(); ++y) {
    for (int x = 0; x < image.width(); ++x) {
      const auto color = image.pixelColor(x, y);
      if (color.alpha() < 220) {
        continue;
      }
      const double glyphDistance = colorDistance(color, expected);
      if (glyphDistance >= colorDistance(color, body) || glyphDistance >= colorDistance(color, edge)) {
        continue;
      }
      ++pixels;
      minimumX = std::min(minimumX, x);
      minimumY = std::min(minimumY, y);
      maximumX = std::max(maximumX, x);
      maximumY = std::max(maximumY, y);
    }
  }
  if (pixels == 0 || maximumX < minimumX || maximumY < minimumY) {
    return {
        .canvas = view->size(),
        .pixels = pixels,
    };
  }
  const QRect bounds(minimumX, minimumY, maximumX - minimumX + 1, maximumY - minimumY + 1);
  return {
      .bounds = bounds,
      .canvas = view->size(),
      .width = bounds.width(),
      .height = bounds.height(),
      .pixels = pixels,
  };
}

GlyphInk renderGlyphInk(
    deskflow::gui::input::InputIndicatorCompanion companion, deskflow::input::InputIndicatorSource source,
    int baseScalePercent
)
{
  using namespace deskflow::gui::input;
  WindowsInputIndicatorPanel panel({}, [target = localTarget()] { return target; });
  if (!panel.show({
          .source = source,
          .companion = companion,
          .position = InputIndicatorPosition::CursorFollowApproach,
          .opacityPercent = 100,
          .followSpeedPercent = 100,
          .idleGrowthMaxScale = 1,
          .cursorDistancePixels = 7,
          .baseScalePercent = baseScalePercent,
          .tone = InputIndicatorTone::Dark,
      })) {
    return {};
  }
  return renderGlyphInkFromView(indicatorView(), companion, source);
}

} // namespace

void WindowsInputIndicatorPanelTests::showsEveryCompanionOnTheLocalScreen()
{
  auto now = std::chrono::steady_clock::now();
  deskflow::gui::input::WindowsInputIndicatorPanel panel(
      {}, [target = localTarget()] { return target; }, [&now] { return now; }
  );
  for (const auto companion :
       {deskflow::gui::input::InputIndicatorCompanion::Cat, deskflow::gui::input::InputIndicatorCompanion::Dog,
        deskflow::gui::input::InputIndicatorCompanion::Turtle}) {
    const auto visible = panel.show({
        .source = deskflow::input::InputIndicatorSource::Korean2Set,
        .companion = companion,
        .position = deskflow::gui::input::InputIndicatorPosition::CursorFollowApproach,
        .opacityPercent = 90,
        .followSpeedPercent = 150,
        .idleGrowthMaxScale = 1.5,
        .tone = deskflow::gui::input::InputIndicatorTone::Dark,
    });
    QVERIFY(visible);
    const auto result = panel.move(deskflow::gui::input::InputIndicatorPosition::CursorFollowApproach);
    QVERIFY(result.visible);
    now += std::chrono::milliseconds{20};
    QCoreApplication::processEvents();
  }
}

void WindowsInputIndicatorPanelTests::hidesForUnknownSource()
{
  deskflow::gui::input::WindowsInputIndicatorPanel panel({}, [target = localTarget()] { return target; });
  QVERIFY(!panel.show({
      .source = deskflow::input::InputIndicatorSource::Unknown,
  }));
}

void WindowsInputIndicatorPanelTests::appliesBaseScaleAndCursorDistance()
{
  using namespace deskflow::gui::input;
  const auto target = localTarget();
  WindowsInputIndicatorPanel panel({}, [target] { return target; });
  QVERIFY(panel.show({
      .source = deskflow::input::InputIndicatorSource::LatinABC,
      .position = InputIndicatorPosition::CursorBottomRight,
      .idleGrowthMaxScale = 1.0,
      .cursorDistancePixels = 37,
      .baseScalePercent = 150,
  }));

  QWidget *view = indicatorView();
  QVERIFY(view);
  const auto style = macInputIndicatorPanelStyle(InputIndicatorCompanion::Cat, 1, 150);
  QCOMPARE(view->width(), static_cast<int>(std::lround(style.canvasWidth)));
  QCOMPARE(view->height(), static_cast<int>(std::lround(style.canvasHeight)));

  const auto geometry = QGuiApplication::primaryScreen()->geometry();
  const std::vector<InputIndicatorRect> screens{{
      .x = static_cast<double>(geometry.x()),
      .y = -static_cast<double>(geometry.y() + geometry.height()),
      .width = static_cast<double>(geometry.width()),
      .height = static_cast<double>(geometry.height()),
  }};
  const auto positioned = positionInputIndicator(
      target.point, {.width = style.width, .height = style.height}, screens, InputIndicatorPosition::CursorBottomRight,
      37, style.screenMargin
  );
  QVERIFY(positioned);
  QCOMPARE(view->x(), static_cast<int>(std::lround(positioned->x - style.canvasOffsetX)));
  QCOMPARE(view->y(), static_cast<int>(std::lround(-(positioned->y + style.canvasHeight - style.canvasOffsetY))));
}

void WindowsInputIndicatorPanelTests::rendersCapturableNonTransparentArtwork()
{
  using namespace deskflow::gui::input;
  WindowsInputIndicatorPanel panel({}, [target = localTarget()] { return target; });
  QVERIFY(panel.show({
      .source = deskflow::input::InputIndicatorSource::Korean2Set,
      .companion = InputIndicatorCompanion::Cat,
      .position = InputIndicatorPosition::CursorFollowApproach,
      .opacityPercent = 100,
      .followSpeedPercent = 100,
      .idleGrowthMaxScale = 1,
      .cursorDistancePixels = 7,
      .baseScalePercent = 150,
      .tone = InputIndicatorTone::Dark,
  }));

  QCoreApplication::processEvents();
  auto *view = indicatorView();
  QVERIFY(view);
  QVERIFY(view->isVisible());

  DWORD affinity = static_cast<DWORD>(-1);
  QVERIFY(GetWindowDisplayAffinity(reinterpret_cast<HWND>(view->winId()), &affinity));
  QCOMPARE(affinity, static_cast<DWORD>(WDA_NONE));

  QImage image(view->size(), QImage::Format_ARGB32_Premultiplied);
  image.fill(Qt::transparent);
  view->render(&image);
  int visiblePixels = 0;
  for (int y = 0; y < image.height(); ++y) {
    for (int x = 0; x < image.width(); ++x) {
      if (image.pixelColor(x, y).alpha() > 0) {
        ++visiblePixels;
      }
    }
  }
  QVERIFY2(visiblePixels > 100, "the companion canvas rendered no visible artwork");
}

void WindowsInputIndicatorPanelTests::languageGlyphScalesWithCompanion()
{
  using namespace deskflow::gui::input;
  const auto companions = {
      InputIndicatorCompanion::Cat,
      InputIndicatorCompanion::Dog,
      InputIndicatorCompanion::Turtle,
  };
  const auto sources = {
      deskflow::input::InputIndicatorSource::Korean2Set,
      deskflow::input::InputIndicatorSource::LatinABC,
  };
  for (const auto source : sources) {
    for (const auto companion : companions) {
      const auto baseline = renderGlyphInk(companion, source, 100);
      QVERIFY2(baseline.pixels > 0, "baseline language glyph did not render");
      for (const int scalePercent : {50, 100, 150, 250}) {
        const auto ink = renderGlyphInk(companion, source, scalePercent);
        QVERIFY2(
            ink.pixels > 0,
            qPrintable(QStringLiteral("scaled language glyph did not render at %1% for companion %2/source %3")
                           .arg(scalePercent)
                           .arg(static_cast<int>(companion))
                           .arg(static_cast<int>(source)))
        );
        const double scale = scalePercent / 100.0;
        QVERIFY2(
            ink.width >= std::floor(baseline.width * scale * 0.75),
            qPrintable(QStringLiteral("glyph width %1 at %2% lagged artwork scale from %3")
                           .arg(ink.width)
                           .arg(scalePercent)
                           .arg(baseline.width))
        );
        QVERIFY2(
            ink.height >= std::floor(baseline.height * scale * 0.75),
            qPrintable(QStringLiteral("glyph height %1 at %2% lagged artwork scale from %3")
                           .arg(ink.height)
                           .arg(scalePercent)
                           .arg(baseline.height))
        );
        QVERIFY(ink.bounds.left() > 0);
        QVERIFY(ink.bounds.top() > 0);
        QVERIFY(ink.bounds.right() < ink.canvas.width() - 1);
        QVERIFY(ink.bounds.bottom() < ink.canvas.height() - 1);
      }
    }
  }
}

void WindowsInputIndicatorPanelTests::languageGlyphScalesWithIdleGrowth()
{
  using namespace deskflow::gui::input;
  for (const auto source :
       {deskflow::input::InputIndicatorSource::Korean2Set, deskflow::input::InputIndicatorSource::LatinABC}) {
    auto now = std::chrono::steady_clock::now();
    WindowsInputIndicatorPanel panel({}, [target = localTarget()] { return target; }, [&now] { return now; });
    QVERIFY(panel.show({
        .source = source,
        .companion = InputIndicatorCompanion::Cat,
        .position = InputIndicatorPosition::CursorFollowApproach,
        .opacityPercent = 100,
        .followSpeedPercent = 100,
        .idleGrowthMaxScale = 2.5,
        .cursorDistancePixels = 7,
        .baseScalePercent = 100,
        .tone = InputIndicatorTone::Dark,
    }));
    const auto initial = renderGlyphInkFromView(indicatorView(), InputIndicatorCompanion::Cat, source);
    QVERIFY(initial.pixels > 0);

    now += std::chrono::milliseconds{35'000};
    QVERIFY(panel.move(InputIndicatorPosition::CursorFollowApproach).visible);
    const auto grown = renderGlyphInkFromView(indicatorView(), InputIndicatorCompanion::Cat, source);
    QVERIFY(grown.pixels > 0);
    QVERIFY(grown.canvas.width() > initial.canvas.width() * 2);
    QVERIFY(grown.width >= initial.width * 2);
    QVERIFY(grown.height >= initial.height * 2);
    QVERIFY(grown.bounds.left() > 0);
    QVERIFY(grown.bounds.top() > 0);
    QVERIFY(grown.bounds.right() < grown.canvas.width() - 1);
    QVERIFY(grown.bounds.bottom() < grown.canvas.height() - 1);
  }
}

void WindowsInputIndicatorPanelTests::monitorCrossingKeepsSingleOverlay()
{
  using namespace deskflow::gui::input;
  const auto geometry = QGuiApplication::primaryScreen()->geometry();
  std::vector<InputIndicatorRect> screens{
      {
          .x = static_cast<double>(geometry.x()),
          .y = -static_cast<double>(geometry.y() + geometry.height()),
          .width = static_cast<double>(geometry.width()),
          .height = static_cast<double>(geometry.height()),
      },
      {
          .x = static_cast<double>(geometry.x() + geometry.width()),
          .y = -static_cast<double>(geometry.y() + geometry.height()),
          .width = static_cast<double>(geometry.width()),
          .height = static_cast<double>(geometry.height()),
      },
  };
  const auto boundary = screens[1].x;
  InputIndicatorTarget target{
      .point = {.x = boundary - 1, .y = screens[0].y + screens[0].height / 2.0},
      .kind = InputIndicatorTargetKind::Pointer,
  };
  auto now = std::chrono::steady_clock::now();
  for (const auto companion :
       {InputIndicatorCompanion::Cat, InputIndicatorCompanion::Dog, InputIndicatorCompanion::Turtle}) {
    for (const int scalePercent : {50, 100, 150, 250}) {
      WindowsInputIndicatorPanel panel(
          {}, [&target] { return target; }, [&now] { return now; }, [&screens] { return screens; }
      );
      QVERIFY(panel.show({
          .source = deskflow::input::InputIndicatorSource::Korean2Set,
          .companion = companion,
          .position = InputIndicatorPosition::CursorFollowApproach,
          .opacityPercent = 100,
          .idleGrowthMaxScale = 1,
          .cursorDistancePixels = 7,
          .baseScalePercent = scalePercent,
          .tone = InputIndicatorTone::Dark,
      }));
      auto *view = indicatorView();
      QVERIFY(view);
      VisibilityCounter visibility;
      view->installEventFilter(&visibility);
      for (int crossing = 0; crossing < 100; ++crossing) {
        const bool onRight = crossing % 2 == 0;
        target.point.x = boundary + (onRight ? 1 : -1);
        now += std::chrono::milliseconds{8};
        const auto moved = panel.move(InputIndicatorPosition::CursorFollowApproach);
        QVERIFY(moved.visible);
        QCoreApplication::processEvents();
        QCOMPARE(visibleIndicatorViews(), 1);
        QVERIFY(view);
        const auto screenMinimum = onRight ? screens[1].x : screens[0].x;
        const auto screenMaximum = onRight ? screens[1].x + screens[1].width : screens[0].x + screens[0].width;
        QVERIFY(view->geometry().left() >= screenMinimum);
        QVERIFY(view->geometry().right() < screenMaximum);
        QCOMPARE(visibility.hideEvents, 0);
        QCOMPARE(visibility.showEvents, 0);

        if (crossing == 0 || crossing == 50) {
          const auto allScreens = screens;
          screens.clear();
          const auto retained = panel.move(InputIndicatorPosition::CursorFollowApproach);
          QVERIFY(retained.visible);
          QCoreApplication::processEvents();
          QCOMPARE(visibleIndicatorViews(), 1);
          QVERIFY2(
              renderGlyphInkFromView(view, companion, deskflow::input::InputIndicatorSource::Korean2Set).pixels > 0,
              "transient screen miss cleared companion pixels"
          );
          QCOMPARE(visibility.hideEvents, 0);
          QCOMPARE(visibility.showEvents, 0);
          screens = allScreens;
        }
      }
      view->removeEventFilter(&visibility);
    }
  }
}

void WindowsInputIndicatorPanelTests::monitorPositionsRetainSingleOverlay()
{
  using namespace deskflow::gui::input;
  const auto geometry = QGuiApplication::primaryScreen()->geometry();
  const std::vector<InputIndicatorRect> screens{
      {
          .x = static_cast<double>(geometry.x() - geometry.width()),
          .y = -static_cast<double>(geometry.y() + geometry.height()),
          .width = static_cast<double>(geometry.width()),
          .height = static_cast<double>(geometry.height()),
      },
      {
          .x = static_cast<double>(geometry.x()),
          .y = -static_cast<double>(geometry.y() + geometry.height() * 1.5),
          .width = static_cast<double>(geometry.width() * 0.75),
          .height = static_cast<double>(geometry.height() * 1.5),
      },
  };
  const auto boundary = screens[1].x;
  const double y = std::max(screens[0].y, screens[1].y) +
                   (std::min(screens[0].y + screens[0].height, screens[1].y + screens[1].height) -
                    std::max(screens[0].y, screens[1].y)) /
                       2.0;
  InputIndicatorTarget target{
      .point = {.x = boundary - 1, .y = y},
      .kind = InputIndicatorTargetKind::Pointer,
  };
  auto now = std::chrono::steady_clock::now();
  for (const auto position :
       {InputIndicatorPosition::CursorBottomRight, InputIndicatorPosition::CursorTopRight,
        InputIndicatorPosition::CursorBottomLeft, InputIndicatorPosition::CursorTopLeft,
        InputIndicatorPosition::CursorFollowApproach}) {
    for (const int distancePixels : {0, 7, 120}) {
      WindowsInputIndicatorPanel panel(
          {}, [&target] { return target; }, [&now] { return now; }, [&screens] { return screens; }
      );
      QVERIFY(panel.show({
          .source = deskflow::input::InputIndicatorSource::LatinABC,
          .companion = InputIndicatorCompanion::Cat,
          .position = position,
          .opacityPercent = 100,
          .idleGrowthMaxScale = 1,
          .cursorDistancePixels = distancePixels,
          .baseScalePercent = 150,
          .tone = InputIndicatorTone::Dark,
      }));
      auto *view = indicatorView();
      QVERIFY(view);
      VisibilityCounter visibility;
      view->installEventFilter(&visibility);
      for (int crossing = 0; crossing < 100; ++crossing) {
        const bool onRight = crossing % 2 == 0;
        target.point.x = boundary + (onRight ? 1 : -1);
        now += std::chrono::milliseconds{8};
        QVERIFY(panel.move(position).visible);
        QCoreApplication::processEvents();
        QCOMPARE(visibleIndicatorViews(), 1);
        QCOMPARE(visibility.hideEvents, 0);
        QCOMPARE(visibility.showEvents, 0);
        QVERIFY(
            renderGlyphInkFromView(view, InputIndicatorCompanion::Cat, deskflow::input::InputIndicatorSource::LatinABC)
                .pixels > 0
        );
        const auto &screen = onRight ? screens[1] : screens[0];
        QVERIFY(view->geometry().left() >= screen.x);
        QVERIFY(view->geometry().right() < screen.x + screen.width);
      }
      view->removeEventFilter(&visibility);
    }
  }
}

void WindowsInputIndicatorPanelTests::catPoseTransitionKeepsCanvasAnchored()
{
  using namespace deskflow::gui::input;
  InputIndicatorTarget target = localTarget();
  const auto originalTarget = target.point;
  auto now = std::chrono::steady_clock::now();
  WindowsInputIndicatorPanel panel({}, [&target] { return target; }, [&now] { return now; });
  QVERIFY(panel.show({
      .source = deskflow::input::InputIndicatorSource::LatinABC,
      .companion = InputIndicatorCompanion::Cat,
      .position = InputIndicatorPosition::CursorFollowApproach,
      .opacityPercent = 100,
      .idleGrowthMaxScale = 1,
      .cursorDistancePixels = 7,
      .baseScalePercent = 100,
      .tone = InputIndicatorTone::Dark,
  }));
  auto *view = indicatorView();
  QVERIFY(view);
  QCOMPARE(view->size(), QSize(49, 49));
  QVERIFY(
      renderGlyphInkFromView(view, InputIndicatorCompanion::Cat, deskflow::input::InputIndicatorSource::LatinABC)
          .pixels > 0
  );

  target.point.x += 12;
  for (int step = 0; step < 3; ++step) {
    now += std::chrono::milliseconds{8};
    const auto moved = panel.move(InputIndicatorPosition::CursorFollowApproach);
    QVERIFY(moved.visible);
    QCOMPARE(moved.frameIntervalMilliseconds, 8);
    QCOMPARE(visibleIndicatorViews(), 1);
    QCOMPARE(view, indicatorView());
  }

  target.point = originalTarget;
  QRect previousGeometry = view->geometry();
  bool sawSettledTransitionFrame = false;
  bool completedIdleTransition = false;
  for (int step = 0; step < 160; ++step) {
    now += std::chrono::milliseconds{8};
    const auto result = panel.move(InputIndicatorPosition::CursorFollowApproach);
    QVERIFY(result.visible);
    QCOMPARE(view, indicatorView());
    QCOMPARE(visibleIndicatorViews(), 1);
    QCOMPARE(view->size(), QSize(49, 49));
    QVERIFY(
        renderGlyphInkFromView(view, InputIndicatorCompanion::Cat, deskflow::input::InputIndicatorSource::LatinABC)
            .pixels > 0
    );
    if (view->geometry() == previousGeometry && result.frameIntervalMilliseconds == 8) {
      sawSettledTransitionFrame = true;
    }
    if (sawSettledTransitionFrame && result.frameIntervalMilliseconds == 75) {
      completedIdleTransition = true;
      break;
    }
    previousGeometry = view->geometry();
  }
  QVERIFY(sawSettledTransitionFrame);
  QVERIFY(completedIdleTransition);
}

void WindowsInputIndicatorPanelTests::liveDualMonitorCrossingWhenRequested()
{
  if (qEnvironmentVariableIntValue("DESKFLOW_TEST_LIVE_DUAL_MONITOR") != 1) {
    QSKIP("Set DESKFLOW_TEST_LIVE_DUAL_MONITOR=1 for a live dual-monitor crossing smoke test");
  }
  const auto screens = desktopMonitors();
  if (screens.size() < 2) {
    QSKIP("Win32 did not expose a second monitor for the live crossing smoke test");
  }
  const auto boundary = static_cast<int>(std::lround(screens[1].x));
  const auto firstTop = static_cast<int>(std::lround(-(screens[0].y + screens[0].height)));
  const auto secondTop = static_cast<int>(std::lround(-(screens[1].y + screens[1].height)));
  const auto firstBottom = static_cast<int>(std::lround(-screens[0].y));
  const auto secondBottom = static_cast<int>(std::lround(-screens[1].y));
  const int overlapTop = std::max(firstTop, secondTop);
  const int overlapBottom = std::min(firstBottom, secondBottom);
  if (overlapTop >= overlapBottom) {
    QSKIP("The test monitors do not share a vertical cursor path");
  }
  const int y = overlapTop + (overlapBottom - overlapTop) / 2;

  const auto restore = QCursor::pos();
  const auto restoreCursor = qScopeGuard([restore] { SetCursorPos(restore.x(), restore.y()); });
  using namespace deskflow::gui::input;
  WindowsInputIndicatorPanel panel({}, {}, {}, [&screens] { return screens; });
  QVERIFY(panel.show({
      .source = deskflow::input::InputIndicatorSource::Korean2Set,
      .companion = InputIndicatorCompanion::Cat,
      .position = InputIndicatorPosition::CursorFollowApproach,
      .opacityPercent = 100,
      .followSpeedPercent = 200,
      .idleGrowthMaxScale = 2.5,
      .cursorDistancePixels = 7,
      .baseScalePercent = 150,
      .showOverFullScreen = true,
      .tone = InputIndicatorTone::Dark,
  }));
  for (int crossing = 0; crossing < 100; ++crossing) {
    QVERIFY(SetCursorPos(boundary + (crossing % 2 == 0 ? 2 : -2), y));
    QTest::qWait(8);
    QVERIFY(panel.move(InputIndicatorPosition::CursorFollowApproach).visible);
    QCoreApplication::processEvents();
    QCOMPARE(visibleIndicatorViews(), 1);
    auto *view = indicatorView();
    QVERIFY(view);
    QImage image(view->size(), QImage::Format_ARGB32_Premultiplied);
    image.fill(Qt::transparent);
    view->render(&image);
    QVERIFY(std::any_of(image.constBits(), image.constBits() + image.sizeInBytes(), [](uchar byte) { return byte; }));
  }
}

QTEST_MAIN(WindowsInputIndicatorPanelTests)
