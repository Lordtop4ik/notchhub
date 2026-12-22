#include <QDateTime>
#include <windows.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.ApplicationModel.Appointments.h>

QString calendarEvents(QDate day)
{
    using namespace winrt::Windows::ApplicationModel::Appointments;
    QStringList events;
    try {
        winrt::init_apartment();
        struct Apartment { ~Apartment() { winrt::uninit_apartment(); } } apartment;
        const auto store = AppointmentManager::RequestStoreAsync(AppointmentStoreAccessType::AllCalendarsReadOnly).get();
        if (!store) return {};
        const auto start = day.startOfDay();
        const auto duration = std::chrono::seconds(start.secsTo(day.addDays(1).startOfDay()));
        for (auto const &event : store.FindAppointmentsAsync(winrt::clock::from_time_t(start.toSecsSinceEpoch()),duration).get()) {
            const auto time = QDateTime::fromSecsSinceEpoch(winrt::clock::to_time_t(event.StartTime()));
            events.append(time.toString("hh:mm  ") + QString::fromWCharArray(event.Subject().c_str()));
        }
    } catch (const winrt::hresult_error &) {
        return {};
    }
    return events.isEmpty() ? QStringLiteral("") : events.join('\n');
}
