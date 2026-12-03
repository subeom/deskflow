/*
 * Deskflow -- mouse and keyboard sharing utility
 * SPDX-FileCopyrightText: (C) 2025 Deskflow Developers
 * SPDX-FileCopyrightText: (C) 2012 - 2016, 2026 Synergy App Ltd
 * SPDX-FileCopyrightText: (C) 2002 Chris Schoeneman
 * SPDX-License-Identifier: GPL-2.0-only WITH LicenseRef-OpenSSL-Exception
 */

#pragma once

#include <cstdint>
#include <functional>
#include <iterator>
#include <optional>
#include <string>

#include <QByteArray>

//! Clipboard interface
/*!
This interface defines the methods common to all clipboards.
*/
class IClipboard
{
public:
  virtual ~IClipboard() = default;
  //! Timestamp type
  /*!
  Timestamp type.  Timestamps are in milliseconds from some
  arbitrary starting time.  Timestamps will wrap around to 0
  after about 49 3/4 days.
  */
  using Time = uint32_t;

  //! Clipboard formats
  /*!
  The list of known clipboard formats.  TotalFormats must be last and
  formats must be sequential starting from zero.  Clipboard data set
  via add() and retrieved via get() must be in one of these formats.
  Platform dependent clipboard subclasses can and should present any
  suitable formats derivable from these formats.

  \c kText is a text format encoded in UTF-8.  Newlines are LF (not
  CR or LF/CR).

  \c kBitmap is an image format.  The data is a BMP file without the
  14 byte header (i.e. starting at the INFOHEADER) and with the image
  data immediately following the 40 byte INFOHEADER.

  \c kHTML is a text format encoded in UTF-8 and containing a valid
  HTML fragment (but not necessarily a complete HTML document).
  Newlines are LF.

  \c kGIF, \c kSVG, \c kPNG, \c kJPEG, \c kWebP and \c kTIFF are image files, and
  \c kRTF a document, all passed through unchanged. Peers that don't
  know them use the \c kBitmap fallback. A platform image held only as
  pixels is sent as a PNG in addition to its legacy bitmap.
  */
  enum class Format
  {
    Text,        //!< Text format, UTF-8, newline is LF
    HTML,        //!< HTML format, HTML fragment, UTF-8, newline is LF
    Bitmap,      //!< Bitmap format, BMP 24/32bpp, BI_RGB
    GIF,         //!< GIF image file, unchanged
    SVG,         //!< SVG image file, unchanged
    PNG,         //!< PNG image file, unchanged
    JPEG,        //!< JPEG image file, unchanged
    RTF,         //!< RTF document, unchanged
    WebP,        //!< WebP image file, unchanged
    TIFF,        //!< TIFF image file, unchanged
    TotalFormats //!< The number of clipboard formats supported
  };

  //! @name manipulators
  //@{

  //! Empty clipboard
  /*!
  Take ownership of the clipboard and clear all data from it.
  This must be called between a successful open() and close().
  Return false if the clipboard ownership could not be taken;
  the clipboard should not be emptied in this case.
  */
  virtual bool empty() = 0;

  //! Add data
  /*!
  Add data in the given format to the clipboard.  May only be
  called after a successful empty().
  */
  virtual void add(Format, const std::string &data) = 0;

  //@}
  //! @name accessors
  //@{

  //! Open clipboard
  /*!
  Open the clipboard.  Return true iff the clipboard could be
  opened.  If open() returns true then the client must call
  close() at some later time;  if it returns false then close()
  must not be called.  \c time should be the current time or
  a time in the past when the open should effectively have taken
  place.
  */
  virtual bool open(Time time) const = 0;

  //! Close clipboard
  /*!
  Close the clipboard.  close() must match a preceding successful
  open().  This signals that the clipboard has been filled with
  all the necessary data or all data has been read.  It does not
  mean the clipboard ownership should be released (if it was
  taken).
  */
  virtual void close() const = 0;

  //! Get time
  /*!
  Return the timestamp passed to the last successful open().
  */
  virtual Time getTime() const = 0;

  //! Check for data
  /*!
  Return true iff the clipboard contains data in the given
  format.  Must be called between a successful open() and close().
  */
  virtual bool has(Format) const = 0;

  //! Check if a format is wanted
  /*!
  Return false if this clipboard has no use for data in the given format.  copy() then does not even read the format
  from its source, which matters because reading some formats is expensive (a platform may have to convert an image
  to a bitmap first), and a clipboard that does not want a format should ignore it when it is added.  Every format is
  wanted unless a subclass says otherwise.
  */
  virtual bool wants(Format) const
  {
    return true;
  }

  //! The size of the largest clipboard that is shared, in bytes, 0 if there is no limit
  /*!
  A platform that has to convert an image to read it may use this to not read an image that cannot be shared anyway.
  What it returns instead of the image must make the marshalled clipboard larger than this number, so that the
  clipboard is dropped as it is when the image is read.
  */
  virtual size_t sizeLimit() const
  {
    return 0;
  }

  //! Get data
  /*!
  Return the data in the given format.  Returns the empty string
  if there is no data in that format.  Must be called between
  a successful open() and close().
  */
  virtual std::string get(Format) const = 0;

  //! Marshall clipboard data
  /*!
  Merge \p clipboard's data into a single buffer that can be later
  unmarshalled to restore the clipboard and return the buffer.
  */
  static std::string marshall(const IClipboard *clipboard);

  //! Unmarshall clipboard data
  /*!
  Extract marshalled clipboard data and store it in \p clipboard.
  Sets the clipboard time to \c time.
  */
  static void unmarshall(IClipboard *clipboard, const std::string_view &data, Time time);

  //! Copy clipboard
  /*!
  Transfers all the data in one clipboard to another.  The
  clipboards can be of any concrete clipboard type (and
  they don't have to be the same type).  This also sets
  the destination clipboard's timestamp to source clipboard's
  timestamp.  Returns true iff the copy succeeded.
  */
  static bool copy(IClipboard *dst, const IClipboard *src);

  //! Copy clipboard
  /*!
  Transfers all the data in one clipboard to another.  The
  clipboards can be of any concrete clipboard type (and they
  don't have to be the same type).  This also sets the
  timestamp to \c time.  Returns true iff the copy succeeded.
  */
  static bool copy(IClipboard *dst, const IClipboard *src, Time);

  static QByteArray formatSize(size_t bytes);

  static bool isImageFile(Format format);

  //! Whether the data is a file passed through unchanged, which platforms write under every name apps look for
  static bool isFile(Format format);

  //! Whether an image adds nothing to the ones \p available: a less preferred still, or pixels beside an image file
  static bool isRedundantImage(Format format, const std::function<bool(Format)> &available);

  //! Which \p available format to read to send \p format, including conversions needed for an old peer
  static std::optional<Format> sourceToSend(Format format, const std::function<bool(Format)> &available);

  //@}

private:
  static uint32_t readUInt32(const char *);
  static void writeUInt32(std::string *, uint32_t);

  // unchanged images go before the bitmap, so apps that take the first image type offered get the original
  static constexpr Format kCopyOrder[] = {Format::Text, Format::HTML, Format::RTF,  Format::GIF,  Format::SVG,
                                          Format::PNG,  Format::JPEG, Format::WebP, Format::TIFF, Format::Bitmap};
  static_assert(std::size(kCopyOrder) == static_cast<size_t>(Format::TotalFormats));

  static constexpr Format kImageFiles[] = {Format::GIF,  Format::SVG,  Format::PNG,
                                           Format::JPEG, Format::WebP, Format::TIFF};

  // a copy is sent as one still image, the first of these it has: a qt native copy offers every type
  static constexpr Format kStillImages[] = {Format::PNG, Format::JPEG, Format::WebP, Format::TIFF};
};
