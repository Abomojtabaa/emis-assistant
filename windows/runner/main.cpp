#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include <utility>

#include "flutter_window.h"
#include "utils.h"

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                    _In_ wchar_t *command_line, _In_ int show_command) {
  UNREFERENCED_PARAMETER(prev);
  UNREFERENCED_PARAMETER(command_line);
  UNREFERENCED_PARAMETER(show_command);

  // Attach to console when launched from a terminal for debugging.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize Flutter, so that it can load convert UTF-8 to UTF-16.
  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1280, 720);
  if (!window.Create(L"مساعد EMIS", origin, size)) {
    MessageBoxW(nullptr,
                L"تعذر إنشاء نافذة مساعد EMIS. راجع سجل تشغيل التطبيق.",
                L"مساعد EMIS", MB_OK | MB_ICONERROR);
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  // Do not wait for Flutter's first rendered frame to reveal the native
  // window. If Dart startup or a plugin stalls, the user must still see the
  // application window instead of an invisible taskbar process.
  const HWND window_handle = window.GetHandle();
  if (window_handle != nullptr) {
    ::ShowWindow(window_handle, SW_SHOWNORMAL);
    ::UpdateWindow(window_handle);
  }

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  return EXIT_SUCCESS;
}
