/*
 * SPDX-FileCopyrightText: (C) 2026 Deskflow Developers
 * SPDX-License-Identifier: GPL-2.0-only WITH LicenseRef-OpenSSL-Exception
 */

#include "WindowsInputIndicatorPanelTests.h"

#include "gui/input/WindowsInputIndicatorPanel.h"

#include <QApplication>
#include <QGuiApplication>
#include <QImage>
#include <QScreen>
#include <QTest>
#include <QWidget>

#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include <Windows.h>

#include <chrono>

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

struct GlyphInk
{
  QRect bounds;
  QSize canvas;
  int width = 0;
  int height = 0;
  int pixels = 0;
};

GlyphInk renderGlyphInkFromView(
    QWidget *view, deskflow::gui::input::InputIndicatorCompanion companion,
    deskflow::input::InputIndicatorSource source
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
      if (glyphDistance >= colorDistance(color, body) ||
          glyphDistance >= colorDistance(color, edge)) {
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
      target.point, {.width = style.width, .height = style.height}, screens,
      InputIndicatorPosition::CursorBottomRight, 37, style.screenMargin
  );
  QVERIFY(positioned);
  QCOMPARE(view->x(), static_cast<int>(std::lround(positioned->x - style.canvasOffsetX)));
  QCOMPARE(
      view->y(),
      static_cast<int>(std::lround(
          -(positioned->y + style.canvasHeight - style.canvasOffsetY)
      ))
  );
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
    WindowsInputIndicatorPanel panel(
        {}, [target = localTarget()] { return target; }, [&now] { return now; }
    );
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

QTEST_MAIN(WindowsInputIndicatorPanelTests)
