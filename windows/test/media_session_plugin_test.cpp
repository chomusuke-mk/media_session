#include <gtest/gtest.h>

#include <cstdint>
#include <optional>
#include <string>
#include <vector>

#include "media_session_plugin.h"
#include "windows_artwork_uri.h"
#include "windows_media_logger.h"
#include "windows_smtc_logic.h"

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
  live.enabled_actions.insert(SmtcAction::kSeekBackward);
  EXPECT_EQ(MapPlaybackStatus(live), SmtcPlaybackStatus::kChanging);
  const SmtcCapabilities live_caps = ResolveCapabilities(live, 120000);
  EXPECT_FALSE(live_caps.seek);
  EXPECT_FALSE(live_caps.fast_forward);
  EXPECT_FALSE(live_caps.rewind);
  EXPECT_FALSE(BuildTimelineSnapshot(live, 120000, 105000).valid);
  EXPECT_EQ(ClampSeekPositionMs(-500, 120000), 0);
  EXPECT_EQ(ClampSeekPositionMs(250000, 120000), 120000);
}

}  // namespace test
}  // namespace media_session
