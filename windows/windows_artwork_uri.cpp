#include "windows_artwork_uri.h"

#include <algorithm>
#include <cctype>
#include <cstdio>

namespace media_session {
namespace {

std::string TrimWhitespace(const std::string& value) {
  size_t start = 0;
  while (start < value.size() &&
         std::isspace(static_cast<unsigned char>(value[start]))) {
    ++start;
  }
  size_t end = value.size();
  while (end > start &&
         std::isspace(static_cast<unsigned char>(value[end - 1]))) {
    --end;
  }
  return value.substr(start, end - start);
}

bool StartsWithCaseInsensitive(
    const std::string& value,
    const std::string& prefix) {
  if (value.size() < prefix.size()) {
    return false;
  }
  for (size_t i = 0; i < prefix.size(); ++i) {
    if (std::tolower(static_cast<unsigned char>(value[i])) !=
        std::tolower(static_cast<unsigned char>(prefix[i]))) {
      return false;
    }
  }
  return true;
}

bool EndsWithCaseInsensitive(
    const std::string& value,
    const std::string& suffix) {
  if (value.size() < suffix.size()) {
    return false;
  }
  const size_t offset = value.size() - suffix.size();
  for (size_t i = 0; i < suffix.size(); ++i) {
    if (std::tolower(static_cast<unsigned char>(value[offset + i])) !=
        std::tolower(static_cast<unsigned char>(suffix[i]))) {
      return false;
    }
  }
  return true;
}

int HexDigitValue(char ch) {
  if (ch >= '0' && ch <= '9') return ch - '0';
  if (ch >= 'a' && ch <= 'f') return ch - 'a' + 10;
  if (ch >= 'A' && ch <= 'F') return ch - 'A' + 10;
  return -1;
}

std::string JoinWindowsPath(const std::string& base, const std::string& child) {
  if (base.empty()) {
    return child;
  }
  std::string normalized_base = base;
  std::replace(normalized_base.begin(), normalized_base.end(), '/', '\\');
  while (!normalized_base.empty() && normalized_base.back() == '\\') {
    normalized_base.pop_back();
  }

  std::string normalized_child = child;
  std::replace(normalized_child.begin(), normalized_child.end(), '/', '\\');
  size_t leading = 0;
  while (leading < normalized_child.size() &&
         normalized_child[leading] == '\\') {
    ++leading;
  }
  normalized_child = normalized_child.substr(leading);
  if (normalized_child.empty()) {
    return normalized_base;
  }
  return normalized_base + "\\" + normalized_child;
}

bool IsWindowsDrivePath(const std::string& path) {
  return path.size() >= 3 &&
         std::isalpha(static_cast<unsigned char>(path[0])) && path[1] == ':' &&
         (path[2] == '\\' || path[2] == '/');
}

std::string Fnv1a64Hex(const std::vector<uint8_t>& bytes) {
  uint64_t hash = 0xcbf29ce484222325ULL;
  constexpr uint64_t kPrime = 0x100000001b3ULL;
  for (const uint8_t b : bytes) {
    hash ^= static_cast<uint64_t>(b);
    hash *= kPrime;
  }
  char buffer[17] = {};
  std::snprintf(buffer, sizeof(buffer), "%016llx",
                static_cast<unsigned long long>(hash));
  return std::string(buffer);
}

int Base64CharValue(unsigned char ch) {
  if (ch >= 'A' && ch <= 'Z') return ch - 'A';
  if (ch >= 'a' && ch <= 'z') return (ch - 'a') + 26;
  if (ch >= '0' && ch <= '9') return (ch - '0') + 52;
  if (ch == '+' || ch == '-') return 62;
  if (ch == '/' || ch == '_') return 63;
  return -1;
}

}  // namespace

std::string PercentDecode(const std::string& input) {
  std::string out;
  out.reserve(input.size());
  for (size_t i = 0; i < input.size(); ++i) {
    if (input[i] == '%' && i + 2 < input.size()) {
      const int hi = HexDigitValue(input[i + 1]);
      const int lo = HexDigitValue(input[i + 2]);
      if (hi >= 0 && lo >= 0) {
        out.push_back(static_cast<char>((hi << 4) | lo));
        i += 2;
        continue;
      }
    }
    out.push_back(input[i]);
  }
  return out;
}

std::optional<std::vector<uint8_t>> DecodeBase64(const std::string& encoded) {
  std::vector<uint8_t> decoded;
  decoded.reserve((encoded.size() * 3) / 4);

  uint32_t accumulator = 0;
  int bits = 0;
  bool seen_padding = false;

  for (const unsigned char ch : encoded) {
    if (std::isspace(ch)) {
      continue;
    }
    if (ch == '=') {
      seen_padding = true;
      continue;
    }
    if (seen_padding) {
      return std::nullopt;
    }
    const int val = Base64CharValue(ch);
    if (val < 0) {
      return std::nullopt;
    }
    accumulator = (accumulator << 6) | static_cast<uint32_t>(val);
    bits += 6;
    if (bits >= 8) {
      bits -= 8;
      decoded.push_back(static_cast<uint8_t>((accumulator >> bits) & 0xFFU));
    }
  }

  return decoded;
}

std::optional<std::vector<uint8_t>> ParseDataUriBytes(
    const std::string& data_uri) {
  if (!StartsWithCaseInsensitive(data_uri, "data:")) {
    return std::nullopt;
  }
  const size_t comma = data_uri.find(',');
  if (comma == std::string::npos || comma + 1 >= data_uri.size()) {
    return std::nullopt;
  }

  const std::string header = data_uri.substr(5, comma - 5);
  const std::string payload = data_uri.substr(comma + 1);
  if (EndsWithCaseInsensitive(header, ";base64")) {
    auto bytes = DecodeBase64(payload);
    if (!bytes.has_value() || bytes->empty()) {
      return std::nullopt;
    }
    return bytes;
  }

  const std::string raw = PercentDecode(payload);
  if (raw.empty()) {
    return std::nullopt;
  }
  return std::vector<uint8_t>(raw.begin(), raw.end());
}

std::string NormalizeWindowsFilePath(const std::string& raw_path) {
  std::string path = TrimWhitespace(raw_path);
  if (StartsWithCaseInsensitive(path, "file://")) {
    std::string remainder = path.substr(7);
    if (StartsWithCaseInsensitive(remainder, "localhost/")) {
      remainder = remainder.substr(10);
    } else if (!remainder.empty() && remainder[0] != '/') {
      // Preserve UNC host path form: file://server/share -> \\server\share
      remainder = PercentDecode(remainder);
      std::replace(remainder.begin(), remainder.end(), '/', '\\');
      return "\\\\" + remainder;
    }
    path = PercentDecode(remainder);
    if (path.size() >= 3 && path[0] == '/' &&
        std::isalpha(static_cast<unsigned char>(path[1])) && path[2] == ':') {
      path.erase(0, 1);
    }
  } else {
    if (path.size() >= 3 && path[0] == '/' &&
        std::isalpha(static_cast<unsigned char>(path[1])) && path[2] == ':') {
      path.erase(0, 1);
    }
  }

  std::replace(path.begin(), path.end(), '/', '\\');
  return path;
}

ResolvedArtworkSource ResolveArtworkSource(
    const std::optional<std::string>& artwork_uri,
    const std::optional<std::vector<uint8_t>>& artwork_bytes,
    const std::string& flutter_assets_dir) {
  if (artwork_bytes.has_value() && !artwork_bytes->empty()) {
    ResolvedArtworkSource resolved;
    resolved.kind = ArtworkSourceKind::kMemoryBytes;
    resolved.bytes = *artwork_bytes;
    return resolved;
  }

  if (!artwork_uri.has_value()) {
    return {};
  }
  const std::string trimmed = TrimWhitespace(*artwork_uri);
  if (trimmed.empty()) {
    return {};
  }

  if (StartsWithCaseInsensitive(trimmed, "http://") ||
      StartsWithCaseInsensitive(trimmed, "https://")) {
    ResolvedArtworkSource resolved;
    resolved.kind = ArtworkSourceKind::kRemoteUri;
    resolved.path_or_uri = trimmed;
    return resolved;
  }

  if (StartsWithCaseInsensitive(trimmed, "data:")) {
    const auto bytes = ParseDataUriBytes(trimmed);
    if (!bytes.has_value() || bytes->empty()) {
      return {};
    }
    ResolvedArtworkSource resolved;
    resolved.kind = ArtworkSourceKind::kMemoryBytes;
    resolved.bytes = *bytes;
    return resolved;
  }

  if (StartsWithCaseInsensitive(trimmed, "file://")) {
    ResolvedArtworkSource resolved;
    resolved.kind = ArtworkSourceKind::kLocalFile;
    resolved.path_or_uri = NormalizeWindowsFilePath(trimmed);
    return resolved;
  }

  if (StartsWithCaseInsensitive(trimmed, "asset://")) {
    const std::string rel = PercentDecode(trimmed.substr(8));
    ResolvedArtworkSource resolved;
    resolved.kind = ArtworkSourceKind::kLocalFile;
    resolved.path_or_uri =
        JoinWindowsPath(flutter_assets_dir, rel);
    return resolved;
  }

  if (StartsWithCaseInsensitive(trimmed, "package:")) {
    const std::string rel =
        std::string("packages/") + PercentDecode(trimmed.substr(8));
    ResolvedArtworkSource resolved;
    resolved.kind = ArtworkSourceKind::kLocalFile;
    resolved.path_or_uri = JoinWindowsPath(flutter_assets_dir, rel);
    return resolved;
  }

  if (IsWindowsDrivePath(trimmed) || trimmed.rfind("\\\\", 0) == 0 ||
      trimmed.front() == '/') {
    ResolvedArtworkSource resolved;
    resolved.kind = ArtworkSourceKind::kLocalFile;
    resolved.path_or_uri = NormalizeWindowsFilePath(trimmed);
    return resolved;
  }

  ResolvedArtworkSource resolved;
  resolved.kind = ArtworkSourceKind::kLocalFile;
  resolved.path_or_uri = flutter_assets_dir.empty()
                             ? NormalizeWindowsFilePath(trimmed)
                             : JoinWindowsPath(flutter_assets_dir, trimmed);
  return resolved;
}

std::string ComputeArtworkCacheKey(
    const std::optional<std::string>& artwork_uri,
    const std::optional<std::vector<uint8_t>>& artwork_bytes) {
  if (artwork_bytes.has_value() && !artwork_bytes->empty()) {
    return "bytes:" + std::to_string(artwork_bytes->size()) + ":" +
           Fnv1a64Hex(*artwork_bytes);
  }
  if (artwork_uri.has_value()) {
    const std::string trimmed = TrimWhitespace(*artwork_uri);
    if (!trimmed.empty()) {
      return "uri:" + trimmed;
    }
  }
  return std::string();
}

}  // namespace media_session
