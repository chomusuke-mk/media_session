#include <gtest/gtest.h>

#include "media_session_plugin.h"

namespace media_session {
namespace test {

TEST(MediaSessionPlugin, ConstructsCleanly) {
  MediaSessionPlugin plugin;
  SUCCEED();
}

}  // namespace test
}  // namespace media_session
