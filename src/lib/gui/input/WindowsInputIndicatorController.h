/*
 * Deskflow -- mouse and keyboard sharing utility
 * SPDX-FileCopyrightText: (C) 2026 Deskflow Developers
 * SPDX-License-Identifier: GPL-2.0-only WITH LicenseRef-OpenSSL-Exception
 */

#pragma once

#include "InputIndicatorPanel.h"
#include "InputIndicatorPolicy.h"
#include "WindowsInputPointerMonitor.h"
#include "platform/WindowsInputSource.h"

#include <QObject>
#include <QTimer>

#include <functional>
#include <memory>

struct WindowsInputIndicatorControllerTestAccess;

namespace deskflow::gui::input {

class WindowsInputIndicatorPanel;

class WindowsInputIndicatorController : public QObject
{
  Q_OBJECT

public:
  struct Dependencies
  {
    std::function<deskflow::platform::WindowsInputSourceSnapshot()> inputSource;
    std::function<bool(const InputIndicatorPanelOptions &options)> panelShow;
    std::function<InputIndicatorPanelMoveResult(InputIndicatorPosition)> panelMove;
    std::function<void(int)> panelSetFollowSpeed;
    std::function<void(double)> panelSetIdleGrowthMaxScale;
    std::function<void(bool)> panelSetShowOverFullScreen;
    std::function<void()> panelHide;
    std::function<WindowsInputPointerMonitorHandle(std::function<void()>)> pointerMonitorStart;
    std::function<void(InputIndicatorVisibilityReason)> diagnosticEmitter;
  };

  explicit WindowsInputIndicatorController(QObject *parent = nullptr);
  WindowsInputIndicatorController(QObject *parent, Dependencies dependencies);
  ~WindowsInputIndicatorController() override;

  bool isEnabled() const
  {
    return m_effectiveEnabled;
  }

public Q_SLOTS:
  void inputIndicatorLocalStateReceived(bool local);
  void inputIndicatorStateInvalidated();

Q_SIGNALS:
  void enabledChanged(bool enabled);

private Q_SLOTS:
  void settingsChanged(const QString &key);
  void movePointerBadge();
  void pollInputSource();

private:
  friend struct ::WindowsInputIndicatorControllerTestAccess;

  void applySettings();
  void setEffectiveEnabled(bool enabled);
  void createMonitors();
  void destroyMonitors();
  void sourceSnapshotChanged();
  void pointerTargetChanged();
  void refreshVisibility(bool reconfigure);
  void hide();
  void reportHiddenReason(InputIndicatorVisibilityReason reason);

  bool m_effectiveEnabled = false;
  bool m_wantedEnabled = false;
  bool m_coreConnected = false;
  bool m_isOnComputer = false;
  bool m_panelConfigured = false;
  bool m_panelVisible = false;
  bool m_pointerMonitorComplete = false;
  InputIndicatorCompanion m_companion = InputIndicatorCompanion::Cat;
  InputIndicatorPosition m_position = InputIndicatorPosition::CursorBottomRight;
  int m_opacityPercent = macInputIndicatorPanelStyle().opacityPercent;
  int m_followSpeedPercent = 100;
  double m_idleGrowthMaxScale = kInputIndicatorIdleGrowthMaximumScale;
  int m_cursorDistancePixels = kInputIndicatorCursorDistanceDefaultPixels;
  int m_baseScalePercent = kInputIndicatorBaseScaleDefaultPercent;
  bool m_showOverFullScreen = true;
  InputIndicatorTone m_tone = InputIndicatorTone::Automatic;
  deskflow::platform::WindowsInputSourceSnapshot m_sourceSnapshot;
  std::unique_ptr<WindowsInputIndicatorPanel> m_panel;
  QTimer m_renderTimer;
  QTimer m_fallbackTimer;
  QTimer m_sourcePollTimer;
  InputIndicatorDiagnosticThrottle m_diagnosticThrottle;
  std::function<deskflow::platform::WindowsInputSourceSnapshot()> m_inputSource;
  std::function<bool(const InputIndicatorPanelOptions &options)> m_panelShow;
  std::function<InputIndicatorPanelMoveResult(InputIndicatorPosition)> m_panelMove;
  std::function<void(int)> m_panelSetFollowSpeed;
  std::function<void(double)> m_panelSetIdleGrowthMaxScale;
  std::function<void(bool)> m_panelSetShowOverFullScreen;
  std::function<void()> m_panelHide;
  std::function<WindowsInputPointerMonitorHandle(std::function<void()>)> m_pointerMonitorStart;
  std::function<void()> m_pointerMonitorStop;
  std::function<void(InputIndicatorVisibilityReason)> m_diagnosticEmitter;
};

} // namespace deskflow::gui::input
