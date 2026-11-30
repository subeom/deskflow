/*
 * Deskflow -- mouse and keyboard sharing utility
 * SPDX-FileCopyrightText: (C) 2026 Deskflow Developers
 * SPDX-License-Identifier: GPL-2.0-only WITH LicenseRef-OpenSSL-Exception
 */

#include "WindowsInputSource.h"

#define WIN32_LEAN_AND_MEAN
#include <Windows.h>
#include <imm.h>

#include <array>
#include <string_view>

namespace deskflow::platform {

namespace {

constexpr const wchar_t *kWindowsConsoleClass = L"ConsoleWindowClass";
constexpr const wchar_t *kWindowsTerminalClass = L"CascadiaHostWindowClass";
constexpr WPARAM kImeGetConversionMode = 0x0001;
constexpr WPARAM kImeGetOpen = 0x0005;

bool isConsoleWindow(HWND window)
{
  std::array<wchar_t, 64> className{};
  if (!GetClassNameW(window, className.data(), static_cast<int>(className.size()))) {
    return false;
  }
  const std::wstring_view name(className.data());
  return name == kWindowsConsoleClass || name == kWindowsTerminalClass;
}

bool readDefaultImeState(HWND foreground, WindowsInputSourceObservation &observation)
{
  const HWND imeWindow = ImmGetDefaultIMEWnd(foreground);
  if (!imeWindow) {
    return false;
  }

  DWORD_PTR open = 0;
  DWORD_PTR conversion = 0;
  constexpr UINT_PTR kWaitMilliseconds = 250;
  if (!SendMessageTimeoutW(imeWindow, WM_IME_CONTROL, kImeGetOpen, 0, SMTO_ABORTIFHUNG, kWaitMilliseconds, &open)) {
    return false;
  }
  observation.imeOpen = open != 0;
  if (!observation.imeOpen.value()) {
    return true;
  }
  if (!SendMessageTimeoutW(
          imeWindow, WM_IME_CONTROL, kImeGetConversionMode, 0, SMTO_ABORTIFHUNG, kWaitMilliseconds, &conversion
      )) {
    return false;
  }
  observation.nativeMode = (conversion & IME_CMODE_NATIVE) != 0;
  return true;
}

} // namespace

WindowsInputSourceSnapshot makeWindowsInputSourceSnapshot(const WindowsInputSourceObservation &observation)
{
  const bool koreanLayout = observation.languageId == kWindowsKoreanLanguageId;
  if (!observation.foregroundKnown) {
    return {
        .state = WindowsInputSourceState::ForegroundUnknown,
    };
  }
  if (observation.consoleWindow) {
    return {.state = WindowsInputSourceState::Console, .koreanLayout = koreanLayout};
  }
  if (observation.ownApplication) {
    return {
        .state = WindowsInputSourceState::OwnApplication,
        .koreanLayout = koreanLayout,
    };
  }
  if (observation.languageId == 0) {
    return {
        .state = WindowsInputSourceState::ImeUnavailable,
        .koreanLayout = koreanLayout,
    };
  }

  if (observation.languageId != kWindowsKoreanLanguageId) {
    return {
        .source = deskflow::input::InputIndicatorSource::LatinABC,
        .state = WindowsInputSourceState::Known,
        .koreanLayout = false,
    };
  }

  if (observation.imeOpen && !observation.imeOpen.value()) {
    return {
        .source = deskflow::input::InputIndicatorSource::LatinABC,
        .state = WindowsInputSourceState::Known,
        .koreanLayout = true,
    };
  }
  if (!observation.imeOpen || !observation.nativeMode) {
    return {
        .state = WindowsInputSourceState::ImeUnavailable,
        .koreanLayout = true,
    };
  }
  return {
      .source = observation.nativeMode.value() ? deskflow::input::InputIndicatorSource::Korean2Set
                                               : deskflow::input::InputIndicatorSource::LatinABC,
      .state = WindowsInputSourceState::Known,
      .koreanLayout = true,
  };
}

WindowsInputSourceSnapshot copyCurrentWindowsInputSource(std::uint32_t ownApplicationProcessId)
{
  WindowsInputSourceObservation observation;
  const HWND foreground = GetForegroundWindow();
  if (!foreground || !IsWindow(foreground)) {
    return makeWindowsInputSourceSnapshot(observation);
  }

  observation.foregroundKnown = true;
  observation.consoleWindow = isConsoleWindow(foreground);
  DWORD processId = 0;
  const DWORD threadId = GetWindowThreadProcessId(foreground, &processId);
  observation.ownApplication = processId == ownApplicationProcessId;
  if (threadId == 0) {
    return makeWindowsInputSourceSnapshot(observation);
  }

  const auto *layout = GetKeyboardLayout(threadId);
  if (!layout) {
    return makeWindowsInputSourceSnapshot(observation);
  }
  observation.languageId = static_cast<std::uint32_t>(reinterpret_cast<std::uintptr_t>(layout) & 0xffffu);

  if (observation.languageId == kWindowsKoreanLanguageId) {
    const HIMC context = ImmGetContext(foreground);
    if (context) {
      observation.imeOpen = ImmGetOpenStatus(context) != FALSE;
      DWORD conversionMode = 0;
      DWORD sentenceMode = 0;
      if (ImmGetConversionStatus(context, &conversionMode, &sentenceMode)) {
        observation.nativeMode = (conversionMode & IME_CMODE_NATIVE) != 0;
      }
      ImmReleaseContext(foreground, context);
    }
    if (!observation.nativeMode) {
      readDefaultImeState(foreground, observation);
    }
  }

  return makeWindowsInputSourceSnapshot(observation);
}

bool isWindowsInputIndicatorLocal(bool enabled, bool onComputer)
{
  return !enabled || onComputer;
}

} // namespace deskflow::platform
