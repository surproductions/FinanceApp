# Glidepath

A personal iPhone finance app. It shows how much is safe to spend before the next paycheck.

**Download:** [FinanceApp.ipa](https://github.com/surproductions/FinanceApp/releases/latest/download/FinanceApp.ipa) (unsigned, for sideloading, iOS 17 or later)

- `Core/`: the money logic and its tests. No UI, no clock, no network.
- `App/`: the SwiftUI app.
- `UITests/`: walks every page and takes the screenshots.
- `supabase/`: the Edge Function that talks to Plaid, and its Postgres tables.
- `docs/SETUP.md`: how to set up Supabase and Plaid.

## Working on it

```sh
scripts/test-core.sh                 # money logic, on Linux through Docker
swift test                           # the same, on a Mac
xcodegen generate                    # makes FinanceApp.xcodeproj
cd supabase/functions/finance-api
TEST_DATABASE_URL=postgres://… deno task test      # server, with a stand-in for Plaid
```

Every push builds the IPA and publishes a Release.
