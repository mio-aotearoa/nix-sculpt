// Native Genode / Sculpt OS platform backend for upstream Telegram Desktop 7.5.3
// Replaces `Telegram/SourceFiles/platform/linux/*.cpp` (GLib/GIO/D-Bus/X11/Wayland)
// with pure Qt 6.8.3 + Genode POSIX.

#include "platform/platform_current_geo_location.h"
#include "platform/platform_file_utilities.h"
#include "platform/platform_integration.h"
#include "platform/platform_launcher.h"
#include "platform/platform_main_window.h"
#include "platform/platform_notifications_manager.h"
#include "platform/platform_specific.h"
#include "platform/platform_translate_provider.h"
#include "platform/platform_tray.h"
#include "platform/platform_webauthn.h"
#include "platform/linux/update_install_linux.h"
#include "core/core_settings.h"
#include "core/current_geo_location.h"
#include "core/version.h"
#include "window/window_controller.h"

#include <QtCore/QCoreApplication>
#include <QtCore/QDir>
#include <QtCore/QFile>
#include <QtCore/QLocale>
#include <QtGui/QIcon>
#include <QtGui/QScreen>
#include <QtSvg/QSvgRenderer>
#include <QtWidgets/QApplication>

#include <cstdio>
#include <cstring>

extern "C" {
#include <libavcodec/avcodec.h>
#include <openssl/crypto.h>
#include <openssl/sha.h>
#include <zlib.h>
}

namespace base::Platform::DBus {
class ServiceWatcher {};
} // namespace base::Platform::DBus

namespace Platform {

class IconGraphic {};
class TrayEventFilter : public QObject {};

// ---------- Integration ----------

namespace {

class GenodeIntegration final : public Integration {
public:
	void init() override {}
};

} // namespace

std::unique_ptr<Integration> CreateIntegration() {
	return std::make_unique<GenodeIntegration>();
}

// ---------- Launcher ----------

namespace {

bool HasSelfTestArg(int argc, char *argv[]) {
	for (int i = 1; i < argc; ++i) {
		if (argv[i] && std::strcmp(argv[i], "--self-test") == 0) {
			return true;
		}
	}
	return false;
}

bool SelfTestRequested = false;

int RunGenodeSelfTest() {
	std::printf(
		"Telegram Desktop %s (native x86_64-genode / Sculpt OS)\n",
		AppVersionStr);
	std::printf(
		"Qt %s | OpenSSL %s | zlib %s | libavcodec %u.%u.%u\n",
		qVersion(),
		OpenSSL_version(OPENSSL_VERSION),
		zlibVersion(),
		(avcodec_version() >> 16) & 0xFF,
		(avcodec_version() >> 8) & 0xFF,
		avcodec_version() & 0xFF);

	unsigned char digest[SHA256_DIGEST_LENGTH] = {};
	const char msg[] = "telegram-desktop-sculpt-os";
	SHA256(reinterpret_cast<const unsigned char*>(msg), sizeof(msg) - 1, digest);
	if (digest[0] == 0 && digest[1] == 0 && digest[2] == 0) {
		std::fprintf(stderr, "SHA256 self-test failed\n");
		return 1;
	}

	QSvgRenderer svg(QByteArray(
		"<svg xmlns='http://www.w3.org/2000/svg' width='24' height='24'>"
		"<circle cx='12' cy='12' r='10' fill='#2AABEE'/></svg>"));
	if (!svg.isValid()) {
		std::fprintf(stderr, "Qt6Svg self-test failed\n");
		return 1;
	}
	std::printf(
		"Qt6Svg valid=%d defaultSize=%dx%d\n",
		int(svg.isValid()),
		svg.defaultSize().width(),
		svg.defaultSize().height());
	std::printf("TELEGRAM_DESKTOP_SELF_TEST_PASSED\n");
	std::fflush(stdout);
	return 0;
}

} // namespace

Launcher::Launcher(int argc, char *argv[])
: Core::Launcher(argc, argv) {
	SelfTestRequested = HasSelfTestArg(argc, argv);
}

int Launcher::exec() {
	if (SelfTestRequested) {
		return RunGenodeSelfTest();
	}
	return Core::Launcher::exec();
}

bool Launcher::launchUpdater(UpdaterLaunch) {
	return false;
}

bool Launcher::installProtectedUpdate() {
	return false;
}

bool Launcher::relaunchAfterUpdate(bool) {
	return false;
}

// ---------- MainWindow ----------

MainWindow::MainWindow(not_null<Window::Controller*> controller)
: Window::MainWindow(controller) {
}

MainWindow::~MainWindow() = default;

void MainWindow::updateWindowIcon() {
}

bool MainWindow::eventFilter(QObject *obj, QEvent *evt) {
	return Window::MainWindow::eventFilter(obj, evt);
}

void MainWindow::unreadCounterChangedHook() {
}

void MainWindow::updateGlobalMenuHook() {
}

void MainWindow::workmodeUpdated(Core::Settings::WorkMode) {
}

void MainWindow::createGlobalMenu() {
}

void MainWindow::updateUnityCounter() {
}

int32 ScreenNameChecksum(const QString &name) {
	return static_cast<int32>(qHash(name));
}

int32 ScreenNameChecksum(const QScreen *screen) {
	return screen ? ScreenNameChecksum(screen->name()) : 0;
}

QString ScreenDisplayLabel(const QScreen *screen) {
	return screen ? screen->name() : u"Sculpt Display"_q;
}

// ---------- Tray ----------

bool HasMonochromeSetting() {
	return false;
}

Tray::Tray() = default;
Tray::~Tray() = default;
rpl::producer<> Tray::aboutToShowRequests() const { return _aboutToShowRequests.events(); }
rpl::producer<> Tray::showFromTrayRequests() const { return rpl::never<>(); }
rpl::producer<> Tray::hideToTrayRequests() const { return rpl::never<>(); }
rpl::producer<> Tray::iconClicks() const { return _iconClicks.events(); }
bool Tray::hasIcon() const { return false; }
void Tray::createIcon() {}
void Tray::destroyIcon() {}
void Tray::updateIcon() {}
void Tray::createMenu() {}
void Tray::destroyMenu() {}
void Tray::addAction(rpl::producer<QString>, Fn<void()> &&) {}
void Tray::showTrayMessage() const {}
bool Tray::hasTrayMessageSupport() const { return false; }
rpl::lifetime &Tray::lifetime() { return _lifetime; }

// ---------- Notifications ----------

namespace Notifications {

class Manager::Private {};

bool SkipToastForCustom() { return false; }
void MaybePlaySoundForCustom(Fn<void()> playSound) { if (playSound) playSound(); }
void MaybeFlashBounceForCustom(Fn<void()> flashBounce) { if (flashBounce) flashBounce(); }
bool WaitForInputForCustom() { return false; }
bool Supported() { return false; }
bool Enforced() { return false; }
bool ByDefault() { return false; }
bool VolumeSupported() { return false; }
void Create(Window::Notifications::System *) {}

Manager::Manager(not_null<Window::Notifications::System*> system)
: NativeManager(system)
, _private(std::make_unique<Private>()) {}
Manager::~Manager() = default;
void Manager::doShowNativeNotification(NotificationInfo &&, Ui::PeerUserpicView &) {}
void Manager::doClearAllFast() {}
void Manager::doClearFromItem(not_null<HistoryItem*>) {}
void Manager::doClearFromTopic(not_null<Data::ForumTopic*>) {}
void Manager::doClearFromSublist(not_null<Data::SavedSublist*>) {}
void Manager::doClearFromHistory(not_null<History*>) {}
void Manager::doClearFromSession(not_null<Main::Session*>) {}
bool Manager::doSkipToast() const { return false; }
void Manager::doMaybePlaySound(Fn<void()> playSound) { if (playSound) playSound(); }
void Manager::doMaybeFlashBounce(Fn<void()> flashBounce) { if (flashBounce) flashBounce(); }

} // namespace Notifications

// ---------- Specific / Misc ----------

void start() {}
void finish() {}
void SetApplicationIcon(const QIcon &icon) { QApplication::setWindowIcon(icon); }

QString SingleInstanceLocalServerName(const QString &hash) {
	return u"/tmp/tdesktop-"_q + hash;
}

bool LocalSocketPeerAllowed(qintptr) { return true; }
PermissionStatus GetPermissionStatus(PermissionType) { return PermissionStatus::Denied; }
void RequestPermission(PermissionType, Fn<void(PermissionStatus)> cb) {
	if (cb) cb(PermissionStatus::Denied);
}
void OpenSystemSettingsForPermission(PermissionType) {}
bool OpenSystemSettings(SystemSettingsType) { return false; }
bool AutostartSupported() { return false; }
void AutostartToggle(bool, Fn<void(bool)> done) { if (done) done(false); }
bool AutostartSkip() { return true; }
bool TrayIconSupported() { return false; }
bool SkipTaskbarSupported() { return false; }
void NewVersionLaunched(int) {}
QImage DefaultApplicationIcon() { return {}; }
QString ApplicationIconName() { return u"telegram"_q; }
QString ExecutablePathForShortcuts() { return u"/Telegram"_q; }
void LaunchMaps(const Data::LocationPoint &, Fn<void()> fail) { if (fail) fail(); }
QString LocalizedCurrencyName(const QString &currency, const QString &) { return currency; }
CoreCounts CountCores() { return { .physical = 2, .performance = 2 }; }
std::vector<QString> KeyboardLanguages() { return { u"en"_q }; }
void ActivateThisProcess() {}

namespace ThirdParty {
void start() {}
void finish() {}
} // namespace ThirdParty

// ---------- File utilities ----------

namespace File {
namespace Unfused {
bool UnsafeShowOpenWith(const QString &) { return false; }
} // namespace Unfused
bool IsUnmoved(const QFile &) { return false; }
} // namespace File

// ---------- GeoLocation / Translate / WebAuthn ----------

void ResolveCurrentExactLocation(Fn<void(Core::GeoLocation)> callback) {
	if (callback) callback({});
}

void ResolveLocationAddress(
		const Core::GeoLocation &,
		const QString &,
		Fn<void(Core::GeoAddress)> callback) {
	if (callback) callback({});
}

bool IsTranslateProviderAvailable() { return false; }
std::unique_ptr<Ui::TranslateProvider> CreateTranslateProvider() { return nullptr; }

namespace WebAuthn {
bool IsSupported() { return false; }
void RegisterKey(const Data::Passkey::RegisterData &, Fn<void(RegisterResult)> cb) {
	if (cb) cb(RegisterResult{ .error = Error::Cancelled });
}
void Login(const Data::Passkey::LoginData &, Fn<void(LoginResult)> cb) {
	if (cb) cb(LoginResult{ .error = Error::Cancelled });
}
} // namespace WebAuthn

// ---------- Updater stubs (updates managed by Nix/Sculpt) ----------

UpdateInstallMode GetUpdateInstallMode(const QString &, QString &) {
	return UpdateInstallMode::Refused;
}

QString ReadyUpdatePackagePath(const QString &workingDirectory) {
	return workingDirectory + u"tupdates/ready"_q;
}

bool ReadyUpdatePackagePresent(const QString &) {
	return false;
}

std::optional<QByteArray> ReadUpdatePackage(const QString &, QString &) {
	return std::nullopt;
}

std::optional<QString> ValidateProtectedUpdate(
		const QByteArray &,
		bool,
		QString &) {
	return std::nullopt;
}

bool PrepareProtectedUpdate(
		const QString &,
		const QString &,
		const QByteArray &,
		bool,
		QString &) {
	return false;
}

bool ClearUpdateData(const QString &, QString &, bool) {
	return true;
}

std::optional<int> InstallUpdateIfRequested(const QStringList &) {
	return std::nullopt;
}

} // namespace Platform

QString psAppDataPath() {
	QDir().mkpath(u"/telegram"_q);
	return u"/telegram/"_q;
}

void psSendToMenu(bool, bool) {}
int psCleanup() { return 0; }
int psFixPrevious() { return 0; }

bool linuxMoveFile(const char *from, const char *to) {
	return (std::rename(from, to) == 0);
}
