/*
 * Deskflow -- mouse and keyboard sharing utility
 * SPDX-FileCopyrightText: (C) 2026 Deskflow Developers
 * SPDX-License-Identifier: GPL-2.0-only WITH LicenseRef-OpenSSL-Exception
 */

#pragma once

#include "deskflow/ipc/InputIndicatorIpc.h"

#include <cstdint>
#include <optional>

namespace deskflow::platform {

inline constexpr std::uint32_t kWindowsKoreanLanguageId = 0x0412;

enum class WindowsInputSourceState
{
  Known,
  ForegroundUnknown,
  Console,
  OwnApplication,
  ImeUnavailable
};

struct WindowsInputSourceObservation
{
  bool foregroundKnown = false;
  bool consoleWindow = false;
  bool ownApplication = false;
  std::uint32_t languageId = 0;
  std::optional<bool> imeOpen;
  std::optional<bool> nativeMode;
};

struct WindowsInputSourceSnapshot
{
  deskflow::input::InputIndicatorSource source = deskflow::input::InputIndicatorSource::Unknown;
  WindowsInputSourceState state = WindowsInputSourceState::ForegroundUnknown;
  bool koreanLayout = false;

  friend bool operator==(const WindowsInputSourceSnapshot &, const WindowsInputSourceSnapshot &) = default;
};

WindowsInputSourceSnapshot makeWindowsInputSourceSnapshot(const WindowsInputSourceObservation &observation);
WindowsInputSourceSnapshot copyCurrentWindowsInputSource(std::uint32_t ownApplicationProcessId);
bool isWindowsInputIndicatorLocal(bool enabled, bool onComputer);

} // namespace deskflow::platform
