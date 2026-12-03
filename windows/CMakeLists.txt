# The Flutter tooling requires that developers have a version of Visual Studio
# installed that includes CMake 3.14 or later. You should not increase this
# version, as doing so will cause the plugin to fail to compile for some
# customers of the plugin.
cmake_minimum_required(VERSION 3.14)

# Project-level configuration.
set(PROJECT_NAME "media_session")
project(${PROJECT_NAME} LANGUAGES CXX)

# Explicitly opt in to modern CMake behaviors to avoid warnings with recent
# versions of CMake.
cmake_policy(VERSION 3.14...3.25)

# This value is used when generating builds using this plugin, so it must
# not be changed.
set(PLUGIN_NAME "media_session_plugin")

# Configures C++20 and MSVC C++/WinRT compiler settings cleanly, enabling
# standard <coroutine> support, exceptions (_HAS_EXCEPTIONS=1 + /EHsc), and
# guarding against min/max macros.
function(media_session_configure_target TARGET)
  target_compile_features(${TARGET} PRIVATE cxx_std_20)
  if(MSVC)
    target_compile_options(${TARGET} PRIVATE /W4 /WX /wd4100 /EHsc /bigobj)
    target_compile_definitions(${TARGET} PRIVATE
      _HAS_EXCEPTIONS=1
      NOMINMAX
      WIN32_LEAN_AND_MEAN
      "$<$<CONFIG:Debug>:_DEBUG>"
    )
  endif()
endfunction()

# Portable and native WinRT sources compiled into both plugin DLL and tests.
list(APPEND PLUGIN_SOURCES
  "media_session_plugin.cpp"
  "media_session_plugin.h"
  "messages.g.cpp"
  "messages.g.h"
  "windows_artwork_uri.cpp"
  "windows_artwork_uri.h"
  "windows_media_logger.cpp"
  "windows_media_logger.h"
  "windows_smtc_controller.cpp"
  "windows_smtc_controller.h"
  "windows_smtc_logic.cpp"
  "windows_smtc_logic.h"
  "windows_ui_task_queue.cpp"
  "windows_ui_task_queue.h"
)

# Define the plugin library target. Its name must not be changed (see comment
# on PLUGIN_NAME above).
add_library(${PLUGIN_NAME} SHARED
  "include/media_session/media_session_plugin_c_api.h"
  "media_session_plugin_c_api.cpp"
  ${PLUGIN_SOURCES}
)

media_session_configure_target(${PLUGIN_NAME})

# Symbols are hidden by default to reduce the chance of accidental conflicts
# between plugins. This should not be removed; any symbols that should be
# exported should be explicitly exported with the FLUTTER_PLUGIN_EXPORT macro.
set_target_properties(${PLUGIN_NAME} PROPERTIES
  CXX_VISIBILITY_PRESET hidden)
target_compile_definitions(${PLUGIN_NAME} PRIVATE FLUTTER_PLUGIN_IMPL)

# Source include directories and library dependencies.
target_include_directories(${PLUGIN_NAME} INTERFACE
  "${CMAKE_CURRENT_SOURCE_DIR}/include")
target_link_libraries(${PLUGIN_NAME} PRIVATE
  flutter
  flutter_wrapper_plugin
)
if(WIN32)
  target_link_libraries(${PLUGIN_NAME} PRIVATE user32 ole32 windowsapp)
endif()

# List of absolute paths to libraries that should be bundled with the plugin.
set(media_session_bundled_libraries
  ""
  PARENT_SCOPE
)

# === Tests ===
# These unit tests can be run from a terminal after building the example, or
# from Visual Studio after opening the generated solution file.

if (include_${PROJECT_NAME}_tests)
set(TEST_RUNNER "${PROJECT_NAME}_test")
enable_testing()

include(FetchContent)
if(CMAKE_VERSION VERSION_GREATER_EQUAL "3.24")
  FetchContent_Declare(
    googletest
    URL https://github.com/google/googletest/archive/refs/tags/v1.17.0.zip
    DOWNLOAD_EXTRACT_TIMESTAMP TRUE
  )
else()
  FetchContent_Declare(
    googletest
    URL https://github.com/google/googletest/archive/refs/tags/v1.17.0.zip
  )
endif()
set(gtest_force_shared_crt ON CACHE BOOL "" FORCE)
set(INSTALL_GTEST OFF CACHE BOOL "Disable installation of googletest" FORCE)
FetchContent_MakeAvailable(googletest)

add_executable(${TEST_RUNNER}
  test/media_session_plugin_test.cpp
  ${PLUGIN_SOURCES}
)
media_session_configure_target(${TEST_RUNNER})
target_include_directories(${TEST_RUNNER} PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}")
target_link_libraries(${TEST_RUNNER} PRIVATE flutter_wrapper_plugin)
target_link_libraries(${TEST_RUNNER} PRIVATE gtest_main gmock)
if(WIN32)
  target_link_libraries(${TEST_RUNNER} PRIVATE user32 ole32 windowsapp)
endif()
add_custom_command(TARGET ${TEST_RUNNER} POST_BUILD
  COMMAND ${CMAKE_COMMAND} -E copy_if_different
  "${FLUTTER_LIBRARY}" $<TARGET_FILE_DIR:${TEST_RUNNER}>
)

include(GoogleTest)
gtest_discover_tests(${TEST_RUNNER})
endif()
