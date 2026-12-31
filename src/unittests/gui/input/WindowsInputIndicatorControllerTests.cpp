/*
 * SPDX-FileCopyrightText: (C) 2026 Deskflow Developers
 * SPDX-License-Identifier: GPL-2.0-only WITH LicenseRef-OpenSSL-Exception
 */

#include "WindowsInputIndicatorControllerTests.h"

#include "common/Settings.h"
#include "gui/input/WindowsInputIndicatorController.h"

#include <QTest>

using Source = deskflow::input::InputIndicatorSource;
using Snapshot = deskflow::platform::WindowsInputSourceSnapshot;
using State = deskflow::platform::WindowsInputSourceState;
using Controller = deskflow::gui::input::WindowsInputIndicatorController;

struct WindowsInputIndicatorControllerTestAccess
{
  static void poll(Controller &controller)
  {
    controller.pollInputSource();
  }

  static bool renderTimerActive(const Controller &controller)
  {
    return controller.m_renderTimer.isActive();
  }

  static bool fallbackTimerActive(const Controller &controller)
  {
    return controller.m_fallbackTimer.isActive();
  }

  static int renderTimerInterval(const Controller &controller)
  {
    return controller.m_renderTimer.interval();
  }

  static void tick(Controller &controller)
  {
    controller.movePointerBadge();
  }
};

namespace {

struct Harness
{
  Snapshot snapshot{
      .source = Source::LatinABC,
      .state = State::Known,
  };
  int shows = 0;
  int moves = 0;
  int hides = 0;
  int monitorStops = 0;
  bool moveVisible = true;
  bool moveAnimating = true;
  bool moveReducedMotion = false;
  int frameInterval = 8;
  std::vector<deskflow::gui::input::InputIndicatorPanelOptions> presentations;
  std::vector<bool> showOverFullScreenUpdates;
  std::function<void()> pointerMoved;

  Controller::Dependencies dependencies()
  {
    Controller::Dependencies dependencies;
    dependencies.inputSource = [this] { return snapshot; };
    dependencies.panelShow = [this](const deskflow::gui::input::InputIndicatorPanelOptions &options) {
      presentations.push_back(options);
      ++shows;
      return true;
    };
    dependencies.panelSetShowOverFullScreen = [this](bool enabled) { showOverFullScreenUpdates.push_back(enabled); };
    dependencies.panelMove = [this](deskflow::gui::input::InputIndicatorPosition) {
      ++moves;
      return deskflow::gui::input::InputIndicatorPanelMoveResult{
          .visible = moveVisible,
          .animating = moveAnimating,
          .reducedMotion = moveReducedMotion,
          .frameIntervalMilliseconds = frameInterval,
      };
    };
    dependencies.panelHide = [this] { ++hides; };
    dependencies.pointerMonitorStart = [this](std::function<void()> changed) {
      pointerMoved = std::move(changed);
      return deskflow::gui::input::WindowsInputPointerMonitorHandle{
          .complete = true,
          .stop = [this] { ++monitorStops; },
      };
    };
    return dependencies;
  }
};

void clearSettings()
{
  Settings::setValue(Settings::Gui::InputIndicatorEnabled);
  Settings::setValue(Settings::Gui::InputIndicatorCompanion);
  Settings::setValue(Settings::Gui::InputIndicatorPosition);
  Settings::setValue(Settings::Gui::InputIndicatorCursorDistancePixels);
  Settings::setValue(Settings::Gui::InputIndicatorBaseScalePercent);
  Settings::setValue(Settings::Gui::InputIndicatorShowOverFullScreen);
}

} // namespace

void WindowsInputIndicatorControllerTests::initTestCase()
{
  QVERIFY(m_dir.isValid());
  Settings::setSettingsFile(m_dir.filePath(QStringLiteral("Deskflow.conf")));
  Settings::setStateFile(m_dir.filePath(QStringLiteral("Deskflow.state")));
}

void WindowsInputIndicatorControllerTests::cleanup()
{
  clearSettings();
}

void WindowsInputIndicatorControllerTests::requiresCoreAndLocalPointer()
{
  Settings::setValue(Settings::Gui::InputIndicatorEnabled, true);
  Harness harness;
  Controller controller(nullptr, harness.dependencies());

  QCOMPARE(harness.shows, 0);
  controller.inputIndicatorLocalStateReceived(false);
  QCOMPARE(harness.shows, 0);
  QVERIFY(harness.hides > 0);

  controller.inputIndicatorLocalStateReceived(true);
  QCOMPARE(harness.shows, 1);
  QVERIFY(harness.moves > 0);

  controller.inputIndicatorStateInvalidated();
  QVERIFY(harness.hides > 0);
  QVERIFY(!WindowsInputIndicatorControllerTestAccess::renderTimerActive(controller));
  QVERIFY(!WindowsInputIndicatorControllerTestAccess::fallbackTimerActive(controller));
}

void WindowsInputIndicatorControllerTests::sourceAndSafetyChangesReconfigureAndHide()
{
  Settings::setValue(Settings::Gui::InputIndicatorEnabled, true);
  Harness harness;
  Controller controller(nullptr, harness.dependencies());
  controller.inputIndicatorLocalStateReceived(true);
  QCOMPARE(harness.shows, 1);

  harness.snapshot = {
      .source = Source::Korean2Set,
      .state = State::Known,
  };
  WindowsInputIndicatorControllerTestAccess::poll(controller);
  QCOMPARE(harness.shows, 2);

  harness.snapshot = {
      .source = Source::Unknown,
      .state = State::ImeUnavailable,
  };
  WindowsInputIndicatorControllerTestAccess::poll(controller);
  QVERIFY(harness.hides > 0);
  const auto hides = harness.hides;

  harness.snapshot = {
      .source = Source::Unknown,
      .state = State::OwnApplication,
  };
  WindowsInputIndicatorControllerTestAccess::poll(controller);
  QVERIFY(harness.hides > hides);
  QVERIFY(!WindowsInputIndicatorControllerTestAccess::renderTimerActive(controller));
}

void WindowsInputIndicatorControllerTests::pointerAndReducedMotionResultsDriveTimers()
{
  Settings::setValue(Settings::Gui::InputIndicatorEnabled, true);
  Harness harness;
  Controller controller(nullptr, harness.dependencies());
  controller.inputIndicatorLocalStateReceived(true);

  QVERIFY(harness.pointerMoved);
  harness.pointerMoved();
  QVERIFY(WindowsInputIndicatorControllerTestAccess::renderTimerActive(controller));
  QCOMPARE(WindowsInputIndicatorControllerTestAccess::renderTimerInterval(controller), 8);

  harness.moveReducedMotion = true;
  WindowsInputIndicatorControllerTestAccess::tick(controller);
  QVERIFY(!WindowsInputIndicatorControllerTestAccess::renderTimerActive(controller));
  QVERIFY(!WindowsInputIndicatorControllerTestAccess::fallbackTimerActive(controller));
}

void WindowsInputIndicatorControllerTests::fullScreenVisibilityUpdatesWithoutReconfigure()
{
  Settings::setValue(Settings::Gui::InputIndicatorEnabled, true);
  Settings::setValue(Settings::Gui::InputIndicatorShowOverFullScreen, true);
  Harness harness;
  Controller controller(nullptr, harness.dependencies());
  controller.inputIndicatorLocalStateReceived(true);
  QCOMPARE(harness.presentations.size(), size_t{1});
  QVERIFY(harness.presentations.back().showOverFullScreen);

  const auto shows = harness.shows;
  const auto moves = harness.moves;
  Settings::setValue(Settings::Gui::InputIndicatorShowOverFullScreen, false);
  QCOMPARE(harness.showOverFullScreenUpdates, std::vector<bool>{false});
  QCOMPARE(harness.shows, shows);
  QVERIFY(harness.moves > moves);

  Settings::setValue(Settings::Gui::InputIndicatorShowOverFullScreen);
  QCOMPARE(harness.showOverFullScreenUpdates.back(), true);
}

void WindowsInputIndicatorControllerTests::distanceAndBaseScaleReconfigureLive()
{
  Settings::setValue(Settings::Gui::InputIndicatorEnabled, true);
  Settings::setValue(Settings::Gui::InputIndicatorCursorDistancePixels, 28);
  Settings::setValue(Settings::Gui::InputIndicatorBaseScalePercent, 150);
  Harness harness;
  Controller controller(nullptr, harness.dependencies());
  controller.inputIndicatorLocalStateReceived(true);

  QCOMPARE(harness.presentations.back().cursorDistancePixels, 28);
  QCOMPARE(harness.presentations.back().baseScalePercent, 150);

  const auto shows = harness.shows;
  Settings::setValue(Settings::Gui::InputIndicatorCursorDistancePixels, 64);
  QCOMPARE(harness.shows, shows + 1);
  QCOMPARE(harness.presentations.back().cursorDistancePixels, 64);
  Settings::setValue(Settings::Gui::InputIndicatorBaseScalePercent, 220);
  QCOMPARE(harness.shows, shows + 2);
  QCOMPARE(harness.presentations.back().baseScalePercent, 220);

  Settings::setValue(Settings::Gui::InputIndicatorCursorDistancePixels, QStringLiteral("bad"));
  QCOMPARE(harness.presentations.back().cursorDistancePixels, 7);
  Settings::setValue(Settings::Gui::InputIndicatorBaseScalePercent, 999);
  QCOMPARE(harness.presentations.back().baseScalePercent, 100);
}

QTEST_MAIN(WindowsInputIndicatorControllerTests)
