/*
 * SPDX-FileCopyrightText: (C) 2026 Deskflow Developers
 * SPDX-License-Identifier: GPL-2.0-only WITH LicenseRef-OpenSSL-Exception
 */

#include "WindowsInputSourceTests.h"

#include "platform/WindowsInputSource.h"

#include <QLineEdit>
#include <QScopeGuard>
#include <QTest>

#define WIN32_LEAN_AND_MEAN
#include <Windows.h>

#include <algorithm>
#include <vector>

using Source = deskflow::input::InputIndicatorSource;
using State = deskflow::platform::WindowsInputSourceState;

namespace {

deskflow::platform::WindowsInputSourceObservation knownKorean(bool imeOpen, bool nativeMode)
{
  return {
      .foregroundKnown = true,
      .languageId = deskflow::platform::kWindowsKoreanLanguageId,
      .imeOpen = imeOpen,
      .nativeMode = nativeMode,
  };
}

} // namespace

void WindowsInputSourceTests::classifiesKoreanNativeMode()
{
  const auto snapshot = deskflow::platform::makeWindowsInputSourceSnapshot(knownKorean(true, true));

  QCOMPARE(snapshot.source, Source::Korean2Set);
  QCOMPARE(snapshot.state, State::Known);
}

void WindowsInputSourceTests::classifiesKoreanLatinMode()
{
  const auto converted = deskflow::platform::makeWindowsInputSourceSnapshot(knownKorean(true, false));
  const auto closed = deskflow::platform::makeWindowsInputSourceSnapshot(knownKorean(false, true));

  QCOMPARE(converted.source, Source::LatinABC);
  QCOMPARE(converted.state, State::Known);
  QCOMPARE(closed.source, Source::LatinABC);
  QCOMPARE(closed.state, State::Known);
}

void WindowsInputSourceTests::unknownStateFailsClosed()
{
  deskflow::platform::WindowsInputSourceObservation unknownKorean = knownKorean(true, false);
  unknownKorean.nativeMode.reset();

  const auto snapshots = {
      deskflow::platform::makeWindowsInputSourceSnapshot({}),
      deskflow::platform::makeWindowsInputSourceSnapshot({
          .foregroundKnown = true,
          .consoleWindow = true,
          .languageId = deskflow::platform::kWindowsKoreanLanguageId,
      }),
      deskflow::platform::makeWindowsInputSourceSnapshot({
          .foregroundKnown = true,
          .ownApplication = true,
          .languageId = 0x0409,
      }),
      deskflow::platform::makeWindowsInputSourceSnapshot(unknownKorean),
  };
  for (const auto &snapshot : snapshots) {
    QCOMPARE(snapshot.source, Source::Unknown);
    QVERIFY(snapshot.state != State::Known);
  }
}

void WindowsInputSourceTests::classifiesOtherKeyboardLayoutsAsLatin()
{
  const auto snapshot = deskflow::platform::makeWindowsInputSourceSnapshot({
      .foregroundKnown = true,
      .languageId = 0x0409,
  });

  QCOMPARE(snapshot.source, Source::LatinABC);
  QCOMPARE(snapshot.state, State::Known);
}

void WindowsInputSourceTests::classifiesIndicatorLocalState()
{
  QVERIFY(!deskflow::platform::isWindowsInputIndicatorLocal(false, false));
  QVERIFY(!deskflow::platform::isWindowsInputIndicatorLocal(false, true));
  QVERIFY(!deskflow::platform::isWindowsInputIndicatorLocal(true, false));
  QVERIFY(deskflow::platform::isWindowsInputIndicatorLocal(true, true));
}

void WindowsInputSourceTests::liveImeToggleWhenRequested()
{
  if (qEnvironmentVariableIntValue("DESKFLOW_TEST_LIVE_IME") != 1) {
    QSKIP("Set DESKFLOW_TEST_LIVE_IME=1 for a live Korean IME smoke test");
  }

  QLineEdit foreground;
  foreground.resize(320, 48);
  foreground.show();
  foreground.setFocus();
  foreground.activateWindow();
  QTRY_VERIFY_WITH_TIMEOUT(foreground.isActiveWindow(), 2000);
  SetForegroundWindow(reinterpret_cast<HWND>(foreground.winId()));

  const UINT layoutCount = GetKeyboardLayoutList(0, nullptr);
  std::vector<HKL> layouts(layoutCount);
  GetKeyboardLayoutList(layoutCount, layouts.data());
  const auto korean = std::find_if(layouts.begin(), layouts.end(), [](HKL layout) {
    return (reinterpret_cast<std::uintptr_t>(layout) & 0xffffu) == deskflow::platform::kWindowsKoreanLanguageId;
  });
  if (korean == layouts.end()) {
    QSKIP("Korean IME is not in the active keyboard-layout list");
  }
  const auto previousLayout = GetKeyboardLayout(0);
  if (!ActivateKeyboardLayout(*korean, KLF_SETFORPROCESS)) {
    QSKIP("Korean IME could not be activated for the smoke window");
  }
  auto restoreLayout = qScopeGuard([previousLayout] {
    if (previousLayout) {
      ActivateKeyboardLayout(previousLayout, KLF_SETFORPROCESS);
    }
  });
  PostMessageW(
      reinterpret_cast<HWND>(foreground.winId()), WM_INPUTLANGCHANGEREQUEST, KLF_ACTIVATE,
      reinterpret_cast<LPARAM>(*korean)
  );
  QTest::qWait(100);

  const auto before = deskflow::platform::copyCurrentWindowsInputSource(0);
  if (before.state != State::Known || !before.koreanLayout) {
    QSKIP(qPrintable(QStringLiteral("The active window does not expose the Korean IME (state=%1, korean=%2)")
                         .arg(static_cast<int>(before.state))
                         .arg(before.koreanLayout)));
  }

  const auto pulse = [](WORD virtualKey) {
    INPUT input[2]{};
    input[0].type = INPUT_KEYBOARD;
    input[0].ki.wVk = virtualKey;
    input[0].ki.wScan = static_cast<WORD>(MapVirtualKeyW(virtualKey, MAPVK_VK_TO_VSC));
    if (virtualKey == VK_RMENU) {
      input[0].ki.dwFlags = KEYEVENTF_EXTENDEDKEY;
    }
    input[1] = input[0];
    input[1].ki.dwFlags |= KEYEVENTF_KEYUP;
    return SendInput(2, input, sizeof(INPUT)) == 2;
  };
  const auto waitForOtherSource = [&before] {
    for (int attempt = 0; attempt < 20; ++attempt) {
      QTest::qWait(100);
      const auto snapshot = deskflow::platform::copyCurrentWindowsInputSource(0);
      if (snapshot.state == State::Known && snapshot.source != before.source) {
        return true;
      }
    }
    return false;
  };
  WORD toggleKey = VK_RMENU;
  QVERIFY(pulse(toggleKey));
  if (!waitForOtherSource()) {
    toggleKey = VK_HANGUL;
    QVERIFY(pulse(toggleKey));
    if (!waitForOtherSource()) {
      QVERIFY(pulse(toggleKey));
      QSKIP("This host did not accept a synthetic Korean input-mode hotkey");
    }
  }
  auto restore = qScopeGuard([&pulse, toggleKey] { pulse(toggleKey); });
  QVERIFY(pulse(toggleKey));
  restore.dismiss();
  QTRY_VERIFY_WITH_TIMEOUT(deskflow::platform::copyCurrentWindowsInputSource(0).source == before.source, 2000);
}

QTEST_MAIN(WindowsInputSourceTests)
