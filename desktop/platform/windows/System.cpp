#include "../Services.h"
#include "core/SystemState.h"
#include <QAbstractNativeEventFilter>
#include <QCoreApplication>
#include <QFutureWatcher>
#include <QWindow>
#include <QtConcurrent/QtConcurrentRun>
#include <windows.h>
#include <oleauto.h>
#include <physicalmonitorenumerationapi.h>
#include <highlevelmonitorconfigurationapi.h>
#include <wbemidl.h>
#include <wrl/client.h>
#include <vector>

void watchAudio(SystemState &, HWND, QObject *);

namespace {
using Microsoft::WRL::ComPtr;

struct String {
    BSTR value;
    String(const wchar_t *s) : value(SysAllocString(s)) {}
    ~String() { SysFreeString(value); }
    operator BSTR() const { return value; }
};

ComPtr<IWbemClassObject> first(IWbemServices *service, const wchar_t *query)
{
    ComPtr<IEnumWbemClassObject> results;
    ComPtr<IWbemClassObject> row;
    if (SUCCEEDED(service->ExecQuery(String(L"WQL"),String(query),
                        WBEM_FLAG_FORWARD_ONLY | WBEM_FLAG_RETURN_IMMEDIATELY,nullptr,&results))) {
        ULONG count = 0;
        results->Next(1500,1,row.GetAddressOf(),&count);
    }
    return row;
}

int internalDisplay(double delta)
{
    ComPtr<IWbemLocator> locator;
    ComPtr<IWbemServices> service;
    if (FAILED(CoCreateInstance(CLSID_WbemLocator,nullptr,CLSCTX_INPROC_SERVER,
                                IID_PPV_ARGS(locator.GetAddressOf()))) ||
        FAILED(locator->ConnectServer(String(L"ROOT\\WMI"),nullptr,nullptr,nullptr,0,nullptr,nullptr,&service)))
        return -1;
    auto display = first(service.Get(),L"SELECT * FROM WmiMonitorBrightness WHERE Active=TRUE");
    auto methods = first(service.Get(),L"SELECT * FROM WmiMonitorBrightnessMethods WHERE Active=TRUE");
    if (!display || !methods) return -1;
    VARIANT value{};
    if (FAILED(display->Get(L"CurrentBrightness",0,&value,nullptr,nullptr))) return -1;
    const int level = qBound(0,qRound(value.bVal+delta),100);
    VariantClear(&value);
    ComPtr<IWbemClassObject> cls, signature, args, result;
    if (FAILED(service->GetObject(String(L"WmiMonitorBrightnessMethods"),0,nullptr,&cls,nullptr)) ||
        FAILED(cls->GetMethod(L"WmiSetBrightness",0,&signature,nullptr)) ||
        FAILED(signature->SpawnInstance(0,&args))) return -1;
    value.vt = VT_UI1;
    value.bVal = BYTE(level);
    if (FAILED(args->Put(L"Brightness",0,&value,0))) return -1;
    value.vt = VT_I4;
    value.lVal = 0;
    if (FAILED(args->Put(L"Timeout",0,&value,0)) ||
        FAILED(methods->Get(L"__PATH",0,&value,nullptr,nullptr))) return -1;
    const auto hr = service->ExecMethod(value.bstrVal,String(L"WmiSetBrightness"),0,nullptr,args.Get(),&result,nullptr);
    VariantClear(&value);
    if (FAILED(hr) || !result || FAILED(result->Get(L"ReturnValue",0,&value,nullptr,nullptr))) return -1;
    const bool success = value.lVal == 0;
    VariantClear(&value);
    return success ? level : -1;
}

struct DisplayChange { double delta; bool all; int level; };

BOOL CALLBACK adjustMonitor(HMONITOR monitor,HDC,LPRECT,LPARAM data)
{
    auto &request = *reinterpret_cast<DisplayChange*>(data);
    MONITORINFO info{};
    info.cbSize = sizeof(info);
    if (!request.all && (!GetMonitorInfoW(monitor,&info) || !(info.dwFlags & MONITORINFOF_PRIMARY)))
        return TRUE;
    DWORD count = 0;
    if (!GetNumberOfPhysicalMonitorsFromHMONITOR(monitor,&count) || !count) return TRUE;
    std::vector<PHYSICAL_MONITOR> devices(count);
    if (!GetPhysicalMonitorsFromHMONITOR(monitor,count,devices.data())) return TRUE;
    for (auto &device : devices) {
        DWORD low = 0, current = 0, high = 0;
        if (!GetMonitorBrightness(device.hPhysicalMonitor,&low,&current,&high) || high <= low) continue;
        const int next = qBound(int(low),qRound(current+request.delta*(high-low)/100),int(high));
        if (SetMonitorBrightness(device.hPhysicalMonitor,next))
            request.level = qRound((next-low)*100.0/(high-low));
    }
    DestroyPhysicalMonitors(count,devices.data());
    return TRUE;
}

class Power final : public QObject, public QAbstractNativeEventFilter {
public:
    Power(SystemState &state,HWND hwnd,QObject *parent) : QObject(parent),m_state(state)
    {
        m_light = RegisterPowerSettingNotification(hwnd,&GUID_VIDEO_CURRENT_MONITOR_BRIGHTNESS,DEVICE_NOTIFY_WINDOW_HANDLE);
        m_supply = RegisterPowerSettingNotification(hwnd,&GUID_ACDC_POWER_SOURCE,DEVICE_NOTIFY_WINDOW_HANDLE);
        QCoreApplication::instance()->installNativeEventFilter(this);
        refresh();
        connect(&state,&SystemState::adjustRequested,this,[this](bool display,double delta,bool all) {
            if (!display) return;
            m_delta += delta;
            m_all = all;
            apply();
        });
        connect(&m_work,&QFutureWatcher<int>::finished,this,[this] {
            auto result = m_work.result();
            if (result >= 0) m_state.brightness(result);
            apply();
        });
    }
    ~Power() override
    {
        if (m_light) UnregisterPowerSettingNotification(m_light);
        if (m_supply) UnregisterPowerSettingNotification(m_supply);
    }
    bool nativeEventFilter(const QByteArray &,void *message,qintptr *) override
    {
        const auto *msg = static_cast<MSG*>(message);
        if (msg->message != WM_POWERBROADCAST) return false;
        if (msg->wParam == PBT_APMRESUMEAUTOMATIC) emit m_state.resumed();
        if (msg->wParam == PBT_POWERSETTINGCHANGE && msg->lParam) {
            auto *value = reinterpret_cast<POWERBROADCAST_SETTING*>(msg->lParam);
            if (value->PowerSetting == GUID_VIDEO_CURRENT_MONITOR_BRIGHTNESS && value->DataLength >= 1)
                m_state.brightness(value->Data[0]);
        }
        refresh();
        return false;
    }
private:
    void apply()
    {
        if (m_work.isRunning() || !m_delta) return;
        const auto delta = std::exchange(m_delta,0.);
        m_work.setFuture(QtConcurrent::run([delta,all=m_all] {
            int value = -1;
            if (SUCCEEDED(CoInitializeEx(nullptr,COINIT_MULTITHREADED))) {
                value = internalDisplay(delta);
                CoUninitialize();
            }
            DisplayChange change{delta,all,value};
            if (value < 0 || all)
                EnumDisplayMonitors(nullptr,nullptr,adjustMonitor,reinterpret_cast<LPARAM>(&change));
            return change.level;
        }));
    }
    void refresh()
    {
        SYSTEM_POWER_STATUS status{};
        if (GetSystemPowerStatus(&status) && status.ACLineStatus != 255)
            m_state.power(status.ACLineStatus == 0,status.BatteryLifePercent == 255 ? -1 : status.BatteryLifePercent);
    }
    SystemState &m_state;
    QFutureWatcher<int> m_work;
    HPOWERNOTIFY m_light, m_supply;
    double m_delta = 0;
    bool m_all = false;
};
}
void Platform::attachSystem(SystemState &state, QWindow *window, QObject *parent)
{
    const auto hwnd = reinterpret_cast<HWND>(window->winId());
    new Power(state,hwnd,parent);
    watchAudio(state,hwnd,parent);
}
