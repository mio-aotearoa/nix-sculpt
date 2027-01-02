// Native Genode / Sculpt OS `lib_tgcalls` implementation (zero tg_owt / Chromium WebRTC).
// Reports no call backend on Genode so 100% of upstream Telegram Desktop builds & runs cleanly.

#include "tgcalls/Instance.h"
#include "tgcalls/StaticThreads.h"
#include "tgcalls/VideoCaptureInterface.h"
#include "tgcalls/desktop_capturer/DesktopCaptureSource.h"
#include "tgcalls/desktop_capturer/DesktopCaptureSourceHelper.h"
#include "tgcalls/desktop_capturer/DesktopCaptureSourceManager.h"
#include "tgcalls/group/GroupInstanceCustomImpl.h"
#include "tgcalls/group/GroupInstanceImpl.h"
#include "tgcalls/group/GroupInstanceReferenceImpl.h"
#include "macos/Sources/BroadcastAudio/BroadcastAudioCore.h"
#include "macos/Sources/BroadcastMedia/BroadcastListenerAudio.h"

namespace webrtc {
class DesktopCapturer {};
class DesktopCaptureOptions {};
} // namespace webrtc

namespace tgcalls {

template <typename T>
class ThreadLocalObject {};

class LogSinkImpl {};
class GroupInstanceCustomInternal {};
class GroupInstanceReferenceInternal {};
struct DesktopCaptureSourceHelper::Renderer {};

// ---------- StaticThreads / Threads ----------

void Threads::setPoolSize(size_t) {}
std::shared_ptr<Threads> Threads::getThreads() { return nullptr; }

namespace StaticThreads {
webrtc::Thread *getNetworkThread() { return nullptr; }
webrtc::Thread *getMediaThread() { return nullptr; }
webrtc::Thread *getWorkerThread() { return nullptr; }
std::shared_ptr<Threads> &getThreads() {
	static std::shared_ptr<Threads> instance;
	return instance;
}
} // namespace StaticThreads

// ---------- VideoCaptureInterface ----------

VideoCaptureInterface::~VideoCaptureInterface() = default;

std::unique_ptr<VideoCaptureInterface> VideoCaptureInterface::Create(
		std::shared_ptr<Threads>,
		std::string,
		bool,
		std::shared_ptr<PlatformContext>) {
	return nullptr;
}

// ---------- DesktopCaptureSourceManager / Helper ----------

DesktopCaptureSourceManager::DesktopCaptureSourceManager(DesktopCaptureType type)
: _type(type) {}
DesktopCaptureSourceManager::~DesktopCaptureSourceManager() = default;
std::vector<DesktopCaptureSource> DesktopCaptureSourceManager::sources() { return {}; }

DesktopCaptureSource DesktopCaptureSourceForKey(const std::string &) {
	return DesktopCaptureSource(0, std::string(), false);
}
bool ShouldBeDesktopCapture(const std::string &) { return false; }

DesktopCaptureSourceHelper::DesktopCaptureSourceHelper(
		DesktopCaptureSource,
		DesktopCaptureSourceData) {}
DesktopCaptureSourceHelper::~DesktopCaptureSourceHelper() = default;
void DesktopCaptureSourceHelper::setOutput(std::shared_ptr<webrtc::VideoSinkInterface<webrtc::VideoFrame>>) const {}
void DesktopCaptureSourceHelper::setSecondaryOutput(std::shared_ptr<webrtc::VideoSinkInterface<webrtc::VideoFrame>>) const {}
void DesktopCaptureSourceHelper::start() const {}
void DesktopCaptureSourceHelper::stop() const {}
void DesktopCaptureSourceHelper::setOnFatalError(std::function<void()>) const {}
void DesktopCaptureSourceHelper::setOnPause(std::function<void(bool)>) const {}

// ---------- GroupInstanceCustomImpl ----------

GroupInstanceCustomImpl::GroupInstanceCustomImpl(GroupInstanceDescriptor &&) {}
GroupInstanceCustomImpl::~GroupInstanceCustomImpl() = default;
void GroupInstanceCustomImpl::stop(std::function<void()> completion) { if (completion) completion(); }
void GroupInstanceCustomImpl::setConnectionMode(GroupConnectionMode) {}
void GroupInstanceCustomImpl::emitJoinPayload(std::function<void(GroupJoinPayload const &)>) {}
void GroupInstanceCustomImpl::setJoinResponsePayload(std::string const &) {}
void GroupInstanceCustomImpl::removeSsrcs(std::vector<uint32_t>) {}
void GroupInstanceCustomImpl::removeIncomingVideoSource(uint32_t) {}
void GroupInstanceCustomImpl::setIsMuted(bool) {}
void GroupInstanceCustomImpl::setIsNoiseSuppressionEnabled(bool) {}
void GroupInstanceCustomImpl::setVideoCapture(std::shared_ptr<VideoCaptureInterface>) {}
void GroupInstanceCustomImpl::setVideoSource(std::function<webrtc::scoped_refptr<webrtc::VideoTrackSourceInterface>()>) {}
void GroupInstanceCustomImpl::setAudioOutputDevice(std::string) {}
void GroupInstanceCustomImpl::setAudioInputDevice(std::string) {}
void GroupInstanceCustomImpl::addExternalAudioSamples(std::vector<uint8_t> &&) {}
void GroupInstanceCustomImpl::addOutgoingVideoOutput(std::weak_ptr<webrtc::VideoSinkInterface<webrtc::VideoFrame>>) {}
void GroupInstanceCustomImpl::addIncomingVideoOutput(std::string const &, std::weak_ptr<webrtc::VideoSinkInterface<webrtc::VideoFrame>>) {}
void GroupInstanceCustomImpl::setVolume(uint32_t, double) {}
void GroupInstanceCustomImpl::setRequestedVideoChannels(std::vector<VideoChannelDescription> &&) {}
void GroupInstanceCustomImpl::getStats(std::function<void(GroupInstanceStats)> completion) { if (completion) completion({}); }
void GroupInstanceCustomImpl::internal_addCustomNetworkEvent(bool) {}

// ---------- GroupInstanceReferenceImpl ----------

GroupInstanceReferenceImpl::GroupInstanceReferenceImpl(GroupInstanceDescriptor &&) {}
GroupInstanceReferenceImpl::~GroupInstanceReferenceImpl() = default;
void GroupInstanceReferenceImpl::stop(std::function<void()> completion) { if (completion) completion(); }
void GroupInstanceReferenceImpl::setConnectionMode(GroupConnectionMode) {}
void GroupInstanceReferenceImpl::ensurePlayoutRunning() {}
void GroupInstanceReferenceImpl::emitJoinPayload(std::function<void(GroupJoinPayload const &)>) {}
void GroupInstanceReferenceImpl::setJoinResponsePayload(std::string const &) {}
void GroupInstanceReferenceImpl::removeSsrcs(std::vector<uint32_t>) {}
void GroupInstanceReferenceImpl::removeIncomingVideoSource(uint32_t) {}
void GroupInstanceReferenceImpl::setIsMuted(bool) {}
void GroupInstanceReferenceImpl::setIsNoiseSuppressionEnabled(bool) {}
void GroupInstanceReferenceImpl::setVideoCapture(std::shared_ptr<VideoCaptureInterface>) {}
void GroupInstanceReferenceImpl::setVideoSource(std::function<webrtc::scoped_refptr<webrtc::VideoTrackSourceInterface>()>) {}
void GroupInstanceReferenceImpl::setAudioOutputDevice(std::string) {}
void GroupInstanceReferenceImpl::setAudioInputDevice(std::string) {}
void GroupInstanceReferenceImpl::addExternalAudioSamples(std::vector<uint8_t> &&) {}
void GroupInstanceReferenceImpl::addOutgoingVideoOutput(std::weak_ptr<webrtc::VideoSinkInterface<webrtc::VideoFrame>>) {}
void GroupInstanceReferenceImpl::addIncomingVideoOutput(std::string const &, std::weak_ptr<webrtc::VideoSinkInterface<webrtc::VideoFrame>>) {}
void GroupInstanceReferenceImpl::setVolume(uint32_t, double) {}
void GroupInstanceReferenceImpl::setRequestedVideoChannels(std::vector<VideoChannelDescription> &&) {}
void GroupInstanceReferenceImpl::getStats(std::function<void(GroupInstanceStats)> completion) { if (completion) completion({}); }
void GroupInstanceReferenceImpl::internal_addCustomNetworkEvent(bool) {}

} // namespace tgcalls

// ---------- BroadcastAudio / BroadcastMedia (macOS-only upstream) ----------

namespace broadcast_audio {

class CoreDevice {};

int64_t defaultClockMicroseconds() {
	return 0;
}

void Core::setCaptionsEnabled(bool) {}
bool Core::takeCaptionAudio(CaptionAudioBlock &) { return false; }

Core::Core(Clock clock) : _clock(std::move(clock)) {}
Core::~Core() = default;

bool Core::enqueueSegment(
		int64_t,
		const ChannelSamples *,
		size_t) {
	return false;
}

bool Core::play(int64_t, int64_t, int32_t) {
	return false;
}

void Core::setActive(bool) {}
bool Core::isActive() const { return false; }
void Core::setVolume(uint32_t, float) {}
bool Core::reset() { return true; }
std::vector<Level> Core::takeLevels() { return {}; }
int64_t Core::nowUs() const { return 0; }

bool Core::render(int16_t *, size_t, size_t, uint32_t) {
	return false;
}

void Core::collect() {}
float Core::volume(uint32_t) const { return 0.f; }

} // namespace broadcast_audio

namespace broadcast_media {

std::optional<ListenerAudioInfo> readListenerAudioInfo(
		const uint8_t *,
		size_t) {
	return std::nullopt;
}

std::optional<DecodedListenerAudio> decodeListenerAudio(
		const uint8_t *,
		size_t) {
	return std::nullopt;
}

bool enqueueListenerAudio(
		broadcast_audio::Core &,
		int64_t,
		DecodedListenerAudio const &) {
	return false;
}

} // namespace broadcast_media
