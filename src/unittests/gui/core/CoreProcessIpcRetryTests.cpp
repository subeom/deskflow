/*
 * SPDX-FileCopyrightText: (C) 2026 Deskflow Developers
 * SPDX-License-Identifier: GPL-2.0-only WITH LicenseRef-OpenSSL-Exception
 */

#include "FakeDaemonIpcClient.h"
#include "common/Settings.h"
#include "common/VersionInfo.h"
#include "gui/config/ServerConfig.h"
#include "gui/core/CoreProcess.h"
#include "gui/ipc/CoreIpcClient.h"
#include "gui/ipc/IpcClient.h"

#include <QLocalServer>
#include <QLocalSocket>
#include <QSignalSpy>
#include <QTest>

namespace {

class RecordingCoreIpcClient : public deskflow::gui::ipc::CoreIpcClient
{
public:
  explicit RecordingCoreIpcClient(QObject *parent = nullptr) : CoreIpcClient(parent)
  {
  }

  bool connected = false;
  int connectCalls = 0;
  QStringList sent;

  void connectToServer() override
  {
    ++connectCalls;
  }

  bool isConnected() const override
  {
    return connected;
  }

  void succeed()
  {
    connected = true;
    Q_EMIT CoreIpcClient::connected();
  }

  void fail()
  {
    connected = false;
    Q_EMIT connectionFailed();
  }

protected:
  void sendMessage(const QString &message) override
  {
    sent << message;
  }
};

struct CoreRig
{
  ServerConfig config;
  FakeDaemonIpcClient *daemon = nullptr;
  QList<RecordingCoreIpcClient *> cores;
  std::unique_ptr<deskflow::gui::CoreProcess> process;

  CoreRig()
  {
    process = std::make_unique<deskflow::gui::CoreProcess>(
        config,
        [this](QObject *parent) {
          daemon = new FakeDaemonIpcClient(parent);
          daemon->setConnected(true);
          return daemon;
        },
        [this](QObject *parent) {
          auto *client = new RecordingCoreIpcClient(parent);
          cores << client;
          return client;
        }
    );
    process->setMode(Settings::CoreMode::Client);
  }
};

} // namespace

class CoreProcessIpcRetryTests : public QObject
{
  Q_OBJECT

private Q_SLOTS:
  void reconnectsAfterDelayedServiceStart();
  void retriesAfterServerClosesDuringHandshake();
};

void CoreProcessIpcRetryTests::reconnectsAfterDelayedServiceStart()
{
  Settings::setValue(
      Settings::Core::ProcessMode, QVariant::fromValue(Settings::ProcessMode::Service)
  );
  CoreRig rig;
  rig.process->setInputIndicatorEnabled(true);
  rig.process->start();

  QTRY_COMPARE_WITH_TIMEOUT(rig.cores.size(), 1, 1500);
  QCOMPARE(rig.cores.first()->connectCalls, 1);

  rig.cores.first()->fail();
  QTRY_COMPARE_WITH_TIMEOUT(rig.cores.size(), 2, 1500);
  QCOMPARE(rig.cores.last()->connectCalls, 1);

  rig.cores.last()->succeed();
  QCOMPARE(
      rig.cores.last()->sent.size(), 1
  );
  QVERIFY(rig.cores.last()->sent.first().startsWith(
      QLatin1String("inputIndicatorSubscription=1:")
  ));
}

void CoreProcessIpcRetryTests::retriesAfterServerClosesDuringHandshake()
{
  const auto serverName = QStringLiteral("deskflow-handshake-retry-%1").arg(QCoreApplication::applicationPid());
  QLocalServer::removeServer(serverName);
  QLocalServer server;
  QVERIFY(server.listen(serverName));

  int connections = 0;
  connect(&server, &QLocalServer::newConnection, &server, [&server, &connections] {
    auto *socket = server.nextPendingConnection();
    QVERIFY(socket);
    ++connections;
    if (connections == 1) {
      socket->disconnectFromServer();
      return;
    }
    connect(socket, &QLocalSocket::readyRead, socket, [socket] {
      socket->readAll();
      const auto version = QStringLiteral("%1+%2").arg(kVersion, kVersionGitSha);
      socket->write(QStringLiteral("hello=%1\n").arg(version).toUtf8());
      socket->flush();
    });
  });

  deskflow::gui::ipc::IpcClient client(nullptr, serverName, QStringLiteral("test"));
  QSignalSpy connected(&client, &deskflow::gui::ipc::IpcClient::connected);
  client.connectToServer();

  QTRY_COMPARE_WITH_TIMEOUT(connections, 2, 2500);
  QTRY_COMPARE_WITH_TIMEOUT(connected.count(), 1, 2500);
  client.disconnectFromServer();
}

QTEST_MAIN(CoreProcessIpcRetryTests)

#include "CoreProcessIpcRetryTests.moc"
