/*
 * SPDX-FileCopyrightText: (C) 2026 Deskflow Developers
 * SPDX-License-Identifier: GPL-2.0-only WITH LicenseRef-OpenSSL-Exception
 */

#include "server/ClientProxy1_9.h"

#include "base/Event.h"
#include "base/IEventQueue.h"
#include "base/Log.h"
#include "common/ClipboardCapabilities.h"
#include "common/MonitorCapabilities.h"
#include "common/PlatformInfo.h"
#include "common/Settings.h"
#include "deskflow/ClipboardIdPolicy.h"
#include "deskflow/MonitorReport.h"
#include "deskflow/OptionTypes.h"
#include "deskflow/ProtocolTypes.h"
#include "deskflow/ProtocolUtil.h"

#include <cstring>

ClientProxy1_9::ClientProxy1_9(
    const std::string &name, deskflow::IStream *adoptedStream, Server *server, IEventQueue *events
)
    : ClientProxy1_8(name, adoptedStream, server, events),
      m_monitorEvents(events)
{
  // the computer is invited to report its monitors only while the experiment is on; the bit is read when it connects
  m_invitedToReportMonitors = Settings::value(Settings::Server::ExperimentalMultiMonitor).toBool();
  sendInputCapabilities();
}

bool ClientProxy1_9::parseHandshakeMessage(const uint8_t *code)
{
  if (memcmp(code, kMsgCInputCapabilities, 4) == 0) {
    return receiveInputCapabilities();
  }
  if (memcmp(code, kMsgDMonitors, 4) == 0) {
    return receiveMonitorReport();
  }
  return ClientProxy1_8::parseHandshakeMessage(code);
}

bool ClientProxy1_9::parseMessage(const uint8_t *code)
{
  if (memcmp(code, kMsgCInputCapabilities, 4) == 0) {
    return receiveInputCapabilities();
  }
  if (memcmp(code, kMsgDMonitors, 4) == 0) {
    return receiveMonitorReport();
  }
  return ClientProxy1_8::parseMessage(code);
}

void ClientProxy1_9::sendInputCapabilities() const
{
  const auto local = deskflow::platform::currentInputCapabilities();
  ProtocolUtil::writef(
      getStream(), kMsgDInputCapabilities, static_cast<uint8_t>(local.platform),
      local.capabilities | kClipboardCapabilityPaced | kClipboardCapabilitySingleId |
          (m_invitedToReportMonitors ? kLayoutCapabilityMonitors : 0)
  );
}

bool ClientProxy1_9::receiveInputCapabilities()
{
  uint8_t platform = 0;
  InputCapabilityMask capabilities = 0;
  if (!ProtocolUtil::readf(getStream(), kMsgCInputCapabilities + 4, &platform, &capabilities)) {
    return false;
  }

  const auto parsedPlatform = static_cast<InputPlatform>(platform);
  m_destinationInputCapabilities = {
      isKnownInputPlatform(parsedPlatform) ? parsedPlatform : InputPlatform::Unknown, capabilities
  };
  m_receivedInputCapabilities = true;
  maybeCompleteHandshake();
  return true;
}

bool ClientProxy1_9::monitorsNegotiated() const
{
  return m_invitedToReportMonitors && m_receivedInputCapabilities &&
         (m_destinationInputCapabilities.capabilities & kLayoutCapabilityMonitors) != 0;
}

const deskflow::server::ReportedMonitors *ClientProxy1_9::reportedMonitors() const
{
  if (!m_reportedMonitors) {
    return nullptr;
  }

  // the report is of the screen that the computer reported with it; when it reports another, it is stale
  int32_t x;
  int32_t y;
  int32_t w;
  int32_t h;
  getShape(x, y, w, h);
  const auto box = m_reportedMonitors->layout.boundingBox();
  if (box.x != x || box.y != y || box.w != w || box.h != h) {
    return nullptr;
  }
  return &*m_reportedMonitors;
}

bool ClientProxy1_9::receiveMonitorReport()
{
  // The message is as long as its packet, whatever its header says, so exactly that is read even when the message is
  // not wanted or not valid: the packets behind it stay where they are. The name is what the computer said of itself,
  // and nothing has looked at it yet: it is written the way that the log of the program can hold it.
  const auto received = deskflow::monitors::readReport(getStream(), bytesAfterCode());
  if (!received) {
    LOG_DEBUG("monitor report from \"%s\" is not as long as its count says, ignored", loggableName().c_str());
    return true;
  }
  if (!monitorsNegotiated()) {
    LOG_DEBUG("monitor report from \"%s\" ignored: it was not asked for", loggableName().c_str());
    return true;
  }

  int32_t x;
  int32_t y;
  int32_t w;
  int32_t h;
  getShape(x, y, w, h);
  auto check = deskflow::server::checkReport(*received, {x, y, w, h});

  if (check.reported) {
    const auto changed = !m_reportedMonitors || m_reportedMonitors->monitors != check.reported->monitors;
    m_reportedMonitors = std::move(check.reported);
    m_lastMonitorProblem.clear();
    if (changed) {
      m_monitorEvents->addEvent(Event(EventTypes::ClientProxyMonitorsReported, getEventTarget()));
    }
    return true;
  }

  dropMonitorReport(check.forget ? std::string() : check.problem);
  return true;
}

void ClientProxy1_9::dropMonitorReport(const std::string &problem)
{
  if (!problem.empty() && problem != m_lastMonitorProblem) {
    LOG_INFO("monitor report of computer \"%s\" ignored: %s", loggableName().c_str(), problem.c_str());
  }
  m_lastMonitorProblem = problem;

  if (m_reportedMonitors) {
    m_reportedMonitors.reset();
    m_monitorEvents->addEvent(Event(EventTypes::ClientProxyMonitorsReported, getEventTarget()));
  }
}

void ClientProxy1_9::keyDown(KeyID id, KeyModifierMask mask, KeyButton button, const std::string &language)
{
  if (id == kKeyF18) {
    const auto policy = inputPolicy();
    if (policy.mapsF18ToHangul()) {
      // a misreported second press of the key that is still held must not toggle the input mode again
      if (m_f18HangulButtons.insert(button).second) {
        const auto wire = policy.toWireKey(id, mask);
        LOG_DEBUG("send F18 as Hangul to \"%s\"", getName().c_str());
        ClientProxy1_8::keyDown(wire.id, wire.mask, button, language);
      }
      return;
    }
  }
  ClientProxy1_8::keyDown(id, mask, button, language);
}

void ClientProxy1_9::keyRepeat(
    KeyID id, KeyModifierMask mask, int32_t count, KeyButton button, const std::string &language
)
{
  // the key was sent as Hangul, which must toggle the input mode once however long F18 is held
  if (m_f18HangulButtons.contains(button) || inputPolicy().shouldSuppressRepeat(id)) {
    return;
  }
  ClientProxy1_8::keyRepeat(id, mask, count, button, language);
}

void ClientProxy1_9::keyUp(KeyID id, KeyModifierMask mask, KeyButton button)
{
  // The release follows how the press was sent, whatever the options say by now. A macOS source releases a key with
  // kKeyNone ("the id isn't used, we just need the same button"), so the held press is found by its button alone.
  if (m_f18HangulButtons.erase(button) > 0) {
    ClientProxy1_8::keyUp(kKeyHangul, mask, button);
    return;
  }
  ClientProxy1_8::keyUp(id, mask, button);
}

bool ClientProxy1_9::leave()
{
  // the destination releases every key when the cursor leaves it
  m_f18HangulButtons.clear();
  return ClientProxy1_8::leave();
}

void ClientProxy1_9::mouseWheel(int32_t xDelta, int32_t yDelta, ScrollSource source)
{
  // The default scope, trackpad and unknown events never reach the policy: they take the legacy path
  // untouched and the destination applies the inversion itself.
  if (m_scrollInvertScope != ScrollInvertScope::MouseWheelOnly || source != ScrollSource::Mouse) {
    ClientProxy1_8::mouseWheel(xDelta, yDelta);
    return;
  }

  const auto delta = inputPolicy().toWireScroll({xDelta, yDelta}, source);
  ClientProxy1_8::mouseWheel(delta.x, delta.y);
}

void ClientProxy1_9::resetOptions()
{
  m_f18Action = F18Action::PassThrough;
  m_invertScrollX = false;
  m_invertScrollY = false;
  m_scrollInvertScope = ScrollInvertScope::All;
  m_semanticMedia = false;
  ClientProxy1_8::resetOptions();
}

void ClientProxy1_9::setOptions(const OptionsList &options)
{
  for (size_t i = 0; i + 1 < options.size(); i += 2) {
    if (options[i] == kOptionCrossOSF18Key) {
      m_f18Action =
          options[i + 1] == static_cast<OptionValue>(F18Action::Hangul) ? F18Action::Hangul : F18Action::PassThrough;
    } else if (options[i] == kOptionCrossOSInvertScrollX) {
      m_invertScrollX = options[i + 1] != 0;
    } else if (options[i] == kOptionCrossOSInvertScrollY) {
      m_invertScrollY = options[i + 1] != 0;
    } else if (options[i] == kOptionCrossOSInvertScope) {
      m_scrollInvertScope = options[i + 1] == static_cast<OptionValue>(ScrollInvertScope::MouseWheelOnly)
                                ? ScrollInvertScope::MouseWheelOnly
                                : ScrollInvertScope::All;
    } else if (options[i] == kOptionCrossOSSemanticMedia) {
      m_semanticMedia = options[i + 1] != 0;
    }
  }
  // With MouseWheelOnly this source applies the inversion (to mouse wheel events only), so the destination must
  // not be told to invert: a destination that predates the scope would invert every packet, trackpad included.
  if (m_scrollInvertScope == ScrollInvertScope::MouseWheelOnly && options.size() % 2 == 0) {
    OptionsList forwarded;
    forwarded.reserve(options.size());
    for (size_t i = 0; i < options.size(); i += 2) {
      if (options[i] != kOptionCrossOSInvertScrollX && options[i] != kOptionCrossOSInvertScrollY) {
        forwarded.push_back(options[i]);
        forwarded.push_back(options[i + 1]);
      }
    }
    ClientProxy1_8::setOptions(forwarded);
    return;
  }
  ClientProxy1_8::setOptions(options);
}

bool ClientProxy1_9::shouldPaceClipboard() const
{
  return Settings::value(Settings::Core::ResponsiveClipboard).toBool() && m_receivedInputCapabilities;
}

bool ClientProxy1_9::sendsClipboardId(ClipboardID id) const
{
  // the receivers of Windows and macOS ignore the id, so only what is known about the peer drops the selection
  return !m_receivedInputCapabilities || deskflow::clipboard::exchangesId(m_destinationInputCapabilities.platform, id);
}

bool ClientProxy1_9::mirrorsSelection() const
{
  // the client leaves the selection out only toward a server that is not on X11 either, and from a client that is not
  return m_receivedInputCapabilities && (m_destinationInputCapabilities.capabilities & kClipboardCapabilitySingleId) &&
         !deskflow::clipboard::exchangesId(m_destinationInputCapabilities.platform, kClipboardSelection) &&
         !deskflow::clipboard::exchangesId(localInputCapabilities().platform, kClipboardSelection);
}

bool ClientProxy1_9::keepsClipboardWhenGrabbed() const
{
  return m_receivedInputCapabilities && m_destinationInputCapabilities.platform == InputPlatform::MacOS;
}

bool ClientProxy1_9::isHandshakeCompleteReady() const
{
  return m_receivedInputCapabilities;
}

InputCapabilities ClientProxy1_9::localInputCapabilities() const
{
  return deskflow::platform::currentInputCapabilities();
}

CrossPlatformInputPolicy ClientProxy1_9::inputPolicy() const
{
  return {
      localInputCapabilities(), m_destinationInputCapabilities,
      CrossPlatformInputOptions{
          .f18Action = m_f18Action,
          .invertScrollX = m_invertScrollX,
          .invertScrollY = m_invertScrollY,
          .scrollInvertScope = m_scrollInvertScope,
          .semanticMedia = m_semanticMedia
      }
  };
}
