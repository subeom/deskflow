/*
 * Deskflow -- mouse and keyboard sharing utility
 * SPDX-FileCopyrightText: (C) 2025 Deskflow Developers
 * SPDX-FileCopyrightText: (C) 2012 - 2016, 2026 Synergy App Ltd
 * SPDX-FileCopyrightText: (C) 2004 Chris Schoeneman
 * SPDX-License-Identifier: GPL-2.0-only WITH LicenseRef-OpenSSL-Exception
 */

#pragma once

#include "deskflow/ClipboardReadCache.h"
#include "deskflow/IClipboard.h"

#include <Carbon/Carbon.h>
#include <memory>
#include <vector>

class IOSXClipboardConverter;

//! OS X clipboard implementation
class OSXClipboard : public IClipboard
{
public:
  OSXClipboard();
  virtual ~OSXClipboard();

  //! Test if clipboard is owned by deskflow
  static bool isOwnedByDeskflow();

  // IClipboard overrides
  bool empty() override;
  void add(Format, const std::string &data) override;
  bool open(Time) const override;
  void close() const override;
  Time getTime() const override;
  bool has(Format) const override;
  std::string get(Format) const override;

  //! Whether another program changed the pasteboard since the last call
  bool synchronize();

  //! Set the size of the largest clipboard that is shared (0: no limit), so that an image that cannot be is not
  //! converted
  void setReadLimit(size_t bytes) const;

private:
  void clearConverters();
  IOSXClipboardConverter *findConverter(Format format) const;
  std::string read(const IOSXClipboardConverter *converter, size_t maxBytes = 0) const;

  // learns whether the pasteboard changed, and forgets what was read of it if it did
  void refresh() const;

  // the size of the bitmap that the image of this item becomes, as far as the image tells without converting it
  size_t estimateBitmapBytes(PasteboardItemID item) const;

private:
  using ConverterList = std::vector<IOSXClipboardConverter *>;

  mutable Time m_time;
  ConverterList m_converters;
  PasteboardRef m_pboard;
  mutable size_t m_readLimit = 0;
  // what was read from the pasteboard since it last changed: the server reads it every time the cursor leaves
  mutable deskflow::clipboard::ClipboardReadCache m_cache;
  // a change that refresh() saw and synchronize() has not told yet
  mutable bool m_changePending = false;
  mutable std::unique_ptr<const __CFArray, decltype(&CFRelease)> m_flavors{nullptr, &CFRelease};
  bool m_wroteImageFile = false;

  static constexpr const char *kQtPngType = "com.trolltech.anymime.image--png";
};

//! Clipboard format converter interface
/*!
This interface defines the methods common to all Scrap book format
*/
class IOSXClipboardConverter
{
public:
  virtual ~IOSXClipboardConverter() = default;
  //! @name accessors
  //@{

  //! Get clipboard format
  /*!
  Return the clipboard format this object converts from/to.
  */
  virtual IClipboard::Format getFormat() const = 0;

  //! returns the scrap flavor type that this object converts from/to
  virtual CFStringRef getOSXFormat() const = 0;

  //! Convert from IClipboard format
  /*!
  Convert from the IClipboard format to the Carbon scrap format.
  The input data must be in the IClipboard format returned by
  getFormat().  The return data will be in the scrap
  format returned by getOSXFormat().
  */
  virtual std::string fromIClipboard(const std::string &) const = 0;

  //! Convert to IClipboard format
  /*!
  Convert from the carbon scrap format to the IClipboard format
  (i.e., the reverse of fromIClipboard()).
  */
  virtual std::string toIClipboard(const std::string &) const = 0;
  virtual std::string toIClipboard(const std::string &data, size_t) const
  {
    return toIClipboard(data);
  }

  //! returns another flavor type the same data is also written under, or null
  virtual CFStringRef getAliasOSXFormat() const
  {
    return nullptr;
  }

  //@}
};
