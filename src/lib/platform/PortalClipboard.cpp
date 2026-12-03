/*
 * Deskflow -- mouse and keyboard sharing utility
 * SPDX-FileCopyrightText: (C) 2026 Synergy App Ltd
 * SPDX-License-Identifier: GPL-2.0-only WITH LicenseRef-OpenSSL-Exception
 */

#include "platform/PortalClipboard.h"

#include "base/Log.h"
#include "base/Unicode.h"
#include "deskflow/ClipboardChunk.h"
#include "platform/ClipboardImage.h"
#include "platform/EiClipboard.h"

#include <fcntl.h>
#include <poll.h>
#include <unistd.h>

#include <algorithm>
#include <cerrno>
#include <cstring>

#include <QByteArrayList>
#include <QElapsedTimer>
#include <QFile>
#include <QHash>
#include <QIODevice>
#include <QList>
#include <QPair>
#include <QSet>
#include <QVarLengthArray>

namespace deskflow {

namespace {

enum class HtmlUTF16Order
{
  LittleEndian,
  BigEndian,
};

bool looksLikeUtf16(const QByteArray &data)
{
  if (data.size() < 4 || data.size() % 2 != 0)
    return false;

  const auto units = std::min<qsizetype>(data.size() / 2, 64);
  qsizetype littleEndian = 0;
  qsizetype bigEndian = 0;
  for (qsizetype i = 0; i < units; ++i) {
    if (data[i * 2] != '\0' && data[i * 2 + 1] == '\0')
      ++littleEndian;
    else if (data[i * 2] == '\0' && data[i * 2 + 1] != '\0')
      ++bigEndian;
  }
  const auto markers = std::max(littleEndian, bigEndian);
  return markers >= 2 && markers * 3 >= units;
}

std::optional<HtmlUTF16Order> htmlUtf16Order(const QByteArray &data)
{
  if (data.size() < 4 || data.size() % 2 != 0)
    return std::nullopt;
  if ((static_cast<uint8_t>(data[0]) == 0xff && static_cast<uint8_t>(data[1]) == 0xfe) ||
      (static_cast<uint8_t>(data[0]) == 0xfe && static_cast<uint8_t>(data[1]) == 0xff)) {
    return std::nullopt;
  }

  auto score = [&data](bool littleEndian) {
    size_t tags = 0;
    const auto units = std::min<qsizetype>(data.size() / 2, 128);
    for (qsizetype i = 0; i < units; ++i) {
      const auto low = static_cast<uint8_t>(data[i * 2]);
      const auto high = static_cast<uint8_t>(data[i * 2 + 1]);
      const auto code = littleEndian ? static_cast<uint16_t>(low | (high << 8))
                                     : static_cast<uint16_t>(high | (low << 8));
      if (code == '<' || code == '>')
        ++tags;
    }
    return tags;
  };

  const auto littleEndianTags = score(true);
  const auto bigEndianTags = score(false);
  if (littleEndianTags >= 2 && littleEndianTags > bigEndianTags)
    return HtmlUTF16Order::LittleEndian;
  if (bigEndianTags >= 2 && bigEndianTags > littleEndianTags)
    return HtmlUTF16Order::BigEndian;
  return std::nullopt;
}

QByteArray addUtf16Bom(const QByteArray &data, HtmlUTF16Order order)
{
  QByteArray withBom;
  withBom.reserve(data.size() + 2);
  if (order == HtmlUTF16Order::LittleEndian)
    withBom.append("\xff\xfe", 2);
  else
    withBom.append("\xfe\xff", 2);
  withBom.append(data);
  return withBom;
}

} // namespace

class PortalClipboard::SelectionPipe : public QIODevice
{
public:
  explicit SelectionPipe(int fd) : m_fd(fd)
  {
    // a reader that stops reading without closing the pipe would otherwise block the write forever
    fcntl(m_fd, F_SETFL, fcntl(m_fd, F_GETFL) | O_NONBLOCK);
    open(QIODevice::WriteOnly | QIODevice::Unbuffered);
  }

  ~SelectionPipe() override
  {
    ::close(m_fd);
  }

  qint64 writtenBytes() const
  {
    return m_written;
  }

protected:
  qint64 readData(char *, qint64) override
  {
    return -1;
  }

  qint64 writeData(const char *data, qint64 size) override
  {
    qint64 written = 0;
    bool failed = false;
    while (written < size && !failed) {
      pollfd pfd{m_fd, POLLOUT, 0};
      if (poll(&pfd, 1, kWriteTimeoutMs) <= 0) {
        LOG_ERR("timed out writing clipboard selection");
        failed = true;
      } else if (const auto n = ::write(m_fd, data + written, size - written); n >= 0) {
        written += n;
      } else if (errno != EAGAIN) {
        LOG_ERR("clipboard pipe write failed: %s", std::strerror(errno));
        failed = true;
      }
    }
    m_written += written;
    return failed ? -1 : written;
  }

private:
  int m_fd;
  qint64 m_written = 0;
};

QByteArray PortalClipboard::formatMimeTypes(const char *const *mimeTypes)
{
  if (!mimeTypes || !mimeTypes[0])
    return QByteArrayLiteral("(none)");

  QByteArrayList parts;
  for (int i = 0; mimeTypes[i]; ++i)
    parts.append(mimeTypes[i]);
  return parts.join(", ");
}

const PortalClipboard::SupportedMime *PortalClipboard::findSupportedMime(const char *mime)
{
  if (!mime)
    return nullptr;

  for (const auto &entry : kSupportedMimes) {
    if (g_strcmp0(mime, entry.mime) == 0)
      return &entry;
  }

  return nullptr;
}

const PortalClipboard::SupportedMime *PortalClipboard::pickSupportedMime(const char *const *available)
{
  if (!available)
    return nullptr;

  for (const auto &entry : kSupportedMimes) {
    if (g_strv_contains(available, entry.mime))
      return &entry;
  }

  return nullptr;
}

std::optional<IClipboard::Format> PortalClipboard::heldFormat(EiClipboard *cache, IClipboard::Format format)
{
  std::optional<IClipboard::Format> held;
  if (format == IClipboard::Format::PNG) {
    const auto found = std::ranges::find_if(kPngSources, [cache](auto candidate) { return cache->has(candidate); });
    if (found != std::end(kPngSources))
      held = *found;
  } else if (cache->has(format)) {
    held = format;
  }
  return held;
}

bool PortalClipboard::writeFormat(
    IClipboard::Format format, IClipboard::Format held, const QByteArray &data, QIODevice *device
)
{
  bool written = false;
  if (held == format)
    written = device->write(data) == data.size();
  else if (held == IClipboard::Format::Bitmap)
    written = ClipboardImage::writeDibAsImage(data, "PNG", device);
  else
    written = ClipboardImage::writeAsPng(data, ClipboardImage::qtFormat(held), device);
  return written;
}

QByteArray PortalClipboard::decodeFormat(const SupportedMime &entry, const QByteArray &bytes)
{
  auto data = bytes;
  if (entry.format == IClipboard::Format::Text || entry.format == IClipboard::Format::HTML) {
    // firefox has offered html as utf-16
    if (entry.format == IClipboard::Format::HTML) {
      const auto text = data.toStdString();
      if (const auto order = htmlUtf16Order(data))
        data = QByteArray::fromStdString(Unicode::UTF16ToUTF8(addUtf16Bom(data, *order).toStdString()));
      else if (looksLikeUtf16(data) || !Unicode::isUTF8(text))
        data = QByteArray::fromStdString(Unicode::UTF16ToUTF8(text));
    }

    while (data.endsWith('\0'))
      data.chop(1);
    data.replace("\r\n", "\n");
  }
  return data;
}

std::optional<QByteArray> PortalClipboard::readSelectionBytes(XdpSession *session, const char *mime, qint64 maxBytes)
{
  const int fd = xdp_session_selection_read(session, mime);
  if (fd < 0) {
    LOG_ERR("failed to read clipboard selection: invalid fd");
    return QByteArray{};
  }

  QFile pipe;
  if (!pipe.open(fd, QIODevice::ReadOnly, QFileDevice::AutoCloseHandle)) {
    LOG_WARN("failed to wrap clipboard pipe");
    ::close(fd);
    return QByteArray{};
  }

  QByteArray contents;
  contents.reserve(std::min<qint64>(maxBytes, kChunkBytes));
  bool timedOut = false;
  int timeoutMs = kFirstByteTimeoutMs;
  while (contents.size() < maxBytes && !timedOut) {
    pollfd pfd{fd, POLLIN, 0};
    timeoutMs = contents.isEmpty() ? kFirstByteTimeoutMs : kReadTimeoutMs;
    timedOut = poll(&pfd, 1, timeoutMs) <= 0;
    if (!timedOut) {
      const auto chunk = pipe.read(std::min<qint64>(kChunkBytes, maxBytes - contents.size()));
      if (chunk.isEmpty())
        break;

      contents.append(chunk);
    }
  }

  if (timedOut)
    LOG_WARN("clipboard read timed out, mime: %s, waited: %d ms", mime, timeoutMs);
  return timedOut ? std::nullopt : std::make_optional(std::move(contents));
}

void PortalClipboard::claimOwnership(EiClipboard *cache, XdpSession *session)
{
  if (!cache || !session)
    return;

  cache->open(0);
  QVarLengthArray<const char *, std::size(kSupportedMimes) + 1> mimeTypes;
  for (const auto &entry : kSupportedMimes) {
    if (entry.offered && heldFormat(cache, entry.format))
      mimeTypes.append(entry.mime);
  }
  cache->close();

  if (mimeTypes.isEmpty()) {
    LOG_DEBUG("clipboard cache empty, nothing to claim");
    return;
  }
  mimeTypes.append(nullptr);

  LOG_DEBUG("claiming clipboard, mimes: %s", formatMimeTypes(mimeTypes.data()).constData());
  xdp_session_set_selection(session, mimeTypes.data());
}

void PortalClipboard::serveSelectionTransfer(EiClipboard *cache, XdpSession *session, const char *mime, uint32_t serial)
{
  LOG_DEBUG("clipboard selection transfer requested, mime: %s, serial: %u", mime, serial);

  const auto *requested = findSupportedMime(mime);
  if (!requested || !cache) {
    LOG_DEBUG("rejecting clipboard selection, unsupported mime: %s", mime);
    xdp_session_selection_write_done(session, serial, false);
    return;
  }

  cache->open(0);
  QByteArray raw;
  const auto held = heldFormat(cache, requested->format);
  if (held)
    raw = QByteArray::fromStdString(cache->get(*held));
  cache->close();

  // the portal can't withdraw an offer once made, so answer with nothing rather than make the app time out
  if (!held) {
    LOG_DEBUG("clipboard has no data for mime, serving nothing: %s", mime);
    const int fd = xdp_session_selection_write(session, serial);
    if (fd < 0)
      LOG_WARN("failed to open clipboard selection write fd");
    else
      ::close(fd);
    xdp_session_selection_write_done(session, serial, fd >= 0);
    return;
  }

  const int fd = xdp_session_selection_write(session, serial);
  if (fd < 0) {
    LOG_WARN("failed to open clipboard selection write fd");
    xdp_session_selection_write_done(session, serial, false);
    return;
  }

  QElapsedTimer sinceStart;
  sinceStart.start();
  bool served = false;
  qint64 written = 0;
  {
    // streamed, so a large image reaches the app as it's encoded rather than after, which apps give up waiting for
    SelectionPipe pipe(fd);
    served = writeFormat(requested->format, *held, raw, &pipe);
    written = pipe.writtenBytes();
  }

  xdp_session_selection_write_done(session, serial, served);
  const auto transfer = ClipboardChunk::describeTransfer(static_cast<size_t>(written), sinceStart.elapsed());
  if (served)
    LOG_DEBUG("clipboard selection transfer complete: %s", transfer.constData());
  else
    LOG_WARN("clipboard selection transfer failed, sent: %s", transfer.constData());
}

std::optional<QByteArray> PortalClipboard::readFormat(
    XdpSession *session, const char *const *mimeTypes, IClipboard::Format format, qint64 maxBytes
)
{
  QByteArray data;
  bool timedOut = false;
  for (const auto &entry : kSupportedMimes) {
    if (data.isEmpty() && !timedOut && entry.format == format && g_strv_contains(mimeTypes, entry.mime)) {
      const auto selection = readSelectionBytes(session, entry.mime, maxBytes);
      timedOut = !selection;
      if (selection && selection->isEmpty())
        LOG_DEBUG("clipboard read returned no data for mime: %s", entry.mime);
      else if (selection)
        data = decodeFormat(entry, *selection);
    }
  }
  return timedOut ? std::nullopt : std::make_optional(data);
}

bool PortalClipboard::readSelectionIntoCache(
    EiClipboard *cache, XdpSession *session, const char *const *mimeTypes, qint64 maxBytes
)
{
  if (!cache || !session || !mimeTypes || !mimeTypes[0])
    return false;

  if (!pickSupportedMime(mimeTypes)) {
    LOG_DEBUG("clipboard no supported mime types: %s", formatMimeTypes(mimeTypes).constData());
    return false;
  }

  const auto offered = [mimeTypes](IClipboard::Format format) {
    return std::ranges::any_of(kSupportedMimes, [mimeTypes, format](const SupportedMime &entry) {
      return entry.format == format && g_strv_contains(mimeTypes, entry.mime);
    });
  };

  QList<QPair<IClipboard::Format, QByteArray>> reads;
  QHash<IClipboard::Format, QByteArray> sourceData;
  QSet<IClipboard::Format> tried;
  bool timedOut = false;
  for (const auto &entry : kSupportedMimes) {
    const auto format = entry.format;
    const auto source = IClipboard::sourceToSend(format, offered);
    if (!timedOut && source && !tried.contains(format)) {
      tried.insert(format);
      std::optional<QByteArray> data;
      if (const auto cached = sourceData.constFind(*source); cached != sourceData.cend()) {
        data = *cached;
      } else {
        data = readFormat(session, mimeTypes, *source, maxBytes);
        if (data)
          sourceData.insert(*source, *data);
      }

      // the source app is still busy with this request, and each further one would queue behind it
      timedOut = !data;
      if (data && !data->isEmpty()) {
        QByteArray converted = *data;
        if (format == IClipboard::Format::PNG && source == IClipboard::Format::Bitmap) {
          converted = ClipboardImage::toPng(*data, "BMP");
        } else if (format == IClipboard::Format::Bitmap) {
          const auto *imageFormat =
              source == IClipboard::Format::Bitmap ? "BMP" : ClipboardImage::qtFormat(*source);
          converted = ClipboardImage::imageToDib(*data, imageFormat);
        }
        if (!converted.isEmpty())
          reads.append({format, converted});
      }
    }
  }

  if (reads.isEmpty()) {
    LOG_DEBUG("clipboard read produced no data, leaving existing clipboard intact");
    return false;
  }

  cache->open(0);
  cache->empty();
  for (const auto &[format, data] : reads)
    cache->add(format, data.toStdString());
  cache->close();

  LOG_DEBUG("clipboard read local selection, formats: %lld", static_cast<long long>(reads.size()));
  return true;
}

} // namespace deskflow
