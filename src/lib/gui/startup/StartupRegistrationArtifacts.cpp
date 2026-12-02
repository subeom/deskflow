/*
 * Deskflow -- mouse and keyboard sharing utility
 * SPDX-FileCopyrightText: (C) 2026 Deskflow Developers
 * SPDX-License-Identifier: GPL-2.0-only WITH LicenseRef-OpenSSL-Exception
 */

#include "StartupRegistrationArtifacts.h"

#include <QDir>
#include <QFileInfo>
#include <QStringList>
#include <QVariant>
#include <QXmlStreamReader>
#include <QXmlStreamWriter>

#include <algorithm>

namespace deskflow::gui::startup {

namespace {

constexpr auto kLaunchAgentLabel = "org.deskflow.deskflow";
constexpr auto kDesktopFile = "org.deskflow.deskflow.desktop";

bool containsLineBreakOrNul(const QString &value)
{
  return value.contains(QChar(0)) || value.contains(QLatin1Char('\r')) || value.contains(QLatin1Char('\n'));
}

QVariant readPlistValue(QXmlStreamReader &reader)
{
  const auto name = reader.name().toString();
  if (name == QStringLiteral("dict")) {
    QVariantMap values;
    while (reader.readNextStartElement()) {
      if (reader.name() != QLatin1String("key")) {
        reader.skipCurrentElement();
        continue;
      }
      const auto key = reader.readElementText();
      if (!reader.readNextStartElement())
        return {};
      values.insert(key, readPlistValue(reader));
    }
    return values;
  }
  if (name == QStringLiteral("array")) {
    QVariantList values;
    while (reader.readNextStartElement())
      values.append(readPlistValue(reader));
    return values;
  }
  if (name == QStringLiteral("string"))
    return reader.readElementText();
  if (name == QStringLiteral("true")) {
    reader.skipCurrentElement();
    return true;
  }
  if (name == QStringLiteral("false")) {
    reader.skipCurrentElement();
    return false;
  }
  reader.skipCurrentElement();
  return {};
}

QVariant parsePlist(const QByteArray &contents)
{
  QXmlStreamReader reader(contents);
  while (!reader.atEnd() && reader.readNext() != QXmlStreamReader::StartElement) {
  }
  if (reader.atEnd() || reader.name() != QLatin1String("plist"))
    return {};
  if (!reader.readNextStartElement())
    return {};
  const auto result = readPlistValue(reader);
  if (reader.hasError())
    return {};
  return result;
}

QHash<QString, QString> desktopEntries(const QByteArray &contents)
{
  QHash<QString, QString> entries;
  bool desktopSection = false;
  const auto lines = QString::fromUtf8(contents).split(QLatin1Char('\n'));
  for (const auto &raw : lines) {
    const auto line = raw.trimmed();
    if (line.startsWith(QLatin1Char('['))) {
      desktopSection = line == QStringLiteral("[Desktop Entry]");
      continue;
    }
    if (!desktopSection || line.isEmpty() || line.startsWith(QLatin1Char('#')))
      continue;
    const auto separator = line.indexOf(QLatin1Char('='));
    if (separator <= 0)
      continue;
    entries.insert(line.left(separator), line.mid(separator + 1));
  }
  return entries;
}

} // namespace

QString macLaunchAgentPath(const QString &home)
{
  return QDir(home).filePath(
      QStringLiteral("Library/LaunchAgents/%1.plist").arg(QString::fromLatin1(kLaunchAgentLabel))
  );
}

QString linuxAutostartPath(const QString &home, const QString &xdgConfigHome)
{
  const auto config = QFileInfo(xdgConfigHome).isAbsolute() ? QDir::cleanPath(xdgConfigHome)
                                                            : QDir(home).filePath(QStringLiteral(".config"));
  return QDir(config).filePath(QStringLiteral("autostart/%1").arg(QString::fromLatin1(kDesktopFile)));
}

QString windowsRunValueName()
{
  return QStringLiteral("Deskflow");
}

QString windowsRunKeyPath()
{
  return QStringLiteral(R"(HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Run)");
}

std::optional<QString> desktopExecCommand(const QString &executable)
{
  if (executable.isEmpty() || containsLineBreakOrNul(executable))
    return std::nullopt;

  auto escaped = executable;
  escaped.replace(QStringLiteral("\\"), QStringLiteral("\\\\"));
  escaped.replace(QStringLiteral("\""), QStringLiteral("\\\""));
  escaped.replace(QStringLiteral("$"), QStringLiteral("\\$"));
  escaped.replace(QStringLiteral("`"), QStringLiteral("\\`"));
  escaped.replace(QStringLiteral("%"), QStringLiteral("%%"));
  return QStringLiteral("\"%1\"").arg(escaped);
}

std::optional<QString> windowsRunCommand(const QString &executable)
{
  if (executable.isEmpty() || containsLineBreakOrNul(executable) || executable.contains(QLatin1Char('"')))
    return std::nullopt;
  return QStringLiteral("\"%1\"").arg(executable);
}

QByteArray makeMacLaunchAgentPlist(const QString &executable)
{
  if (containsLineBreakOrNul(executable) || executable.isEmpty())
    return {};

  QByteArray contents;
  QXmlStreamWriter xml(&contents);
  xml.writeStartDocument();
  xml.writeDTD(QStringLiteral(
      "<!DOCTYPE plist PUBLIC \"-//Apple//DTD PLIST 1.0//EN\" "
      "\"http://www.apple.com/DTDs/PropertyList-1.0.dtd\">"
  ));
  xml.writeStartElement(QStringLiteral("plist"));
  xml.writeAttribute(QStringLiteral("version"), QStringLiteral("1.0"));
  xml.writeStartElement(QStringLiteral("dict"));

  xml.writeTextElement(QStringLiteral("key"), QStringLiteral("Label"));
  xml.writeTextElement(QStringLiteral("string"), QString::fromLatin1(kLaunchAgentLabel));
  xml.writeTextElement(QStringLiteral("key"), QStringLiteral("ProgramArguments"));
  xml.writeStartElement(QStringLiteral("array"));
  xml.writeTextElement(QStringLiteral("string"), executable);
  xml.writeEndElement();
  xml.writeTextElement(QStringLiteral("key"), QStringLiteral("RunAtLoad"));
  xml.writeEmptyElement(QStringLiteral("true"));
  xml.writeTextElement(QStringLiteral("key"), QStringLiteral("LimitLoadToSessionType"));
  xml.writeTextElement(QStringLiteral("string"), QStringLiteral("Aqua"));

  xml.writeEndElement();
  xml.writeEndElement();
  xml.writeEndDocument();
  return contents;
}

QByteArray makeLinuxAutostartDesktop(const QString &executable)
{
  const auto command = desktopExecCommand(executable);
  if (!command)
    return {};

  return QStringLiteral(
             "[Desktop Entry]\n"
             "Type=Application\n"
             "Version=1.0\n"
             "Name=Deskflow\n"
             "Exec=%1\n"
             "Terminal=false\n"
             "X-GNOME-Autostart-enabled=true\n"
  )
      .arg(*command)
      .toUtf8();
}

bool macLaunchAgentPlistMatches(const QByteArray &contents, const QString &executable)
{
  const auto value = parsePlist(contents);
  if (!value.canConvert<QVariantMap>())
    return false;
  const auto dictionary = value.toMap();
  const auto arguments = dictionary.value(QStringLiteral("ProgramArguments")).toList();
  return dictionary.value(QStringLiteral("Label")).toString() == QString::fromLatin1(kLaunchAgentLabel) &&
         arguments.size() == 1 && arguments.constFirst().toString() == executable &&
         dictionary.value(QStringLiteral("RunAtLoad")).toBool() &&
         dictionary.value(QStringLiteral("LimitLoadToSessionType")).toString() == QStringLiteral("Aqua");
}

bool linuxAutostartDesktopMatches(const QByteArray &contents, const QString &executable, const QString &currentDesktop)
{
  const auto command = desktopExecCommand(executable);
  if (!command)
    return false;

  const auto entries = desktopEntries(contents);
  if (entries.value(QStringLiteral("Hidden")).compare(QStringLiteral("true"), Qt::CaseInsensitive) == 0)
    return false;

  const auto desktops = currentDesktop.split(QLatin1Char(':'), Qt::SkipEmptyParts);
  const auto intersectsDesktop = [&desktops](const QString &value) {
    const auto listed = value.split(QLatin1Char(';'), Qt::SkipEmptyParts);
    return std::ranges::any_of(desktops, [&listed](const QString &desktop) {
      return listed.contains(desktop, Qt::CaseInsensitive);
    });
  };
  const auto onlyShown = entries.value(QStringLiteral("OnlyShowIn"));
  if (!onlyShown.isEmpty() && !intersectsDesktop(onlyShown))
    return false;
  if (intersectsDesktop(entries.value(QStringLiteral("NotShowIn"))))
    return false;

  return entries.value(QStringLiteral("Type")) == QStringLiteral("Application") &&
         entries.value(QStringLiteral("Version")) == QStringLiteral("1.0") &&
         entries.value(QStringLiteral("Name")) == QStringLiteral("Deskflow") &&
         entries.value(QStringLiteral("Exec")) == *command &&
         entries.value(QStringLiteral("Terminal")) == QStringLiteral("false") &&
         entries.value(QStringLiteral("X-GNOME-Autostart-enabled")) == QStringLiteral("true");
}

} // namespace deskflow::gui::startup
