/*
 * Deskflow -- mouse and keyboard sharing utility
 * SPDX-FileCopyrightText: (C) 2026 Deskflow Developers
 * SPDX-License-Identifier: GPL-2.0-only WITH LicenseRef-OpenSSL-Exception
 */

#pragma once

#include "InputIndicatorPanel.h"

#include <chrono>
#include <functional>
#include <memory>

namespace deskflow::gui::input {

class WindowsInputIndicatorPanel
{
public:
  using TargetLocation = std::function<InputIndicatorTarget()>;
  using Clock = std::function<std::chrono::steady_clock::time_point()>;
  using ScreenLocations = std::function<std::vector<InputIndicatorRect>()>;

  explicit WindowsInputIndicatorPanel(
      std::function<void()> presentationInvalidated = {}, TargetLocation targetLocation = {}, Clock clock = {}
  );
  WindowsInputIndicatorPanel(
      std::function<void()> presentationInvalidated, TargetLocation targetLocation, Clock clock,
      ScreenLocations screenLocations
  );
  ~WindowsInputIndicatorPanel();

  WindowsInputIndicatorPanel(const WindowsInputIndicatorPanel &) = delete;
  WindowsInputIndicatorPanel &operator=(const WindowsInputIndicatorPanel &) = delete;

  bool show(const InputIndicatorPanelOptions &options);
  InputIndicatorPanelMoveResult move(InputIndicatorPosition position);
  void setFollowSpeedPercent(int percent);
  void setIdleGrowthMaxScale(double maximumScale);
  void setShowOverFullScreen(bool enabled);
  void hide();

private:
  struct Impl;
  std::unique_ptr<Impl> m_impl;
};

} // namespace deskflow::gui::input
