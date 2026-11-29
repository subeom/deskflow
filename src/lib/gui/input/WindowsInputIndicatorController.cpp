/*
 * Deskflow -- mouse and keyboard sharing utility
 * SPDX-FileCopyrightText: (C) 2026 Deskflow Developers
 * SPDX-License-Identifier: GPL-2.0-only WITH LicenseRef-OpenSSL-Exception
 */

#include "WindowsInputIndicatorController.h"

#include "WindowsInputIndicatorPanel.h"
#include "common/Settings.h"

#include <QCoreApplication>

#include <algorithm>
#include <limits>
#include <utility>

namespace deskflow::gui::input {

namespace {

constexpr int kRenderFrameIntervalMs = 8;
constexpr int kFallbackFrameIntervalMs = 16;
constexpr int kSourcePollIntervalMs = 100;

InputIndicatorPosition positionFromSetting(const QString &value)
{
  if (value == QStringLiteral("cursorTopRight")) {
    return InputIndicatorPosition::CursorTopRight;
  }
  if (value == QStringLiteral("cursorBottomLeft")) {
    return InputIndicatorPosition::CursorBottomLeft;
  }
  if (value == QStringLiteral("cursorTopLeft")) {
    return InputIndicatorPosition::CursorTopLeft;
  }
  if (value == QStringLiteral("cursorFollowApproach")) {
    return InputIndicatorPosition::CursorFollowApproach;
  }
  return InputIndicatorPosition::CursorBottomRight;
}

InputIndicatorTone toneFromSetting(const QString &value)
{
  if (value == QStringLiteral("light")) {
    return InputIndicatorTone::Light;
  }
  if (value == QStringLiteral("dark")) {
    return InputIndicatorTone::Dark;
  }
  return InputIndicatorTone::Automatic;
}

int followSpeedPercent(const QVariant &value)
{
  bool valid = false;
  const int parsed = value.toInt(&valid);
  return valid ? std::clamp(parsed, 50, 200) : 100;
}

double idleGrowthMaxScale(const QVariant &value)
{
  bool valid = false;
  const double parsed = value.toDouble(&valid);
  return inputIndicatorIdleGrowthMaximumScale(valid ? parsed : std::numeric_limits<double>::quiet_NaN());
}

int cursorDistancePixels(const QVariant &value)
{
  bool valid = false;
  const int parsed = value.toInt(&valid);
  return valid && parsed >= kInputIndicatorCursorDistanceMinimumPixels &&
                 parsed <= kInputIndicatorCursorDistanceMaximumPixels
             ? parsed
             : kInputIndicatorCursorDistanceDefaultPixels;
}

int baseScalePercent(const QVariant &value)
{
  bool valid = false;
  const int parsed = value.toInt(&valid);
  return valid && parsed >= kInputIndicatorBaseScaleMinimumPercent &&
                 parsed <= kInputIndicatorBaseScaleMaximumPercent
             ? parsed
             : kInputIndicatorBaseScaleDefaultPercent;
}

bool ownApplication(const deskflow::platform::WindowsInputSourceSnapshot &snapshot)
{
  return snapshot.state == deskflow::platform::WindowsInputSourceState::OwnApplication;
}

bool protectedFocus(const deskflow::platform::WindowsInputSourceSnapshot &snapshot)
{
  return snapshot.state == deskflow::platform::WindowsInputSourceState::Console;
}

} // namespace

WindowsInputIndicatorController::WindowsInputIndicatorController(QObject *parent)
    : WindowsInputIndicatorController(parent, {})
{
}

WindowsInputIndicatorController::WindowsInputIndicatorController(QObject *parent, Dependencies dependencies)
    : QObject(parent),
      m_renderTimer(this),
      m_fallbackTimer(this),
      m_sourcePollTimer(this)
{
  m_inputSource = dependencies.inputSource ? std::move(dependencies.inputSource) : [] {
    return deskflow::platform::copyCurrentWindowsInputSource(
        static_cast<std::uint32_t>(QCoreApplication::applicationPid())
    );
  };
  m_panelShow = dependencies.panelShow
                    ? std::move(dependencies.panelShow)
                    : [this](const InputIndicatorPanelOptions &options) { return m_panel && m_panel->show(options); };
  m_panelMove = dependencies.panelMove ? std::move(dependencies.panelMove) : [this](InputIndicatorPosition position) {
    return m_panel ? m_panel->move(position) : InputIndicatorPanelMoveResult{};
  };
  m_panelSetFollowSpeed =
      dependencies.panelSetFollowSpeed ? std::move(dependencies.panelSetFollowSpeed) : [this](int percent) {
        if (m_panel) {
          m_panel->setFollowSpeedPercent(percent);
        }
      };
  m_panelSetIdleGrowthMaxScale = dependencies.panelSetIdleGrowthMaxScale
                                     ? std::move(dependencies.panelSetIdleGrowthMaxScale)
                                     : [this](double maximumScale) {
                                         if (m_panel) {
                                           m_panel->setIdleGrowthMaxScale(maximumScale);
                                         }
                                       };
  m_panelSetShowOverFullScreen = dependencies.panelSetShowOverFullScreen
                                     ? std::move(dependencies.panelSetShowOverFullScreen)
                                     : [this](bool enabled) {
                                         if (m_panel) {
                                           m_panel->setShowOverFullScreen(enabled);
                                         }
                                       };
  m_panelHide = dependencies.panelHide ? std::move(dependencies.panelHide) : [this] {
    if (m_panel) {
      m_panel->hide();
    }
  };
  m_pointerMonitorStart =
      dependencies.pointerMonitorStart
          ? std::move(dependencies.pointerMonitorStart)
          : [](std::function<void()> changed) { return startWindowsInputPointerMonitor(std::move(changed)); };
  m_diagnosticEmitter =
      dependencies.diagnosticEmitter
          ? std::move(dependencies.diagnosticEmitter)
          : [](InputIndicatorVisibilityReason reason) {
              qDebug("Windows input indicator hidden: %s", inputIndicatorVisibilityReasonText(reason));
            };

  m_renderTimer.setInterval(kRenderFrameIntervalMs);
  m_renderTimer.setTimerType(Qt::PreciseTimer);
  connect(&m_renderTimer, &QTimer::timeout, this, &WindowsInputIndicatorController::movePointerBadge);
  m_fallbackTimer.setInterval(kFallbackFrameIntervalMs);
  m_fallbackTimer.setTimerType(Qt::PreciseTimer);
  connect(&m_fallbackTimer, &QTimer::timeout, this, &WindowsInputIndicatorController::movePointerBadge);
  m_sourcePollTimer.setInterval(kSourcePollIntervalMs);
  m_sourcePollTimer.setTimerType(Qt::CoarseTimer);
  connect(&m_sourcePollTimer, &QTimer::timeout, this, &WindowsInputIndicatorController::pollInputSource);
  connect(Settings::instance(), &Settings::settingsChanged, this, &WindowsInputIndicatorController::settingsChanged);
  applySettings();
}

WindowsInputIndicatorController::~WindowsInputIndicatorController()
{
  destroyMonitors();
  hide();
}

void WindowsInputIndicatorController::settingsChanged(const QString &key)
{
  if (key == Settings::Gui::InputIndicatorPosition) {
    m_position = positionFromSetting(Settings::value(key).toString());
    if (m_panelConfigured) {
      movePointerBadge();
    }
    return;
  }
  if (key == Settings::Gui::InputIndicatorSpeedPercent) {
    m_followSpeedPercent = followSpeedPercent(Settings::value(key));
    if (m_panelSetFollowSpeed) {
      m_panelSetFollowSpeed(m_followSpeedPercent);
    }
    return;
  }
  if (key == Settings::Gui::InputIndicatorIdleGrowthMaxScale) {
    m_idleGrowthMaxScale = idleGrowthMaxScale(Settings::value(key));
    if (m_panelSetIdleGrowthMaxScale) {
      m_panelSetIdleGrowthMaxScale(m_idleGrowthMaxScale);
    }
    if (m_panelConfigured) {
      movePointerBadge();
    }
    return;
  }
  if (key == Settings::Gui::InputIndicatorShowOverFullScreen) {
    m_showOverFullScreen = Settings::value(key).toBool();
    if (m_panelSetShowOverFullScreen) {
      m_panelSetShowOverFullScreen(m_showOverFullScreen);
    }
    if (m_panelConfigured) {
      movePointerBadge();
    }
    return;
  }
  if (key == Settings::Gui::InputIndicatorEnabled || key == Settings::Gui::InputIndicatorCompanion ||
      key == Settings::Gui::InputIndicatorOpacityPercent || key == Settings::Gui::InputIndicatorTone ||
      key == Settings::Gui::InputIndicatorCursorDistancePixels ||
      key == Settings::Gui::InputIndicatorBaseScalePercent) {
    m_panelConfigured = false;
    hide();
    applySettings();
  }
}

void WindowsInputIndicatorController::applySettings()
{
  m_wantedEnabled = Settings::value(Settings::Gui::InputIndicatorEnabled).toBool();
  m_companion = inputIndicatorCompanionFromSetting(Settings::value(Settings::Gui::InputIndicatorCompanion).toString());
  m_position = positionFromSetting(Settings::value(Settings::Gui::InputIndicatorPosition).toString());
  m_opacityPercent = std::clamp(Settings::value(Settings::Gui::InputIndicatorOpacityPercent).toInt(), 60, 100);
  m_followSpeedPercent = followSpeedPercent(Settings::value(Settings::Gui::InputIndicatorSpeedPercent));
  m_tone = toneFromSetting(Settings::value(Settings::Gui::InputIndicatorTone).toString());
  m_idleGrowthMaxScale = idleGrowthMaxScale(Settings::value(Settings::Gui::InputIndicatorIdleGrowthMaxScale));
  m_cursorDistancePixels =
      cursorDistancePixels(Settings::value(Settings::Gui::InputIndicatorCursorDistancePixels));
  m_baseScalePercent =
      baseScalePercent(Settings::value(Settings::Gui::InputIndicatorBaseScalePercent));
  m_showOverFullScreen = Settings::value(Settings::Gui::InputIndicatorShowOverFullScreen).toBool();
  setEffectiveEnabled(m_wantedEnabled);
  if (m_effectiveEnabled) {
    refreshVisibility(true);
  }
}

void WindowsInputIndicatorController::setEffectiveEnabled(bool enabled)
{
  if (m_effectiveEnabled == enabled) {
    return;
  }
  m_effectiveEnabled = enabled;
  destroyMonitors();
  hide();
  if (enabled) {
    createMonitors();
  }
  Q_EMIT enabledChanged(enabled);
}

void WindowsInputIndicatorController::createMonitors()
{
  if (!m_panel) {
    m_panel = std::make_unique<WindowsInputIndicatorPanel>([this] { pointerTargetChanged(); });
  }
  m_sourceSnapshot = m_inputSource();
  if (!m_pointerMonitorStop) {
    const auto handle = m_pointerMonitorStart([this] { pointerTargetChanged(); });
    m_pointerMonitorComplete = handle.complete;
    m_pointerMonitorStop = handle.stop;
  }
  if (!m_sourcePollTimer.isActive()) {
    m_sourcePollTimer.start();
  }
}

void WindowsInputIndicatorController::destroyMonitors()
{
  m_renderTimer.stop();
  m_fallbackTimer.stop();
  m_sourcePollTimer.stop();
  if (m_pointerMonitorStop) {
    m_pointerMonitorStop();
    m_pointerMonitorStop = {};
  }
  m_pointerMonitorComplete = false;
  m_panel.reset();
}

void WindowsInputIndicatorController::pollInputSource()
{
  if (!m_effectiveEnabled) {
    return;
  }
  const auto current = m_inputSource();
  if (current == m_sourceSnapshot) {
    return;
  }
  m_sourceSnapshot = current;
  sourceSnapshotChanged();
}

void WindowsInputIndicatorController::sourceSnapshotChanged()
{
  m_panelConfigured = false;
  refreshVisibility(true);
}

void WindowsInputIndicatorController::refreshVisibility(bool reconfigure)
{
  if (!m_effectiveEnabled) {
    m_renderTimer.stop();
    m_fallbackTimer.stop();
    hide();
    return;
  }

  const auto decision = InputIndicatorPolicy::decidePersistent({
      .enabled = m_effectiveEnabled,
      .coreConnected = m_coreConnected,
      .isOnComputer = m_isOnComputer,
      .screenKnown = true,
      .focusProtected = protectedFocus(m_sourceSnapshot),
      .ownApplication = ownApplication(m_sourceSnapshot),
      .source = m_sourceSnapshot.source,
  });
  if (!decision.show) {
    m_renderTimer.stop();
    m_fallbackTimer.stop();
    hide();
    reportHiddenReason(decision.reason);
    return;
  }

  if (m_pointerMonitorComplete) {
    m_fallbackTimer.stop();
  } else if (!m_fallbackTimer.isActive()) {
    m_fallbackTimer.start();
  }
  if (reconfigure || !m_panelConfigured) {
    m_panelVisible = m_panelShow({
        .source = decision.source,
        .companion = m_companion,
        .position = m_position,
        .opacityPercent = m_opacityPercent,
        .followSpeedPercent = m_followSpeedPercent,
        .idleGrowthMaxScale = m_idleGrowthMaxScale,
        .cursorDistancePixels = m_cursorDistancePixels,
        .baseScalePercent = m_baseScalePercent,
        .showOverFullScreen = m_showOverFullScreen,
        .tone = m_tone,
    });
    m_panelConfigured = true;
    if (!m_panelVisible) {
      hide();
      reportHiddenReason(InputIndicatorVisibilityReason::PanelUnavailable);
      return;
    }
  }
  pointerTargetChanged();
}

void WindowsInputIndicatorController::pointerTargetChanged()
{
  if (!m_effectiveEnabled || !m_coreConnected || !m_isOnComputer ||
      m_sourceSnapshot.source == deskflow::input::InputIndicatorSource::Unknown || ownApplication(m_sourceSnapshot) ||
      protectedFocus(m_sourceSnapshot)) {
    return;
  }
  if (m_renderTimer.isActive() && m_renderTimer.interval() <= kRenderFrameIntervalMs) {
    return;
  }
  m_renderTimer.setInterval(kRenderFrameIntervalMs);
  if (!m_renderTimer.isActive()) {
    m_renderTimer.start();
  }
  movePointerBadge();
}

void WindowsInputIndicatorController::movePointerBadge()
{
  if (!m_effectiveEnabled || !m_coreConnected || !m_isOnComputer) {
    return;
  }
  if (!m_panelConfigured) {
    refreshVisibility(true);
    return;
  }
  const auto result = m_panelMove(m_position);
  if (!result.visible) {
    if (m_panelVisible) {
      hide();
    }
    m_renderTimer.stop();
    reportHiddenReason(InputIndicatorVisibilityReason::ScreenUnknown);
    return;
  }
  m_panelVisible = true;
  if (result.reducedMotion) {
    m_renderTimer.stop();
    m_fallbackTimer.stop();
    return;
  }

  if (result.animating && result.frameIntervalMilliseconds > 0) {
    if (!m_pointerMonitorComplete && result.frameIntervalMilliseconds > kRenderFrameIntervalMs) {
      m_renderTimer.stop();
      if (!m_fallbackTimer.isActive()) {
        m_fallbackTimer.start();
      }
      return;
    }
    m_fallbackTimer.stop();
    m_renderTimer.setInterval(result.frameIntervalMilliseconds);
    if (!m_renderTimer.isActive()) {
      m_renderTimer.start();
    }
  } else {
    m_renderTimer.stop();
    if (!m_pointerMonitorComplete && !m_fallbackTimer.isActive()) {
      m_fallbackTimer.start();
    }
  }
}

void WindowsInputIndicatorController::inputIndicatorLocalStateReceived(bool local)
{
  m_coreConnected = true;
  m_isOnComputer = local;
  refreshVisibility(false);
}

void WindowsInputIndicatorController::inputIndicatorStateInvalidated()
{
  m_coreConnected = false;
  m_isOnComputer = false;
  refreshVisibility(false);
}

void WindowsInputIndicatorController::hide()
{
  if (m_panelHide) {
    m_panelHide();
  }
  m_panelVisible = false;
}

void WindowsInputIndicatorController::reportHiddenReason(InputIndicatorVisibilityReason reason)
{
  if (m_diagnosticThrottle.allow(std::chrono::steady_clock::now())) {
    m_diagnosticEmitter(reason);
  }
}

} // namespace deskflow::gui::input
