/*
 * Deskflow -- mouse and keyboard sharing utility
 * SPDX-FileCopyrightText: (C) 2026 Deskflow Developers
 * SPDX-License-Identifier: GPL-2.0-only WITH LicenseRef-OpenSSL-Exception
 */

#include "WindowsInputPointerMonitor.h"

#define WIN32_LEAN_AND_MEAN
#include <Windows.h>

#include <memory>
#include <mutex>
#include <utility>

namespace deskflow::gui::input {

namespace {

struct PointerMonitorState
{
  std::function<void()> changed;
};

std::mutex g_pointerMonitorMutex;
std::shared_ptr<PointerMonitorState> g_pointerMonitorState;
HHOOK g_pointerMonitorHook = nullptr;

LRESULT CALLBACK pointerHook(int code, WPARAM message, LPARAM parameter)
{
  if (code == HC_ACTION &&
      (message == WM_MOUSEMOVE || message == WM_LBUTTONDOWN || message == WM_LBUTTONUP || message == WM_RBUTTONDOWN ||
       message == WM_RBUTTONUP || message == WM_MBUTTONDOWN || message == WM_MBUTTONUP || message == WM_XBUTTONDOWN ||
       message == WM_XBUTTONUP || message == WM_MOUSEWHEEL)) {
    std::shared_ptr<PointerMonitorState> state;
    {
      std::lock_guard lock(g_pointerMonitorMutex);
      state = g_pointerMonitorState;
    }
    if (state && state->changed) {
      state->changed();
    }
  }
  return CallNextHookEx(g_pointerMonitorHook, code, message, parameter);
}

} // namespace

WindowsInputPointerMonitorHandle startWindowsInputPointerMonitor(std::function<void()> changed)
{
  if (!changed) {
    return {};
  }

  auto state = std::make_shared<PointerMonitorState>();
  state->changed = std::move(changed);
  HHOOK hook = nullptr;
  {
    std::lock_guard lock(g_pointerMonitorMutex);
    if (g_pointerMonitorHook) {
      return {};
    }
    g_pointerMonitorState = state;
    hook = SetWindowsHookExW(WH_MOUSE_LL, pointerHook, GetModuleHandleW(nullptr), 0);
    if (!hook) {
      g_pointerMonitorState.reset();
      return {};
    }
    g_pointerMonitorHook = hook;
  }

  return {
      .complete = true,
      .stop = [hook] {
        std::lock_guard lock(g_pointerMonitorMutex);
        if (g_pointerMonitorHook != hook) {
          return;
        }
        UnhookWindowsHookEx(hook);
        g_pointerMonitorHook = nullptr;
        g_pointerMonitorState.reset();
      },
  };
}

} // namespace deskflow::gui::input
