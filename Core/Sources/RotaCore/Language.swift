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
    "Add a person": "Person hinzufügen",
    "Previous week": "Vorherige Woche", "Next week": "Nächste Woche", "Copy last week": "Letzte Woche kopieren",
    "Other hours…": "Andere Zeiten …",
    "Planning…": "Wird geplant …", "Run the plan": "Plan erstellen", "Run again": "Neu erstellen",
    "Nothing is planned until you tap Run.": "Geplant wird erst beim Tippen.",
    "Something changed since the last run.": "Seit dem Planen geändert.",
    "This week is planned.": "Diese Woche ist geplant.",
    "Shift": "Schicht",
    "The shift decides which tasks they can get.": "Die Schicht bestimmt, welche Aufgaben möglich sind.",
    // Day
    "The week or set-up changed since this plan. Run it again from Week.":
        "Woche oder Einstellungen wurden seit diesem Plan geändert. Erstelle ihn unter „Woche“ neu.",
    "No plan yet": "Noch kein Plan", "Nobody works this day": "An diesem Tag arbeitet niemand",
    "Set the week’s shifts, then tap Run the plan.": "Trage die Schichten der Woche ein und tippe auf „Plan erstellen“.",
    "Export": "Exportieren",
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
    "Every shift": "Jede Schicht",
    "Open days": "Geöffnete Tage",
    "Add a task": "Aufgabe hinzufügen",
    "Customer times": "Kundenzeiten", "Add customer time": "Kundenzeit hinzufügen",
    "Flexible": "Flexibel", "Earliest start": "Frühester Beginn",
    "Back office times": "Backoffice-Zeiten", "Add back office time": "Backoffice-Zeit hinzufügen",
    "Only if you need people in the back office at set times.":
        "Nur nötig, wenn zu festen Zeiten jemand im Backoffice sein muss.",
    "Back office per week": "Backoffice pro Woche", "Each person": "Pro Person", "All free time": "Alle freie Zeit",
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
    "Team": "Team",
    "Remove": "Entfernen", "Remove {}": "{} entfernen",
    "Remove from the team?": "Aus dem Team entfernen?",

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
    // Week, version 1.3
    "Undo": "Rückgängig",
    "More": "Mehr",
    "Fill in the usual week": "Übliche Woche eintragen",
    "Save as the usual week": "Als übliche Woche sichern",
    "Choose one, then tap days. Hold a day for other hours.":
        "Wähle etwas aus und tippe dann auf die Tage. Für andere Zeiten gedrückt halten.",
    "Make this day free": "Diesen Tag freigeben",
    "Holiday": "Urlaub",
    "Sick": "Krank",
    "Replan from today": "Ab heute neu planen",
    "Replan from tomorrow": "Ab morgen neu planen",
    "Replan the whole week": "Ganze Woche neu planen",
    "More ways to replan": "Weitere Möglichkeiten",
    "Planned. Earlier days stay.": "Geplant. Frühere Tage bleiben.",
    "Replan a week that is over?": "Eine vergangene Woche neu planen?",
    "The record of who did what that week changes, and with it the fairness of later weeks.":
        "Damit ändert sich, wer in dieser Woche was gemacht hat, und so auch die Verteilung in späteren Wochen.",
    // Working time
    "only {} of rest since the last shift, 11 are needed.":
        "nur {} Ruhezeit seit der letzten Schicht, nötig sind 11.",
    "{} of work, more than 10.": "{} Arbeit, mehr als 10.",
    "no break, {} min are needed.": "keine Pause, nötig sind {} Min.",
    "{} min of break, {} are needed.": "{} Min. Pause, nötig sind {}.",
    "Check working times": "Arbeitszeiten prüfen",
    "Warns in the week about less than 11 hours of rest between shifts, more than 10 hours of work, and breaks under 30 minutes after 6 hours or 45 after 9. This is a reminder and not legal advice.":
        "Warnt unter „Woche“ bei weniger als 11 Stunden Ruhezeit zwischen Schichten, mehr als 10 Stunden Arbeit und weniger als 30 Minuten Pause ab 6 oder 45 ab 9 Stunden. Das ist eine Erinnerung und keine Rechtsberatung.",
    // Changing a plan by hand
    "Right now, {}": "Gerade jetzt, {}",
    "Unlock this day": "Diesen Tag entsperren",
    "Locked": "Gesperrt",
    "Tap a person to see and change their times.": "Tippe auf eine Person, um ihre Zeiten zu sehen und zu ändern.",
    "Nobody else is free then": "Dann ist niemand sonst frei",
    "Swap with": "Tauschen mit",
    "Give to": "Geben an",
    "Move to": "Verschieben auf",
    "Unlock": "Entsperren",
    "Keep when planning again": "Beim Neuplanen behalten",
    // Set-up, version 1.3
    "Shifts and open days": "Schichten und Öffnungstage",
    "New person": "Neue Person",
    "Every day": "Jeden Tag",
    "Tap a person for their usual week, their tasks and their back office time.":
        "Tippe auf eine Person für ihre übliche Woche, ihre Aufgaben und ihre Backoffice-Zeit.",
    "{} comes off the rota from today on. Earlier days stay as they are.":
        "{} wird ab heute aus dem Dienstplan genommen. Vergangene Tage bleiben, wie sie sind.",
    "People on {} become free from today on. Tasks that only {} can get are removed too.":
        "Wer {} arbeitet, hat ab heute frei. Aufgaben, die nur {} bekommt, werden auch entfernt.",
    "Swipe left to remove a task.": "Wische nach links, um eine Aufgabe zu entfernen.",
    "This many people are with customers, in turns of one hour. Nobody has two turns in a row. Tap a time to choose its days.":
        "So viele Personen sind bei Kunden, immer für eine Stunde. Niemand hat zwei Stunden hintereinander. Tippe auf eine Zeit, um ihre Tage zu wählen.",
    "A full week is {} days": "Eine volle Woche hat {} Tage",
    "People who work fewer days than a full week get less. It goes where the most people are left at work. Time left over is shown as flexible.":
        "Wer weniger Tage als eine volle Woche arbeitet, bekommt weniger. Die Zeit liegt dort, wo die meisten anderen da sind. Übrige Zeit wird als flexibel angezeigt.",
    "Some of these begin before {}. They only count from then on, because of the earliest start above.":
        "Einige beginnen vor {}. Wegen des frühesten Beginns oben zählen sie erst ab dann.",
    "Usual week": "Übliche Woche",
    "Tasks they can do": "Mögliche Aufgaben",
    "In Week, open the menu at the top right to fill in everyone’s usual week.":
        "Unter „Woche“ trägst du oben rechts im Menü die übliche Woche für alle ein.",
    "An amount of their own is for the days they normally work. It only shrinks when they are on holiday or sick.":
        "Eine eigene Menge gilt für die Tage, die diese Person normalerweise arbeitet. Sie wird nur bei Urlaub oder Krankheit kleiner.",
    "Shifts that can get it": "Schichten, die sie bekommen können",
    "People who can do it": "Wer sie machen kann",
    "New people can do every task until you change it here.":
        "Neue Personen können jede Aufgabe machen, bis du es hier änderst.",
    // Events
    "Event on {}": "Ereignis am {}", "Only on EVT days": "Nur an EVT-Tagen",
    "For an event such as a book release. Tick EVT above that day in Week.":
        "Für ein Ereignis wie eine Buchneuerscheinung. Hake unter „Woche“ EVT über dem Tag an.",
    // Version 1.5
    "Copy last week?":
        "Letzte Woche kopieren?",
    "Days from today on are replaced by last week’s shifts. Earlier days stay as they are.":
        "Die Tage ab heute werden durch die Schichten der letzten Woche ersetzt. Frühere Tage bleiben, wie sie sind.",
    "Save this week as the usual one?":
        "Diese Woche als übliche Woche sichern?",
    "This replaces everyone’s usual week. Holidays and sick days keep what was usual before.":
        "Damit wird die übliche Woche aller ersetzt. Bei Urlaub und Krankheit bleibt, was vorher üblich war.",
    "Undone: week of {}":
        "Widerrufen: Woche ab {}",
    "Undone: team":
        "Widerrufen: Team",
    "Undone: set-up":
        "Widerrufen: Einstellungen",
    "Undone: language":
        "Widerrufen: Sprache",
    "EVT day":
        "EVT-Tag",
    "{} times":
        "{} Zeiten",
    "{} (closed)":
        "{} (geschlossen)",
    "Never happens: its days are closed.":
        "Findet nie statt: Diese Tage sind geschlossen.",
    "Changes are saved as you go.":
        "Änderungen werden sofort gesichert.",
    // Version 1.7
    "Import rota":
        "Dienstplan importieren",
    "Import":
        "Importieren",
    "Only shifts marked":
        "Nur Schichten mit",
    "Break times in the file are ignored. The app plans breaks itself.":
        "Pausenzeiten in der Datei werden ignoriert. Die App plant die Pausen selbst.",
    "Choose from Photos":
        "Aus Fotos wählen",
    "Choose a file":
        "Datei wählen",
    "Reading…":
        "Wird gelesen…",
    "Screenshots work best. Names and day headings must be in the picture. It is read on your iPhone.":
        "Screenshots gehen am besten. Namen und Tagesüberschriften müssen im Bild sein. Gelesen wird auf deinem iPhone.",
    "Week of {}":
        "Woche ab {}",
    "This week is over, so it can’t be changed.":
        "Diese Woche ist vorbei und kann nicht geändert werden.",
    "Check each person before you import. Days that are over and closed days are left as they are.":
        "Prüfe jede Person vor dem Importieren. Vergangene und geschlossene Tage bleiben, wie sie sind.",
    "Person":
        "Person",
    "Leave out":
        "Auslassen",
    "Hard to read":
        "Schwer lesbar",
    "No days found. The picture needs headings such as “Mo. 4”.":
        "Keine Tage gefunden. Das Bild braucht Überschriften wie „Mo. 4“.",
    "No shifts marked “{}” were found.":
        "Keine Schichten mit „{}“ gefunden.",
    "How often":
        "Wie oft",
    "Every week":
        "Jede Woche",
    "Once a month":
        "Einmal im Monat",
    "{} times a month":
        "{}-mal im Monat",
    "Not their turn for back office this week: {}":
        "Diese Woche nicht mit Backoffice dran: {}",
    "With a number of times a month, the app picks the weeks and gives different people different ones.":
        "Bei „mal im Monat“ wählt die App die Wochen und verteilt die Personen auf verschiedene.",
    "Week {}": "KW {}",
    "Days without back office": "Tage ohne Backoffice",
    "On these days nobody gets back office. Weekly hours go on the other days.":
        "An diesen Tagen bekommt niemand Backoffice. Die Wochenstunden liegen an den anderen Tagen.",
    "Tidy: {}":
        "Aufräumen: {}",
    "Areas":
        "Bereiche",
    "Area":
        "Bereich",
    "None":
        "Keiner",
    "Closing":
        "Abschluss",
    "Nothing to tidy":
        "Nichts aufzuräumen",
    "Everyone":
        "Alle",
    "New area":
        "Neuer Bereich",
    "App chooses":
        "App wählt",
    "Everyone gets an area for the day. Those there at closing also tidy, their own area where possible, so that none is left out. Give a person a fixed area under Team.":
        "Alle bekommen für den Tag einen Bereich. Wer zum Ladenschluss da ist, räumt außerdem auf, möglichst den eigenen Bereich, sodass keiner fehlt. Einen festen Bereich gibst du unter Team.",
    "Everyone on the shift gets it":
        "Alle in der Schicht bekommen sie",
    "Each person on the ticked shifts does it, not just one.":
        "Jede Person in den angehakten Schichten erledigt sie, nicht nur eine.",
    "My sheet": "Mein Blatt",
    "Daily staff plan": "Tageseinsatzplan",
    "Duty": "Dienst",
    "Office": "BO",
    "Tidy-up {}": "Aufräumrunde {}",
    "Tasks (cross off when done)": "Aufgaben (durchstreichen wenn erledigt)",
    "Mornings": "Morgens",
    "Evenings": "Abends",
    "d MMM yyyy": "dd.MM.yyyy",
    "Checklists": "Checklisten",
    "Show the time on my sheet": "Uhrzeit auf meinem Blatt zeigen",
    "Printed under every day on your own sheet, to cross off.": "Steht auf deinem Blatt unter jedem Tag, zum Durchstreichen.",
    "Full time":
        "Vollzeit",
    "Part time":
        "Teilzeit",
    "Temp":
        "Aushilfe",
    "Can’t work":
        "Kann nicht",
    "Would like off":
        "Wunschfrei",
    "Nobody is marked as having keys, so opening and closing are not checked for them.":
        "Niemand ist mit Schlüssel markiert, daher wird das beim Öffnen und Schließen nicht geprüft.",
    "no key to close":
        "kein Schlüssel zum Schließen",
    "no key to open":
        "kein Schlüssel zum Öffnen",
    "{} has an early shift after a late one: {}×":
        "{} hat Früh nach Spät: {}×",
    "{} has no Saturday off.":
        "{} hat keinen freien Samstag.",
    "{} of {} people":
        "{} von {} Personen",
    "{} of {} to close":
        "{} von {} zum Schließen",
    "{} of {} to open":
        "{} von {} zum Öffnen",
    "{} wished to be off: {}":
        "{} hatte Wunschfrei: {}",
    "{} works more than 5 days in a row.":
        "{} arbeitet mehr als 5 Tage am Stück.",
    "Hours":
        "Stunden",
    "Rota":
        "Dienstplan",
    "Month":
        "Monat",
    "Making the rota…":
        "Dienstplan wird erstellt…",
    "Make it again":
        "Neu erstellen",
    "Make the rota":
        "Dienstplan erstellen",
    "A month is the weeks that start in it. Days before today, holidays and sick days stay as they are. Set contracts and time off under Set-up, Team, and how many people you need under Staffing.":
        "Ein Monat sind die Wochen, die in ihm beginnen. Tage vor heute, Urlaub und Krankheit bleiben. Verträge und freie Tage stellst du unter Einstellungen, Team ein, den Bedarf unter Besetzung.",
    "To check":
        "Bitte prüfen",
    "Monthly rota":
        "Monatsdienstplan",
    "Monthly rota…":
        "Monatsdienstplan…",
    "Replace the shifts of {}?":
        "Schichten im {} ersetzen?",
    "Days from today on are made anew. Undo brings the old ones back.":
        "Tage ab heute werden neu erstellt. Widerrufen holt die alten zurück.",
    "{} of {} h":
        "{} von {} Std.",
    "Carried on: {} h":
        "Übertrag: {} Std.",
    "Hours are without breaks. Holidays, sick days and public holidays count, except for temps.":
        "Stunden ohne Pausen. Urlaub, Krankheit und Feiertage zählen, außer bei Aushilfen.",
    "Look and change":
        "Ansehen und ändern",
    "Rota {}":
        "Dienstplan {}",
    "Contract":
        "Vertrag",
    "Hours a month":
        "Stunden im Monat",
    "Hours a week":
        "Stunden pro Woche",
    "Days a week at most":
        "Höchstens Tage pro Woche",
    "Has keys":
        "Hat Schlüssel",
    "Extra hours so far":
        "Bisherige Überstunden",
    "Shifts they can work":
        "Mögliche Schichten",
    "Never works on":
        "Arbeitet nie am",
    "From":
        "Von",
    "To":
        "Bis",
    "Kind":
        "Art",
    "Holidays and days off":
        "Urlaub und freie Tage",
    "“Can’t work” is never broken. “Would like off” is granted where possible.":
        "„Kann nicht“ wird immer eingehalten. „Wunschfrei“ wird erfüllt, wenn es geht.",
    "Contract and time off":
        "Vertrag und freie Tage",
    "People":
        "Personen",
    "To open":
        "Zum Öffnen",
    "To close":
        "Zum Schließen",
    "Date":
        "Datum",
    "Add one person on this date":
        "An diesem Datum eine Person mehr",
    "Busy dates":
        "Tage mit mehr Bedarf",
    "Add a date again for each further person.":
        "Für jede weitere Person das Datum erneut hinzufügen.",
    "Shortest day":
        "Kürzester Dienst",
    "Where hours call for it, a made rota shortens shifts, but not below this.":
        "Wenn die Stunden es verlangen, kürzt der Dienstplan Schichten, aber nicht darunter.",
    "Staffing":
        "Besetzung",
    "Manager":
        "Filialleitung",
    "Deputy manager":
        "Stellvertretende Filialleitung",
    "Floor manager":
        "Etagenleitung",
    "Goods in":
        "Wareneingang",
    "Too few people on {}: {}":
        "Zu wenige auf {}: {}",
    "{} of {} for goods in":
        "{} von {} für den Wareneingang",
    "Floors":
        "Etagen",
    "Multiple floors":
        "Mehrere Etagen",
    "New floor":
        "Neue Etage",
    "Floor":
        "Etage",
    "People needed":
        "Benötigte Personen",
    "Each floor needs its number of people while you serve customers, not counting breaks and back office. The app moves someone over where a floor would fall short.":
        "Jede Etage braucht während der Kundenzeiten ihre Anzahl an Personen, Pausen und Backoffice zählen nicht. Die App schickt jemanden hinüber, wenn auf einer Etage jemand fehlt.",
    "Role":
        "Rolle",
    "No role":
        "Keine Rolle",
    "Any floor":
        "Jede Etage",
    "Only for":
        "Nur für",
    "Nothing ticked means anyone.":
        "Nichts angehakt heißt: alle.",
    "Move to {}":
        "Nach {}",
    "Work on another floor":
        "Auf einer anderen Etage",
    "On {}":
        "Auf {}",
    "Goods in needs people":
        "Wareneingang braucht Leute",
    "Days without deliveries":
        "Tage ohne Lieferung",
    "The day plan gives this many people goods in, and a made rota has them at work for it. For a single day without a delivery, untick it in Week.":
        "Der Tagesplan teilt so viele Personen zum Wareneingang ein, und der Dienstplan hat sie dafür da. Für einen einzelnen Tag ohne Lieferung nimm in der Woche den Haken weg.",
    "Delivery on {}":
        "Lieferung am {}",
    "GI":
        "WE",
    "Full back office day":
        "Ganzer Backoffice-Tag",
    "For managers. Tick this on a shift to use it for a whole day in the back office.":
        "Für die Leitung. Eine so angehakte Schicht ist ein ganzer Tag im Backoffice.",
    "Back office days a week":
        "Backoffice-Tage pro Woche",
    "Only for managers":
        "Nur für die Leitung",
    "Back office day":
        "Backoffice-Tag",
    "Cover from other floors":
        "Aushilfe von anderen Etagen",
    "no manager or deputy": "keine Leitung oder Stellvertretung",
    "Bookseller": "Buchhändler", "Helper": "Aushilfe",
    "With “Every day”, the amount is for each day they work.":
        "Bei „Jeden Tag“ gilt die Menge für jeden Arbeitstag.",
    "Back office per day":
        "Backoffice pro Tag",
    "Everyone gets this amount on each day they work. Time left over is shown as flexible.":
        "Alle bekommen diese Menge an jedem Arbeitstag. Übrige Zeit wird als flexibel gezeigt.",
    "Choose":
        "Auswählen",
    "Nothing yet.":
        "Noch nichts.",
    "This month":
        "Dieser Monat",
    "Deputy floor manager": "Stellvertretende Etagenleitung",
    "No usual floor": "Ohne feste Etage",
    "Nothing ticked means the app chooses.": "Ohne Häkchen wählt die App.",
    "Goods in team": "Wareneingangsteam",
]
