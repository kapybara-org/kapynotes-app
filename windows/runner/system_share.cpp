#include "system_share.h"

#include <windows.h>
#include <unknwn.h>
#include <shobjidl_core.h>

#include <memory>
#include <optional>
#include <string>
#include <variant>

#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <winrt/Windows.ApplicationModel.DataTransfer.h>
#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Storage.h>

namespace {

using flutter::EncodableMap;
using flutter::EncodableValue;
using winrt::Windows::ApplicationModel::DataTransfer::DataRequestDeferral;
using winrt::Windows::ApplicationModel::DataTransfer::DataRequestedEventArgs;
using winrt::Windows::ApplicationModel::DataTransfer::DataTransferManager;
using winrt::Windows::Foundation::AsyncStatus;
using winrt::Windows::Foundation::IAsyncOperation;
using winrt::Windows::Storage::IStorageItem;
using winrt::Windows::Storage::StorageFile;

constexpr char kChannelName[] = "kapynotes/system_share";

// What Windows shows above the list of apps when the caller gave no subject.
constexpr wchar_t kDefaultTitle[] = L"Kapy Notes";

const std::string* StringArgument(const EncodableMap& arguments,
                                  const char* key) {
  const auto entry = arguments.find(EncodableValue(key));
  if (entry == arguments.end()) {
    return nullptr;
  }
  return std::get_if<std::string>(&entry->second);
}

// What one press of "Other apps…" hands over: text, or the file at a path.
struct Offer {
  winrt::hstring title;
  std::optional<winrt::hstring> text;
  std::optional<winrt::hstring> path;
};

// The window's DataTransferManager, which Windows asks for the data once the
// Share window opens. Its DataRequested handler is added for each request
// and taken off again as soon as it has answered, so a later share never
// hands over an earlier one's note.
class SystemShare {
 public:
  explicit SystemShare(HWND window) : window_(window) {}

  ~SystemShare() { Revoke(); }

  // Opens the Share window. Nothing once it is up, since Windows doesn't say
  // which app was picked, or whether any was; the HRESULT when it couldn't.
  std::optional<winrt::hresult> Show(Offer offer) {
    Revoke();
    try {
      auto interop = winrt::get_activation_factory<
          DataTransferManager, IDataTransferManagerInterop>();
      DataTransferManager manager{nullptr};
      winrt::check_hresult(interop->GetForWindow(
          window_, winrt::guid_of<DataTransferManager>(),
          winrt::put_abi(manager)));
      manager_ = manager;
      token_ = manager.DataRequested(
          [this, offer](DataTransferManager const&,
                        DataRequestedEventArgs const& args) {
            Fill(offer, args);
            Revoke();
          });
      winrt::check_hresult(interop->ShowShareUIForWindow(window_));
      return std::nullopt;
    } catch (const winrt::hresult_error& error) {
      Revoke();
      return error.code();
    }
  }

 private:
  // Text goes in at once. A file is a StorageFile, which Windows only opens
  // asynchronously, so the request is held open by a deferral until it is.
  static void Fill(const Offer& offer, DataRequestedEventArgs const& args) {
    auto request = args.Request();
    auto data = request.Data();
    data.Properties().Title(offer.title);
    if (offer.text) {
      data.SetText(*offer.text);
      return;
    }
    if (!offer.path) {
      return;
    }
    DataRequestDeferral deferral = request.GetDeferral();
    try {
      StorageFile::GetFileFromPathAsync(*offer.path)
          .Completed([request, deferral](
                         IAsyncOperation<StorageFile> const& operation,
                         AsyncStatus status) {
            try {
              if (status == AsyncStatus::Completed) {
                auto items =
                    winrt::single_threaded_vector<IStorageItem>();
                items.Append(operation.GetResults());
                request.Data().SetStorageItems(items);
              } else {
                request.FailWithDisplayText(
                    L"That file is no longer there.");
              }
            } catch (const winrt::hresult_error&) {
              request.FailWithDisplayText(L"That file can't be shared.");
            }
            deferral.Complete();
          });
    } catch (const winrt::hresult_error&) {
      request.FailWithDisplayText(L"That file can't be shared.");
      deferral.Complete();
    }
  }

  void Revoke() {
    if (manager_ && token_.value != 0) {
      manager_.DataRequested(token_);
    }
    manager_ = nullptr;
    token_ = {};
  }

  HWND window_;
  DataTransferManager manager_{nullptr};
  winrt::event_token token_{};
};

}  // namespace

std::unique_ptr<flutter::MethodChannel<EncodableValue>>
RegisterSystemShareChannel(flutter::BinaryMessenger* messenger, HWND window) {
  auto channel = std::make_unique<flutter::MethodChannel<EncodableValue>>(
      messenger, kChannelName, &flutter::StandardMethodCodec::GetInstance());
  auto share = std::make_shared<SystemShare>(window);

  channel->SetMethodCallHandler(
      [share](const flutter::MethodCall<EncodableValue>& call,
              std::unique_ptr<flutter::MethodResult<EncodableValue>> result) {
        const std::string& method = call.method_name();
        if (method != "text" && method != "file") {
          result->NotImplemented();
          return;
        }
        const auto* arguments = std::get_if<EncodableMap>(call.arguments());
        if (arguments == nullptr) {
          result->Error("arguments", "Nothing to share.");
          return;
        }

        Offer offer;
        const std::string* subject = StringArgument(*arguments, "subject");
        offer.title = subject != nullptr && !subject->empty()
                          ? winrt::to_hstring(*subject)
                          : winrt::hstring(kDefaultTitle);
        if (method == "text") {
          const std::string* text = StringArgument(*arguments, "text");
          if (text == nullptr) {
            result->Error("arguments", "Nothing to share.");
            return;
          }
          offer.text = winrt::to_hstring(*text);
        } else {
          const std::string* path = StringArgument(*arguments, "path");
          if (path == nullptr) {
            result->Error("arguments", "No file to share.");
            return;
          }
          // StorageFile wants a full path in Windows' own separators.
          std::wstring wide(winrt::to_hstring(*path).c_str());
          for (wchar_t& c : wide) {
            if (c == L'/') {
              c = L'\\';
            }
          }
          if (::GetFileAttributesW(wide.c_str()) == INVALID_FILE_ATTRIBUTES) {
            result->Error("missing", "That file is no longer there.");
            return;
          }
          offer.path = winrt::hstring(wide);
        }

        if (auto error = share->Show(std::move(offer))) {
          result->Error("share-failed",
                        "Windows couldn't open its Share window.",
                        EncodableValue(static_cast<int32_t>(error->value)));
          return;
        }
        result->Success(EncodableValue(true));
      });

  return channel;
}
