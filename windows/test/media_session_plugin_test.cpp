#include <gtest/gtest.h>

#ifdef _WIN32
#ifndef NOMINMAX
#define NOMINMAX
#endif
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include <windows.h>
#endif

#include <atomic>
#include <chrono>
#include <cstdint>
#include <limits>
#include <memory>
#include <optional>
#include <string>
#include <thread>
#include <vector>

#include "media_session_plugin.h"
#include "windows_artwork_uri.h"
#include "windows_media_logger.h"
#include "windows_smtc_controller.h"
#include "windows_smtc_logic.h"
#include "windows_ui_task_queue.h"

namespace media_session {
namespace test {

TEST(MediaSessionPlugin, ConstructsCleanly) {
  MediaSessionPlugin plugin;
  SUCCEED();
}

TEST(WindowsMediaLoggerTest, FiltersByThresholdAndSkipsDisabledClosures) {
  WindowsMediaLogger logger;
  logger.SetLevel(NativeLogLevel::kWarning);

  int debug_calls = 0;
  std::vector<std::pair<NativeLogLevel, std::string>> records;
  logger.SetDartForwarder(
      [&records](NativeLogLevel level, const std::string&,
                 const std::string& message) {
        records.emplace_back(level, message);
      });

  logger.Debug("smtc", [&debug_calls]() {
    ++debug_calls;
    return std::string("ignored");
  });
  logger.Warning("smtc", []() { return std::string("warn-msg"); });
  logger.Error("smtc", []() { return std::string("err-msg"); });

  EXPECT_EQ(debug_calls, 0);
  EXPECT_FALSE(logger.IsEnabled(NativeLogLevel::kDebug));
  EXPECT_TRUE(logger.IsEnabled(NativeLogLevel::kWarning));
  ASSERT_EQ(records.size(), 2u);
  EXPECT_EQ(records[0].first, NativeLogLevel::kWarning);
  EXPECT_EQ(records[0].second, "warn-msg");
  EXPECT_EQ(records[1].first, NativeLogLevel::kError);
  EXPECT_EQ(records[1].second, "err-msg");
}

TEST(WindowsArtworkUriTest, ResolvesFilesAssetsRemoteUrisDataAndBytes) {
  const std::string assets_dir = "C:\\app\\data\\flutter_assets";

  // Remote URL
  const auto remote = ResolveArtworkSource(
      std::string("https://cdn.example.com/cover.jpg"), std::nullopt,
      assets_dir);
  EXPECT_EQ(remote.kind, ArtworkSourceKind::kRemoteUri);
  EXPECT_EQ(remote.path_or_uri, "https://cdn.example.com/cover.jpg");

  // file:// URI with Windows drive and percent encoding
  const auto file_uri = ResolveArtworkSource(
      std::string("file:///D:/My%20Music/cover.png"), std::nullopt, assets_dir);
  EXPECT_EQ(file_uri.kind, ArtworkSourceKind::kLocalFile);
  EXPECT_EQ(file_uri.path_or_uri, "D:\\My Music\\cover.png");

  // Flutter asset:// and package: paths
  const auto asset = ResolveArtworkSource(
      std::string("asset://assets/art/cover.webp"), std::nullopt, assets_dir);
  EXPECT_EQ(asset.kind, ArtworkSourceKind::kLocalFile);
  EXPECT_EQ(asset.path_or_uri, "C:\\app\\data\\flutter_assets\\assets\\art\\cover.webp");

  const auto pkg_asset = ResolveArtworkSource(
      std::string("package:demo_pkg/art/icon.png"), std::nullopt, assets_dir);
  EXPECT_EQ(pkg_asset.kind, ArtworkSourceKind::kLocalFile);
  EXPECT_EQ(pkg_asset.path_or_uri,
            "C:\\app\\data\\flutter_assets\\packages\\demo_pkg\\art\\icon.png");

  // Embedded data:base64 image payload (decoded directly without HTTP server)
  const auto data_uri = ResolveArtworkSource(
      std::string("data:image/png;base64,AQIDBA=="), std::nullopt, assets_dir);
  EXPECT_EQ(data_uri.kind, ArtworkSourceKind::kMemoryBytes);
  EXPECT_EQ(data_uri.bytes, (std::vector<uint8_t>{1, 2, 3, 4}));

  // Explicit byte buffer overrides URI cleanly and generates stable FNV-1a key
  const std::vector<uint8_t> raw_bytes{0x89, 0x50, 0x4E, 0x47};
  const auto mem = ResolveArtworkSource(
      std::string("https://example.com/ignored.png"), raw_bytes, assets_dir);
  EXPECT_EQ(mem.kind, ArtworkSourceKind::kMemoryBytes);
  EXPECT_EQ(mem.bytes, raw_bytes);

  const std::string key_a = ComputeArtworkCacheKey(std::nullopt, raw_bytes);
  const std::string key_b = ComputeArtworkCacheKey(
      std::nullopt, std::vector<uint8_t>{0x89, 0x50, 0x4E, 0x48});
  EXPECT_FALSE(key_a.empty());
  EXPECT_NE(key_a, key_b);
}

TEST(WindowsSmtcLogicTest, ExtrapolatesClampsMapsCapabilitiesAndTimeline) {
  SmtcStateInput playing;
  playing.playing = true;
  playing.processing_state = SmtcProcessingState::kReady;
  playing.position_ms = 10000;
  playing.speed = 2.0;
  playing.update_time_ms = 100000;
  playing.can_go_next = true;
  playing.enabled_actions = {
      SmtcAction::kPause,
      SmtcAction::kSeek,
      SmtcAction::kSkipToNext,
      SmtcAction::kToggleLike,  // Ignored gracefully on SMTC
      SmtcAction::kSeekForward,
  };

  EXPECT_EQ(ExtrapolatePositionMs(playing, 120000, 105000), 20000);
  EXPECT_EQ(ExtrapolatePositionMs(playing, 25000, 120000), 25000);
  EXPECT_EQ(MapPlaybackStatus(playing), SmtcPlaybackStatus::kPlaying);

  const SmtcCapabilities caps = ResolveCapabilities(playing, 120000);
  EXPECT_FALSE(caps.play);
  EXPECT_TRUE(caps.pause);
  EXPECT_TRUE(caps.next);
  EXPECT_FALSE(caps.previous);
  EXPECT_TRUE(caps.fast_forward);
  EXPECT_FALSE(caps.rewind);
  EXPECT_TRUE(caps.seek);

  // Blocked navigation disables next even when kSkipToNext is listed.
  SmtcStateInput blocked_next = playing;
  blocked_next.can_go_next = false;
  EXPECT_FALSE(ResolveCapabilities(blocked_next, 120000).next);

  const SmtcTimelineSnapshot timeline =
      BuildTimelineSnapshot(playing, 120000, 105000);
  EXPECT_TRUE(timeline.valid);
  EXPECT_EQ(timeline.start_ms, 0);
  EXPECT_EQ(timeline.end_ms, 120000);
  EXPECT_EQ(timeline.position_ms, 20000);
  EXPECT_EQ(timeline.min_seek_ms, 0);
  EXPECT_EQ(timeline.max_seek_ms, 120000);

  // Live stream disables seek, seek steps, and timeline.
  SmtcStateInput live = playing;
  live.is_live = true;
  live.processing_state = SmtcProcessingState::kBuffering;
  live.playing = false;
  live.enabled_actions.push_back(SmtcAction::kSeekBackward);
  EXPECT_EQ(MapPlaybackStatus(live), SmtcPlaybackStatus::kChanging);
  const SmtcCapabilities live_caps = ResolveCapabilities(live, 120000);
  EXPECT_FALSE(live_caps.seek);
  EXPECT_FALSE(live_caps.fast_forward);
  EXPECT_FALSE(live_caps.rewind);
  EXPECT_FALSE(BuildTimelineSnapshot(live, 120000, 105000).valid);
  EXPECT_EQ(ClampSeekPositionMs(-500, 120000), 0);
  EXPECT_EQ(ClampSeekPositionMs(250000, 120000), 120000);
}

TEST(WindowsSmtcLogicTest, ResolvesEnabledStateAndPositivePlaybackRate) {
  SmtcStateInput state;
  state.playing = false;
  state.processing_state = SmtcProcessingState::kIdle;
  EXPECT_FALSE(ResolveSmtcEnabled(state, false));
  EXPECT_FALSE(ResolveSmtcEnabled(state, true));

  state.processing_state = SmtcProcessingState::kReady;
  EXPECT_FALSE(ResolveSmtcEnabled(state, false));
  EXPECT_TRUE(ResolveSmtcEnabled(state, true));

  state.playing = true;
  EXPECT_TRUE(ResolveSmtcEnabled(state, false));
  EXPECT_TRUE(ResolveSmtcEnabled(state, true));

  state.playing = false;
  state.processing_state = SmtcProcessingState::kError;
  EXPECT_FALSE(ResolveSmtcEnabled(state, true));

  state.speed = 1.5;
  EXPECT_DOUBLE_EQ(ResolveSmtcPlaybackRate(state), 1.5);
  state.speed = 0.0;
  EXPECT_DOUBLE_EQ(ResolveSmtcPlaybackRate(state), 1.0);
  state.speed = -0.5;
  EXPECT_DOUBLE_EQ(ResolveSmtcPlaybackRate(state), 1.0);
  state.speed = std::numeric_limits<double>::quiet_NaN();
  EXPECT_DOUBLE_EQ(ResolveSmtcPlaybackRate(state), 1.0);
  state.speed = std::numeric_limits<double>::infinity();
  EXPECT_DOUBLE_EQ(ResolveSmtcPlaybackRate(state), 1.0);
}

TEST(WindowsUiTaskQueueTest, DispatchesCrossThreadTasksOnUiThreadInOrder) {
  WindowsUiTaskQueue queue;
  ASSERT_TRUE(queue.InitializeOnCurrentThread());
  EXPECT_TRUE(queue.IsInitialized());

#ifdef _WIN32
  const DWORD ui_thread_id = ::GetCurrentThreadId();
  std::vector<int> executed_order;
  std::atomic<int> wrong_thread_count{0};

  std::thread worker([&]() {
    const DWORD worker_thread_id = ::GetCurrentThreadId();
    EXPECT_NE(worker_thread_id, ui_thread_id);
    for (int i = 1; i <= 5; ++i) {
      queue.Post([&, i]() {
        if (::GetCurrentThreadId() != ui_thread_id) {
          ++wrong_thread_count;
        }
        executed_order.push_back(i);
      });
    }
  });
  worker.join();

  const auto deadline =
      std::chrono::steady_clock::now() + std::chrono::seconds(2);
  while (executed_order.size() < 5u &&
         std::chrono::steady_clock::now() < deadline) {
    MSG msg{};
    while (::PeekMessageW(&msg, nullptr, 0, 0, PM_REMOVE)) {
      ::TranslateMessage(&msg);
      ::DispatchMessageW(&msg);
    }
    if (executed_order.size() < 5u) {
      ::Sleep(5);
    }
  }

  EXPECT_EQ(wrong_thread_count.load(), 0);
  EXPECT_EQ(executed_order, (std::vector<int>{1, 2, 3, 4, 5}));

  queue.Dispose();
  EXPECT_FALSE(queue.IsInitialized());

  bool ran_after_dispose = false;
  queue.Post([&ran_after_dispose]() { ran_after_dispose = true; });
  MSG msg{};
  while (::PeekMessageW(&msg, nullptr, 0, 0, PM_REMOVE)) {
    ::TranslateMessage(&msg);
    ::DispatchMessageW(&msg);
  }
  EXPECT_FALSE(ran_after_dispose);
#else
  int executed = 0;
  queue.Post([&executed]() { ++executed; });
  queue.Drain();
  EXPECT_EQ(executed, 1);
  queue.Dispose();
  EXPECT_FALSE(queue.IsInitialized());
#endif
}

class RecordingBinaryMessenger final : public ::flutter::BinaryMessenger {
 public:
  void Send(
      const std::string& channel,
      const uint8_t*,
      size_t,
      ::flutter::BinaryReply reply) const override {
    sent_channels.push_back(channel);
    if (reply) {
      auto empty_ok = MediaSessionFlutterApi::GetCodec().EncodeMessage(
          ::flutter::EncodableValue(::flutter::EncodableList{}));
      if (empty_ok) {
        reply(empty_ok->data(), empty_ok->size());
      }
    }
  }

  void SetMessageHandler(
      const std::string&,
      ::flutter::BinaryMessageHandler) override {}

  mutable std::vector<std::string> sent_channels;
};

TEST(MediaSessionPlugin, StandaloneLifecycleAndControllerRoundTrip) {
  MediaSessionPlugin plugin;
  const WireAudioFocusConfig focus_cfg(
      WireAudioFocusCategory::kMusic,
      WireAudioFocusDuckBehavior::kDuckOthers, true, true);
  const WireSessionConfig session_cfg(
      "test.channel", "Test Channel", false, 512, focus_cfg,
      WireLogLevel::kInfo);
  const WireMediaItem item("track-1", "Sample Title");
  const ::flutter::EncodableList empty_actions;
  const WirePlaybackState state(
      true, WireProcessingState::kReady, 1000, 1.0, 10000, false, false, false,
      WireRepeatMode::kOff, false, empty_actions, empty_actions, empty_actions,
      true, false);

  EXPECT_FALSE(plugin.Initialize(session_cfg).has_value());
  EXPECT_FALSE(plugin.SetLogLevel(WireLogLevel::kDebug).has_value());
  EXPECT_FALSE(plugin.UpdateItem(&item).has_value());
  EXPECT_FALSE(plugin.UpdatePlaybackState(state).has_value());
  const auto focus_res = plugin.RequestAudioFocus();
  ASSERT_FALSE(focus_res.has_error());
  EXPECT_TRUE(focus_res.value());
  EXPECT_FALSE(plugin.AbandonAudioFocus().has_value());
  EXPECT_FALSE(plugin.UpdateItem(nullptr).has_value());
  EXPECT_FALSE(plugin.DisposeSession().has_value());

  RecordingBinaryMessenger messenger;
  WindowsUiTaskQueue ui_queue;
  ASSERT_TRUE(ui_queue.InitializeOnCurrentThread());
  auto controller = std::make_shared<WindowsSmtcController>(
      &messenger,
      [&ui_queue](std::function<void()> task) { ui_queue.Post(std::move(task)); },
      "");
  controller->AttachLoggerForwarder();
  controller->Initialize(session_cfg);

  const std::vector<uint8_t> png_1x1 = {
      0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D,
      0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
      0x08, 0x02, 0x00, 0x00, 0x00, 0x90, 0x77, 0x53, 0xDE, 0x00, 0x00, 0x00,
      0x0C, 0x49, 0x44, 0x41, 0x54, 0x08, 0xD7, 0x63, 0xF8, 0xCF, 0xC0, 0x00,
      0x00, 0x03, 0x01, 0x01, 0x00, 0x18, 0xDD, 0x8D, 0xB0, 0x00, 0x00, 0x00,
      0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82};
  const int64_t duration_ms = 18000;
  const std::string subtitle = "Test Artist";
  const std::string mime = "image/png";
  const WireMediaItem rich_item("track-png", "PNG Title", &subtitle,
                                &duration_ms, nullptr, &png_1x1, &mime);
  controller->UpdateItem(&rich_item);
  controller->UpdatePlaybackState(state);

#ifdef _WIN32
  const auto deadline =
      std::chrono::steady_clock::now() + std::chrono::milliseconds(500);
  while (messenger.sent_channels.empty() &&
         std::chrono::steady_clock::now() < deadline) {
    MSG msg{};
    while (::PeekMessageW(&msg, nullptr, 0, 0, PM_REMOVE)) {
      ::TranslateMessage(&msg);
      ::DispatchMessageW(&msg);
    }
    ::Sleep(5);
  }
#endif
  EXPECT_FALSE(messenger.sent_channels.empty());

  controller->DisposeSession();
  messenger.sent_channels.clear();
  controller->Initialize(session_cfg);
#ifdef _WIN32
  {
    MSG msg{};
    while (::PeekMessageW(&msg, nullptr, 0, 0, PM_REMOVE)) {
      ::TranslateMessage(&msg);
      ::DispatchMessageW(&msg);
    }
  }
#endif
  EXPECT_FALSE(messenger.sent_channels.empty());

  controller->DisposeSession();
  controller.reset();
  ui_queue.Dispose();
}

}  // namespace test
}  // namespace media_session
