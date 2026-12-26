import Foundation

/// The app's own language switch, separate from the iPhone's language.
enum Language: String, Codable, CaseIterable, Identifiable {
    case english = "en", german = "de"

    /// What `tr` translates into. Set by the app when the switch changes.
    static var current = Language.device

    static var device: Language {
        Locale.preferredLanguages.first?.hasPrefix("de") == true ? .german : .english
    }

    var id: String { rawValue }
    var title: String { self == .english ? "English" : "Deutsch" }
    var locale: Locale { Locale(identifier: self == .english ? "en_GB" : "de_DE") }
}

/// Translates a text written in English. Each `{}` is filled with the next value.
func tr(_ english: String, _ values: String...) -> String {
    let pattern = Language.current == .german ? german[english] ?? english : english
    let parts = pattern.components(separatedBy: "{}")
    return parts.enumerated().map { $0 < values.count && $0 < parts.count - 1 ? $1 + values[$0] : $1 }.joined()
}

let german: [String: String] = [
    // Shifts and activities
    "Early": "Früh", "Late": "Spät", "Off": "Frei",
    "Customers": "Kunden", "Break": "Pause", "Task": "Aufgabe",
    "Name": "Name", "Time": "Zeit", "Tasks": "Aufgaben",
    "Monday": "Montag", "Tuesday": "Dienstag", "Wednesday": "Mittwoch", "Thursday": "Donnerstag",
    "Friday": "Freitag", "Saturday": "Samstag", "Sunday": "Sonntag",
    "Mon": "Mo", "Tue": "Di", "Wed": "Mi", "Thu": "Do", "Fri": "Fr", "Sat": "Sa", "Sun": "So",
    // Example tasks
    "Open up": "Öffnen", "Count float": "Wechselgeld zählen", "Deliveries": "Warenannahme",
    "Restock": "Auffüllen", "Cash up": "Kassenabschluss", "Lock up": "Abschließen",
    // Problems in a plan
    "Too few people for customers: {}": "Zu wenige Personen für Kunden: {}",
    "Too few people in the back office: {}": "Zu wenige Personen im Backoffice: {}",
    "Too many people on break: {}": "Zu viele Personen in der Pause: {}",
    "No room for a break: {}": "Kein Platz für eine Pause: {}",
    "Nobody free for {}": "Niemand frei für: {}",
    // Layouts
    "Day sheet": "Tagesblatt", "Half-hour grid": "Halbstundenraster",
    // Tabs and common buttons
    "Week": "Woche", "Day": "Tag", "Fairness": "Fairness", "Set-up": "Einstellungen",
    "OK": "OK", "Add": "Hinzufügen", "Cancel": "Abbrechen", "Save": "Sichern", "Done": "Fertig",
    "Couldn’t save or open your data": "Daten konnten nicht gesichert oder geöffnet werden",
    "Your saved rota could not be opened, so changes won’t be saved. {}":
        "Dein gespeicherter Dienstplan konnte nicht geöffnet werden. Änderungen werden nicht gesichert. {}",
    "Your last change could not be saved. {}": "Deine letzte Änderung konnte nicht gesichert werden. {}",
    // Week
    "Add your team": "Team hinzufügen",
    "Add each person once. Then set who works which shift.":
        "Füge jede Person einmal hinzu. Lege dann fest, wer welche Schicht arbeitet.",
    "Tap a day to switch shift. Hold for other hours.":
        "Tippe auf einen Tag, um die Schicht zu wechseln. Gedrückt halten für andere Zeiten.",
    "Add a person": "Person hinzufügen",
    "Previous week": "Vorherige Woche", "Next week": "Nächste Woche", "Copy last week": "Letzte Woche kopieren",
    "Tap a day to choose a shift or other hours.": "Tippe auf einen Tag, um eine Schicht oder andere Zeiten zu wählen.",
    "Other hours…": "Andere Zeiten …",
    "Planning…": "Wird geplant …", "Run the plan": "Plan erstellen", "Run again": "Neu erstellen",
    "Nothing is planned until you tap Run.": "Erst wenn du tippst, wird geplant.",
    "Something changed since the last run.": "Seit dem letzten Plan hat sich etwas geändert.",
    "This week is planned.": "Diese Woche ist geplant.",
    "Shift": "Schicht",
    "The shift decides which tasks they can get.": "Die Schicht bestimmt, welche Aufgaben möglich sind.",
    // Day
    "The week or set-up changed since this plan. Run it again from Week.":
        "Woche oder Einstellungen wurden seit diesem Plan geändert. Erstelle ihn unter „Woche“ neu.",
    "No plan yet": "Noch kein Plan", "Nobody works this day": "An diesem Tag arbeitet niemand",
    "Set the week’s shifts, then tap Run the plan.": "Trage die Schichten der Woche ein und tippe auf „Plan erstellen“.",
    "Export": "Exportieren",
    "Tap a person to see their times.": "Tippe auf eine Person, um ihre Zeiten zu sehen.",
    "Break, in the middle": "Pause, genau in der Mitte",
    "Break, {} min before the middle": "Pause, {} Min. vor der Mitte",
    "Break, {} min after the middle": "Pause, {} Min. nach der Mitte",
    // Fairness
    "Period": "Zeitraum", "This week": "Diese Woche", "With the {} weeks before": "Mit {} Wochen davor",
    "Run a week’s plan to see how evenly it is shared.": "Erstelle einen Wochenplan, um zu sehen, wie gleichmäßig er verteilt ist.",
    "Who does which task": "Wer macht welche Aufgabe",
    "{} h": "{} Std.",
    "Everyone has {} with customers.": "Alle haben {} Kundenzeit.",
    "Everyone has {} to {} with customers. People who work fewer hours get less.":
        "Alle haben {} bis {} Kundenzeit. Wer weniger arbeitet, bekommt weniger.",
    "Nobody repeats a task.": "Niemand macht eine Aufgabe doppelt.",
    "Middle\nbreaks": "Pausen\nmittig", "{} of {}": "{} von {}",
    // Set-up
    "Language": "Sprache",
    "Shifts": "Schichten", "Add a shift": "Schicht hinzufügen", "New shift": "Neue Schicht", "Shift name": "Name der Schicht",
    "Remove this shift?": "Diese Schicht entfernen?",
    "People on {} become free this week and later. Tasks that only {} can get are removed too.":
        "Wer {} arbeitet, hat diese und spätere Wochen frei. Aufgaben, die nur {} bekommt, werden auch entfernt.",
    "Who can get it": "Wer sie bekommen kann", "Every shift": "Jede Schicht",
    "Choose one or more shifts, or every shift.": "Wähle eine oder mehrere Schichten oder jede Schicht.",
    "Open days": "Geöffnete Tage",
    "Add a task": "Aufgabe hinzufügen",
    "Customer times": "Kundenzeiten", "Add customer time": "Kundenzeit hinzufügen",
    "This many people are with customers, in turns of one hour. Nobody has two turns in a row.":
        "So viele Personen sind bei Kunden, immer für eine Stunde. Niemand hat zwei Stunden hintereinander.",
    "Flexible": "Flexibel", "Earliest start": "Frühester Beginn",
    "Back office times": "Backoffice-Zeiten", "Add back office time": "Backoffice-Zeit hinzufügen",
    "Only if you need people in the back office at set times.":
        "Nur nötig, wenn zu festen Zeiten jemand im Backoffice sein muss.",
    "Back office per week": "Backoffice pro Woche", "Each person": "Pro Person", "All free time": "Alle freie Zeit",
    "Each person gets this much back office time, when the most people are left at work. Time left over is shown as flexible.":
        "Jede Person bekommt so viel Backoffice-Zeit, und zwar wenn die meisten anderen da sind. Übrige Zeit wird als flexibel angezeigt.",
    "After the earliest start, all time without customers, a task or a break is back office.":
        "Alle Zeit ohne Kunden, Aufgabe oder Pause ist Backoffice.",
    "At the same time": "Gleichzeitig",
    "On break or in back office: {}": "In Pause oder Backoffice: {}",
    "The most people on break or in the back office at once. The app keeps it as low as it can, with breaks still near the middle of the shift.":
        "So viele Personen dürfen höchstens gleichzeitig in Pause oder Backoffice sein. Die App hält es so niedrig wie möglich, Pausen bleiben nahe der Schichtmitte.",
    "The most people on break at once. Set back office hours per week to count back office here too.":
        "So viele Personen dürfen höchstens gleichzeitig Pause machen. Lege Backoffice-Stunden pro Woche fest, damit auch Backoffice hier zählt.",
    "Like everyone ({})": "Wie alle ({})",
    "Back office": "Backoffice", "Back\noffice": "Back-\noffice",
    "{} has {} of back office this week instead of {}.": "{} hat diese Woche {} Backoffice statt {}.",
    "Too many people on break or in the back office: {}": "Zu viele Personen in Pause oder im Backoffice: {}",
    "Breaks": "Pausen", "Length": "Länge", "No breaks": "Keine Pausen", "{} min": "{} Min.",
    "People on break at once: {}": "Gleichzeitig in Pause: {}",
    "For shifts of at least": "Für Schichten ab",
    "Team": "Team", "Rename": "Umbenennen", "Remove": "Entfernen", "Remove {}": "{} entfernen",
    "Remove from the team?": "Aus dem Team entfernen?",
    "{} comes off this week and later weeks. Earlier plans stay as they are.":
        "{} wird aus dieser und späteren Wochen entfernt. Frühere Pläne bleiben unverändert.",
    "Add people from the Week screen.": "Füge Personen unter „Woche“ hinzu.",
    "1 person": "1 Person", "{} people": "{} Personen", "People at once: {}": "Personen gleichzeitig: {}",
    "Start": "Beginn", "End": "Ende",
    "Task name": "Name der Aufgabe", "Takes": "Dauer", "New task": "Neue Aufgabe", "No time": "Keine Zeit",
    "One person gets this task for the day, with no time set.": "Eine Person bekommt diese Aufgabe für den Tag, ohne feste Zeit.",
    "The app finds a good time for it during the shift.": "Die App sucht während der Schicht eine passende Zeit.",
    "Shown at this time, but no time is set aside for it.": "Wird zu dieser Zeit angezeigt, aber es wird keine Zeit dafür freigehalten.",
    "This time is set aside for the task.": "Diese Zeit wird für die Aufgabe freigehalten.",
    // Export
    "File": "Datei", "Layout": "Layout", "Days": "Tage", "Every day this week": "Jeder Tag dieser Woche", "Only {}": "Nur {}",
    "Each day starts on its own page.": "Jeder Tag beginnt auf einer eigenen Seite.",
    "One sheet per day. Opens in Excel and Microsoft 365.": "Ein Blatt pro Tag. Öffnet sich in Excel und Microsoft 365.",
    "Preview": "Vorschau", "Share or save": "Teilen oder sichern",
    "Day plan {}": "Tagesplan {}", "Day plan {} week": "Tagesplan {} Woche",
    "The file could not be made. {}": "Die Datei konnte nicht erstellt werden. {}",
    "{} (continued)": "{} (Fortsetzung)",
]
