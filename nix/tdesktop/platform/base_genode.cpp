// Native Genode / Sculpt OS platform backend for Desktop App Toolkit `lib_base`
// Replaces Linux D-Bus / GLib / GIO / XCB / XDG portal code with pure Qt6 + Genode POSIX.

#include "base/platform/base_platform_info.h"
#include "base/platform/linux/base_linux_library.h"
#include "base/platform/base_platform_file_utilities.h"
#include "base/platform/base_platform_global_shortcuts.h"
#include "base/platform/base_platform_haptic.h"
#include "base/platform/base_platform_last_input.h"
#include "base/platform/base_platform_layout_switch.h"
#include "base/platform/base_platform_network_reachability.h"
#include "base/platform/base_platform_power_save_blocker.h"
#include "base/platform/base_platform_process.h"
#include "base/platform/base_platform_system_media_controls.h"
#include "base/platform/base_platform_url_scheme.h"
#include "base/battery_saving.h"
#include "base/screen_reader_state.h"
#include "base/system_unlock.h"
#include <crl/crl_time.h>

#include <QtCore/QCoreApplication>
#include <QtCore/QDate>
#include <QtCore/QDir>
#include <QtCore/QFile>
#include <QtCore/QFileInfo>
#include <QtCore/QJsonObject>
#include <QtCore/QLocale>
#include <QtGui/QGuiApplication>
#include <QtGui/QKeyEvent>
#include <QtGui/QWindow>

#include <cstdio>
#include <ctime>
#include <unistd.h>

namespace crl::details {

void init() {
}

inner_time_type current_value() {
	timespec ts = {};
	clock_gettime(CLOCK_MONOTONIC, &ts);
	const auto seconds = inner_time_type(ts.tv_sec);
	const auto milliseconds = inner_time_type(ts.tv_nsec) / 1000000;
	return seconds * 1000 + milliseconds;
}

time convert(inner_time_type value) {
	return time(value);
}

inner_profile_type current_profile_value() {
	timespec ts = {};
	clock_gettime(CLOCK_MONOTONIC, &ts);
	const auto seconds = inner_profile_type(ts.tv_sec);
	const auto microseconds = inner_profile_type(ts.tv_nsec) / 1000;
	return seconds * 1000000 + microseconds;
}

profile_time convert_profile(inner_profile_type value) {
	return profile_time(value);
}

} // namespace crl::details

namespace Platform {

QString DeviceModelPretty() {
	return u"Sculpt OS PC"_q;
}

QString SystemVersionPretty() {
	return u"Sculpt OS 26.10 (Genode)"_q;
}

QString SystemCountry() {
	return QLocale::system().name().section('_', 1, 1);
}

QString SystemLanguage() {
	return QLocale::system().uiLanguages().value(0, u"en"_q);
}

QDate WhenSystemBecomesOutdated() {
	return QDate();
}

int AutoUpdateVersion() {
	return 0;
}

QString AutoUpdateKey() {
	return u"genode"_q;
}

bool IsX11() { return false; }
bool IsWayland() { return false; }
bool IsXwayland() { return false; }

QString GetLibcName() {
	return u"Genode libc"_q;
}

QString GetLibcVersion() {
	return u"26.10"_q;
}

QString GetWindowManager() {
	return u"Sculpt WM"_q;
}

void Start(QJsonObject) {
}

void Finish() {
}

} // namespace Platform

namespace base::Platform {

// ---------- File utilities ----------

void ShowInFolder(const QString &) {
}

QString FileNameFromUserString(QString name) {
	return name;
}

bool DeleteDirectory(QString path) {
	return QDir(path).removeRecursively();
}

void RemoveQuarantine(const QString &) {
}

QString CurrentExecutablePath(int argc, char *argv[]) {
	if (argc > 0 && argv && argv[0] && argv[0][0]) {
		return QFileInfo(QFile::decodeName(argv[0])).absoluteFilePath();
	}
	return u"/Telegram"_q;
}

QString BundledResourcesPath() {
	return u"/telegram"_q;
}

bool RenameWithOverwrite(const QString &from, const QString &to) {
	const auto fromPath = QFile::encodeName(from);
	const auto toPath = QFile::encodeName(to);
	return (std::rename(fromPath.constData(), toPath.constData()) == 0);
}

void FlushFileData(QFile &file) {
	file.flush();
	const int fd = file.handle();
	if (fd >= 0) {
		::fsync(fd);
	}
}

// ---------- Battery saving ----------

namespace {

class GenodeBatterySaving final : public AbstractBatterySaving {
public:
	std::optional<bool> enabled() const override {
		return std::nullopt;
	}
};

class GenodeNetworkReachability final : public NetworkReachability {
public:
	rpl::producer<bool> availableValue() const override {
		return rpl::single(true);
	}
};

} // namespace

std::unique_ptr<AbstractBatterySaving> CreateBatterySaving(
		Fn<void()>) {
	return std::make_unique<GenodeBatterySaving>();
}

// ---------- Network reachability ----------

std::unique_ptr<NetworkReachability> NetworkReachability::Create() {
	return std::make_unique<GenodeNetworkReachability>();
}

// ---------- Global shortcuts ----------

namespace GlobalShortcuts {

bool Available() { return false; }
bool Allowed() { return false; }
void Start(Fn<void(GlobalShortcutKeyGeneric, bool)>) {}
void Stop() {}
QString KeyName(GlobalShortcutKeyGeneric) { return QString(); }
bool IsToggleFullScreenKey(not_null<QKeyEvent*> e) {
	return (e->key() == Qt::Key_F11);
}

} // namespace GlobalShortcuts

// ---------- Haptic / Last input / Layout switch / Power save / Process ----------

void Haptic() {}
bool IsSwipeBackEnabled() { return false; }

std::optional<crl::time> LastUserInputTime() {
	return std::nullopt;
}

bool SwitchKeyboardLayoutToEnglish() {
	return false;
}

void BlockPowerSave(PowerSaveBlockType, const QString &, QPointer<QWindow>) {}
void UnblockPowerSave(PowerSaveBlockType, QPointer<QWindow>) {}

void ActivateProcessWindow(int64, WId windowId) {
	ActivateThisProcessWindow(windowId);
}

void ActivateThisProcessWindow(WId windowId) {
	for (auto *w : QGuiApplication::topLevelWindows()) {
		if (w && w->winId() == windowId) {
			w->raise();
			w->requestActivate();
			return;
		}
	}
}

// ---------- URL scheme ----------

bool CheckUrlScheme(const UrlSchemeDescriptor &) { return false; }
void RegisterUrlScheme(const UrlSchemeDescriptor &) {}
void UnregisterUrlScheme(const UrlSchemeDescriptor &) {}

// ---------- System media controls ----------

struct SystemMediaControls::Private {};

SystemMediaControls::SystemMediaControls()
: _private(std::make_unique<Private>()) {
}

SystemMediaControls::~SystemMediaControls() = default;
bool SystemMediaControls::init() { return false; }
bool SystemMediaControls::seekingSupported() const { return false; }
bool SystemMediaControls::volumeSupported() const { return false; }
void SystemMediaControls::setApplicationName(const QString &) {}
void SystemMediaControls::setEnabled(bool) {}
void SystemMediaControls::setIsNextEnabled(bool) {}
void SystemMediaControls::setIsPreviousEnabled(bool) {}
void SystemMediaControls::setIsPlayPauseEnabled(bool) {}
void SystemMediaControls::setIsStopEnabled(bool) {}
void SystemMediaControls::setIsSeekEnabled(bool) {}
void SystemMediaControls::setPlaybackStatus(PlaybackStatus) {}
void SystemMediaControls::setLoopStatus(LoopStatus) {}
void SystemMediaControls::setShuffle(bool) {}
void SystemMediaControls::setTitle(const QString &) {}
void SystemMediaControls::setArtist(const QString &) {}
void SystemMediaControls::setThumbnail(const QImage &) {}
void SystemMediaControls::setDuration(int) {}
void SystemMediaControls::setPosition(int) {}
void SystemMediaControls::setPlaybackRate(float64) {}
void SystemMediaControls::setPlaybackRateRange(float64, float64) {}
void SystemMediaControls::setVolume(float64) {}
void SystemMediaControls::clearThumbnail() {}
void SystemMediaControls::clearMetadata() {}
void SystemMediaControls::updateDisplay() {}
rpl::producer<SystemMediaControls::Command> SystemMediaControls::commandRequests() const {
	return rpl::never<Command>();
}
rpl::producer<float64> SystemMediaControls::seekRequests() const {
	return rpl::never<float64>();
}
rpl::producer<float64> SystemMediaControls::playbackRateChangeRequests() const {
	return rpl::never<float64>();
}
rpl::producer<float64> SystemMediaControls::volumeChangeRequests() const {
	return rpl::never<float64>();
}
rpl::producer<> SystemMediaControls::updatePositionRequests() const {
	return rpl::never<>();
}
bool SystemMediaControls::Supported() { return false; }

LibraryHandle LoadLibrary(const char *, int) {
	return nullptr;
}
void *LoadSymbolGeneric(const LibraryHandle &, const char *) {
	return nullptr;
}

} // namespace base::Platform

namespace base {

// ---------- Screen reader state ----------


// ---------- System unlock ----------

rpl::producer<SystemUnlockAvailability> SystemUnlockStatus(bool) {
	return rpl::single(SystemUnlockAvailability{ .known = true, .available = false });
}

void SuggestSystemUnlock(
		not_null<QWidget*>,
		const QString &,
		Fn<void(SystemUnlockResult)> done) {
	if (done) {
		done(SystemUnlockResult::Cancelled);
	}
}

} // namespace base
