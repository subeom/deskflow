/*
 * Deskflow -- mouse and keyboard sharing utility
 * SPDX-FileCopyrightText: (C) 2025 Chris Rizzitello <sithlord48@gmail.com>
 * SPDX-FileCopyrightText: (C) 2014 - 2016 Synergy App Ltd
 * SPDX-License-Identifier: GPL-2.0-only WITH LicenseRef-OpenSSL-Exception
 */

#include "UnicodeTests.h"

#include "base/Unicode.h"

void UnicodeTests::initTestCase()
{
  m_log.setFilter(LogLevel::Level::Verbose);
}

void UnicodeTests::UTF16ToUTF8()
{
  bool errors;
  auto result = Unicode::UTF16ToUTF8(std::string("h\0e\0l\0l\0o\0", 10), &errors);

  QVERIFY(!errors);
  QCOMPARE(result.c_str(), "hello");
}

void UnicodeTests::UTF16ToUTF8_bomlessNativeCjk()
{
  const std::u16string cjk{0x4e00, 0x4f00};
  const std::string bytes(reinterpret_cast<const char *>(cjk.data()), cjk.size() * sizeof(char16_t));
  const auto result = Unicode::UTF16ToUTF8(bytes);

  QCOMPARE(result, std::string("\xe4\xb8\x80\xe4\xbc\x80"));
}

QTEST_MAIN(UnicodeTests)
