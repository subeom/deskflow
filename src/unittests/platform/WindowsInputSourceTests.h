/*
 * SPDX-FileCopyrightText: (C) 2026 Deskflow Developers
 * SPDX-License-Identifier: GPL-2.0-only WITH LicenseRef-OpenSSL-Exception
 */

#pragma once

#include <QObject>

class WindowsInputSourceTests : public QObject
{
  Q_OBJECT

private Q_SLOTS:
  void classifiesKoreanNativeMode();
  void classifiesKoreanLatinMode();
  void unknownStateFailsClosed();
  void classifiesOtherKeyboardLayoutsAsLatin();
  void classifiesIndicatorLocalState();
  void liveImeToggleWhenRequested();
};
