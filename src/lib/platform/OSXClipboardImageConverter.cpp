/*
 * Deskflow -- mouse and keyboard sharing utility
 * SPDX-FileCopyrightText: (C) 2026 Synergy App Ltd
 * SPDX-License-Identifier: GPL-2.0-only WITH LicenseRef-OpenSSL-Exception
 */

#include "platform/OSXClipboardImageConverter.h"

#include "base/Log.h"
#include "deskflow/ClipboardImageSize.h"

#include <ImageIO/ImageIO.h>
#include <limits>

OSXClipboardImageConverter::OSXClipboardImageConverter(const char *uti, const char *aliasUti)
    : m_utiName(uti),
      m_uti(CFStringCreateWithCString(kCFAllocatorDefault, uti, kCFStringEncodingUTF8)),
      m_aliasUti(aliasUti ? CFStringCreateWithCString(kCFAllocatorDefault, aliasUti, kCFStringEncodingUTF8) : nullptr)
{
}

OSXClipboardImageConverter::~OSXClipboardImageConverter()
{
  CFRelease(m_uti);
  if (m_aliasUti != nullptr) {
    CFRelease(m_aliasUti);
  }
}

IClipboard::Format OSXClipboardImageConverter::getFormat() const
{
  return IClipboard::Format::Bitmap;
}

CFStringRef OSXClipboardImageConverter::getOSXFormat() const
{
  return m_uti;
}

CFStringRef OSXClipboardImageConverter::getAliasOSXFormat() const
{
  return m_aliasUti;
}

std::string OSXClipboardImageConverter::fromIClipboard(const std::string &dib) const
{
  const auto bmp = m_bmpConverter.fromIClipboard(dib);
  if (bmp.empty()) {
    LOG_WARN("failed to convert clipboard bitmap to bmp");
    return {};
  }

  auto encoded = convertImage(bmp, m_uti);
  if (encoded.empty()) {
    LOG_DEBUG("failed to encode clipboard image, format: %s", m_utiName);
  }
  return encoded;
}

std::string OSXClipboardImageConverter::toIClipboard(const std::string &encoded) const
{
  return toIClipboard(encoded, 0);
}

std::string OSXClipboardImageConverter::toIClipboard(const std::string &encoded, size_t maxBytes) const
{
  const auto bmp = convertImage(encoded, m_bmpConverter.getOSXFormat(), maxBytes);
  if (bmp.empty()) {
    LOG_DEBUG("failed to decode clipboard image, format: %s", m_utiName);
    return {};
  }

  return m_bmpConverter.toIClipboard(bmp);
}

std::string OSXClipboardImageConverter::convertImage(
    const std::string &image, CFStringRef toType, size_t maxBytes
)
{
  CFDataRef sourceData = CFDataCreate(
      kCFAllocatorDefault, reinterpret_cast<const UInt8 *>(image.data()), static_cast<CFIndex>(image.size())
  );
  if (sourceData == nullptr) {
    return {};
  }

  CGImageSourceRef source = CGImageSourceCreateWithData(sourceData, nullptr);
  CFRelease(sourceData);
  if (source == nullptr) {
    return {};
  }

  auto properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nullptr);
  if (properties == nullptr) {
    LOG_WARN("failed to inspect clipboard image");
    CFRelease(source);
    return {};
  }

  const auto *widthNumber =
      static_cast<CFNumberRef>(CFDictionaryGetValue(properties, kCGImagePropertyPixelWidth));
  const auto *heightNumber =
      static_cast<CFNumberRef>(CFDictionaryGetValue(properties, kCGImagePropertyPixelHeight));
  int64_t width = 0;
  int64_t height = 0;
  const bool hasSize =
      widthNumber != nullptr && heightNumber != nullptr &&
      CFNumberGetValue(widthNumber, kCFNumberSInt64Type, &width) &&
      CFNumberGetValue(heightNumber, kCFNumberSInt64Type, &height);
  CFRelease(properties);

  if (!hasSize || width <= 0 || height <= 0 || width > std::numeric_limits<uint32_t>::max() ||
      height > std::numeric_limits<uint32_t>::max() ||
      !deskflow::clipboard::fitsImageDecodeBudget(
          {static_cast<uint32_t>(width), static_cast<uint32_t>(height)}
      )) {
    LOG_WARN("clipboard image has invalid or excessive decoded size (%lld x %lld)", width, height);
    CFRelease(source);
    return {};
  }
  if (maxBytes != 0 &&
      deskflow::clipboard::surelyOverLimit(
          deskflow::clipboard::bitmapLowerBound(
              {static_cast<uint32_t>(width), static_cast<uint32_t>(height)}
          ),
          maxBytes
      )) {
    LOG_DEBUG("clipboard image would exceed the clipboard limit, size: %lld x %lld", width, height);
    CFRelease(source);
    return {};
  }

  CGImageRef decoded = CGImageSourceCreateImageAtIndex(source, 0, nullptr);
  CFRelease(source);
  if (decoded == nullptr) {
    return {};
  }

  std::string converted;
  CFMutableDataRef convertedData = CFDataCreateMutable(kCFAllocatorDefault, 0);
  CGImageDestinationRef destination =
      convertedData != nullptr ? CGImageDestinationCreateWithData(convertedData, toType, 1, nullptr) : nullptr;
  if (destination != nullptr) {
    CGImageDestinationAddImage(destination, decoded, nullptr);
    if (CGImageDestinationFinalize(destination)) {
      converted.assign(
          reinterpret_cast<const char *>(CFDataGetBytePtr(convertedData)),
          static_cast<size_t>(CFDataGetLength(convertedData))
      );
    }
    CFRelease(destination);
  }
  if (convertedData != nullptr) {
    CFRelease(convertedData);
  }
  CGImageRelease(decoded);

  return converted;
}
