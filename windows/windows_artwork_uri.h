#ifndef FLUTTER_PLUGIN_MEDIA_SESSION_WINDOWS_ARTWORK_URI_H_
#define FLUTTER_PLUGIN_MEDIA_SESSION_WINDOWS_ARTWORK_URI_H_

#include <cstdint>
#include <optional>
#include <string>
#include <vector>

namespace media_session {

/// Classification of an artwork source ready for direct WinRT thumbnail binding
/// without any local loopback HTTP server.
enum class ArtworkSourceKind {
  /// No valid artwork payload available.
  kNone,
  /// Raw encoded image bytes resolved to WinRT `InMemoryRandomAccessStream`.
  kMemoryBytes,
  /// Local disk path or bundled Flutter asset resolved to WinRT `StorageFile`.
  kLocalFile,
  /// Remote HTTP/HTTPS URL passed directly to `RandomAccessStreamReference::CreateFromUri`.
  kRemoteUri,
};

/// Normalized artwork resolution payload consumed by `WindowsSmtcController`.
struct ResolvedArtworkSource {
  /// Resolved WinRT thumbnail transport kind.
  ArtworkSourceKind kind = ArtworkSourceKind::kNone;
  /// Resolved local Windows file path (`kLocalFile`) or remote URI (`kRemoteUri`).
  std::string path_or_uri;
  /// Raw image bytes when `kind == ArtworkSourceKind::kMemoryBytes`.
  std::vector<uint8_t> bytes;
};

/// Decodes `%XX` percent-encoded octets inside a URI segment or path string.
///
/// @param input Percent-encoded input string.
/// @return Decoded UTF-8 string with malformed sequences preserved literally.
std::string PercentDecode(const std::string& input);

/// Decodes an RFC 4648 base64 string (ignoring ASCII whitespace) into raw bytes.
///
/// @param encoded Base64 text payload.
/// @return Decoded bytes, or `std::nullopt` if `encoded` contains invalid data.
std::optional<std::vector<uint8_t>> DecodeBase64(const std::string& encoded);

/// Parses a `data:` URI (base64 or raw percent-encoded bytes) into binary data.
///
/// @param data_uri Raw `data:[mime][;base64],<payload>` URI.
/// @return Decoded payload bytes, or `std::nullopt` if malformed or empty.
std::optional<std::vector<uint8_t>> ParseDataUriBytes(
    const std::string& data_uri);

/// Normalizes a `file://` URI or local filesystem path into a Windows backslash
/// path suitable for `StorageFile::GetFileFromPathAsync`.
///
/// @param raw_path Input `file:///...` URI or filesystem path.
/// @return Normalized Windows path.
std::string NormalizeWindowsFilePath(const std::string& raw_path);

/// Resolves optional `artwork_uri`, `artwork_bytes`, and bundled
/// `flutter_assets_dir` into a normalized ``ResolvedArtworkSource`` ready for
/// direct WinRT stream/file/URI binding without HTTP loopback servers.
///
/// @param artwork_uri Optional URI or asset path passed from Dart.
/// @param artwork_bytes Optional encoded raw bytes passed from Dart.
/// @param flutter_assets_dir Application `data\flutter_assets` base directory.
/// @return Classified ``ResolvedArtworkSource``.
ResolvedArtworkSource ResolveArtworkSource(
    const std::optional<std::string>& artwork_uri,
    const std::optional<std::vector<uint8_t>>& artwork_bytes,
    const std::string& flutter_assets_dir);

/// Computes a deterministic cache key for `artwork_uri` or `artwork_bytes`
/// using an inline 64-bit FNV-1a hash for byte payloads.
///
/// @param artwork_uri Optional URI or asset path.
/// @param artwork_bytes Optional encoded raw bytes.
/// @return Stable cache key, or empty string when no artwork is provided.
std::string ComputeArtworkCacheKey(
    const std::optional<std::string>& artwork_uri,
    const std::optional<std::vector<uint8_t>>& artwork_bytes);

}  // namespace media_session

#endif  // FLUTTER_PLUGIN_MEDIA_SESSION_WINDOWS_ARTWORK_URI_H_
