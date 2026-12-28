#include "core/SystemState.h"
#include <QAbstractNativeEventFilter>
#include <QCoreApplication>
#include <QWindow>
#include <windows.h>
#include <mmdeviceapi.h>
#include <endpointvolume.h>
#include <wrl/client.h>
#include <atomic>

namespace {
using Microsoft::WRL::ComPtr;
constexpr UINT endpointChanged = WM_APP + 0x317;
constexpr UINT levelChanged = WM_APP + 0x318;

class AudioEvents final : public IAudioEndpointVolumeCallback, public IMMNotificationClient {
public:
    explicit AudioEvents(HWND target) : m_target(target) {}
    ULONG STDMETHODCALLTYPE AddRef() override { return ++m_refs; }
    ULONG STDMETHODCALLTYPE Release() override
    {
        const ULONG refs = --m_refs;
        if (!refs) delete this;
        return refs;
    }
    HRESULT STDMETHODCALLTYPE QueryInterface(REFIID iid, void **object) override
    {
        if (!object) return E_POINTER;
        *object = nullptr;
        if (iid == IID_IUnknown || iid == __uuidof(IAudioEndpointVolumeCallback))
            *object = static_cast<IAudioEndpointVolumeCallback*>(this);
        else if (iid == __uuidof(IMMNotificationClient))
            *object = static_cast<IMMNotificationClient*>(this);
        else return E_NOINTERFACE;
        AddRef();
        return S_OK;
    }
    HRESULT STDMETHODCALLTYPE OnNotify(PAUDIO_VOLUME_NOTIFICATION_DATA) override
    {
        PostMessageW(m_target,levelChanged,0,0);
        return S_OK;
    }
    HRESULT STDMETHODCALLTYPE OnDefaultDeviceChanged(EDataFlow flow,ERole role,LPCWSTR) override
    {
        if (flow == eRender && role == eMultimedia) PostMessageW(m_target,endpointChanged,0,0);
        return S_OK;
    }
    HRESULT STDMETHODCALLTYPE OnDeviceStateChanged(LPCWSTR,DWORD) override { return S_OK; }
    HRESULT STDMETHODCALLTYPE OnDeviceAdded(LPCWSTR) override { return S_OK; }
    HRESULT STDMETHODCALLTYPE OnDeviceRemoved(LPCWSTR) override { return S_OK; }
    HRESULT STDMETHODCALLTYPE OnPropertyValueChanged(LPCWSTR,const PROPERTYKEY) override { return S_OK; }
private:
    HWND m_target;
    std::atomic<ULONG> m_refs{1};
};

class Endpoint final : public QObject, public QAbstractNativeEventFilter {
public:
    Endpoint(SystemState &state, HWND hwnd, QObject *parent) : QObject(parent),m_state(state),m_hwnd(hwnd)
    {
        m_com = SUCCEEDED(CoInitializeEx(nullptr,COINIT_APARTMENTTHREADED));
        if (FAILED(CoCreateInstance(__uuidof(MMDeviceEnumerator),nullptr,CLSCTX_INPROC_SERVER,
                                    IID_PPV_ARGS(m_enumerator.GetAddressOf())))) return;
        m_events.Attach(new AudioEvents(hwnd));
        m_enumerator->RegisterEndpointNotificationCallback(m_events.Get());
        QCoreApplication::instance()->installNativeEventFilter(this);
        rebind();
        connect(&state,&SystemState::adjustRequested,this,[this](bool light,double delta,bool) {
            float value = 0;
            if (light || !m_volume || FAILED(m_volume->GetMasterVolumeLevelScalar(&value))) return;
            m_volume->SetMasterVolumeLevelScalar(qBound(0.f,value+float(delta/100),1.f),nullptr);
            if (delta > 0) m_volume->SetMute(FALSE,nullptr);
        });
    }
    ~Endpoint() override
    {
        if (m_volume) m_volume->UnregisterControlChangeNotify(m_events.Get());
        if (m_enumerator) m_enumerator->UnregisterEndpointNotificationCallback(m_events.Get());
        m_volume.Reset();
        m_enumerator.Reset();
        m_events.Reset();
        if (m_com) CoUninitialize();
    }
    bool nativeEventFilter(const QByteArray &,void *message,qintptr *) override
    {
        const auto *msg = static_cast<MSG*>(message);
        if (msg->hwnd != m_hwnd) return false;
        if (msg->message == endpointChanged) rebind();
        if (msg->message == levelChanged) read();
        return false;
    }
private:
    void rebind()
    {
        if (m_volume) m_volume->UnregisterControlChangeNotify(m_events.Get());
        m_volume.Reset();
        ComPtr<IMMDevice> device;
        if (FAILED(m_enumerator->GetDefaultAudioEndpoint(eRender,eMultimedia,device.GetAddressOf()))) return;
        if (FAILED(device->Activate(__uuidof(IAudioEndpointVolume),CLSCTX_INPROC_SERVER,nullptr,
                    reinterpret_cast<void**>(m_volume.GetAddressOf())))) return;
        m_volume->RegisterControlChangeNotify(m_events.Get());
        read();
    }
    void read()
    {
        float value = 0;
        BOOL muted = FALSE;
        if (m_volume && SUCCEEDED(m_volume->GetMasterVolumeLevelScalar(&value)) && SUCCEEDED(m_volume->GetMute(&muted)))
            m_state.volume(qRound(value*100),muted);
    }
    SystemState &m_state;
    HWND m_hwnd;
    bool m_com = false;
    ComPtr<IMMDeviceEnumerator> m_enumerator;
    ComPtr<IAudioEndpointVolume> m_volume;
    ComPtr<AudioEvents> m_events;
};
}
void watchAudio(SystemState &state, HWND hwnd, QObject *parent)
{
    new Endpoint(state,hwnd,parent);
}
