cmake_minimum_required(VERSION 3.14)
project(runner LANGUAGES CXX)

# Define the application target. Keep the existing EMIS Windows runner sources.
add_executable(${BINARY_NAME} WIN32
  "flutter_window.cpp"
  "main.cpp"
  "runner.exe.manifest"
  "utils.cpp"
  "win32_window.cpp"
  "${FLUTTER_MANAGED_DIR}/generated_plugin_registrant.cc"
)

# Apply the standard set of build settings.
apply_standard_settings(${BINARY_NAME})

# Add preprocessor definitions for the application.
target_compile_definitions(${BINARY_NAME} PRIVATE "NOMINMAX")

# Add dependency libraries and include directories.
target_link_libraries(${BINARY_NAME} PRIVATE flutter flutter_wrapper_app)
target_link_libraries(${BINARY_NAME} PRIVATE
  "dwmapi.lib"
  "ole32.lib"
  "shell32.lib"
)
target_include_directories(${BINARY_NAME} PRIVATE "${CMAKE_SOURCE_DIR}")

# The Flutter 3.47 toolchain generates and builds plugin targets through
# flutter/generated_plugins.cmake and flutter_assemble.
add_dependencies(${BINARY_NAME} flutter_assemble)
