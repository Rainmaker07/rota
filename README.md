# Rota

An iPhone app that shares out a team's tasks, breaks and customer time fairly.
You enter who works which shift, then tap Run. Change the plan by hand, replan from today
when someone is ill, and export each day as PDF or Excel.
English and German, with a switch in Set-up.

- `App/`: the SwiftUI screens and the PDF writer
- `Core/`: the planner and the Excel writer, tested with `swift test --package-path Core`
- `.github/workflows/testflight.yml`: builds the app and sends it to TestFlight

## Building

Builds never start on their own: open Actions > TestFlight > Run workflow.
The button appears once the workflow is on the default branch.

Repository secrets: `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_P8`, `APPLE_TEAM_ID` and
`APP_BUNDLE_ID` (the app ID registered with Apple, such as `com.yourname.rota`).
