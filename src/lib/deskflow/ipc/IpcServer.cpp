/*
 * Deskflow -- mouse and keyboard sharing utility
 * SPDX-FileCopyrightText: (C) 2025-2026 Synergy App Ltd
 * SPDX-License-Identifier: GPL-2.0-only WITH LicenseRef-OpenSSL-Exception
 */

#include "IpcServer.h"

#include "base/Log.h"
#include "common/VersionInfo.h"
#include "deskflow/ipc/InputIndicatorIpc.h"

#include <QLocalServer>
#include <QLocalSocket>

namespace deskflow::core::ipc {

namespace {

constexpr qsizetype kMaximumRawMessageSize = 4096;

} // namespace

IpcServer::IpcServer(QObject *parent, const QString &serverName, const QString &typeName)
    : QObject(parent),
      m_server{new QLocalServer(this)}, // NOSONAR - Qt memory
      m_serverName(serverName),
      m_typeName(typeName.toUtf8())
{
  // do nothing
}

IpcServer::~IpcServer()
{
  m_server->close();
}

void IpcServer::listen()
{
  // IPC server normally runs as system, but GUI runs as regular user, so we need to allow world access.
  m_server->setSocketOptions(QLocalServer::WorldAccessOption);

  connect(m_server, &QLocalServer::newConnection, this, &IpcServer::handleNewConnection);
  QLocalServer::removeServer(m_serverName);
  if (m_server->listen(m_serverName)) {
    LOG_DEBUG("%s ipc server listening on: %s", m_typeName.constData(), m_serverName.toUtf8().constData());
  } else {
    LOG_ERR(
        "%s ipc server failed to listen on: %s (%s)", m_typeName.constData(), m_serverName.toUtf8().constData(),
        m_server->errorString().toUtf8().constData()
    );
  }
}

QString IpcServer::fullServerName() const
{
  return m_server->fullServerName();
}

void IpcServer::handleNewConnection()
{
  QLocalSocket *clientSocket = m_server->nextPendingConnection();
  if (!clientSocket) {
    LOG_ERR("%s ipc server failed to get new connection", m_typeName.constData());
    return;
  }

  LOG_DEBUG("%s ipc server got new connection", m_typeName.constData());
  m_clients.insert(clientSocket);

  connect(clientSocket, &QLocalSocket::readyRead, this, &IpcServer::handleReadyRead);
  connect(clientSocket, &QLocalSocket::disconnected, this, &IpcServer::handleDisconnected);
  connect(clientSocket, &QLocalSocket::errorOccurred, this, &IpcServer::handleErrorOccurred);
}

void IpcServer::handleReadyRead()
{
  const auto clientSocket = qobject_cast<QLocalSocket *>(sender());
  LOG_VERBOSE("%s ipc server ready to read data", m_typeName.constData());

  auto &data = m_readBuffers[clientSocket];
  data += clientSocket->readAll();
  if (data.isEmpty()) {
    LOG_WARN("%s ipc server got empty message", m_typeName.constData());
    return;
  }

  if (!data.contains('\n') && data.size() > kMaximumRawMessageSize) {
    LOG_WARN("%s ipc server got oversized incomplete message", m_typeName.constData());
    rejectClient(clientSocket);
    return;
  }

  // each message is delimited by a newline to keep the protocol super simple.
  while (data.contains('\n')) {
    const auto index = data.indexOf('\n');
    const QByteArray messageData = data.left(index);
    data.remove(0, index + 1);
    if (messageData.size() > kMaximumRawMessageSize) {
      LOG_WARN("%s ipc server got oversized message", m_typeName.constData());
      rejectClient(clientSocket);
      return;
    }
    processRawMessage(clientSocket, messageData);
    if (!m_clients.contains(clientSocket)) {
      return;
    }
  }
  if (data.isEmpty()) {
    m_readBuffers.remove(clientSocket);
  }
}

void IpcServer::handleDisconnected()
{
  const auto clientSocket = qobject_cast<QLocalSocket *>(sender());
  LOG_DEBUG("%s ipc server client disconnected", m_typeName.constData());
  m_clients.remove(clientSocket);
  m_registeredClients.remove(clientSocket);
  m_readBuffers.remove(clientSocket);
  clientDisconnected(clientSocket);
  clientSocket->deleteLater();
}

void IpcServer::handleErrorOccurred()
{
  const auto clientSocket = qobject_cast<QLocalSocket *>(sender());
  if (clientSocket->error() == QLocalSocket::PeerClosedError) {
    LOG_DEBUG("%s ipc server client closed connection", m_typeName.constData());
  } else {
    LOG_ERR("%s ipc server client error: %s", m_typeName.constData(), clientSocket->errorString().toUtf8().constData());
  }

  m_clients.remove(clientSocket);
  m_registeredClients.remove(clientSocket);
  m_readBuffers.remove(clientSocket);
  clientDisconnected(clientSocket);
  clientSocket->deleteLater();
}

void IpcServer::processMessage(QLocalSocket *clientSocket, const QString &message)
{
  LOG_VERBOSE("%s ipc server got message: %s", m_typeName.constData(), message.toUtf8().constData());
  const auto parts = message.split('=');
  if (parts.isEmpty()) {
    LOG_ERR("%s ipc server got invalid message: %s", m_typeName.constData(), message.toUtf8().constData());
    writeToClientSocket(clientSocket, QStringLiteral("error"));
    return;
  }

  if (const auto &command = parts.at(0); command == QStringLiteral("hello")) {
    if (parts.size() < 2) {
      LOG_ERR("%s ipc client hello missing version", m_typeName.constData());
      writeToClientSocket(clientSocket, "error=missing version");
      clientSocket->flush();
      clientSocket->disconnectFromServer();
      return;
    }

    const auto versionId = QStringLiteral("%1+%2").arg(kVersion, kVersionGitSha);
    const auto clientVersion =
        parts.at(1).endsWith(QLatin1Char('\r')) ? parts.at(1).chopped(1) : parts.at(1);
    LOG_DEBUG("%s ipc server got hello message (version: %s)", m_typeName.constData(), versionId.toUtf8().constData());

    if (clientVersion != versionId) {
      LOG_WARN(
          "%s ipc client version mismatch (client: %s, server: %s)", m_typeName.constData(),
          clientVersion.toUtf8().constData(), versionId.toUtf8().constData()
      );
      writeToClientSocket(clientSocket, QStringLiteral("versionMismatch=%1").arg(versionId));
      clientSocket->flush();
      return;
    }

    LOG_DEBUG("%s ipc server sending hello back", m_typeName.constData());
    m_registeredClients.insert(clientSocket);
    writeToClientSocket(clientSocket, QStringLiteral("hello=%1").arg(versionId));

    // Replay messages that were queued before any clients connected.
    LOG_VERBOSE("ipc server replaying %d pending messages", m_pendingMessages.size());
    for (const auto &pending : std::as_const(m_pendingMessages)) {
      LOG_VERBOSE("%s ipc server replaying: %s", m_typeName.constData(), pending.toUtf8().constData());
      writeToClientSocket(clientSocket, pending);
    }
    m_pendingMessages.clear();
  } else if (command == QStringLiteral("noop")) {
    LOG_DEBUG("%s ipc server got noop message", m_typeName.constData());
    writeToClientSocket(clientSocket, QStringLiteral("ok"));
  } else {
    processCommand(clientSocket, command, parts);
  }

  clientSocket->flush();
}

void IpcServer::processRawMessage(QLocalSocket *clientSocket, const QByteArray &message)
{
  const auto indicator = deskflow::input::parseInputIndicatorRawMessage(message);
  if (indicator.state == deskflow::input::InputIndicatorRawMessageState::Invalid) {
    LOG_WARN(
        "%s ipc server got invalid indicator message: %s", m_typeName.constData(),
        qPrintable(deskflow::input::redactInputIndicatorMessage(message))
    );
    rejectClient(clientSocket);
    return;
  }
  if (indicator.state == deskflow::input::InputIndicatorRawMessageState::Valid) {
    processCommand(clientSocket, indicator.command, {indicator.command, indicator.payload});
    clientSocket->flush();
    return;
  }
  processMessage(clientSocket, QString::fromUtf8(message));
}

bool IpcServer::isClientRegistered(const QLocalSocket *clientSocket) const
{
  return m_registeredClients.contains(const_cast<QLocalSocket *>(clientSocket));
}

void IpcServer::rejectClient(QLocalSocket *clientSocket)
{
  m_clients.remove(clientSocket);
  m_registeredClients.remove(clientSocket);
  m_readBuffers.remove(clientSocket);
  clientDisconnected(clientSocket);
  clientSocket->disconnectFromServer();
  clientSocket->deleteLater();
}

void IpcServer::broadcastCommand(const QString &command, const QString &args)
{
  const auto message = args.isEmpty() ? command : QStringLiteral("%1=%2").arg(command, args);

  if (m_clients.isEmpty()) {
    LOG_VERBOSE(
        "%s ipc server has no clients, message queued: %s", m_typeName.constData(), message.toUtf8().constData()
    );
    m_pendingMessages.append(message);
    return;
  }

  LOG_VERBOSE(
      "%s ipc server broadcasting message to %d clients: %s", m_typeName.constData(), m_clients.size(),
      message.toUtf8().constData()
  );
  for (auto *client : std::as_const(m_clients)) {
    writeToClientSocket(client, message);
    client->flush();
  }
}

void IpcServer::writeToClientSocket(QLocalSocket *&clientSocket, const QString &message) const
{
  QByteArray messageData = message.toUtf8() + '\n';
  qint64 bytesWritten = clientSocket->write(messageData);
  if (bytesWritten != messageData.size()) {
    LOG_ERR("%s ipc server failed to write full message to client socket", m_typeName.constData());
  } else {
    LOG_VERBOSE(
        "%s ipc server wrote message to client socket: %s", m_typeName.constData(), message.toUtf8().constData()
    );
  }
}

} // namespace deskflow::core::ipc
