#include "flutter_window.h"

#include <flutter/standard_method_codec.h>
#include <commdlg.h>
#include <shellapi.h>

#include <cwchar>
#include <optional>
#include <string>

#include "flutter/generated_plugin_registrant.h"

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  // Accept files dropped onto the window; they arrive on the method channel.
  ::DragAcceptFiles(GetHandle(), TRUE);

  // Channel for the window title and dropped files (Dart: DesktopWindowChannel).
  window_channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "zeron/window",
      &flutter::StandardMethodCodec::GetInstance());
  window_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
        if (call.method_name() == "setTitle") {
          const auto* title = std::get_if<std::string>(call.arguments());
          if (title == nullptr) {
            result->Error("bad_args", "setTitle needs a string");
            return;
          }
          std::wstring wide;
          if (!window_title_utf8_to_wide(*title, &wide)) {
            result->Error("bad_args", "setTitle is not valid UTF-8");
            return;
          }
          ::SetWindowTextW(GetHandle(), wide.c_str());
          result->Success();
          return;
        }
        if (call.method_name() == "chooseSavePath") {
          // Native Save dialog: returns the chosen path, or null when cancelled.
          std::wstring suggested = L"output.mp4";
          std::wstring extension = L"mp4";
          std::wstring label = L"Video";
          const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());
          auto read_string = [this, args](const char* key, std::wstring* out) {
            if (args == nullptr) return;
            const auto it = args->find(flutter::EncodableValue(key));
            if (it == args->end()) return;
            const auto* value = std::get_if<std::string>(&it->second);
            if (value == nullptr) return;
            std::wstring wide;
            if (window_title_utf8_to_wide(*value, &wide) && !wide.empty()) {
              *out = wide;
            }
          };
          read_string("fileName", &suggested);
          read_string("extension", &extension);
          read_string("label", &label);
          wchar_t file_buffer[MAX_PATH] = {0};
          wcsncpy_s(file_buffer, MAX_PATH, suggested.c_str(), _TRUNCATE);
          std::wstring filter = label + L" (*." + extension + L")";
          filter.push_back(L'\0');
          filter += L"*." + extension;
          filter.push_back(L'\0');
          filter.push_back(L'\0');
          OPENFILENAMEW dialog = {};
          dialog.lStructSize = sizeof(dialog);
          dialog.hwndOwner = GetHandle();
          dialog.lpstrFilter = filter.c_str();
          dialog.lpstrFile = file_buffer;
          dialog.nMaxFile = MAX_PATH;
          dialog.lpstrDefExt = extension.c_str();
          dialog.Flags = OFN_OVERWRITEPROMPT | OFN_PATHMUSTEXIST | OFN_NOCHANGEDIR;
          if (::GetSaveFileNameW(&dialog)) {
            const int bytes = ::WideCharToMultiByte(CP_UTF8, 0, file_buffer, -1,
                                                    nullptr, 0, nullptr, nullptr);
            std::string utf8;
            if (bytes > 1) {
              utf8.assign(static_cast<size_t>(bytes - 1), '\0');
              ::WideCharToMultiByte(CP_UTF8, 0, file_buffer, -1, utf8.data(),
                                    bytes, nullptr, nullptr);
            }
            result->Success(flutter::EncodableValue(utf8));
          } else {
            result->Success();
          }
          return;
        }
        result->NotImplemented();
      });

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  // Minimum window size for the desktop editor (logical pixels at 100% DPI).
  if (message == WM_GETMINMAXINFO) {
    auto* info = reinterpret_cast<MINMAXINFO*>(lparam);
    info->ptMinTrackSize.x = 1024;
    info->ptMinTrackSize.y = 640;
    return 0;
  }

  // Files dropped onto the window: forward their paths to Dart.
  if (message == WM_DROPFILES && window_channel_) {
    auto drop = reinterpret_cast<HDROP>(wparam);
    const UINT count = ::DragQueryFileW(drop, 0xFFFFFFFF, nullptr, 0);
    flutter::EncodableList files;
    for (UINT i = 0; i < count; ++i) {
      const UINT length = ::DragQueryFileW(drop, i, nullptr, 0);
      std::wstring path(length, L'\0');
      ::DragQueryFileW(drop, i, path.data(), length + 1);
      path.resize(length);
      const int bytes = ::WideCharToMultiByte(CP_UTF8, 0, path.c_str(), -1,
                                              nullptr, 0, nullptr, nullptr);
      if (bytes > 1) {
        std::string utf8(static_cast<size_t>(bytes - 1), '\0');
        ::WideCharToMultiByte(CP_UTF8, 0, path.c_str(), -1, utf8.data(), bytes,
                              nullptr, nullptr);
        files.push_back(flutter::EncodableValue(utf8));
      }
    }
    ::DragFinish(drop);
    window_channel_->InvokeMethod(
        "dropFiles", std::make_unique<flutter::EncodableValue>(files));
    return 0;
  }

  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}

bool FlutterWindow::window_title_utf8_to_wide(const std::string& input,
                                              std::wstring* output) {
  const int chars = ::MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS,
                                          input.c_str(), -1, nullptr, 0);
  if (chars <= 0) return false;
  output->assign(static_cast<size_t>(chars), L'\0');
  ::MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, input.c_str(), -1,
                        output->data(), chars);
  output->resize(static_cast<size_t>(chars - 1));
  return true;
}
