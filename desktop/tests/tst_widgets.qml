import QtQuick
import QtTest
import "../ui" as UI

Item {
    width: 720; height: 160
    Row {
        spacing: 10
        UI.NoteCard { id: notes; active: true; accent: "#0a84ff" }
        UI.TasksCard { id: tasks; active: true; accent: "#0a84ff" }
        UI.TimerCard { id: timer; active: true; accent: "#0a84ff" }
    }
    TestCase {
        name: "WidgetInput"
        when: windowShown
        function test_noteFlushedOnClose() {
            const editor = findChild(notes,"noteEditor")
            verify(editor)
            editor.forceActiveFocus()
            editor.text = "Train at 09:30"
            notes.active = false
            compare(profile.notes.length,1)
            compare(profile.notes[0].text,"Train at 09:30")
            notes.active = true
        }
        function test_taskKeyboard() {
            const input = findChild(tasks,"taskInput")
            verify(input)
            input.forceActiveFocus()
            input.text = "  Call Jo  "
            keyClick(Qt.Key_Return)
            tryCompare(input,"text","")
            compare(profile.tasks.length,1)
            compare(profile.tasks[0].title,"Call Jo")
            verify(!profile.tasks[0].done)
            mouseClick(tasks,23,46)
            tryVerify(() => profile.tasks[0].done)
        }
        function test_timerWheelAndStart() {
            const dial = findChild(timer,"minutesDial")
            compare(dial.currentIndex,5)
            mouseWheel(dial,14,24,0,120)
            tryCompare(dial,"currentIndex",6)
            mouseClick(findChild(timer,"startTimer"))
            tryVerify(() => widgets.timers.length === 1)
            compare(widgets.timers[0].time,"06:00")
            widgets.cancel(0)
            compare(widgets.timers.length,0)
        }
    }
}
