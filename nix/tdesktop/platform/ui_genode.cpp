// Native Genode / Sculpt OS platform backend for Desktop App Toolkit `lib_ui`
// Uses Qt 6.8.3 (`libqgenode.lib.so`) + Sculpt WM directly — ZERO X11/Wayland/Pango/D-Bus.

#include "ui/platform/ui_platform_utility.h"
#include "ui/platform/ui_platform_window.h"
#include "ui/platform/ui_platform_window_title.h"
#include "ui/platform/linux/ui_font_settings_linux.h"

#include <QtGui/QGuiApplication>
#include <QtWidgets/QApplication>
#include <QtWidgets/QWidget>

namespace Ui::Platform {

bool IsApplicationActive() {
	return QGuiApplication::applicationState() == Qt::ApplicationActive;
}

bool IsMaximizedNatively(not_null<QWidget*> window) {
	return window->isMaximized();
}

bool TranslucentWindowsSupported() {
	return false;
}

void IgnoreAllActivation(not_null<QWidget*>) {
}

void ClearTransientParent(not_null<QWidget*>) {
}

void SetForeignTransientParent(not_null<QWidget*>, const ForeignParent &) {
}

void DrainMainQueue() {
}

bool WindowMarginsSupported() {
	return false;
}

void SetWindowMargins(not_null<QWidget*>, const QMargins &) {
}

void ShowWindowMenu(not_null<QWidget*>, const QPoint &) {
}

std::unique_ptr<BasicWindowHelper> CreateSpecialWindowHelper(
		not_null<RpWidget*>) {
	return nullptr;
}

bool NativeWindowFrameSupported() {
	return true;
}

rpl::producer<FullScreenEvent> FullScreenEvents(not_null<RpWidget*>) {
	return rpl::never<FullScreenEvent>();
}


namespace {

class GenodeTitleControlsLayout final : public TitleControlsLayout {
public:
	GenodeTitleControlsLayout()
	: TitleControlsLayout(TitleLayout{
		.right = {
			TitleControl::Minimize,
			TitleControl::Maximize,
			TitleControl::Close,
		},
	}) {
	}
};

} // namespace

std::shared_ptr<TitleControlsLayout> TitleControlsLayout::Create() {
	return std::make_shared<GenodeTitleControlsLayout>();
}

FontRenderSettings FontSettings() {
	return FontRenderSettings{
		.antialias = FontAntialias::Grayscale,
		.hinting = FontHinting::Slight,
	};
}

rpl::producer<> FontSettingsChanges() {
	return rpl::never<>();
}

} // namespace Ui::Platform
