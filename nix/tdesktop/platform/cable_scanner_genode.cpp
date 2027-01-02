// Native Genode / Sculpt OS WebAuthn BLE scanner stub (no BlueZ / D-Bus)
#include "webauthn/cable_scanner.h"

namespace Platform::WebAuthn::Cable {

namespace {

class NullBleScanner final : public BleScanner {
public:
	bool start(
			std::function<void(QByteArray)>,
			std::function<void(bool)> onAvailability) override {
		if (onAvailability) {
			onAvailability(false);
		}
		return false;
	}
	void stop() override {
	}
};

} // namespace

std::unique_ptr<BleScanner> MakeBleScanner() {
	return std::make_unique<NullBleScanner>();
}

} // namespace Platform::WebAuthn::Cable
