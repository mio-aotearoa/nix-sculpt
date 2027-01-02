// Native Genode / Sculpt OS `lib_webrtc` implementation (zero tg_owt / PulseAudio / PipeWire).
// Keeps all upstream Telegram Desktop messaging, media, and settings compiling & running cleanly.

#include "webrtc/webrtc_audio_input_tester.h"
#include "webrtc/webrtc_audio_output.h"
#include "webrtc/webrtc_create_adm.h"
#include "webrtc/webrtc_device_resolver.h"
#include "webrtc/webrtc_environment.h"
#include "webrtc/details/webrtc_environment_openal.h"
#include "webrtc/details/webrtc_environment_video_capture.h"
#include "webrtc/webrtc_system_audio_capture.h"
#include "webrtc/webrtc_video_track.h"
#include "webrtc/platform/webrtc_platform_environment.h"

namespace webrtc {
class AudioDeviceModule {};
class VideoFrame {};
template <typename T>
class VideoSinkInterface {
public:
	virtual ~VideoSinkInterface() = default;
};
template <class T>
class scoped_refptr {
public:
	scoped_refptr() = default;
	scoped_refptr(std::nullptr_t) {}
	T *get() const { return nullptr; }
	explicit operator bool() const { return false; }
};
} // namespace webrtc

namespace Webrtc::Platform {

class GenodeEnvironment final : public Environment {
public:
	explicit GenodeEnvironment(not_null<EnvironmentDelegate*>) {}
	QString defaultId(DeviceType) override { return QString(); }
	DeviceInfo device(DeviceType, const QString &) override { return {}; }
	std::vector<DeviceInfo> devices(DeviceType) override { return {}; }
	bool refreshFullListOnChange(DeviceType) override { return false; }
	bool desktopCaptureAllowed() const override { return false; }
	std::optional<QString> uniqueDesktopCaptureSource() const override {
		return std::nullopt;
	}
	void defaultIdRequested(DeviceType) override {}
	void devicesRequested(DeviceType) override {}
};

std::unique_ptr<Environment> CreateEnvironment(
		not_null<EnvironmentDelegate*> delegate) {
	return std::make_unique<GenodeEnvironment>(delegate);
}

} // namespace Webrtc::Platform

namespace Webrtc::details {

QString EnvironmentOpenAL::DefaultId(DeviceType) {
	return QString();
}

QString EnvironmentVideoCapture::DefaultId() {
	return QString();
}

} // namespace Webrtc::details

namespace Webrtc {

// ---------- AudioDeviceModule ----------

AudioDeviceModulePtr CreateAudioDeviceModule(
		webrtc::TaskQueueFactory *,
		Fn<void(Fn<void(DeviceResolvedId)>)>) {
	return {};
}

auto AudioDeviceModuleCreator(
		Fn<void(Fn<void(DeviceResolvedId)>)> cb)
-> std::function<AudioDeviceModulePtr(webrtc::TaskQueueFactory*)> {
	return [cb = std::move(cb)](webrtc::TaskQueueFactory *f) {
		return CreateAudioDeviceModule(f, cb);
	};
}

AudioDeviceModulePtr CreateLoopbackAudioDeviceModule(
		webrtc::TaskQueueFactory *) {
	return {};
}

bool LoopbackAudioCaptureSupported() {
	return false;
}

auto LoopbackAudioDeviceModuleCreator()
-> std::function<AudioDeviceModulePtr(webrtc::TaskQueueFactory*)> {
	return [](webrtc::TaskQueueFactory *f) {
		return CreateLoopbackAudioDeviceModule(f);
	};
}

// ---------- AudioOutput ----------

class AudioOutput::Impl {};

AudioOutput::AudioOutput(rpl::producer<DeviceResolvedId>, AudioOutput::Pull) {}
AudioOutput::~AudioOutput() = default;

// ---------- AudioInputTester ----------

class AudioInputTester::Impl {};

AudioInputTester::AudioInputTester(rpl::producer<DeviceResolvedId>)
: _maxSample(std::make_shared<std::atomic<int>>(0)) {}
AudioInputTester::~AudioInputTester() = default;
float AudioInputTester::getAndResetLevel() { return 0.f; }

// ---------- SystemAudioCapture ----------

bool SystemAudioCaptureSupported() {
	return false;
}

std::unique_ptr<SystemAudioCapture> CreateSystemAudioCapture(
		SystemAudioSamplesCallback) {
	return nullptr;
}

// ---------- VideoTrack ----------

class VideoTrack::Sink final : public SinkInterface {};
struct VideoTrack::Frame {};

VideoTrack::VideoTrack(VideoState state, bool)
: _sink(std::make_shared<Sink>())
, _state(state) {}

VideoTrack::~VideoTrack() = default;

void VideoTrack::markFrameShown() {}
QImage VideoTrack::frame(const FrameRequest &) { return {}; }
FrameWithInfo VideoTrack::frameWithInfo(bool) const { return {}; }
QSize VideoTrack::frameSize() const { return {}; }
rpl::producer<> VideoTrack::renderNextFrame() const { return rpl::never<>(); }
std::shared_ptr<SinkInterface> VideoTrack::sink() { return _sink; }
VideoState VideoTrack::state() const { return _state.current(); }
rpl::producer<VideoState> VideoTrack::stateValue() const { return _state.value(); }
rpl::producer<VideoState> VideoTrack::stateChanges() const { return _state.changes(); }
void VideoTrack::setState(VideoState state) { _state = state; }
void VideoTrack::PrepareFrameByRequests(not_null<Frame*>, int) {}

void PushFrame(
		const std::shared_ptr<SinkInterface> &,
		not_null<const AVFrame*>,
		int) {}

} // namespace Webrtc
