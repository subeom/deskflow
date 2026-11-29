/*
 * Deskflow -- mouse and keyboard sharing utility
 * SPDX-FileCopyrightText: (C) 2025-2026 Synergy App Ltd
 * SPDX-License-Identifier: GPL-2.0-only WITH LicenseRef-OpenSSL-Exception
 */

#include "IpcClient.h"

#include "common/VersionInfo.h"
#include "deskflow/ipc/InputIndicatorIpc.h"

#include <QDebug>
#include <QLocalSocket>
#include <QTimer>

namespace deskflow::gui::ipc {

namespace {

constexpr qsizetype kMaximumRawMessageSize = 4096;

} // namespace

IpcClient::IpcClient(QObject *parent, const QString &socketName, const QString &typeName)
    : QObject(parent),
      m_socket{new QLocalSocket(this)},
      m_socketName(socketName), // NOSONAR - Qt memory
      m_typeName(typeName)
{
  connect(m_socket, &QLocalSocket::disconnected, this, &IpcClient::handleDisconnected);
  connect(m_socket, &QLocalSocket::errorOccurred, this, &IpcClient::handleErrorOccurred);
  connect(m_socket, &QLocalSocket::readyRead, this, &IpcClient::handleReadyRead);
}

void IpcClient::connectToServer()
{
  if (m_state == State::Connecting) {
    qWarning().noquote() << QStringLiteral("%1 ipc client already connecting to server").arg(m_typeName);
    return;
  }

  if (m_state != State::Unconnected) {
    qDebug().noquote() << QStringLiteral("%1 ipc client not in unconnected state, disconnecting").arg(m_typeName);
    disconnectFromServer();
  }

  if (m_socket->state() != QLocalSocket::UnconnectedState) {
    qWarning().noquote(
    ) << QStringLiteral("%1 ipc client socket not in unconnected state, disconnecting").arg(m_typeName);
    disconnectFromServer();
  }

  m_retryCount = 0;
  attemptConnection();
}

void IpcClient::attemptConnection()
{
  if (const int retryLimit = 10; m_retryCount >= retryLimit) {
    qWarning().noquote() << QStringLiteral("%1 ipc client failed to connect after %2 attempts")
                                .arg(m_typeName, QString::number(retryLimit));
    m_state = State::Unconnected;
    Q_EMIT connectionFailed();
    return;
  }

  if (m_retryCount == 0) {
    qDebug().noquote() << QStringLiteral("%1 ipc client connecting to server: %2").arg(m_typeName, m_socketName);
  } else {
    qDebug().noquote() << QStringLiteral("%1 ipc client retrying connection, attempt: %2")
                              .arg(m_typeName, QString::number(m_retryCount + 1));
  }

  m_state = State::Connecting;
  m_retryCount++;

  connect(
      m_socket, &QLocalSocket::connected, this, &IpcClient::handleConnectionSuccess,
      static_cast<Qt::ConnectionType>(Qt::SingleShotConnection | Qt::UniqueConnection)
  );

  connect(
      m_socket, &QLocalSocket::errorOccurred, this, &IpcClient::handleConnectionFailure,
      static_cast<Qt::ConnectionType>(Qt::SingleShotConnection | Qt::UniqueConnection)
  );

  m_socket->connectToServer(m_socketName);
}

void IpcClient::disconnectFromServer()
{
  m_state = State::Disconnecting;
  qDebug().noquote() << QStringLiteral("%1 ipc client disconnecting from server").arg(m_typeName);
  m_socket->disconnectFromServer();
  m_state = State::Unconnected;
}

void IpcClient::handleDisconnected()
{
  if (m_state == State::Connecting) {
    qWarning().noquote() << QStringLiteral("%1 ipc server closed during handshake").arg(m_typeName);
    scheduleConnectionRetry();
    return;
  }

  qDebug().noquote() << QStringLiteral("%1 ipc client disconnected from server").arg(m_typeName);
  const auto wasConnected = m_state == State::Connected;
  m_state = State::Unconnected;

  if (wasConnected) {
    Q_EMIT connectionFailed();
  }
}

void IpcClient::scheduleConnectionRetry()
{
  const int retryCount = m_retryCount;
  m_state = State::Unconnected;
  if (m_socket->state() != QLocalSocket::UnconnectedState) {
    m_socket->disconnectFromServer();
  }
  QTimer::singleShot(500, this, [this, retryCount] {
    if (m_state == State::Unconnected && m_retryCount == retryCount) {
      attemptConnection();
    }
  });
}

void IpcClient::handleErrorOccurred()
{
  if (m_state == State::Connecting) {
    return;
  }

  qWarning().noquote() << QStringLiteral("%1 ipc client error: %2").arg(m_typeName, m_socket->errorString());

  if (m_state == State::Connected) {
    disconnectFromServer();
    Q_EMIT connectionFailed();
  }
}

void IpcClient::handleReadyRead()
{
  processIncomingData(m_socket->readAll());
}

void IpcClient::processIncomingData(const QByteArray &incoming)
{
  QByteArray data = m_readBuffer + incoming;
  m_readBuffer.clear();
  if (!data.contains('\n') && data.size() > kMaximumRawMessageSize) {
    qWarning().noquote() << QStringLiteral("%1 ipc client got oversized incomplete message").arg(m_typeName);
    rejectIncomingMessage();
    return;
  }

  while (data.contains('\n')) {
    const auto index = data.indexOf('\n');
    const auto raw = data.left(index);
    data.remove(0, index + 1);
    if (raw.size() > kMaximumRawMessageSize) {
      qWarning().noquote() << QStringLiteral("%1 ipc client got oversized message").arg(m_typeName);
      rejectIncomingMessage();
      return;
    }

    const auto indicator = deskflow::input::parseInputIndicatorRawMessage(raw);
    if (indicator.state == deskflow::input::InputIndicatorRawMessageState::Invalid) {
      qWarning().noquote() << QStringLiteral("%1 ipc client got invalid indicator message: %2")
                                  .arg(m_typeName, deskflow::input::redactInputIndicatorMessage(raw));
      rejectIncomingMessage();
      return;
    }
    if (indicator.state == deskflow::input::InputIndicatorRawMessageState::Valid) {
      qDebug().noquote() << QStringLiteral("%1 ipc client message: %2")
                                .arg(m_typeName, deskflow::input::redactInputIndicatorMessage(raw));
      processCommand(indicator.command, {indicator.command, indicator.payload});
      continue;
    }

    const auto message = QString::fromUtf8(raw);
    qDebug().noquote() << QStringLiteral("%1 ipc client message: %2").arg(m_typeName, message);
    const auto parts = message.split('=');
    if (parts.isEmpty()) {
      qWarning().noquote() << QStringLiteral("%1 ipc client got invalid message: %2").arg(m_typeName, message);
      continue;
    }

    if (m_state == State::Connecting) {
      handleHandshakeMessage(parts);
      continue;
    }

    if (parts.at(0) == QStringLiteral("bye")) {
      qDebug().noquote() << QStringLiteral("%1 ipc server is shutting down").arg(m_typeName);
      disconnectFromServer();
      Q_EMIT serverShutdown();
      return;
    }

    processCommand(parts.at(0), parts);
  }

  if (!data.isEmpty()) {
    m_readBuffer = data;
  }
}

void IpcClient::rejectIncomingMessage()
{
  const bool notifyFailure = m_state == State::Connecting || m_state == State::Connected;
  disconnectFromServer();
  if (notifyFailure) {
    Q_EMIT connectionFailed();
  }
}

void IpcClient::handleHandshakeMessage(const QStringList &parts)
{
  if (parts.at(0) == QStringLiteral("error")) {
    const auto detail = parts.size() >= 2 ? parts.at(1) : QStringLiteral("unknown");
    qCritical().noquote() << QStringLiteral("%1 ipc server rejected connection: %2").arg(m_typeName, detail);
    disconnectFromServer();
    Q_EMIT connectionFailed();
    return;
  }

  const auto versionId = QStringLiteral("%1+%2").arg(kVersion, kVersionGitSha);

  if (parts.at(0) == QStringLiteral("versionMismatch")) {
    const auto serverVersion = parts.size() >= 2 ? parts.at(1) : QStringLiteral("unknown");
    qWarning().noquote(
    ) << QStringLiteral("%1 ipc version mismatch (client: %2, server: %3)").arg(m_typeName, versionId, serverVersion);
    m_state = State::Connected;
    Q_EMIT versionMismatch();
    return;
  }

  if (parts.at(0) != QStringLiteral("hello")) {
    return;
  }

  if (parts.size() < 2) {
    qCritical().noquote() << QStringLiteral("%1 ipc server hello missing version").arg(m_typeName);
    disconnectFromServer();
    Q_EMIT connectionFailed();
    return;
  }

  m_state = State::Connected;
  qDebug().noquote() << QStringLiteral("%1 ipc client connected").arg(m_typeName);
  Q_EMIT connected();
}

void IpcClient::handleConnectionFailure()
{
  qWarning().noquote(
  ) << QStringLiteral("%1 ipc client failed to connect: %2").arg(m_typeName, m_socket->errorString());
  scheduleConnectionRetry();
}

void IpcClient::handleConnectionSuccess()
{
  const auto versionId = QStringLiteral("%1+%2").arg(kVersion, kVersionGitSha);
  m_socket->write(QStringLiteral("hello=%1\n").arg(versionId).toUtf8());
  qDebug().noquote() << QStringLiteral("%1 ipc client sent hello with version: %2").arg(m_typeName, versionId);
}

bool IpcClient::flush(int msecs)
{
  if (m_state != State::Connected) {
    return false;
  }

  m_socket->flush();
  return m_socket->bytesToWrite() == 0 || m_socket->waitForBytesWritten(msecs);
}

void IpcClient::sendMessage(const QString &message)
{
  if (m_state != State::Connected) {
    qWarning().noquote() << QStringLiteral("%1 cannot send command, ipc client not connected").arg(m_typeName);
    return;
  }

  m_socket->write(message.toUtf8() + "\n");
  qDebug().noquote() << QStringLiteral("%1 ipc client sent message: %2")
                            .arg(m_typeName, deskflow::input::redactInputIndicatorMessage(message.toUtf8()));
}

} // namespace deskflow::gui::ipc
