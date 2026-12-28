#include "../Share.h"
#include <QDir>
#include <QFileInfo>
#include <QFutureWatcher>
#include <QPointer>
#include <QWindow>
#include <QtConcurrent/QtConcurrentRun>
#include <windows.h>
#include <unknwn.h>
#include <roapi.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.ApplicationModel.DataTransfer.h>
#include <winrt/Windows.Storage.h>

namespace {
using namespace winrt::Windows::ApplicationModel::DataTransfer;
using namespace winrt::Windows::Storage;

// Desktop interop contract from shobjidl_core.h. MinGW ships the WinRT
// projection but not this Win32 bridge.
struct TransferInterop : IUnknown {
    virtual HRESULT STDMETHODCALLTYPE GetForWindow(HWND,REFIID,void **) = 0;
    virtual HRESULT STDMETHODCALLTYPE ShowShareUIForWindow(HWND) = 0;
};
constexpr GUID interopId{0x3a3dcd6c,0x3eab,0x43dc,{0xbc,0xde,0x45,0x67,0x1c,0xe8,0x00,0xc8}};
using Items = std::vector<IStorageItem>;

// The share UI runs on the window thread. Initializing WinRT on the worker
// that resolves the files doesn't initialize this apartment.
struct ShareApartment {
    HRESULT status = RoInitialize(RO_INIT_SINGLETHREADED);
    ~ShareApartment() { if (SUCCEEDED(status)) RoUninitialize(); }
};

class ShareRequest final : public QObject {
public:
    explicit ShareRequest(QWindow *window) : QObject(window) {}
    ShareApartment apartment;
    DataTransferManager manager{nullptr};
    DataTransferManager::DataRequested_revoker token;
};
}

void Platform::share(QWindow *window,const QList<QUrl> &files,std::function<void()> fallback)
{
    auto *watcher = new QFutureWatcher<Items>(window);
    QObject::connect(watcher,&QFutureWatcherBase::finished,window,[watcher,window,fallback] {
        watcher->deleteLater();
        const auto items = watcher->result();
        if (items.empty()) { fallback(); return; }
        static QPointer<ShareRequest> active;
        delete active.data();
        active = new ShareRequest(window);
        try {
            winrt::check_hresult(active->apartment.status);
            const auto hwnd = reinterpret_cast<HWND>(window->winId());
            winrt::com_ptr<TransferInterop> bridge;
            auto name = winrt::hstring(L"Windows.ApplicationModel.DataTransfer.DataTransferManager");
            winrt::check_hresult(RoGetActivationFactory(
                static_cast<HSTRING>(winrt::get_abi(name)),interopId,bridge.put_void()));
            winrt::check_hresult(bridge->GetForWindow(hwnd,winrt::guid_of<IDataTransferManager>(),
                                                      winrt::put_abi(active->manager)));
            active->token = active->manager.DataRequested(winrt::auto_revoke,
                [items](auto &&,const DataRequestedEventArgs &args) {
                    const auto request = args.Request();
                    try {
                        request.Data().Properties().Title(L"NotchHub");
                        request.Data().SetStorageItems(items,true);
                    } catch (const winrt::hresult_error &) {
                        request.FailWithDisplayText(L"Could not share the selected files.");
                    }
                });
            winrt::check_hresult(bridge->ShowShareUIForWindow(hwnd));
        } catch (const winrt::hresult_error &) {
            delete active.data();
            fallback();
        }
    });
    watcher->setFuture(QtConcurrent::run([files] {
        Items result;
        try {
            winrt::init_apartment();
            try {
                for (const auto &url : files) {
                    const auto path = QDir::toNativeSeparators(url.toLocalFile());
                    auto name = winrt::hstring(path.toStdWString());
                    if (QFileInfo(path).isDir()) result.push_back(StorageFolder::GetFolderFromPathAsync(name).get());
                    else result.push_back(StorageFile::GetFileFromPathAsync(name).get());
                }
            } catch (const winrt::hresult_error &) { result.clear(); }
            winrt::uninit_apartment();
        } catch (const winrt::hresult_error &) { result.clear(); }
        return result;
    }));
}
