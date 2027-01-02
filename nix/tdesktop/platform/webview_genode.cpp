// Native Genode / Sculpt OS platform backend for Desktop App Toolkit `lib_webview`
// Cleanly reports embedded WebView unavailable on Genode (zero WebKitGTK/GLib/D-Bus).

#include "webview/webview_interface.h"

#include <QtCore/QUuid>

namespace Webview {

Available Availability() {
	return Available{
		.error = Available::Error::NoWebKitGTK,
		.details = "Embedded WebKitGTK WebView is not available on Sculpt OS (Genode).",
	};
}

bool HiddenSupported() {
	return false;
}

bool KnownVulnerable() {
	return false;
}

bool SupportsEmbedAfterCreate() {
	return false;
}

bool SeparateStorageIdSupported() {
	return false;
}

std::unique_ptr<Interface> CreateInstance(Config) {
	return nullptr;
}

std::string GenerateStorageToken() {
	return QUuid::createUuid().toString(QUuid::WithoutBraces).toStdString();
}

void ClearStorageDataByToken(const std::string &) {
}

bool DeferTemporaryStorageRemoval(const QString &) {
	return false;
}

void ClearStaleTemporaryStorage() {
}

} // namespace Webview
